`timescale 1ns/1ps
// Separate prediction, prefetch, demand/decode and retirement lifetimes. An FTQ
// slot is reusable only after decoded and backend-owned references are gone.
// Four-lane authorized decode/opcache groups accumulate in the sixteen-entry
// FIFO. Its output, owner tracking and predictor training accept WIDTH lanes;
// WIDTH=6 therefore supports six-wide bursts, not six decoded uops every cycle.
module cpu14_frontend #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,
  parameter int WIDTH=6,FTQ_ENTRIES=8,IC_WORDS=16,FETCH_SLOTS=4,BACKING_LATENCY=2,
  OPCACHE_SETS=4,OPCACHE_WAYS=2
)(
  input logic clk_i,rst_ni,input cpu05_pkg::csr_state_t csr_state_i,
  input logic irq_pending_i,wake_i,sleep_i,input logic[63:0] irq_cause_i,
  input logic prediction_enable_i,gshare_i,prefetch_enable_i,opcache_enable_i,input logic[7:0] memory_pressure_i,
  output logic fetch_valid_o,input logic fetch_ready_i,output cpu11_pkg::fetch_req_t fetch_req_o,
  input logic fetch_rsp_valid_i,output logic fetch_rsp_ready_o,input cpu11_pkg::fetch_rsp_t fetch_rsp_i,
  output logic[WIDTH-1:0] dispatch_valid_o,input logic[WIDTH-1:0] dispatch_ready_i,
  output cpu08_pkg::uop_t dispatch_o[WIDTH],
  input cpu05_pkg::retire_t retire_i[WIDTH],input logic[63:0] retire_token_i[WIDTH],
  input logic[WIDTH-1:0] commit_valid_i,input logic[63:0] commit_token_i[WIDTH],
  input cpu08_pkg::allocation_t allocation_i[WIDTH],
  input cpu08_pkg::issue_t issue_i[cpu08_pkg::FU_COUNT],input logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_i,
  input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT],input logic[cpu08_pkg::FU_COUNT-1:0] result_ready_i,
  input logic redirect_valid_i,input logic[63:0] redirect_pc_i,recover_token_i,input logic recover_inclusive_i,
  input logic invalidate_i,empty_i,input logic[15:0] backend_occupancy_i,
  output cpu07_pkg::predictor_debug_t predictor_debug_o,
  output logic[63:0] fetches_o,dispatch_pairs_o,fetch_discards_o,context_flushes_o,
  output cpu12_pkg::frontend_debug_t frontend_debug_o,output cpu12_pkg::front_event_t events_o[cpu12_pkg::FRONT_EVENTS],
  output cpu13_decode_pkg::opcache_debug_t opcache_debug_o,
  output cpu13_decode_pkg::opcache_event_t opcache_events_o[cpu13_decode_pkg::OPCACHE_EVENTS]
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu12_pkg::*;
  localparam int FIFO_DEPTH=16,OWNERS=64;
  typedef struct packed {
    logic valid,delivered,fault,cancelled;
    logic[63:0] id,epoch,cursor,fault_address,fault_cause,fault_tval;
    logic[7:0] references;
    logic[1:0] prefetch_cursor;
    cpu12_pkg::prediction_t prediction;
  } region_t;
  typedef struct packed {
    logic valid;
    logic[63:0] address,epoch,word;
    logic[3:0] authorized,prefetched;
  } instruction_word_t;
  typedef struct packed {
    logic valid;
    logic[63:0] region;
    fetch_req_t request;
  } flight_t;
  typedef struct packed {
    uop_t uop;
    logic[63:0] region;
    branch_meta_t meta;
  } decoded_t;
  typedef struct packed {
    logic valid,committed,resolved;
    logic[63:0] token,region;
    uop_t uop;
    branch_meta_t meta;
    issue_t owner;
    logic taken;
    logic[63:0] target,next_pc;
  } owner_t;
  region_t regions_q[FTQ_ENTRIES],regions_d[FTQ_ENTRIES];
  instruction_word_t cache_q[IC_WORDS],cache_d[IC_WORDS];
  flight_t flights_q[FETCH_SLOTS],flights_d[FETCH_SLOTS],held_q,held_d;
  decoded_t fifo_q[FIFO_DEPTH],fifo_d[FIFO_DEPTH],offer[4];
  owner_t owners_q[OWNERS],owners_d[OWNERS];
  logic[63:0] delivery_pc_q,delivery_pc_d;
  logic[63:0] epoch_q,epoch_d,next_id_q,next_id_d,next_fetch_q,next_fetch_d,predict_pc_q,predict_pc_d,committed_pc_q,committed_pc_d;
  int unsigned fifo_count_q,fifo_count_d,allocate_cursor_q,allocate_cursor_d,pop_count,enq_count;
  logic context_block_q,context_block_d,irq_drain_q,irq_drain_d,interrupt_sent_q,interrupt_sent_d;
  logic demand_page_valid_q,demand_page_valid_d;
  logic[51:0] demand_page_q,demand_page_d;
  logic[7:0] degree_q,degree_d;
  logic[1:0] confidence_q,confidence_d;
  frontend_debug_t counters_q,counters_d;
  logic[63:0] window_pc,window_base,need_address;
  logic[255:0] window_bytes;
  logic[15:0] window_valid,window_fault;
  logic[63:0] window_cause[16],window_tval[16];
  logic[3:0] aligned_valid,aligned_fault;
  logic[31:0] aligned_raw[4];logic[63:0] aligned_pc[4],aligned_cause[4],aligned_tval[4];logic[2:0] aligned_length[4],aligned_count;
  logic need_fetch,interrupt_offer,decode_correction,ftq_full;
  logic[63:0] correction_pc,correction_region;
  history_t correction_context;
  int demand_region,offer_slot[4];
  int unsigned event_count_used;
  uop_t lane_decoded[4];
  logic opcache_lookup_valid,opcache_hit;logic[3:0] opcache_consume,opcache_decoder_active;
  logic[63:0] opcache_owner;
  logic prediction_lookup,prediction_accept,slow_valid,repair,repair_committed;
  cpu12_pkg::prediction_t fast_prediction,slow_prediction,allocation_prediction;
  history_t repair_context,committed_context;
  train_t training[WIDTH];
  cpu12_pkg::predictor_debug_t full_predictor_debug;

  function automatic int cache_index(input logic[63:0] address);
    return int'((address>>3)%64'(IC_WORDS));
  endfunction
  function automatic logic[63:0] region_end(input region_t r);
    logic unused_region;unused_region=^r;
    if(r.prediction.taken)return r.prediction.control_pc+64'(r.prediction.branch[r.prediction.control_pc[3:1]].length);
    return {r.prediction.pc[63:4],4'b0}+16;
  endfunction
  function automatic history_t cursor_context(input region_t r,input logic[63:0] pc);
    history_t h;
    logic unused_region;unused_region=^r;
    h=r.prediction.context_before;
    for(int k=0;k<8;k++)if(r.prediction.branches[k]&&r.prediction.branch[k].pc<pc)
      h=advance(r.prediction.branch[k].context_before,r.prediction.branch[k].instruction,r.prediction.branch[k].pc,r.prediction.branch[k].length,r.prediction.branch[k].predicted_taken);
    return h;
  endfunction
  function automatic logic branch_direction(input issue_t owner);
    logic unused_owner;unused_owner=^owner;
    if(owner.uop.insn[6:0]!=7'h63)return 1;
    case(owner.uop.insn[14:12])
      0:return owner.operand[0]==owner.operand[1];1:return owner.operand[0]!=owner.operand[1];
      4:return $signed(owner.operand[0])<$signed(owner.operand[1]);5:return $signed(owner.operand[0])>=$signed(owner.operand[1]);
      6:return owner.operand[0]<owner.operand[1];7:return owner.operand[0]>=owner.operand[1];default:return 0;
    endcase
  endfunction
  function automatic logic[63:0] direct_target(input uop_t u);
    logic unused_uop;unused_uop=^u;
    if(u.insn[6:0]==7'h63)return u.pc+{{51{u.insn[31]}},u.insn[31],u.insn[7],u.insn[30:25],u.insn[11:8],1'b0};
    return u.pc+{{43{u.insn[31]}},u.insn[31],u.insn[19:12],u.insn[20],u.insn[30:21],1'b0};
  endfunction
  function automatic front_event_t event_value(input front_kind_t kind,input logic[63:0] id,epoch,token,pc,next_pc);
    front_event_t e;
    e='0;e.valid=1;e.kind=kind;e.id=id;e.epoch=epoch;e.token=token;e.pc=pc;e.next_pc=next_pc;return e;
  endfunction

  // The cache exposes authorized halfwords only. A partial-PMP response never
  // makes the neighboring bytes executable merely because they share a word.
  always_comb begin : byte_window
    int index;logic unused_index;
    logic[63:0] a;
    demand_region=-1;window_pc=0;index=0;a=0;
    for(int k=0;k<FTQ_ENTRIES;k++)if(regions_q[k].valid&&!regions_q[k].delivered&&
      (demand_region<0||regions_q[k].id<regions_q[demand_region].id))demand_region=k;
    if(demand_region>=0)begin
      window_pc=regions_q[demand_region].cursor;
      // A 32-bit instruction at byte14 owns the next region's first halfword.
      if(window_pc[3:0]==0&&delivery_pc_q==window_pc+2)window_pc=delivery_pc_q;
    end
    window_base={window_pc[63:4],4'b0};window_bytes=0;window_valid=0;window_fault=0;
    for(int h=0;h<16;h++)begin
      a=window_base+64'(h*2);index=cache_index(a);window_cause[h]=0;window_tval[h]=0;
      if(cache_q[index].valid&&cache_q[index].address=={a[63:3],3'b0}&&cache_q[index].epoch==epoch_q&&cache_q[index].authorized[a[2:1]])begin
        window_valid[h]=1;window_bytes[h*16+:16]=cache_q[index].word[int'(a[2:1])*16+:16];
      end
      for(int k=0;k<FTQ_ENTRIES;k++)if(regions_q[k].valid&&!regions_q[k].cancelled&&regions_q[k].epoch==epoch_q&&regions_q[k].fault&&regions_q[k].fault_address==a)begin
        window_fault[h]=1;window_cause[h]=regions_q[k].fault_cause;window_tval[h]=regions_q[k].fault_tval;
      end
    end
    unused_index=^index;
  end
  cpu12_aligner4 aligner(.valid_i(demand_region>=0),.pc_i(window_pc),.bytes_i(window_bytes),.authorized_i(window_valid),.fault_i(window_fault),
    .cause_i(window_cause),.tval_i(window_tval),.valid_o(aligned_valid),.fault_o(aligned_fault),.raw_o(aligned_raw),.pc_o(aligned_pc),
    .cause_o(aligned_cause),.tval_o(aligned_tval),.length_o(aligned_length),.count_o(aligned_count),.need_o(need_fetch),.need_address_o(need_address));
  // Decode caching follows current executable-byte authorization. Its whole-
  // group key contains the real aligned bytes; raw-cache/MMU work is retained.
  assign opcache_lookup_valid=rst_ni&&demand_region>=0&&!context_block_q&&!sleep_i&&!irq_pending_i&&
    !irq_drain_q&&!redirect_valid_i&&!invalidate_i&&fifo_count_q-pop_count<FIFO_DEPTH;
  assign opcache_owner=demand_region>=0?regions_q[demand_region].id:64'b0;
  cpu13_opcache #(.SETS(OPCACHE_SETS),.WAYS(OPCACHE_WAYS)) opcache(
    .clk_i,.rst_ni,.enable_i(opcache_enable_i),.lookup_valid_i(opcache_lookup_valid),
    .flush_i(invalidate_i),.cancel_i(repair),.frontend_epoch_i(epoch_q),.owner_i(opcache_owner),
    .slot_valid_i(aligned_valid),.slot_fault_i(aligned_fault),.consume_i(opcache_consume),
    .raw_i(aligned_raw),.pc_i(aligned_pc),.length_i(aligned_length),.csr_i(csr_state_i),
    .decoded_o(lane_decoded),.hit_o(opcache_hit),.decoder_active_o(opcache_decoder_active),
    .debug_o(opcache_debug_o),.events_o(opcache_events_o));

  always_comb begin : dispatch_selection
    logic[63:0] interrupt_pc;
    // The last backend owner can disappear on the edge that registers its
    // service retirement. Include that visible youngest lane in IRQ mepc.
    interrupt_pc=committed_pc_q;
    for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid)interrupt_pc=retire_i[lane].next_pc;
    ftq_full=1;for(int k=0;k<FTQ_ENTRIES;k++)if(!regions_q[k].valid)ftq_full=0;
    interrupt_offer=irq_drain_q&&empty_i&&!interrupt_sent_q&&irq_pending_i;
    dispatch_valid_o=0;
    for(int k=0;k<WIDTH;k++)begin
      dispatch_o[k]=fifo_q[k].uop;
      if(!sleep_i&&!irq_pending_i&&!irq_drain_q&&!redirect_valid_i&&!invalidate_i&&k<int'(fifo_count_q)&&
         (fifo_count_q>=WIDTH||ftq_full||context_block_q||fifo_q[0].uop.kind==OP_CONTROL||fifo_q[0].uop.fault))begin
        dispatch_valid_o[k]=1;
        for(int p=0;p<k;p++)if(fifo_q[p].uop.serializing||fifo_q[p].uop.fault)dispatch_valid_o[k]=0;
      end
    end
    if(interrupt_offer&&!redirect_valid_i&&!invalidate_i)begin
      dispatch_valid_o=1;dispatch_o[0]='0;dispatch_o[0].pc=interrupt_pc;dispatch_o[0].predicted_pc=interrupt_pc;
      dispatch_o[0].kind=OP_SERIAL;dispatch_o[0].serializing=1;dispatch_o[0].fault=1;dispatch_o[0].interrupt_taken=1;
      dispatch_o[0].privilege=csr_state_i.privilege;dispatch_o[0].cause={1'b1,irq_cause_i[62:0]};
    end
  end
  // Ready affects acceptance only; it must not feed the offered valid/uop
  // cone through a combined procedural block.
  always_comb begin : dispatch_acceptance
    pop_count=0;
    for(int k=0;k<WIDTH;k++)if(!interrupt_offer&&dispatch_valid_o[k]&&dispatch_ready_i[k])pop_count++;
  end

  always_comb begin : decode_offer
    int current,next_slot;
    logic stopped,known_control,predicted_control;
    history_t context_value;
    branch_meta_t meta;
    current=demand_region;next_slot=-1;stopped=demand_region<0||context_block_q||sleep_i||irq_pending_i||irq_drain_q||redirect_valid_i||invalidate_i;
    context_value='0;if(current>=0)context_value=cursor_context(regions_q[current],window_pc);
    enq_count=0;decode_correction=0;correction_pc=0;correction_region=0;correction_context='0;meta='0;known_control=0;predicted_control=0;
    for(int k=0;k<4;k++)begin
      offer[k]='0;offer_slot[k]=-1;
      if(!stopped&&aligned_valid[k]&&fifo_count_q-pop_count+enq_count<FIFO_DEPTH)begin
        if(aligned_pc[k]>=region_end(regions_q[current]))begin
          next_slot=-1;
          for(int j=0;j<FTQ_ENTRIES;j++)if(regions_q[j].valid&&!regions_q[j].delivered&&regions_q[j].id>regions_q[current].id&&
            (next_slot<0||regions_q[j].id<regions_q[next_slot].id))next_slot=j;
          if(next_slot<0||(regions_q[next_slot].cursor!=aligned_pc[k]&&
             !(regions_q[next_slot].cursor[3:0]==0&&regions_q[next_slot].cursor+2==aligned_pc[k]&&aligned_pc[k]==region_end(regions_q[current])+2)))stopped=1;
          else begin current=next_slot;context_value=cursor_context(regions_q[current],aligned_pc[k]);end
        end
        if(!stopped)begin
          offer[k].uop=lane_decoded[k];offer[k].region=regions_q[current].id;offer_slot[k]=current;
          meta=blank_meta(aligned_pc[k],context_value);meta.valid=0;meta.instruction=lane_decoded[k].insn;meta.length=aligned_length[k];
          predicted_control=regions_q[current].prediction.branches[aligned_pc[k][3:1]]&&
            regions_q[current].prediction.branch[aligned_pc[k][3:1]].pc==aligned_pc[k];
          known_control=predicted_control&&regions_q[current].prediction.branch[aligned_pc[k][3:1]].instruction==lane_decoded[k].insn&&
            regions_q[current].prediction.branch[aligned_pc[k][3:1]].length==aligned_length[k];
          if(known_control)meta=regions_q[current].prediction.branch[aligned_pc[k][3:1]];
          if(aligned_fault[k])begin
            offer[k].uop='0;offer[k].uop.pc=aligned_pc[k];offer[k].uop.predicted_pc=aligned_pc[k];
            offer[k].uop.kind=OP_SERIAL;offer[k].uop.privilege=csr_state_i.privilege;
            offer[k].uop.fault=1;offer[k].uop.serializing=1;offer[k].uop.cause=aligned_cause[k];offer[k].uop.tval=aligned_tval[k];
          end else if(lane_decoded[k].kind==OP_CONTROL)begin
            meta.valid=1;meta.instruction=lane_decoded[k].insn;meta.length=lane_decoded[k].length;
            meta.conditional=lane_decoded[k].insn[6:0]==7'h63;meta.indirect=lane_decoded[k].insn[6:0]==7'h67;
            if(!known_control)begin
              meta.predicted_taken=lane_decoded[k].insn[6:0]==7'h6f;
              meta.target=meta.predicted_taken?direct_target(lane_decoded[k]):lane_decoded[k].predicted_pc;
            end
            offer[k].uop.predicted_pc=meta.predicted_taken?meta.target:aligned_pc[k]+64'(aligned_length[k]);
            context_value=advance(meta.context_before,meta.instruction,meta.pc,meta.length,meta.predicted_taken);
            if(!known_control)begin
              decode_correction=1;correction_region=offer[k].region;correction_pc=offer[k].uop.predicted_pc;correction_context=context_value;
            end
          end else if(predicted_control)begin
            decode_correction=1;correction_region=offer[k].region;correction_pc=offer[k].uop.predicted_pc;correction_context=meta.context_before;
          end
          for(int halfword=0;halfword<8;halfword++)if(regions_q[current].prediction.branches[halfword]&&
            regions_q[current].prediction.branch[halfword].pc>aligned_pc[k]&&
            regions_q[current].prediction.branch[halfword].pc<aligned_pc[k]+64'(aligned_length[k]))begin
            decode_correction=1;correction_region=offer[k].region;correction_pc=offer[k].uop.predicted_pc;correction_context=context_value;
          end
          // A cached target in the consumed half of a straddling instruction
          // is not an instruction boundary; cancel that younger prediction.
          if(aligned_pc[k][3:0]==14&&aligned_length[k]==4)for(int j=0;j<FTQ_ENTRIES;j++)
            if(regions_q[j].valid&&regions_q[j].prediction.pc==aligned_pc[k]+2&&regions_q[j].prediction.branches[0])begin
              decode_correction=1;correction_region=offer[k].region;correction_pc=offer[k].uop.predicted_pc;correction_context=context_value;
            end
          offer[k].meta=meta;enq_count++;
          if(offer[k].uop.serializing||offer[k].uop.fault||decode_correction||offer[k].uop.predicted_pc!=aligned_pc[k]+64'(aligned_length[k]))stopped=1;
        end
      end else stopped=1;
    end
  end

  cpu14_predictor #(.WIDTH(WIDTH),.BACKING_LATENCY(BACKING_LATENCY)) predictor(
    .clk_i,.rst_ni,.invalidate_i,.lookup_valid_i(1'b1),.lookup_accept_i(prediction_accept),
    .lookup_pc_i(predict_pc_q),.lookup_token_i(next_id_q),.lookup_epoch_i(epoch_q),.fast_o(fast_prediction),.slow_valid_o(slow_valid),.slow_o(slow_prediction),
    .repair_i(repair),.repair_committed_i(repair_committed),.repair_context_i(repair_context),.train_i(training),.committed_o(committed_context),.debug_o(full_predictor_debug));

  assign fetch_valid_o=held_q.valid;
  assign fetch_req_o=held_q.request;
  assign fetch_rsp_ready_o=1'b1;
  always_comb begin : transition
    int event_count,free_region,region_slot,owner_slot,flight_slot,occupancy,flight_count,cache_slot;
    int selected_region,prefetch_distance,oldest_region,retire_owner;
    logic freeze_decode,internal_repair,kill,demand_selected,make_request,front_flush,unused_temps;
    logic[1:0] candidate_class;logic[63:0] candidate_token;
    logic[63:0] selected_address,selected_pc,selected_id,repair_region;
    history_t selected_context;
    front_event_t event_record;
    owner_t retired_owner;
    delivery_pc_d=delivery_pc_q;epoch_d=epoch_q;next_id_d=next_id_q;next_fetch_d=next_fetch_q;predict_pc_d=predict_pc_q;committed_pc_d=committed_pc_q;
    fifo_count_d=fifo_count_q;allocate_cursor_d=allocate_cursor_q;held_d=held_q;counters_d=counters_q;
    context_block_d=context_block_q;irq_drain_d=irq_drain_q;interrupt_sent_d=interrupt_sent_q;
    demand_page_valid_d=demand_page_valid_q;demand_page_d=demand_page_q;degree_d=degree_q;confidence_d=confidence_q;
    for(int k=0;k<FTQ_ENTRIES;k++)regions_d[k]=regions_q[k];
    for(int k=0;k<IC_WORDS;k++)cache_d[k]=cache_q[k];
    for(int k=0;k<FETCH_SLOTS;k++)flights_d[k]=flights_q[k];
    for(int k=0;k<FIFO_DEPTH;k++)fifo_d[k]=fifo_q[k];
    for(int k=0;k<OWNERS;k++)owners_d[k]=owners_q[k];
    for(int k=0;k<FRONT_EVENTS;k++)events_o[k]='0;
    for(int k=0;k<WIDTH;k++)training[k]='0;
    event_count=0;opcache_consume=0;free_region=-1;region_slot=-1;owner_slot=-1;flight_slot=-1;occupancy=0;flight_count=0;cache_slot=0;
    selected_region=-1;prefetch_distance=0;oldest_region=-1;retire_owner=-1;
    freeze_decode=0;internal_repair=0;kill=0;demand_selected=0;make_request=0;front_flush=0;
    selected_address=0;selected_pc=0;selected_id=0;repair_region=0;selected_context='0;event_record='0;retired_owner='0;candidate_class=0;candidate_token=0;
    repair=0;repair_committed=0;repair_context='0;
    prediction_lookup=0;prediction_accept=0;allocation_prediction=fast_prediction;
    counters_d.cycles++;

    // Architectural observation is one cycle after commit. Explicit commit
    // ownership protects those records from a coincident full recovery.
    for(int lane=0;lane<WIDTH;lane++)if(commit_valid_i[lane])begin
      for(int k=0;k<OWNERS;k++)if(owners_d[k].valid&&owners_d[k].token==commit_token_i[lane])begin
        owners_d[k].committed=1;
        event_record=event_value(FRONT_COMMIT,owners_d[k].region,epoch_q,commit_token_i[lane],owners_d[k].uop.pc,0);
        for(int j=0;j<FTQ_ENTRIES;j++)if(regions_d[j].valid&&regions_d[j].id==event_record.id)event_record.epoch=regions_d[j].epoch;
        events_o[event_count]=event_record;event_count++;
      end
    end
    for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid)begin
      retire_owner=-1;
      for(int k=0;k<OWNERS;k++)if(owners_d[k].valid&&owners_d[k].token==retire_token_i[lane])retire_owner=k;
      if(retire_owner>=0)begin
        retired_owner=owners_d[retire_owner];owners_d[retire_owner].valid=0;
        region_slot=-1;for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].id==retired_owner.region)begin regions_d[k].references--;region_slot=k;end
        event_record=event_value(FRONT_RETIRE,retired_owner.region,epoch_q,retired_owner.token,retire_i[lane].pc,retire_i[lane].next_pc);
        event_record.provider=retired_owner.meta.provider;event_record.fault=retire_i[lane].trap;
        if(region_slot>=0)event_record.epoch=regions_d[region_slot].epoch;
        events_o[event_count]=event_record;event_count++;
        if(retired_owner.uop.kind==OP_CONTROL&&!retire_i[lane].trap)begin
          training[lane].valid=1;training[lane].token=retired_owner.token;training[lane].pc=retired_owner.uop.pc;
          training[lane].instruction=retired_owner.uop.insn;training[lane].length=retired_owner.uop.length;training[lane].meta=retired_owner.meta;
          training[lane].taken=retired_owner.taken;training[lane].target=retired_owner.target;training[lane].next_pc=retire_i[lane].next_pc;
        end
      end
      committed_pc_d=retire_i[lane].next_pc;counters_d.retired++;
    end
    for(int p=0;p<2;p++)begin
      if(issue_i[p].valid&&issue_ready_i[p])for(int k=0;k<OWNERS;k++)
        if(owners_d[k].valid&&owners_d[k].token==issue_i[p].token)owners_d[k].owner=issue_i[p];
      if(result_i[p].valid&&result_ready_i[p])for(int k=0;k<OWNERS;k++)if(owners_d[k].valid&&owners_d[k].token==result_i[p].token&&owners_d[k].uop.kind==OP_CONTROL)begin
        owners_d[k].resolved=1;owners_d[k].taken=branch_direction(owners_d[k].owner);owners_d[k].next_pc=result_i[p].next_pc;
        owners_d[k].target=owners_d[k].uop.insn[6:0]==7'h63 ?direct_target(owners_d[k].uop):result_i[p].next_pc;
      end
    end

    if(held_q.valid&&fetch_ready_i)begin
      flight_slot=-1;for(int k=0;k<FETCH_SLOTS;k++)if(!flights_d[k].valid&&flight_slot<0)flight_slot=k;
      if(flight_slot>=0)flights_d[flight_slot]=held_q;
      held_d.valid=0;
      event_record=event_value(held_q.request.prefetch?FRONT_PREFETCH:FRONT_DEMAND,held_q.region,held_q.request.epoch,held_q.request.token,held_q.request.address,held_q.request.pc);
      event_record.prefetch=held_q.request.prefetch;events_o[event_count]=event_record;event_count++;
      if(held_q.request.prefetch)counters_d.prefetch_requests++;else counters_d.demand_requests++;
    end
    if(fetch_rsp_valid_i)begin
      flight_slot=-1;
      for(int k=0;k<FETCH_SLOTS;k++)if(flights_q[k].valid&&flights_q[k].request.token==fetch_rsp_i.token&&flights_q[k].request.epoch==fetch_rsp_i.epoch)flight_slot=k;
      region_slot=-1;
      if(flight_slot>=0)for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].id==flights_q[flight_slot].region)region_slot=k;
      event_record=event_value(FRONT_REFILL,region_slot>=0?regions_d[region_slot].id:0,fetch_rsp_i.epoch,fetch_rsp_i.token,fetch_rsp_i.address,0);
      event_record.value=fetch_rsp_i.word;event_record.fault=fetch_rsp_i.fault;
      if(flight_slot<0||region_slot<0||(region_slot>=0&&regions_d[region_slot].cancelled)||fetch_rsp_i.epoch!=epoch_q||redirect_valid_i||invalidate_i)begin
        counters_d.stale_refills++;event_record.kind=FRONT_STALE;
      end else if(fetch_rsp_i.dropped)begin counters_d.prefetch_drops++;event_record.kind=FRONT_DROP;end
      else if(fetch_rsp_i.fault)begin
        if(!flights_q[flight_slot].request.prefetch)begin
          regions_d[region_slot].fault=1;regions_d[region_slot].fault_address=fetch_rsp_i.address;
          regions_d[region_slot].fault_cause=fetch_rsp_i.cause;regions_d[region_slot].fault_tval=fetch_rsp_i.tval;counters_d.faults++;
        end else begin counters_d.prefetch_drops++;event_record.kind=FRONT_DROP;end
      end else begin
        cache_slot=cache_index(fetch_rsp_i.address);
        if(!cache_d[cache_slot].valid||cache_d[cache_slot].address!={fetch_rsp_i.address[63:3],3'b0}||cache_d[cache_slot].epoch!=epoch_q)cache_d[cache_slot]='0;
        cache_d[cache_slot].valid=1;cache_d[cache_slot].address={fetch_rsp_i.address[63:3],3'b0};cache_d[cache_slot].epoch=epoch_q;cache_d[cache_slot].word=fetch_rsp_i.word;
        if(fetch_rsp_i.size==3)begin cache_d[cache_slot].authorized=4'b1111;event_record.mask=16'h000f;end
        else begin cache_d[cache_slot].authorized[fetch_rsp_i.address[2:1]]=1;event_record.mask=16'(1<<fetch_rsp_i.address[2:1]);end
        if(flights_q[flight_slot].request.prefetch)cache_d[cache_slot].prefetched|=event_record.mask[3:0];
        else begin demand_page_valid_d=1;demand_page_d=fetch_rsp_i.address[63:12];end
        counters_d.refills++;
      end
      if(flight_slot>=0)begin event_record.prefetch=flights_q[flight_slot].request.prefetch;flights_d[flight_slot].valid=0;end
      events_o[event_count]=event_record;event_count++;
    end

    // Retain metadata for every accepted backend instruction; queue movement
    // transfers ownership without releasing the FTQ reference.
    for(int lane=0;lane<WIDTH;lane++)if(dispatch_valid_o[lane]&&dispatch_ready_i[lane])begin
      owner_slot=-1;for(int k=0;k<OWNERS;k++)if(!owners_d[k].valid&&owner_slot<0)owner_slot=k;
      if(owner_slot>=0)begin
        owners_d[owner_slot]='0;owners_d[owner_slot].valid=1;owners_d[owner_slot].token=allocation_i[lane].token;
        owners_d[owner_slot].uop=dispatch_o[lane];
        if(!interrupt_offer)begin owners_d[owner_slot].region=fifo_q[lane].region;owners_d[owner_slot].meta=fifo_q[lane].meta;end
      end
      event_record=event_value(interrupt_offer?FRONT_IRQ:FRONT_DISPATCH,interrupt_offer?0:fifo_q[lane].region,epoch_q,allocation_i[lane].token,dispatch_o[lane].pc,dispatch_o[lane].predicted_pc);
      event_record.mask=16'(1<<lane);
      for(int j=0;j<FTQ_ENTRIES;j++)if(regions_d[j].valid&&regions_d[j].id==event_record.id)event_record.epoch=regions_d[j].epoch;
      events_o[event_count]=event_record;event_count++;
      counters_d.dispatched++;
    end
    if(interrupt_offer&&dispatch_valid_o[0]&&dispatch_ready_i[0])interrupt_sent_d=1;
    if(pop_count!=0)begin
      for(int k=0;k<FIFO_DEPTH;k++)if(k+int'(pop_count)<FIFO_DEPTH)fifo_d[k]=fifo_q[k+int'(pop_count)];
      fifo_count_d-=pop_count;if(pop_count>1)counters_d.quad_dispatch+=64'(pop_count==4);
    end

    if(slow_valid)begin
      region_slot=-1;
      for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].id==slow_prediction.token&&regions_d[k].epoch==slow_prediction.epoch)region_slot=k;
      if(region_slot<0||regions_d[region_slot].cancelled||regions_d[region_slot].cursor!=regions_d[region_slot].prediction.pc||regions_d[region_slot].references!=0)begin
        counters_d.stale_overrides++;
        event_record=event_value(FRONT_STALE,slow_prediction.token,slow_prediction.epoch,slow_prediction.token,slow_prediction.pc,slow_prediction.next_pc);
        event_record.late=1;events_o[event_count]=event_record;event_count++;
      end else if(prediction_enable_i&&(slow_prediction.next_pc!=regions_d[region_slot].prediction.next_pc||slow_prediction.context_after!=regions_d[region_slot].prediction.context_after||slow_prediction.control_pc!=regions_d[region_slot].prediction.control_pc)&&!redirect_valid_i&&!invalidate_i)begin
        internal_repair=1;freeze_decode=1;repair_region=regions_d[region_slot].id;selected_context=slow_prediction.context_after;
        predict_pc_d=slow_prediction.next_pc;selected_address=regions_d[region_slot].prediction.next_pc;regions_d[region_slot].prediction=slow_prediction;
        event_record=event_value(FRONT_OVERRIDE,repair_region,epoch_q,slow_prediction.token,slow_prediction.pc,slow_prediction.next_pc);
        event_record.taken=slow_prediction.taken;event_record.value=selected_address;events_o[event_count]=event_record;event_count++;counters_d.fast_overrides++;if(confidence_q!=0)confidence_d=confidence_q-1;
      end else if(region_slot>=0&&!redirect_valid_i&&!invalidate_i)begin
        regions_d[region_slot].prediction=slow_prediction;if(slow_prediction.hit&&confidence_q!=3)confidence_d=confidence_q+1;
      end
    end
    if(!freeze_decode)begin
      for(int lane=0;lane<4;lane++)if(lane<int'(enq_count))begin
        fifo_d[fifo_count_d]=offer[lane];fifo_count_d++;delivery_pc_d=offer[lane].uop.predicted_pc;
        opcache_consume[lane]=1;
        region_slot=offer_slot[lane];regions_d[region_slot].references++;regions_d[region_slot].cursor=offer[lane].uop.pc+64'(offer[lane].uop.length);
        if(offer[lane].uop.fault||offer[lane].uop.serializing||regions_d[region_slot].cursor>=region_end(regions_d[region_slot])||
           offer[lane].uop.predicted_pc!=offer[lane].uop.pc+64'(offer[lane].uop.length))regions_d[region_slot].delivered=1;
        if(offer[lane].uop.fault||offer[lane].uop.serializing)context_block_d=1;
        cache_slot=cache_index(offer[lane].uop.pc);
        if(cache_d[cache_slot].valid&&cache_d[cache_slot].prefetched[offer[lane].uop.pc[2:1]])begin
          counters_d.prefetch_useful++;cache_d[cache_slot].prefetched[offer[lane].uop.pc[2:1]]=0;
        end
        events_o[event_count]=event_value(FRONT_DECODE,offer[lane].region,regions_d[region_slot].epoch,0,offer[lane].uop.pc,offer[lane].uop.predicted_pc);event_count++;
        counters_d.decoded++;
      end
      if(decode_correction&&enq_count!=0)begin
        internal_repair=1;repair_region=correction_region;selected_context=correction_context;predict_pc_d=correction_pc;
        for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].id==correction_region)regions_d[k].delivered=1;
        events_o[event_count]=event_value(FRONT_DECODE_CORRECT,correction_region,epoch_q,0,window_pc,correction_pc);event_count++;counters_d.decode_corrections++;if(confidence_q!=0)confidence_d=confidence_q-1;
      end
    end
    if(internal_repair)begin
      for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].id>repair_region)begin regions_d[k].delivered=1;regions_d[k].cancelled=1;end
      epoch_d=epoch_q+1;repair=1;repair_context=selected_context;
    end

    front_flush=redirect_valid_i||invalidate_i||(irq_pending_i&&!irq_drain_q)||(irq_drain_q&&empty_i&&!irq_pending_i&&!interrupt_sent_q);
    if(front_flush)begin
      for(int k=0;k<FIFO_DEPTH;k++)if(k<int'(fifo_count_d))
        for(int j=0;j<FTQ_ENTRIES;j++)if(regions_d[j].valid&&regions_d[j].id==fifo_d[k].region)regions_d[j].references--;
      fifo_count_d=0;context_block_d=0;
      owner_slot=-1;
      for(int k=0;k<OWNERS;k++)if(owners_d[k].valid&&owners_d[k].token==recover_token_i)owner_slot=k;
      repair=1;repair_committed=owner_slot<0||recover_token_i==0;repair_context=committed_context;
      if(owner_slot>=0)begin
        repair_context=owners_d[owner_slot].meta.context_before;
        if(!recover_inclusive_i&&owners_d[owner_slot].uop.kind==OP_CONTROL)
          repair_context=advance(repair_context,owners_d[owner_slot].uop.insn,owners_d[owner_slot].uop.pc,owners_d[owner_slot].uop.length,owners_d[owner_slot].taken);
      end
      for(int k=0;k<OWNERS;k++)if(owners_d[k].valid&&!owners_d[k].committed)begin
        kill=(redirect_valid_i||invalidate_i)&&(recover_token_i==0||owners_d[k].token>recover_token_i||(recover_inclusive_i&&owners_d[k].token==recover_token_i));
        if(kill)begin
          for(int j=0;j<FTQ_ENTRIES;j++)if(regions_d[j].valid&&regions_d[j].id==owners_d[k].region)regions_d[j].references--;
          owners_d[k].valid=0;
        end
      end
      for(int j=0;j<FTQ_ENTRIES;j++)if(regions_d[j].valid)begin
        regions_d[j].delivered=1;regions_d[j].cancelled=1;
      end
      epoch_d=epoch_q+1;predict_pc_d=redirect_valid_i?redirect_pc_i:committed_pc_d;delivery_pc_d=predict_pc_d;
      if(irq_pending_i&&!irq_drain_q)begin irq_drain_d=1;interrupt_sent_d=0;end
      if(redirect_valid_i&&recover_token_i==0)begin irq_drain_d=0;interrupt_sent_d=0;end
      if(irq_drain_q&&empty_i&&!irq_pending_i&&!interrupt_sent_q)irq_drain_d=0;
      if(invalidate_i)demand_page_valid_d=0;
      event_record=event_value(invalidate_i?FRONT_FENCE:FRONT_RECOVER,0,epoch_q,recover_token_i,predict_pc_q,predict_pc_d);
      event_record.taken=recover_inclusive_i;event_record.fault=recover_token_i==0;event_record.late=!(redirect_valid_i||invalidate_i);
      events_o[event_count]=event_record;event_count++;
      counters_d.recoveries++;
    end

    // Reclaim only after every queued/dispatched instruction relinquishes its
    // reference. One release per cycle makes the public event stream complete.
    region_slot=-1;
    for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&regions_d[k].delivered&&regions_d[k].references==0&&region_slot<0)region_slot=k;
    if(region_slot>=0)begin
      event_record=event_value(FRONT_FREE,regions_d[region_slot].id,regions_d[region_slot].epoch,0,regions_d[region_slot].prediction.pc,0);
      event_record.value=64'(region_slot);events_o[event_count]=event_record;event_count++;
      regions_d[region_slot].valid=0;
    end
    occupancy=0;free_region=-1;
    for(int k=0;k<FTQ_ENTRIES;k++)begin
      if(regions_d[k].valid)occupancy++;
      if(!regions_d[(allocate_cursor_q+k)%FTQ_ENTRIES].valid&&free_region<0)free_region=(allocate_cursor_q+k)%FTQ_ENTRIES;
    end
    prediction_lookup=!front_flush&&!internal_repair&&!context_block_d&&!sleep_i&&!irq_pending_i&&!irq_drain_d&&free_region>=0;
    prediction_accept=prediction_lookup&&prediction_enable_i;
    if(prediction_lookup)begin
      allocation_prediction=fast_prediction;
      if(!prediction_enable_i)begin
        allocation_prediction='0;allocation_prediction.valid=1;allocation_prediction.pc=predict_pc_q;
        allocation_prediction.next_pc={predict_pc_q[63:4],4'b0}+16;
        allocation_prediction.context_before=full_predictor_debug.speculative;allocation_prediction.context_after=full_predictor_debug.speculative;
      end
      allocation_prediction.token=next_id_q;allocation_prediction.epoch=epoch_q;
      regions_d[free_region].valid=1;regions_d[free_region].delivered=0;regions_d[free_region].fault=0;regions_d[free_region].cancelled=0;
      regions_d[free_region].references=0;regions_d[free_region].prefetch_cursor=0;regions_d[free_region].fault_address=0;regions_d[free_region].fault_cause=0;regions_d[free_region].fault_tval=0;regions_d[free_region].id=next_id_q;regions_d[free_region].epoch=epoch_q;
      regions_d[free_region].cursor=predict_pc_q;regions_d[free_region].prediction=allocation_prediction;
      predict_pc_d=allocation_prediction.next_pc;next_id_d=next_id_q+1;allocate_cursor_d=(free_region+1)%FTQ_ENTRIES;
      event_record=event_value(FRONT_ALLOC,next_id_q,epoch_q,0,predict_pc_q,predict_pc_d);
      event_record.value=64'(free_region);events_o[event_count]=event_record;event_count++;
      counters_d.predictions++;occupancy++;
    end else if(free_region<0)counters_d.ftq_stalls++;

    flight_count=0;for(int k=0;k<FETCH_SLOTS;k++)if(flights_d[k].valid)flight_count++;
    if(!held_d.valid&&!front_flush&&!internal_repair&&!sleep_i&&!irq_pending_i&&!irq_drain_d&&!context_block_d)begin
      // Candidate observations remain visible at full capacity. Only request
      // creation, scanning and policy counters are gated by resource capacity.
      // Classify demand before physical arbitration. A resident or already
      // accepted word consumes no new request slot and cannot veto independent
      // prefetch work. A genuinely new demand retains absolute priority.
      if(need_fetch&&demand_region>=0&&fifo_count_d<FIFO_DEPTH)begin
        selected_region=demand_region;selected_address=need_address;selected_pc=aligned_pc[aligned_count<4?aligned_count:0];
        selected_id=regions_q[demand_region].id;demand_selected=1;candidate_class=0;candidate_token=next_fetch_q;
        cache_slot=cache_index(selected_address);
        if(cache_d[cache_slot].valid&&cache_d[cache_slot].address=={selected_address[63:3],3'b0}&&cache_d[cache_slot].epoch==epoch_q&&cache_d[cache_slot].authorized[selected_address[2:1]])begin
          candidate_class=1;candidate_token=0;
        end
        for(int k=0;k<FETCH_SLOTS;k++)if(flights_d[k].valid&&flights_d[k].request.epoch==epoch_q&&
          {flights_d[k].request.address[63:3],3'b0}=={selected_address[63:3],3'b0})begin
          candidate_class=2;candidate_token=flights_d[k].request.token;
          if(flight_count<FETCH_SLOTS)begin counters_d.coalesced++;if(flights_d[k].request.prefetch)counters_d.prefetch_late++;end
        end
        event_record=event_value(FRONT_PROBE,selected_id,epoch_q,candidate_token,selected_address,selected_pc);
        event_record.provider=candidate_class;event_record.mask=16'(flight_count);events_o[event_count]=event_record;event_count++;
        make_request=candidate_class==0&&flight_count<FETCH_SLOTS;
      end
      if(!make_request&&prefetch_enable_i&&int'(memory_pressure_i)<FETCH_SLOTS&&degree_q!=0)begin
        oldest_region=-1;
        for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&!regions_d[k].delivered&&
          (oldest_region<0||regions_d[k].id<regions_d[oldest_region].id))oldest_region=k;
        selected_region=-1;
        for(int k=0;k<FTQ_ENTRIES;k++)if(regions_d[k].valid&&!regions_d[k].delivered&&regions_d[k].prefetch_cursor<2&&
          (selected_region<0||regions_d[k].id<regions_d[selected_region].id))selected_region=k;
        if(selected_region>=0&&oldest_region>=0)begin
          prefetch_distance=int'(regions_d[selected_region].id-regions_d[oldest_region].id);
          if(prefetch_distance<=int'(degree_q))begin
            selected_address={regions_d[selected_region].prediction.pc[63:4],4'b0}+64'(regions_d[selected_region].prefetch_cursor)*8;
            selected_pc=regions_d[selected_region].prediction.pc;selected_id=regions_d[selected_region].id;demand_selected=0;
            candidate_class=3;candidate_token=0;
            // Before the first successful demand response there is no page
            // authority. Preserve the candidate so it can be scanned later.
            if(demand_page_valid_d)begin
              if(flight_count<FETCH_SLOTS-1)regions_d[selected_region].prefetch_cursor++;
              if(selected_address[63:12]==demand_page_d)begin
                candidate_class=0;candidate_token=next_fetch_q;cache_slot=cache_index(selected_address);
                if(cache_d[cache_slot].valid&&cache_d[cache_slot].address=={selected_address[63:3],3'b0}&&cache_d[cache_slot].epoch==epoch_q&&cache_d[cache_slot].authorized[selected_address[2:1]])begin
                  candidate_class=1;candidate_token=0;if(flight_count<FETCH_SLOTS-1)counters_d.prefetch_hits++;
                end
                for(int k=0;k<FETCH_SLOTS;k++)if(flights_d[k].valid&&flights_d[k].request.epoch==epoch_q&&
                  {flights_d[k].request.address[63:3],3'b0}=={selected_address[63:3],3'b0})begin
                  candidate_class=2;candidate_token=flights_d[k].request.token;if(flight_count<FETCH_SLOTS-1)counters_d.coalesced++;
                end
                make_request=candidate_class==0&&flight_count<FETCH_SLOTS-1;
              end else if(flight_count<FETCH_SLOTS-1)begin
                counters_d.prefetch_drops++;event_record=event_value(FRONT_DROP,selected_id,epoch_q,0,selected_address,0);
                event_record.prefetch=1;events_o[event_count]=event_record;event_count++;
              end
            end
            event_record=event_value(FRONT_PROBE,selected_id,epoch_q,candidate_token,selected_address,selected_pc);
            event_record.prefetch=1;event_record.provider=candidate_class;event_record.mask=16'(flight_count);
            events_o[event_count]=event_record;event_count++;
          end
        end
      end
      if(make_request)begin
        held_d='0;held_d.valid=1;held_d.region=selected_id;held_d.request.pc=selected_pc;held_d.request.address=selected_address;
        held_d.request.epoch=epoch_q;held_d.request.token=next_fetch_q;held_d.request.prefetch=!demand_selected;held_d.request.size=3;
        next_fetch_d=next_fetch_q+1;
      end
    end
    if(counters_q.cycles[4:0]==31)begin
      if(!prefetch_enable_i)degree_d=0;
      else if(int'(memory_pressure_i)>=FETCH_SLOTS-1||flight_count>=FETCH_SLOTS-1||confidence_q==0)begin if(degree_q!=0)degree_d=degree_q-1;end
      else if(degree_q<4&&occupancy>1&&confidence_q>=2)degree_d=degree_q+1;
    end
    if(fifo_count_q==0&&!sleep_i)counters_d.frontend_empty++;
    counters_d.ftq_occupancy=16'(occupancy);if(occupancy>int'(counters_q.max_ftq_occupancy))counters_d.max_ftq_occupancy=16'(occupancy);
    counters_d.inflight_requests=16'(flight_count);if(flight_count>int'(counters_q.max_inflight_requests))counters_d.max_inflight_requests=16'(flight_count);
    counters_d.lookahead=degree_d;counters_d.path_confidence=confidence_d;
    frontend_debug_o=counters_q;frontend_debug_o.predictor=full_predictor_debug;
    predictor_debug_o='0;predictor_debug_o.lookups=full_predictor_debug.lookups;predictor_debug_o.hits=full_predictor_debug.btb_hits;
    predictor_debug_o.resolutions=full_predictor_debug.training;predictor_debug_o.recoveries=counters_q.recoveries;
    predictor_debug_o.stale_resolutions=counters_q.stale_overrides;predictor_debug_o.history=full_predictor_debug.speculative.history[3:0];
    predictor_debug_o.ras_count=full_predictor_debug.speculative.ras_count;predictor_debug_o.ras_underflows=full_predictor_debug.ras_underflows;predictor_debug_o.ras_overflows=full_predictor_debug.ras_overflows;
    event_count_used=event_count;unused_temps=^{cache_slot,retired_owner};
    fetches_o=counters_q.refills;dispatch_pairs_o=counters_q.quad_dispatch;fetch_discards_o=counters_q.stale_refills;context_flushes_o=counters_q.recoveries;
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      delivery_pc_q<=RESET_PC;epoch_q<=0;next_id_q<=1;next_fetch_q<=1;predict_pc_q<=RESET_PC;committed_pc_q<=RESET_PC;
      fifo_count_q<=0;allocate_cursor_q<=0;held_q<='0;context_block_q<=0;irq_drain_q<=0;interrupt_sent_q<=0;
      demand_page_valid_q<=0;demand_page_q<=0;degree_q<=1;confidence_q<=2;counters_q<='0;
      for(int k=0;k<FTQ_ENTRIES;k++)begin
        regions_q[k].valid<=0;regions_q[k].delivered<=0;regions_q[k].fault<=0;regions_q[k].cancelled<=0;regions_q[k].id<=0;regions_q[k].epoch<=0;regions_q[k].cursor<=0;
        regions_q[k].references<=0;regions_q[k].prefetch_cursor<=0;regions_q[k].fault_address<=0;regions_q[k].fault_cause<=0;regions_q[k].fault_tval<=0;regions_q[k].prediction<='0;
      end
      // Invalid words cannot authorize a fetch. The first fill initializes
      // the full entry, so reset only the validity bit of each word.
      for (int k = 0; k < IC_WORDS; k++) cache_q[k].valid <= 1'b0;
      for(int k=0;k<FETCH_SLOTS;k++)flights_q[k]<='0;
      for(int k=0;k<FIFO_DEPTH;k++)fifo_q[k]<='0;
      for(int k=0;k<OWNERS;k++)owners_q[k]<='0;
    end else begin
      delivery_pc_q<=delivery_pc_d;epoch_q<=epoch_d;next_id_q<=next_id_d;next_fetch_q<=next_fetch_d;predict_pc_q<=predict_pc_d;committed_pc_q<=committed_pc_d;
      fifo_count_q<=fifo_count_d;allocate_cursor_q<=allocate_cursor_d;held_q<=held_d;context_block_q<=context_block_d;irq_drain_q<=irq_drain_d;interrupt_sent_q<=interrupt_sent_d;
      demand_page_valid_q<=demand_page_valid_d;demand_page_q<=demand_page_d;degree_q<=degree_d;confidence_q<=confidence_d;counters_q<=counters_d;
      for(int k=0;k<FTQ_ENTRIES;k++)regions_q[k]<=regions_d[k];
      for(int k=0;k<IC_WORDS;k++)cache_q[k]<=cache_d[k];
      for(int k=0;k<FETCH_SLOTS;k++)flights_q[k]<=flights_d[k];
      for(int k=0;k<FIFO_DEPTH;k++)fifo_q[k]<=fifo_d[k];
      for(int k=0;k<OWNERS;k++)owners_q[k]<=owners_d[k];
`ifndef SYNTHESIS
      if(fetch_rsp_valid_i)for(int k=0;k<FETCH_SLOTS;k++)if(flights_q[k].valid&&flights_q[k].request.token==fetch_rsp_i.token&&flights_q[k].request.epoch==fetch_rsp_i.epoch)
        assert(flights_q[k].request.address==fetch_rsp_i.address)else $fatal(1,"CPU14_FETCH_ADDRESS_OWNER");
      assert(event_count_used<=FRONT_EVENTS)else $fatal(1,"CPU14_FRONT_EVENT_OVERFLOW");
      assert(fifo_count_d<=FIFO_DEPTH)else $fatal(1,"CPU14_DECODE_FIFO_RANGE");
      assert(next_id_q!=0&&next_fetch_q!=0&&epoch_q!=64'hffff_ffff_ffff_ffff)else $fatal(1,"CPU14_FRONTEND_LIFETIME_EXHAUSTED");
      for(int k=1;k<WIDTH;k++)assert(!dispatch_ready_i[k]||dispatch_ready_i[k-1])else $fatal(1,"CPU14_DISPATCH_PREFIX");
      for(int k=0;k<FTQ_ENTRIES;k++)assert(!regions_q[k].valid||int'(regions_q[k].references)<=OWNERS+FIFO_DEPTH)else $fatal(1,"CPU14_FTQ_REFERENCE_UNDERFLOW");
`endif
      for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid)begin
        logic found;found=0;
        for(int k=0;k<OWNERS;k++)if(owners_q[k].valid&&owners_q[k].token==retire_token_i[lane])found=1;
`ifndef SYNTHESIS
        assert(found)else $fatal(1,"CPU14_RETIRE_OWNER");
`endif
      end
`ifndef SYNTHESIS
      for(int lane=0;lane<WIDTH;lane++)if(dispatch_valid_o[lane]&&dispatch_ready_i[lane])
        assert(allocation_i[lane].valid&&allocation_i[lane].token!=0)else $fatal(1,"CPU14_DISPATCH_OWNER");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)fetch_valid_o&&!fetch_ready_i |=> fetch_valid_o&&$stable(fetch_req_o));
  initial assert((WIDTH==4||WIDTH==6)&&FTQ_ENTRIES>=2&&FTQ_ENTRIES<=16&&IC_WORDS>=4&&FETCH_SLOTS>=2&&FETCH_SLOTS<=8)else $fatal(1,"CPU14_FRONTEND_PARAMETERS");
`endif
  logic unused_observations;
  assign unused_observations=^{wake_i,gshare_i,backend_occupancy_i,irq_cause_i,fast_prediction,slow_prediction,opcache_hit,opcache_decoder_active};
endmodule
