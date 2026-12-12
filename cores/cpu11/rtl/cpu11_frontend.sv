`timescale 1ns/1ps
// CPU11's instruction supply is deliberately small. Translation, permissions,
// bus ownership and serial effects belong to cpu11_service. This queue retains
// CPU7's one-checkpoint predictor while the backend adds memory speculation.
module cpu11_frontend #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,
  parameter int WIDTH=2
)(
  input logic clk_i,rst_ni,
  input cpu05_pkg::csr_state_t csr_state_i,
  input logic irq_pending_i,wake_i,sleep_i,
  input logic[63:0] irq_cause_i,
  input logic prediction_enable_i,gshare_i,
  output logic fetch_valid_o,input logic fetch_ready_i,output cpu11_pkg::fetch_req_t fetch_req_o,
  input logic fetch_rsp_valid_i,output logic fetch_rsp_ready_o,input cpu11_pkg::fetch_rsp_t fetch_rsp_i,
  output logic[WIDTH-1:0] dispatch_valid_o,input logic[WIDTH-1:0] dispatch_ready_i,
  output cpu08_pkg::uop_t dispatch_o[WIDTH],
  input cpu05_pkg::retire_t retire_i[WIDTH],
  input cpu08_pkg::allocation_t allocation_i[WIDTH],
  input cpu08_pkg::issue_t issue_i[cpu08_pkg::FU_COUNT],
  input logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_i,
  input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT],
  input logic[cpu08_pkg::FU_COUNT-1:0] result_ready_i,
  input logic redirect_valid_i,input logic[63:0] redirect_pc_i,
  input logic invalidate_i,empty_i,input logic[15:0] backend_occupancy_i,
  output cpu07_pkg::predictor_debug_t predictor_debug_o,
  output logic[63:0] fetches_o,dispatch_pairs_o,fetch_discards_o,context_flushes_o
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu07_pkg::*;
  localparam int DEPTH=8;
  typedef enum logic[1:0] {IDLE,SEND,WAIT_RSP} fetch_state_t;
  fetch_state_t state_q;
  cpu11_pkg::fetch_req_t request_q;
  logic[63:0] pc_q,committed_pc_q,latest_committed_pc,epoch_q,next_token_q;
  logic context_block_q,irq_drain_q,interrupt_sent_q;
  uop_t fifo_q[DEPTH],decoded,candidate;
  int unsigned count_q,pop_count,retire_count;
  logic[31:0] raw;
  logic candidate_valid,enqueue,need_fetch,second,interrupt_offer;
  logic word_valid_q,special_valid_q,half_pending_q,fault_q;
  logic[63:0] word_va_q,word_q,special_pc_q,fault_pc_q,fault_cause_q,fault_tval_q;
  logic[31:0] special_raw_q;
  logic[15:0] half_q;
  logic[63:0] shifted_word;
  prediction_t prediction;
  logic predictor_lookup,predictor_accept,predictor_ready,predictor_resolve,predictor_flush,predictor_recovery;
  logic[63:0] predicted_pc_q,predicted_token_q,predicted_target_q,predicted_next_q;
  logic[31:0] predicted_instruction_q;
  logic predicted_taken_q,predicted_actual_valid_q;
  int unsigned predicted_ahead_q,predicted_distance_q;
  issue_t predicted_owner_q;
  logic accepted_control;
  logic[63:0] accepted_control_token,accepted_control_target,accepted_control_next;
  logic accepted_control_taken;
  cpu08_decode decode(.raw_i(raw),.pc_i(pc_q),.csr_i(csr_state_i),.uop_o(decoded));

  function automatic logic direction(input issue_t u);
    logic unused_owner;
    unused_owner=^u;
    case(u.uop.insn[14:12])
      0:return u.operand[0]==u.operand[1];1:return u.operand[0]!=u.operand[1];
      4:return $signed(u.operand[0])<$signed(u.operand[1]);5:return $signed(u.operand[0])>=$signed(u.operand[1]);
      6:return u.operand[0]<u.operand[1];7:return u.operand[0]>=u.operand[1];default:return 0;
    endcase
  endfunction
  always_comb begin
    // Service retirement is registered one cycle after the backend removes the
    // owner. Empty therefore does not imply committed_pc_q already saw the
    // youngest retirement; bypass this cycle's architectural observation.
    latest_committed_pc=committed_pc_q;
    for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid)latest_committed_pc=retire_i[lane].next_pc;
    shifted_word=word_q>>(int'(pc_q[2:0])*8);
    raw=0;candidate_valid=0;second=half_pending_q;
    if(special_valid_q&&special_pc_q==pc_q)begin raw=special_raw_q;candidate_valid=1;end
    else if(word_valid_q&&word_va_q=={pc_q[63:3],3'b0})begin
      raw=shifted_word[1:0]==3?shifted_word[31:0]:{16'b0,shifted_word[15:0]};
      if(shifted_word[1:0]!=3||pc_q[2:0]!=6)candidate_valid=1;else second=1;
    end
    candidate=decoded;
    if(fault_q||pc_q[0])begin
      candidate='0;candidate.pc=fault_q?fault_pc_q:pc_q;candidate.predicted_pc=candidate.pc;
      candidate.kind=OP_SERIAL;candidate.privilege=csr_state_i.privilege;candidate.fault=1;candidate.serializing=1;
      candidate.cause=fault_q?fault_cause_q:0;candidate.tval=fault_q?fault_tval_q:pc_q;candidate_valid=1;
    end
    if(prediction.valid&&candidate.kind==OP_CONTROL&&!candidate.fault)candidate.predicted_pc=prediction.next_pc;
    interrupt_offer=irq_drain_q&&empty_i&&!interrupt_sent_q&&irq_pending_i;
    dispatch_valid_o=0;
    for(int k=0;k<WIDTH;k++)begin
      dispatch_o[k]=fifo_q[k];
      if(!sleep_i&&!irq_pending_i&&!irq_drain_q&&!redirect_valid_i&&k<int'(count_q)&&
         (count_q>=WIDTH||context_block_q||fifo_q[0].kind==OP_CONTROL||fifo_q[0].fault))begin
        dispatch_valid_o[k]=1;
        for(int p=0;p<k;p++)if(fifo_q[p].serializing||fifo_q[p].fault)dispatch_valid_o[k]=0;
      end
    end
    if(interrupt_offer&&!redirect_valid_i)begin
      dispatch_valid_o='0;dispatch_valid_o[0]=1;dispatch_o[0]='0;
      dispatch_o[0].pc=latest_committed_pc;dispatch_o[0].predicted_pc=latest_committed_pc;
      dispatch_o[0].privilege=csr_state_i.privilege;dispatch_o[0].kind=OP_SERIAL;
      dispatch_o[0].fault=1;dispatch_o[0].serializing=1;dispatch_o[0].interrupt_taken=1;
      dispatch_o[0].cause={1'b1,irq_cause_i[62:0]};
    end
    pop_count=0;retire_count=0;
    for(int k=0;k<WIDTH;k++)begin
      if(!interrupt_offer&&dispatch_valid_o[k]&&dispatch_ready_i[k])pop_count++;
      if(retire_i[k].valid)retire_count++;
    end
    enqueue=candidate_valid&&!redirect_valid_i&&!invalidate_i&&!context_block_q&&!sleep_i&&!irq_pending_i&&!irq_drain_q&&count_q-pop_count<DEPTH;
    need_fetch=!candidate_valid&&!redirect_valid_i&&!invalidate_i&&!context_block_q&&!sleep_i&&!irq_pending_i&&!irq_drain_q&&count_q-pop_count<DEPTH;
    fetch_valid_o=state_q==SEND;fetch_req_o=request_q;fetch_rsp_ready_o=state_q==WAIT_RSP;
  end
  always_comb begin
    accepted_control=0;accepted_control_token=0;accepted_control_target=0;accepted_control_next=0;accepted_control_taken=0;
    for(int p=0;p<2;p++)if(result_i[p].valid&&result_ready_i[p]&&result_i[p].token==predicted_token_q&&predicted_owner_q.valid)begin
      accepted_control=1;accepted_control_token=result_i[p].token;accepted_control_next=result_i[p].next_pc;
      accepted_control_taken=predicted_instruction_q[6:0]!=7'h63||direction(predicted_owner_q);
      accepted_control_target=predicted_instruction_q[6:0]==7'h63 ?
        predicted_pc_q+{{51{predicted_instruction_q[31]}},predicted_instruction_q[31],predicted_instruction_q[7],predicted_instruction_q[30:25],predicted_instruction_q[11:8],1'b0}:result_i[p].next_pc;
    end
    predictor_lookup=prediction_enable_i&&candidate_valid&&!fault_q&&!pc_q[0]&&!decoded.fault&&decoded.kind==OP_CONTROL&&
      !redirect_valid_i&&!invalidate_i&&!context_block_q&&!sleep_i&&!irq_pending_i&&!irq_drain_q;
    predictor_accept=predictor_lookup&&enqueue&&prediction.valid;
    predictor_flush=!invalidate_i&&predictor_debug_o.pending&&
      ((redirect_valid_i&&(predicted_token_q==0||!accepted_control||accepted_control_token<predicted_token_q))||
       (irq_pending_i&&!irq_drain_q&&predicted_token_q==0));
    predictor_resolve=predictor_debug_o.pending&&!invalidate_i&&!predictor_flush&&predicted_actual_valid_q&&
      predicted_distance_q!=0&&predicted_distance_q<=retire_count;
  end
  cpu07_predictor predictor(.clk_i,.rst_ni,.gshare_i,.flush_i(predictor_flush),.invalidate_i,
    .lookup_valid_i(predictor_lookup),.lookup_accept_i(predictor_accept),.lookup_pc_i(pc_q),
    .lookup_fallthrough_i(pc_q+64'(decoded.length)),.lookup_ready_o(predictor_ready),.prediction_o(prediction),
    .resolve_valid_i(predictor_resolve),.resolve_token_i(predictor_debug_o.pending_token),
    .resolve_kind_i(predicted_instruction_q[6:0]==7'h63 ?CF_BRANCH:CF_JUMP),.resolve_ras_action_i(ras_hint(predicted_instruction_q)),
    .resolve_taken_i(predicted_taken_q),.resolve_target_i(predicted_target_q),.resolve_next_pc_i(predicted_next_q),
    .recovery_o(predictor_recovery),.debug_o(predictor_debug_o));

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      state_q<=IDLE;request_q<='0;pc_q<=RESET_PC;committed_pc_q<=RESET_PC;epoch_q<=0;next_token_q<=1;
      count_q<=0;context_block_q<=0;irq_drain_q<=0;interrupt_sent_q<=0;
      word_valid_q<=0;special_valid_q<=0;half_pending_q<=0;fault_q<=0;word_va_q<=0;word_q<=0;
      special_pc_q<=0;special_raw_q<=0;half_q<=0;fault_pc_q<=0;fault_cause_q<=0;fault_tval_q<=0;
      predicted_pc_q<=0;predicted_token_q<=0;predicted_instruction_q<=0;predicted_target_q<=0;predicted_next_q<=0;
      predicted_taken_q<=0;predicted_actual_valid_q<=0;predicted_ahead_q<=0;predicted_distance_q<=0;predicted_owner_q<='0;
      fetches_o<=0;dispatch_pairs_o<=0;fetch_discards_o<=0;context_flushes_o<=0;
      for(int k=0;k<DEPTH;k++)fifo_q[k]<='0;
    end else begin
      for(int k=0;k<WIDTH;k++)if(retire_i[k].valid)committed_pc_q<=retire_i[k].next_pc;
      if(pop_count!=0)begin
        for(int k=0;k<DEPTH;k++)if(k+int'(pop_count)<DEPTH)fifo_q[k]<=fifo_q[k+int'(pop_count)];
        if(pop_count>1)dispatch_pairs_o<=dispatch_pairs_o+1;
      end
      count_q<=count_q-pop_count+int'(enqueue);
      if(enqueue)begin
        fifo_q[count_q-pop_count]<=candidate;pc_q<=candidate.predicted_pc;
        if(special_valid_q&&special_pc_q==pc_q)special_valid_q<=0;
        if(candidate.serializing||candidate.fault)context_block_q<=1;
        if(fault_q)fault_q<=0;
      end
      if(irq_pending_i&&!irq_drain_q)begin irq_drain_q<=1;count_q<=0;context_block_q<=0;end
      if(interrupt_offer&&dispatch_valid_o[0]&&dispatch_ready_i[0])interrupt_sent_q<=1;
      if(irq_drain_q&&empty_i&&!irq_pending_i&&!interrupt_sent_q)begin
        irq_drain_q<=0;pc_q<=latest_committed_pc;epoch_q<=epoch_q+1;
        word_valid_q<=0;special_valid_q<=0;half_pending_q<=0;fault_q<=0;
      end
      if(predictor_accept)begin
        predicted_pc_q<=pc_q;predicted_instruction_q<=candidate.insn;predicted_token_q<=0;
        predicted_actual_valid_q<=0;predicted_owner_q<='0;predicted_ahead_q<=count_q-pop_count;
        // Service retirement is registered; backend occupancy already excludes
        // the events currently visible at this frontend boundary.
        predicted_distance_q<=int'(backend_occupancy_i)+count_q+1;
      end
      if(predictor_debug_o.pending&&predicted_token_q==0&&pop_count!=0)begin
        if(predicted_ahead_q<pop_count)begin
          predicted_token_q<=allocation_i[predicted_ahead_q].token;
`ifndef SYNTHESIS
          assert(allocation_i[predicted_ahead_q].valid&&allocation_i[predicted_ahead_q].uop.pc==predicted_pc_q)
            else $fatal(1,"CPU11_PREDICTION_OWNER");
`endif
        end else predicted_ahead_q<=predicted_ahead_q-pop_count;
      end
      for(int p=0;p<2;p++)if(issue_i[p].valid&&issue_ready_i[p]&&issue_i[p].token==predicted_token_q)predicted_owner_q<=issue_i[p];
      if(accepted_control)begin
        predicted_actual_valid_q<=1;predicted_target_q<=accepted_control_target;
        predicted_next_q<=accepted_control_next;predicted_taken_q<=accepted_control_taken;
      end
      if(predictor_debug_o.pending&&!predictor_flush&&!invalidate_i)begin
        if(predictor_resolve)begin
`ifndef SYNTHESIS
          assert(retire_i[predicted_distance_q-1].pc==predicted_pc_q)else $fatal(1,"CPU11_PREDICTION_RETIRE");
`endif
        end else if(retire_count!=0)begin
`ifndef SYNTHESIS
          assert(predicted_distance_q>retire_count)else $fatal(1,"CPU11_PREDICTION_RESULT");
`endif
          predicted_distance_q<=predicted_distance_q-retire_count;
        end
      end
      if(predictor_flush||invalidate_i||predictor_resolve)begin
        predicted_token_q<=0;predicted_actual_valid_q<=0;predicted_distance_q<=0;predicted_owner_q<='0;
      end
      case(state_q)
        IDLE:if(need_fetch)begin
          request_q<='0;request_q.pc<=pc_q;request_q.address<=pc_q+(second?64'd2:64'd0);
          request_q.token<=next_token_q;request_q.epoch<=epoch_q;request_q.size<=3;
          next_token_q<=next_token_q+1;state_q<=SEND;
          if(second&&!half_pending_q)half_q<=shifted_word[15:0];
          half_pending_q<=second;
        end
        SEND:if(fetch_ready_i)state_q<=WAIT_RSP;
        WAIT_RSP:if(fetch_rsp_valid_i)begin
          state_q<=IDLE;
`ifndef SYNTHESIS
          assert(fetch_rsp_i.token==request_q.token&&fetch_rsp_i.epoch==request_q.epoch&&fetch_rsp_i.address==request_q.address)
            else $fatal(1,"CPU11_FETCH_RESPONSE_OWNER");
`endif
          if(request_q.epoch!=epoch_q||redirect_valid_i||invalidate_i)fetch_discards_o<=fetch_discards_o+1;
          else if(fetch_rsp_i.fault)begin
            fault_q<=1;fault_pc_q<=request_q.pc;fault_cause_q<=fetch_rsp_i.cause;fault_tval_q<=fetch_rsp_i.tval;
          end else begin
            logic[15:0] h;
            h=16'(fetch_rsp_i.word>>(int'(request_q.address[2:0])*8));fetches_o<=fetches_o+1;
`ifndef SYNTHESIS
            assert(!fetch_rsp_i.dropped)else $fatal(1,"CPU11_DEMAND_DROPPED");
`endif
            if(fetch_rsp_i.size==3)begin word_valid_q<=1;word_va_q<={request_q.address[63:3],3'b0};word_q<=fetch_rsp_i.word;end
            if(half_pending_q)begin special_valid_q<=1;special_pc_q<=request_q.pc;special_raw_q<={h,half_q};half_pending_q<=0;end
            else if(fetch_rsp_i.size==1)begin
              if(h[1:0]==3)begin half_q<=h;half_pending_q<=1;end
              else begin special_valid_q<=1;special_pc_q<=request_q.pc;special_raw_q<={16'b0,h};end
            end
          end
        end
        default:state_q<=IDLE;
      endcase
      if(redirect_valid_i||invalidate_i)begin
        pc_q<=redirect_valid_i?redirect_pc_i:latest_committed_pc;epoch_q<=epoch_q+1;count_q<=0;context_block_q<=0;
        word_valid_q<=0;special_valid_q<=0;half_pending_q<=0;fault_q<=0;context_flushes_o<=context_flushes_o+1;
        if(retire_i[0].trap||irq_drain_q)begin irq_drain_q<=0;interrupt_sent_q<=0;end
      end
`ifndef SYNTHESIS
      assert(count_q<=DEPTH)else $fatal(1,"CPU11_FETCH_QUEUE_RANGE");
      for(int k=1;k<WIDTH;k++)assert(!dispatch_ready_i[k]||dispatch_ready_i[k-1])else $fatal(1,"CPU11_DISPATCH_PREFIX");
      assert(next_token_q!=0&&epoch_q!=64'hffff_ffff_ffff_ffff)else $fatal(1,"CPU11_FETCH_LIFETIME_EXHAUSTED");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)fetch_valid_o&&!fetch_ready_i |=> fetch_valid_o&&$stable(fetch_req_o));
`endif
  logic unused_observations;
  assign unused_observations=^{wake_i,irq_cause_i,predictor_ready,predictor_recovery,predicted_owner_q,shifted_word,prediction};
endmodule
