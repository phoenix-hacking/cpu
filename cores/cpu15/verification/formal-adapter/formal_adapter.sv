`timescale 1ns/1ps
// Independent public-interface obligation scoreboard for the actual adapter.
// No DUT internal state, selected slot, or credit-ledger signal is observed.
module cpu15_formal_runahead_adapter(
  input logic clk,core_valid_i,engine_valid_i,engine_instruction_i,
  input logic explore_enable_i,cancel_explore_i,mem_ready_i,
  input logic core_response_ready_i,engine_response_ready_i,
  input logic response_valid_i,response_error_i,response_success_i,
  input logic [1:0] response_id_i,
  input logic [7:0] payload_i,response_data_i,version_i,
  input logic core_write_i,core_instruction_i,
  output logic [7:0] formal_seen=0
);
  import cpu05_pkg::*;
  import cpu15_integration_pkg::*;
  import cpu15_runahead_system_pkg::*;
  logic [4:0] cycle=0;
  wire rst_n=cycle!=0;
  always_ff @(posedge clk)if(cycle!=31)cycle<=cycle+1'b1;
  (* anyconst *) logic [63:0] owner_salt;
  logic [63:0] engine_serial=1,core_serial=1;
  value_prediction_owner_t engine_context;
  request_owner_t expected_core_owner,expected_engine_owner;
  mem_req_t core_request,mem_request;
  mem_rsp_t mem_response,core_response;
  logic core_ready,engine_ready,core_response_valid,engine_response_valid;
  logic engine_response_instruction,engine_response_error;
  logic [279:0] engine_response_context;
  logic [63:0] engine_response_sequence,engine_response_data;
  logic mem_valid,mem_response_ready,core_pending,core_sent,fill_valid;
  mem_req_t pending_request;
  request_owner_t pending_owner;
  logic [63:0] fill_address,fill_data,fill_version;
  logic [15:0] occupancy,exploration;
  transport_event_t admission,sent,response;
  always_comb begin
    engine_context='0;engine_context.epoch=owner_salt;engine_context.hart=0;
    engine_context.token=64'h100;engine_context.generation=owner_salt;
    engine_context.physical=8'h20;
    expected_engine_owner.parent=engine_context;expected_engine_owner.serial=engine_serial;
    expected_core_owner='0;expected_core_owner.parent.epoch=owner_salt;
    expected_core_owner.parent.token=core_serial;expected_core_owner.parent.generation=core_serial;
    expected_core_owner.parent.domain=16'hffff;expected_core_owner.parent.physical=8'hff;
    expected_core_owner.serial=core_serial;
    core_request='0;core_request.addr=64'h80000000+{53'b0,payload_i,3'b0};
    core_request.wdata={8{payload_i}};core_request.wstrb=payload_i;
    core_request.size=3;core_request.kind=core_write_i?MEM_WRITE:MEM_READ;
    core_request.instruction=core_instruction_i;core_request.id={8'ha5,payload_i};
    mem_response='0;mem_response.id={14'b0,response_id_i};
    mem_response.rdata={8{response_data_i}};mem_response.error=response_error_i;
    mem_response.sc_success=response_success_i;
  end
  cpu15_runahead_adapter #(.EXP_SLOTS(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.explore_enable_i,.cancel_explore_i,
    .epoch_i(owner_salt),.coherence_version_i({56'b0,version_i}),
    .core_valid_i,.core_ready_o(core_ready),.core_request_i(core_request),
    .core_response_valid_o(core_response_valid),.core_response_ready_i,.core_response_o(core_response),
    .engine_valid_i,.engine_ready_o(engine_ready),.engine_instruction_i,
    .engine_context_i(engine_context),.engine_sequence_i(engine_serial),
    .engine_address_i(64'h80000800+{53'b0,payload_i,3'b0}),
    .engine_response_valid_o(engine_response_valid),.engine_response_ready_i,
    .engine_response_instruction_o(engine_response_instruction),
    .engine_response_context_o(engine_response_context),.engine_response_sequence_o(engine_response_sequence),
    .engine_response_data_o(engine_response_data),.engine_response_error_o(engine_response_error),
    .mem_valid_o(mem_valid),.mem_ready_i,.mem_request_o(mem_request),
    .mem_response_valid_i(response_valid_i),.mem_response_ready_o(mem_response_ready),.mem_response_i(mem_response),
    .core_pending_o(core_pending),.core_sent_o(core_sent),.core_pending_request_o(pending_request),.core_pending_owner_o(pending_owner),
    .prefetch_fill_valid_o(fill_valid),.prefetch_fill_address_o(fill_address),.prefetch_fill_data_o(fill_data),
    .prefetch_fill_version_o(fill_version),.occupancy_o(occupancy),.exploration_occupancy_o(exploration),
    .admission_o(admission),.send_o(sent),.response_o(response)
  );
  logic [2:0] live=0,transmitted=0,killed=0;
  mem_req_t saved_request[3];
  request_owner_t saved_owner[3];
  logic [63:0] saved_version[3];
  logic [1:0] saved_class[3];
  logic response_allowed,response_fire,expected_killed,expected_fill;
  int response_index,admit_index,send_index,population;
  mem_req_t expected_sent;
  mem_rsp_t expected_core_response;
  logic [7:0] goals;
  always_comb begin
    response_index=int'(response_id_i);admit_index=int'(admission.request.id);send_index=int'(mem_request.id);
    population=int'(live[0])+int'(live[1])+int'(live[2]);
    response_allowed=response_index<3&&live[response_index]&&
      (transmitted[response_index]||(mem_valid&&mem_ready_i&&send_index==response_index));
    response_fire=response_valid_i&&mem_response_ready;
    expected_killed=response_allowed&&(killed[response_index]||(cancel_explore_i&&response_index!=0));
    expected_fill=response_fire&&response_index==2&&!expected_killed&&!response_error_i;
    expected_sent='0;
    if(send_index<3)begin expected_sent=saved_request[send_index];expected_sent.id=16'(send_index);end
    expected_core_response=mem_response;expected_core_response.id=saved_request[0].id;
    goals[0]=live[2]&&!live[0]&&!live[1];
    goals[1]=live[2]&&core_valid_i&&core_ready;
    goals[2]=live[2]&&engine_valid_i&&engine_instruction_i&&engine_ready;
    goals[3]=mem_valid&&!mem_ready_i&&cancel_explore_i&&send_index!=0;
    goals[4]=response_fire&&response_index==2&&expected_killed;
    goals[5]=mem_valid&&mem_ready_i&&response_fire&&response_index==send_index&&!transmitted[response_index];
    goals[6]=response_fire&&response_index==2&&response_error_i&&!expected_killed;
    goals[7]=core_response_valid&&core_response_ready_i&&live[2];
  end
  always_ff @(posedge clk)begin
    if(!rst_n)begin
      live<=0;transmitted<=0;killed<=0;engine_serial<=1;core_serial<=1;
      for(int i=0;i<3;i++)begin saved_request[i]<='0;saved_owner[i]<='0;saved_version[i]<=0;saved_class[i]<=0;end
    end else begin
      // The upstream guard returns only an accepted physical ID, once. It may
      // return on the physical handshake edge, delay indefinitely, and stall.
      assume(!response_valid_i||response_allowed);
      if(cycle>1&&$past(response_valid_i&&!mem_response_ready))
        assume(response_valid_i&&$stable(mem_response));
      for(int i=1;i<3;i++)if(live[i]&&cancel_explore_i)killed[i]<=1;
      if(admission.valid)begin
        live[admit_index]<=1;transmitted[admit_index]<=0;killed[admit_index]<=0;
        saved_owner[admit_index]<=admission.class_id==0?expected_core_owner:expected_engine_owner;
        saved_version[admit_index]<={56'b0,version_i};saved_class[admit_index]<=admission.class_id;
        if(admission.class_id==0)saved_request[admit_index]<=core_request;
        else begin
          saved_request[admit_index]<='0;
          saved_request[admit_index].addr<=64'h80000800+{53'b0,payload_i,3'b0};
          saved_request[admit_index].size<=3;saved_request[admit_index].kind<=MEM_READ;
          saved_request[admit_index].instruction<=engine_instruction_i;
        end
      end
      if(core_valid_i&&core_ready)core_serial<=core_serial+1;
      if(engine_valid_i&&engine_ready)engine_serial<=engine_serial+1;
      if(mem_valid&&mem_ready_i)transmitted[send_index]<=1;
      if(response_fire)begin live[response_index]<=0;transmitted[response_index]<=0;killed[response_index]<=0;end
      formal_population: assert(occupancy==16'(population)&&exploration==16'(live[2])&&
        core_pending==live[0]&&core_sent==(live[0]&&transmitted[0]));
      formal_admission: assert(admission.valid==((core_valid_i&&core_ready)||(engine_valid_i&&engine_ready))&&
        !(core_ready&&engine_ready)&&(!admission.valid||(admit_index<3&&!live[admit_index]&&
          ((admission.class_id==0&&core_valid_i&&core_ready&&admit_index==0&&admission.owner==expected_core_owner)||
           (admission.class_id==1&&engine_valid_i&&engine_ready&&admit_index==1&&admission.owner==expected_engine_owner&&engine_instruction_i)||
           (admission.class_id==2&&engine_valid_i&&engine_ready&&admit_index==2&&admission.owner==expected_engine_owner&&!engine_instruction_i)))));
      formal_sent_payload: assert(!mem_valid||(send_index<3&&live[send_index]&&!transmitted[send_index]&&
        mem_request==expected_sent));
      formal_sent_owner: assert(sent.valid==(mem_valid&&mem_ready_i)&&(!sent.valid||
        (sent.owner==saved_owner[send_index]&&sent.class_id==saved_class[send_index]&&sent.version==saved_version[send_index])));
      formal_response_owner: assert(response.valid==response_fire&&(!response_fire||
        (response.owner==saved_owner[response_index]&&response.class_id==saved_class[response_index]&&response.killed==expected_killed)));
      formal_core_response: assert(core_response_valid==(response_valid_i&&response_index==0)&&
        (!core_response_valid||core_response==expected_core_response));
      formal_engine_response: assert(engine_response_valid==(response_valid_i&&response_index!=0)&&
        (!engine_response_valid||(engine_response_context==saved_owner[response_index].parent&&
          engine_response_sequence==saved_owner[response_index].serial&&engine_response_instruction==(response_index==1)&&
          engine_response_data==mem_response.rdata&&engine_response_error==response_error_i)));
      formal_response_backpressure: assert(!response_valid_i||
        (mem_response_ready==(response_index==0?core_response_ready_i:engine_response_ready_i)));
      formal_fill_valid: assert(fill_valid==expected_fill);
      formal_fill_payload: assert(!fill_valid||(fill_address==saved_request[2].addr&&
        fill_data==mem_response.rdata&&fill_version==saved_version[2]));
      formal_reserved_core: assert(!core_valid_i||live[0]||(engine_valid_i&&engine_instruction_i&&!live[1]&&explore_enable_i&&!cancel_explore_i)||core_ready);
      if(cycle>1&&$past(mem_valid&&!mem_ready_i))
        formal_held_request: assert(mem_valid&&$stable(mem_request));
      if(cycle>1&&$past(cancel_explore_i&&!response_fire&&!admission.valid))
        formal_cancel_retains: assert(occupancy==$past(occupancy));
      formal_seen<=formal_seen|goals;
      cover_reserved_at_full: cover(goals[0]);
      cover_core_at_full: cover(goals[1]);
      cover_fetch_at_full: cover(goals[2]);
      cover_held_cancel: cover(goals[3]);
      cover_killed_drain: cover(goals[4]);
      cover_same_edge_response: cover(goals[5]);
      cover_error_drain: cover(goals[6]);
      cover_core_response_under_pressure: cover(goals[7]);
    end
  end
endmodule
