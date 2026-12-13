`timescale 1ns/1ps
// CPU15-local physically bounded memory admission. Compact token-owned LSQ state,
// finite mux/adder lanes and a real translation FIFO precede the inherited
// single-MMU service and parameterized cache/MSHR subsystem. Extra address
// capacity does not assert extra translation or physical transport bandwidth.
module cpu15_memory_pipeline #(
  parameter int ROB_ENTRIES=16,LSQ_ENTRIES=8,AGU_PORTS=2,STORE_DATA_PORTS=1,
  parameter int XLATE_DEPTH=4,SSIT_ENTRIES=16,AGING_INTERVAL=64,SEARCH_PORTS=2
)(
  input logic clk_i,rst_ni,
  input cpu11_pkg::memory_policy_t policy_i,
  input cpu11_pkg::live_t live_i[ROB_ENTRIES],
  input logic value_prediction_query_valid_i,value_prediction_store_block_i,
  input logic[63:0] value_prediction_query_token_i,
  output cpu15_integration_pkg::prediction_candidate_t value_prediction_candidate_o,
  output logic value_prediction_order_valid_o,value_prediction_order_ok_o,
  output logic[63:0] value_prediction_order_token_o,
  input logic [3:0][20:0] writes_i,
  input logic snoop_valid_i,input logic[63:0] snoop_addr_i,
  output logic translate_valid_o,input logic translate_ready_i,
  output cpu11_pkg::translate_req_t translate_req_o,
  input logic translate_rsp_valid_i,output logic translate_rsp_ready_o,
  input cpu11_pkg::translate_rsp_t translate_rsp_i,
  output logic data_valid_o,input logic data_ready_i,output cpu11_pkg::data_req_t data_req_o,
  input logic data_rsp_valid_i,output logic data_rsp_ready_o,input cpu11_pkg::data_rsp_t data_rsp_i,
  output cpu08_pkg::result_t result_o,input logic result_ready_i,
  output logic issue_o,output logic[63:0] issue_token_o,
  output logic replay_valid_o,output logic[63:0] replay_token_o,replay_pc_o,
  output cpu11_pkg::memory_event_t event_o,completion_o,replay_o,translation_o,
  output cpu11_pkg::memory_debug_t debug_o,
  output cpu14_memory_pkg::stage_event_t agu_event_o[AGU_PORTS],
  output cpu14_memory_pkg::stage_event_t store_data_event_o[STORE_DATA_PORTS],
  output cpu14_memory_pkg::stage_event_t translation_enqueue_o,translation_accept_o,cache_accept_o,
  output cpu14_memory_pkg::capacity_debug_t capacity_o,
  output logic search_active_o,output logic[LSQ_ENTRIES-1:0] search_mask_o,
  output logic[15:0] search_cursor_o,
  output logic[63:0] search_cycles_o,search_candidates_o,search_limited_cycles_o
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu14_memory_pkg::*;
  typedef struct packed {
    logic valid,addressed,data_captured;
    logic[63:0] token,address;
  } owner_t;
  owner_t owner_q[LSQ_ENTRIES],owner_d[LSQ_ENTRIES];
  live_t local_live[LSQ_ENTRIES];
  logic barrier_valid;
  logic[63:0] barrier_token;
  int address_slot[AGU_PORTS],store_slot[STORE_DATA_PORTS];
  logic[63:0] address_base[AGU_PORTS],address_immediate[AGU_PORTS],address_sum[AGU_PORTS];
  logic[63:0] store_lane_data[STORE_DATA_PORTS];
  logic[LSQ_ENTRIES-1:0] address_valid,store_data_valid;
  logic[63:0] address_value[LSQ_ENTRIES],store_data_value[LSQ_ENTRIES];
  int ready_addresses,ready_store_data,unadmitted,occupied,admitted,released;
  translate_req_t fifo_q[XLATE_DEPTH],fifo_d[XLATE_DEPTH],lsq_translate_req;
  int unsigned fifo_count_q,fifo_count_d;
  logic lsq_translate_valid,lsq_translate_ready,push,pop;
  capacity_debug_t counters_q,counters_d;

  function automatic logic alive(input logic[63:0] token);
    logic found;found=0;
    for(int i=0;i<ROB_ENTRIES;i++)if(live_i[i].valid&&live_i[i].token==token)found=1;
    return found;
  endfunction
  function automatic logic fp_memory(input logic[63:0] token);
    logic found;found=0;
    for(int i=0;i<ROB_ENTRIES;i++)if(live_i[i].valid&&live_i[i].token==token)
      found=live_i[i].uop.insn[6:0]==7'h07||live_i[i].uop.insn[6:0]==7'h27;
    return found;
  endfunction

  // Registered ROB liveness is deliberately not filtered by combinational
  // replay. The LSQ's replay search itself consumes these owners; feeding its
  // answer back into its inputs would create a recovery combinational cycle.
  always_comb begin : map_live_owners
    for(int s=0;s<LSQ_ENTRIES;s++)begin
      local_live[s]='0;
      for(int r=0;r<ROB_ENTRIES;r++)if(owner_q[s].valid&&live_i[r].valid&&
        ordinary_memory(live_i[r].uop)&&owner_q[s].token==live_i[r].token)local_live[s]=live_i[r];
    end
    barrier_valid=0;barrier_token=0;
    for(int r=0;r<ROB_ENTRIES;r++)if(live_i[r].valid&&live_i[r].uop.kind==OP_SERIAL&&
      !ordinary_memory(live_i[r].uop)&&(!barrier_valid||live_i[r].token<barrier_token))begin
      barrier_valid=1;barrier_token=live_i[r].token;
    end
  end

  // Only AGU_PORTS adders exist. Select operands first, then add once per lane;
  // this is not an ENTRIES-wide bank of adders hidden behind an admission knob.
  always_comb begin : select_capture_lanes
    logic[LSQ_ENTRIES-1:0] chosen;
    int selected;
    chosen='0;selected=-1;ready_addresses=0;ready_store_data=0;
    for(int s=0;s<LSQ_ENTRIES;s++)begin
      if(local_live[s].valid&&!owner_q[s].addressed&&local_live[s].source_ready[0])ready_addresses++;
      if(local_live[s].valid&&is_store(local_live[s].uop)&&!owner_q[s].data_captured&&
        local_live[s].source_ready[1])ready_store_data++;
    end
    for(int p=0;p<AGU_PORTS;p++)begin
      selected=-1;address_slot[p]=-1;address_base[p]=0;address_immediate[p]=0;
      for(int s=0;s<LSQ_ENTRIES;s++)if(local_live[s].valid&&!owner_q[s].addressed&&
        local_live[s].source_ready[0]&&!chosen[s]&&
        (selected<0||local_live[s].token<local_live[selected].token))selected=s;
      if(selected>=0)begin
        address_slot[p]=selected;chosen[selected]=1;
        address_base[p]=local_live[selected].operand[0];
        address_immediate[p]=memory_immediate(local_live[selected].uop);
      end
    end
    chosen='0;
    for(int p=0;p<STORE_DATA_PORTS;p++)begin
      selected=-1;store_slot[p]=-1;store_lane_data[p]=0;
      for(int s=0;s<LSQ_ENTRIES;s++)if(local_live[s].valid&&is_store(local_live[s].uop)&&
        !owner_q[s].data_captured&&local_live[s].source_ready[1]&&!chosen[s]&&
        (selected<0||local_live[s].token<local_live[selected].token))selected=s;
      if(selected>=0)begin
        store_slot[p]=selected;chosen[selected]=1;store_lane_data[p]=local_live[selected].operand[1];
      end
    end
  end
  for(genvar p=0;p<AGU_PORTS;p++)begin : address_lanes
    assign address_sum[p]=address_base[p]+address_immediate[p];
  end
  always_comb begin : route_captured_values
    address_valid='0;store_data_valid='0;
    for(int s=0;s<LSQ_ENTRIES;s++)begin address_value[s]=0;store_data_value[s]=0;end
    for(int p=0;p<AGU_PORTS;p++)begin
      agu_event_o[p]='0;
      if(address_slot[p]>=0)begin
        address_valid[address_slot[p]]=1;address_value[address_slot[p]]=address_sum[p];
        agu_event_o[p].valid=1;agu_event_o[p].owner_live=1;agu_event_o[p].kind=MEMORY_ADDRESS;
        agu_event_o[p].slot=16'(address_slot[p]);agu_event_o[p].lane=16'(p);
        agu_event_o[p].token=local_live[address_slot[p]].token;
        agu_event_o[p].address=address_sum[p];agu_event_o[p].value=address_base[p];
        agu_event_o[p].source_token=local_live[address_slot[p]].source_token[0];
        agu_event_o[p].store=is_store(local_live[address_slot[p]].uop);
      end
    end
    for(int p=0;p<STORE_DATA_PORTS;p++)begin
      store_data_event_o[p]='0;
      if(store_slot[p]>=0)begin
        store_data_valid[store_slot[p]]=1;store_data_value[store_slot[p]]=store_lane_data[p];
        store_data_event_o[p].valid=1;store_data_event_o[p].owner_live=1;store_data_event_o[p].kind=MEMORY_STORE_DATA;
        store_data_event_o[p].slot=16'(store_slot[p]);store_data_event_o[p].lane=16'(p);
        store_data_event_o[p].token=local_live[store_slot[p]].token;
        store_data_event_o[p].address=address_valid[store_slot[p]]?address_value[store_slot[p]]:owner_q[store_slot[p]].address;
        store_data_event_o[p].value=store_lane_data[p];store_data_event_o[p].store=1;
        store_data_event_o[p].fp=local_live[store_slot[p]].uop.source_fp[1];
        store_data_event_o[p].source_token=local_live[store_slot[p]].source_token[1];
      end
    end
  end

  // Admission is globally oldest-first. A younger load can never enter while
  // an older ordinary store is omitted merely because the compact LSQ is full.
  always_comb begin : owner_transition
    int selected;
    logic found;
    selected=-1;found=0;occupied=0;admitted=0;released=0;unadmitted=0;
    for(int s=0;s<LSQ_ENTRIES;s++)begin
      owner_d[s]=owner_q[s];
      if(owner_q[s].valid&&!local_live[s].valid)begin owner_d[s]='0;released++;end
      if(local_live[s].valid&&address_valid[s])begin owner_d[s].addressed=1;owner_d[s].address=address_value[s];end
      if(local_live[s].valid&&store_data_valid[s])owner_d[s].data_captured=1;
    end
    for(int s=0;s<LSQ_ENTRIES;s++)if(!owner_d[s].valid)begin
      selected=-1;
      for(int r=0;r<ROB_ENTRIES;r++)if(live_i[r].valid&&ordinary_memory(live_i[r].uop))begin
        found=0;
        for(int k=0;k<LSQ_ENTRIES;k++)if(owner_d[k].valid&&owner_d[k].token==live_i[r].token)found=1;
        if(!found&&(selected<0||live_i[r].token<live_i[selected].token))selected=r;
      end
      if(selected>=0)begin
        owner_d[s]='0;owner_d[s].valid=1;owner_d[s].token=live_i[selected].token;admitted++;
      end
    end
    for(int s=0;s<LSQ_ENTRIES;s++)if(owner_d[s].valid)occupied++;
    for(int r=0;r<ROB_ENTRIES;r++)if(live_i[r].valid&&ordinary_memory(live_i[r].uop))begin
      found=0;
      for(int s=0;s<LSQ_ENTRIES;s++)if(owner_d[s].valid&&owner_d[s].token==live_i[r].token)found=1;
      if(!found)unadmitted++;
    end
  end

  assign translate_valid_o=fifo_count_q!=0;
  assign translate_req_o=fifo_q[0];
  assign pop=translate_valid_o&&translate_ready_i;
  assign lsq_translate_ready=fifo_count_q<XLATE_DEPTH||pop;
  assign push=lsq_translate_valid&&lsq_translate_ready;
  always_comb begin : translation_queue
    for(int i=0;i<XLATE_DEPTH;i++)fifo_d[i]=fifo_q[i];
    fifo_count_d=fifo_count_q;
    if(pop)begin
      for(int i=0;i<XLATE_DEPTH-1;i++)fifo_d[i]=fifo_q[i+1];
      fifo_d[XLATE_DEPTH-1]='0;fifo_count_d--;
    end
    if(push)begin fifo_d[fifo_count_d]=lsq_translate_req;fifo_count_d++;end
    // Queued offers survive a squash. Translation responses are token-qualified
    // by the LSQ; deleting a held request would violate the ready/valid contract.
    translation_enqueue_o='0;translation_accept_o='0;cache_accept_o='0;
    if(push)begin
      translation_enqueue_o.valid=1;translation_enqueue_o.kind=MEMORY_TRANSLATION_ENQUEUE;
      translation_enqueue_o.owner_live=alive(lsq_translate_req.token);
      translation_enqueue_o.token=lsq_translate_req.token;translation_enqueue_o.address=lsq_translate_req.va;
      translation_enqueue_o.store=lsq_translate_req.store;translation_enqueue_o.fp=fp_memory(lsq_translate_req.token);
    end
    if(pop)begin
      translation_accept_o.valid=1;translation_accept_o.kind=MEMORY_TRANSLATION_ACCEPT;
      translation_accept_o.owner_live=alive(translate_req_o.token);
      translation_accept_o.token=translate_req_o.token;translation_accept_o.address=translate_req_o.va;
      translation_accept_o.store=translate_req_o.store;translation_accept_o.fp=fp_memory(translate_req_o.token);
    end
    if(data_valid_o&&data_ready_i)begin
      cache_accept_o.valid=1;cache_accept_o.kind=MEMORY_CACHE_ACCEPT;
      cache_accept_o.owner_live=alive(data_req_o.token);cache_accept_o.token=data_req_o.token;
      cache_accept_o.address=data_req_o.request.addr;cache_accept_o.value=data_req_o.request.wdata;
      cache_accept_o.store=data_req_o.request.kind==MEM_WRITE;cache_accept_o.fp=fp_memory(data_req_o.token);
    end
  end

  always_comb begin : capacity_counters
    counters_d=counters_q;
    counters_d.admitted+=64'(admitted);counters_d.released+=64'(released);
    for(int p=0;p<AGU_PORTS;p++)if(agu_event_o[p].valid)counters_d.agu_accepted++;
    for(int p=0;p<STORE_DATA_PORTS;p++)if(store_data_event_o[p].valid)counters_d.store_data_accepted++;
    if(push)counters_d.translation_enqueued++;
    if(pop)begin counters_d.translation_accepted++;if(!translation_accept_o.owner_live)counters_d.orphan_translations++;end
    if(cache_accept_o.valid)counters_d.cache_accepted++;
    if(unadmitted!=0)counters_d.lsq_full_cycles++;
    if(ready_addresses>AGU_PORTS)counters_d.agu_contention_cycles++;
    if(ready_store_data>STORE_DATA_PORTS)counters_d.store_data_contention_cycles++;
    if(lsq_translate_valid&&!lsq_translate_ready)counters_d.translation_full_cycles++;
    if(translate_valid_o&&!translate_ready_i)counters_d.translation_service_stall_cycles++;
    if(data_valid_o&&!data_ready_i)counters_d.cache_stall_cycles++;
    counters_d.lsq_occupancy=16'(occupied);
    if(occupied>int'(counters_q.lsq_max_occupancy))counters_d.lsq_max_occupancy=16'(occupied);
    counters_d.translation_occupancy=16'(fifo_count_d);
    if(fifo_count_d>int'(counters_q.translation_max_occupancy))counters_d.translation_max_occupancy=16'(fifo_count_d);
    capacity_o=counters_q;
    capacity_o.ready_addresses=16'(ready_addresses);capacity_o.ready_store_data=16'(ready_store_data);
    capacity_o.unadmitted=16'(unadmitted);capacity_o.lsq_full=unadmitted!=0;
    capacity_o.agu_limited=ready_addresses>AGU_PORTS;capacity_o.store_data_limited=ready_store_data>STORE_DATA_PORTS;
    capacity_o.translation_full=lsq_translate_valid&&!lsq_translate_ready;
    capacity_o.translation_service_stall=translate_valid_o&&!translate_ready_i;
    capacity_o.cache_stall=data_valid_o&&!data_ready_i;
  end

  cpu15_lsq #(.ENTRIES(LSQ_ENTRIES),.SSIT_ENTRIES(SSIT_ENTRIES),.AGING_INTERVAL(AGING_INTERVAL),.SEARCH_PORTS(SEARCH_PORTS)) lsq(
    .clk_i,.rst_ni,.policy_i,.live_i(local_live),.address_valid_i(address_valid),.address_i(address_value),
    .value_prediction_query_valid_i,.value_prediction_query_token_i,.value_prediction_store_block_i,
    .value_prediction_candidate_o,.value_prediction_order_valid_o,.value_prediction_order_ok_o,.value_prediction_order_token_o,
    .store_data_valid_i(store_data_valid),.store_data_i(store_data_value),.barrier_valid_i(barrier_valid),.barrier_token_i(barrier_token),
    .writes_i,.snoop_valid_i,.snoop_addr_i,.translate_valid_o(lsq_translate_valid),.translate_ready_i(lsq_translate_ready),.translate_req_o(lsq_translate_req),
    .translate_rsp_valid_i,.translate_rsp_ready_o,.translate_rsp_i,.data_valid_o,.data_ready_i,.data_req_o,.data_rsp_valid_i,.data_rsp_ready_o,.data_rsp_i,
    .result_o,.result_ready_i,.issue_o,.issue_token_o,.replay_valid_o,.replay_token_o,.replay_pc_o,.event_o,.completion_o,.replay_o,.translation_o,.debug_o,
    .search_active_o,.search_mask_o,.search_cursor_o,.search_cycles_o,.search_candidates_o,.search_limited_cycles_o);

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      for(int s=0;s<LSQ_ENTRIES;s++)owner_q[s]<='0;
      for(int i=0;i<XLATE_DEPTH;i++)fifo_q[i]<='0;
      fifo_count_q<=0;counters_q<='0;
    end else begin
      for(int s=0;s<LSQ_ENTRIES;s++)owner_q[s]<=owner_d[s];
      for(int i=0;i<XLATE_DEPTH;i++)fifo_q[i]<=fifo_d[i];
      fifo_count_q<=fifo_count_d;counters_q<=counters_d;
`ifndef SYNTHESIS
      assert(fifo_count_d<=XLATE_DEPTH)else $fatal(1,"CPU14_MEMORY_TRANSLATION_CAPACITY");
      for(int a=0;a<LSQ_ENTRIES;a++)for(int b=a+1;b<LSQ_ENTRIES;b++)
        assert(!owner_d[a].valid||!owner_d[b].valid||owner_d[a].token!=owner_d[b].token)
          else $fatal(1,"CPU14_MEMORY_OWNER_DUPLICATE");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)translate_valid_o&&!translate_ready_i|=>translate_valid_o&&$stable(translate_req_o));
  initial begin
    assert(ROB_ENTRIES>=2&&ROB_ENTRIES<=32&&LSQ_ENTRIES>=2&&LSQ_ENTRIES<=ROB_ENTRIES&&
      AGU_PORTS>=1&&AGU_PORTS<=LSQ_ENTRIES&&STORE_DATA_PORTS>=1&&STORE_DATA_PORTS<=LSQ_ENTRIES&&
      XLATE_DEPTH>=1&&XLATE_DEPTH<=LSQ_ENTRIES)else $fatal(1,"CPU14_MEMORY_CONFIGURATION");
  end
`endif
endmodule
