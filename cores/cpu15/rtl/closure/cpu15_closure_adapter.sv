`timescale 1ns/1ps
`default_nettype none
// The admission ledger owns one core slot, one instruction-fetch slot
// and EXP_SLOTS data-prefetch slots. Accepted local offers become stored physical
// obligations: cancellation never retracts a queued or held memory request.
module cpu15_closure_adapter #(
  parameter int EXP_SLOTS=2,
  parameter logic [63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,explore_enable_i,cancel_explore_i,
  input logic [63:0] epoch_i,coherence_version_i,
  input logic core_valid_i,
  output logic core_ready_o,
  input cpu05_pkg::mem_req_t core_request_i,
  output logic core_response_valid_o,
  input logic core_response_ready_i,
  output cpu05_pkg::mem_rsp_t core_response_o,
  input logic engine_valid_i,
  output logic engine_ready_o,
  input logic engine_instruction_i,
  input logic [279:0] engine_context_i,
  input logic [63:0] engine_sequence_i,engine_address_i,
  output logic engine_response_valid_o,
  input logic engine_response_ready_i,
  output logic engine_response_instruction_o,
  output logic [279:0] engine_response_context_o,
  output logic [63:0] engine_response_sequence_o,engine_response_data_o,
  output logic engine_response_error_o,
  output logic mem_valid_o,
  input logic mem_ready_i,
  output cpu05_pkg::mem_req_t mem_request_o,
  input logic mem_response_valid_i,
  output logic mem_response_ready_o,
  input cpu05_pkg::mem_rsp_t mem_response_i,
  output logic core_pending_o,core_sent_o,
  output cpu05_pkg::mem_req_t core_pending_request_o,
  output cpu15_runahead_system_pkg::request_owner_t core_pending_owner_o,
  output logic prefetch_fill_valid_o,
  output logic [63:0] prefetch_fill_address_o,prefetch_fill_data_o,prefetch_fill_version_o,
  output logic [15:0] occupancy_o,exploration_occupancy_o,
  output cpu15_runahead_system_pkg::transport_event_t admission_o,send_o,response_o
);
  import cpu05_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  localparam int TOTAL=EXP_SLOTS+2;
  localparam int INDEX_W=$clog2(TOTAL);
  localparam int COUNT_W=$clog2(EXP_SLOTS+3);
  localparam int EXP_COUNT_W=$clog2(EXP_SLOTS+1);
  typedef struct packed {
    logic valid,sent,killed;
    logic [1:0] class_id;
    request_owner_t owner;
    mem_req_t request;
    logic [63:0] version;
  } slot_t;
  slot_t slots_q[TOTAL];
  logic hold_valid_q,prefer_fetch_q;
  logic [INDEX_W-1:0] hold_index_q;
  logic [63:0] core_serial_q;
  request_owner_t core_owner,engine_owner,credit_owner,return_owner;
  logic credit_valid,trigger_ready,fetch_ready,prefetch_ready;
  logic [1:0] credit_class,return_class;
  logic credit_response_ready,credit_response_accepted,credit_response_rejected,credit_response_killed;
  logic trigger_free,demand_free;
  logic [COUNT_W-1:0] credit_count;
  logic [EXP_COUNT_W-1:0] credit_exploration_count;
  logic engine_eligible,response_matches,response_fire,return_allow;
  int free_explore,admit_index,selection,response_index;
  mem_req_t admitted_request;
  logic physical_fire;

  always_comb begin : owner_creation
    core_owner='0;
    core_owner.parent.epoch=epoch_i;core_owner.parent.hart=HART_ID;
    // Core service and exploration have disjoint owner namespaces: no 64-bit
    // value equals its complement, while exploration generation equals token.
    // Domain and physical tags are not reserved; all software domains are legal.
    core_owner.parent.token=core_serial_q;core_owner.parent.generation=~core_serial_q;
    core_owner.parent.domain=16'hffff;core_owner.parent.physical=8'hff;
    core_owner.serial=core_serial_q;
    engine_owner.parent=value_prediction_owner_t'(engine_context_i);
    engine_owner.serial=engine_sequence_i;
    engine_eligible=engine_valid_i&&explore_enable_i&&!cancel_explore_i;
  end
  cpu15_runahead_credits #(.EXP_SLOTS(EXP_SLOTS),.OWNER_W(REQUEST_OWNER_W)) ledger(
    .clk(clk_i),.rst_n(rst_ni),.explore_enable_i(explore_enable_i),
    .cancel_explore_i,.cancel_all_i(1'b0),
    .trigger_valid_i(core_valid_i),.demand_valid_i(engine_eligible&&engine_instruction_i),
    .explore_valid_i(engine_eligible&&!engine_instruction_i),
    .trigger_owner_i(core_owner),.demand_owner_i(engine_owner),.explore_owner_i(engine_owner),
    .trigger_ready_o(trigger_ready),.demand_ready_o(fetch_ready),.explore_ready_o(prefetch_ready),
    .admission_valid_o(credit_valid),.admission_class_o(credit_class),.admission_owner_o(credit_owner),
    .response_valid_i(mem_response_valid_i&&response_matches),.response_allow_i(return_allow),
    .response_owner_i(return_owner),.response_ready_o(credit_response_ready),
    .response_accepted_o(credit_response_accepted),.response_rejected_o(credit_response_rejected),
    .response_killed_o(credit_response_killed),.response_class_o(return_class),
    .outstanding_o(credit_count),.exploration_outstanding_o(credit_exploration_count),
    .trigger_credit_free_o(trigger_free),.demand_credit_free_o(demand_free));

  always_comb begin : admission_and_arbitration
    core_ready_o=trigger_ready;
    engine_ready_o=engine_instruction_i?fetch_ready:prefetch_ready;
    occupancy_o=16'(credit_count);exploration_occupancy_o=16'(credit_exploration_count);
    core_pending_o=slots_q[0].valid;core_sent_o=slots_q[0].valid&&slots_q[0].sent;
    core_pending_request_o=slots_q[0].request;core_pending_owner_o=slots_q[0].owner;
    free_explore=-1;
    for(int i=2;i<TOTAL;i++)if(!slots_q[i].valid&&free_explore<0)free_explore=i;
    admit_index=credit_class==0?0:(credit_class==1?1:free_explore);
    admitted_request='0;
    if(credit_class==0)admitted_request=core_request_i;
    else begin
      admitted_request.kind=MEM_READ;admitted_request.addr=engine_address_i;
      admitted_request.size=3;admitted_request.instruction=credit_class==1;
    end
    admission_o='0;
    admission_o.valid=credit_valid;admission_o.class_id=credit_class;admission_o.owner=credit_owner;
    admission_o.request=admitted_request;admission_o.request.id=16'(admit_index);
    admission_o.version=coherence_version_i;
    selection=-1;
    if(slots_q[0].valid&&!slots_q[0].sent&&slots_q[1].valid&&!slots_q[1].sent)
      selection=prefer_fetch_q?1:0;
    else if(slots_q[0].valid&&!slots_q[0].sent)selection=0;
    else if(slots_q[1].valid&&!slots_q[1].sent)selection=1;
    else for(int i=2;i<TOTAL;i++)if(slots_q[i].valid&&!slots_q[i].sent&&selection<0)selection=i;
    mem_valid_o=rst_ni&&hold_valid_q;
    mem_request_o='0;
    if(hold_valid_q)begin mem_request_o=slots_q[hold_index_q].request;mem_request_o.id=16'(hold_index_q);end
    physical_fire=mem_valid_o&&mem_ready_i;
    send_o='0;
    if(hold_valid_q)begin
      send_o.valid=physical_fire;send_o.killed=slots_q[hold_index_q].killed||
        (cancel_explore_i&&hold_index_q!=0);
      send_o.class_id=slots_q[hold_index_q].class_id;send_o.owner=slots_q[hold_index_q].owner;
      send_o.request=mem_request_o;send_o.version=slots_q[hold_index_q].version;
    end
  end

  always_comb begin : response_routing
    response_index=int'(mem_response_i.id);response_matches=0;return_owner='0;
    core_response_valid_o=0;engine_response_valid_o=0;core_response_o=mem_response_i;
    engine_response_instruction_o=0;engine_response_context_o='0;engine_response_sequence_o=0;
    engine_response_data_o=mem_response_i.rdata;engine_response_error_o=mem_response_i.error;
    return_allow=1;mem_response_ready_o=rst_ni;
    prefetch_fill_valid_o=0;prefetch_fill_address_o=0;prefetch_fill_data_o=mem_response_i.rdata;prefetch_fill_version_o=0;
    response_o='0;
    if(response_index<TOTAL)begin
      response_matches=slots_q[response_index].valid&&
        (slots_q[response_index].sent||(physical_fire&&int'(hold_index_q)==response_index));
      return_owner=slots_q[response_index].owner;
      if(response_matches)begin
        if(response_index==0)begin
          core_response_valid_o=mem_response_valid_i&&rst_ni;
          core_response_o.id=slots_q[0].request.id;
          return_allow=core_response_ready_i;
        end else begin
          engine_response_valid_o=mem_response_valid_i&&rst_ni;
          engine_response_instruction_o=response_index==1;
          engine_response_context_o=slots_q[response_index].owner.parent;
          engine_response_sequence_o=slots_q[response_index].owner.serial;
          return_allow=engine_response_ready_i;
        end
        mem_response_ready_o=rst_ni&&return_allow;
        response_o.valid=mem_response_valid_i&&mem_response_ready_o;
        response_o.killed=slots_q[response_index].killed||(cancel_explore_i&&response_index!=0);
        response_o.class_id=slots_q[response_index].class_id;response_o.owner=return_owner;
        response_o.request=slots_q[response_index].request;response_o.request.id=16'(response_index);
        response_o.response=mem_response_i;response_o.version=slots_q[response_index].version;
        prefetch_fill_address_o=slots_q[response_index].request.addr;
        prefetch_fill_version_o=slots_q[response_index].version;
        // Mutation anchor: canceled exploration may drain but cannot fill data.
        prefetch_fill_valid_o=response_o.valid&&response_index>=2&&!response_o.killed&&!mem_response_i.error;
      end
    end
    response_fire=mem_response_valid_i&&mem_response_ready_o&&response_matches;
  end

  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      hold_valid_q<=0;hold_index_q<=0;prefer_fetch_q<=0;core_serial_q<=1;
      for(int i=0;i<TOTAL;i++)slots_q[i]<='0;
    end else begin
      if(cancel_explore_i)for(int i=1;i<TOTAL;i++)if(slots_q[i].valid)slots_q[i].killed<=1;
      if(credit_valid)begin
        assert(admit_index>=0&&admit_index<TOTAL&&!slots_q[admit_index].valid)
          else $fatal(1,"CPU15_RA_ADAPTER_ADMISSION_SLOT");
        slots_q[admit_index].valid<=1;slots_q[admit_index].sent<=0;slots_q[admit_index].killed<=0;
        slots_q[admit_index].owner<=credit_owner;slots_q[admit_index].class_id<=credit_class;
        slots_q[admit_index].request<=admitted_request;slots_q[admit_index].version<=coherence_version_i;
        if(credit_class==0)begin
          assert(core_serial_q!=64'hffff_ffff_ffff_ffff)else $fatal(1,"CPU15_RA_ADAPTER_SERIAL_EXHAUSTED");
          core_serial_q<=core_serial_q+1'b1;
        end else begin
          assert(engine_owner.parent.generation==engine_owner.parent.token&&
            engine_owner.parent.hart==HART_ID&&engine_sequence_i!=0)
            else $fatal(1,"CPU15_RA_ADAPTER_EXPLORATION_OWNER");
          assert(engine_address_i[2:0]==0&&
            (engine_address_i&64'hffff_ffff_8000_0000)==64'h8000_0000)
            else $fatal(1,"CPU15_RA_ADAPTER_EXPLORATION_ADDRESS");
        end
      end
      if(!hold_valid_q&&selection>=0)begin
        hold_valid_q<=1;hold_index_q<=INDEX_W'(selection);
        if(selection<2)prefer_fetch_q<=selection==0;
      end
      if(physical_fire)begin
        assert(slots_q[hold_index_q].valid&&!slots_q[hold_index_q].sent)
          else $fatal(1,"CPU15_RA_ADAPTER_SEND_OWNER");
        slots_q[hold_index_q].sent<=1;hold_valid_q<=0;
      end
      if(response_fire)begin
        slots_q[response_index].valid<=0;slots_q[response_index].sent<=0;slots_q[response_index].killed<=0;
      end
      if(mem_response_valid_i)assert(response_matches)else $fatal(1,"CPU15_RA_ADAPTER_RESPONSE_OWNER");
      assert(response_fire==credit_response_accepted&&!credit_response_rejected)
        else $fatal(1,"CPU15_RA_ADAPTER_RESPONSE_LEDGER");
      if(response_fire)begin
        assert(return_class==slots_q[response_index].class_id&&credit_response_ready==return_allow)
          else $fatal(1,"CPU15_RA_ADAPTER_RESPONSE_CLASS");
        if(response_index>=2)assert(response_o.killed==credit_response_killed)
          else $fatal(1,"CPU15_RA_ADAPTER_CANCEL_LEDGER");
      end
      begin
        int count,exploration_count;
        count=0;exploration_count=0;
        for(int i=0;i<TOTAL;i++)if(slots_q[i].valid)begin count++;if(i>=2)exploration_count++;end
        assert(count==int'(credit_count)&&exploration_count==int'(credit_exploration_count)&&
          trigger_free==!slots_q[0].valid&&demand_free==!slots_q[1].valid)
          else $fatal(1,"CPU15_RA_ADAPTER_OCCUPANCY_LEDGER");
      end
    end
  end
  initial if(EXP_SLOTS<1||EXP_SLOTS>4)$fatal(1,"CPU15_RA_ADAPTER_PARAMETERS");
endmodule
`default_nettype wire
