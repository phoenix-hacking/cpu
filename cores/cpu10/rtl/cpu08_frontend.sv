`timescale 1ns/1ps
// Shared RV64 frontend, precise serial service and execution units. Scheduling
// and value storage live entirely in the stage-specific backend.
module cpu08_frontend #(
  parameter logic[63:0] RESET_PC=64'h8000_0000,
  parameter logic[63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,
  input logic[11:0] irq_i,input logic[63:0] time_i,
  input logic prediction_enable_i,gshare_i,
  output logic req_valid_o,input logic req_ready_i,output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,
  output cpu05_pkg::retire_t retire0_o,retire1_o,
  output cpu05_pkg::csr_state_t csr_state_o,output logic halted_o,
  output logic[1:0] dispatch_valid_o,input logic[1:0] dispatch_ready_i,
  output cpu08_pkg::uop_t dispatch_o[2],
  input cpu08_pkg::issue_t issue_i[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_o,
  output cpu08_pkg::result_t result_o[cpu08_pkg::FU_COUNT],
  input logic[cpu08_pkg::FU_COUNT-1:0] result_ready_i,
  input cpu05_pkg::retire_t retire0_i,retire1_i,
  input logic redirect_valid_i,input logic[63:0] redirect_pc_i,input logic empty_i,
  input logic[15:0] backend_occupancy_i,
  input cpu08_pkg::allocation_t allocation_i[2],
  output cpu07_pkg::predictor_debug_t predictor_debug_o,
  output logic[63:0] fetches_o,dispatch_pairs_o,fetch_discards_o,service_requests_o,context_flushes_o
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu07_pkg::*;
  typedef enum logic[2:0] {BUS_IDLE,BUS_XREQ,BUS_XWAIT,BUS_SEND,BUS_WAIT} bus_state_t;
  typedef enum logic[1:0] {ACCESS_FETCH,ACCESS_SECOND,ACCESS_DATA} access_t;
  bus_state_t bus_state_q;
  access_t access_q;
  uop_t fifo_q[4],candidate,decoded_candidate,retired_decode[2];
  logic[2:0] fifo_count_q;
  logic[63:0] fetch_pc_q,committed_pc_q,epoch_q,access_epoch_q,access_va_q,access_pc_q;
  logic[31:0] candidate_raw;
  logic candidate_valid,enqueue,fetch_second,need_fetch;
  logic[1:0] pop_count;
  logic context_block_q,sleep_q,irq_drain_q,interrupt_sent_q,interrupt_offer;
  logic word_valid_q,word_authorized_q,special_valid_q,half_pending_q;
  logic[63:0] word_va_q,word_data_q,special_pc_q;
  logic[31:0] special_raw_q;
  logic[15:0] half_q;
  logic fetch_fault_q;
  logic[63:0] fault_pc_q,fault_cause_q,fault_value_q;
  logic[63:0] shifted_word;
  logic recover;
  logic[63:0] recovery_pc;

  issue_t unit_owner[FU_COUNT-1];
  result_t unit_result[FU_COUNT-1];
  logic[FU_COUNT-2:0] unit_ready;
  issue_t serial_owner_q;
  result_t serial_result_q;
  logic serial_active_q,serial_csr_q,serial_csr_read_q,serial_csr_write_q;
  logic serial_mret_q,serial_sret_q,serial_sleep_q;
  logic[63:0] serial_csr_data_q,serial_pa_q;
  logic[2:0] serial_size_q,serial_f3_q;
  logic serial_fp_q;
  mem_req_t data_request_q,request_q;
  logic[15:0] next_id_q,active_id_q;
  logic outstanding_q;

  logic mmu_valid,mmu_ready,mmu_result,mmu_result_ready,mmu_fault,mmu_flush;
  logic[63:0] translated_pa,mmu_cause;
  logic mmu_memory_valid,mmu_memory_ready,mmu_response_ready;
  mem_req_t mmu_request;
  logic[1:0] effective_privilege;
  logic access_store,access_execute,pmp_allow,word_allow;
  logic[4:0] access_bytes;
  logic[63:0] tlb_hits,walks,restarts;

  logic csr_read,csr_write,csr_commit,csr_illegal,csr_fp_dirty;
  logic[11:0] csr_address;
  logic[63:0] csr_input,csr_value,csr_source,csr_write_value;
  logic[1:0] retire_count;
  logic[4:0] committed_flags;
  logic serial_retirement,mret,sret,irq_pending,wake;
  logic[63:0] trap_target,return_target,irq_cause;
  logic[31:0] serial_instruction;
  retire_t accepted0,accepted1;

  prediction_t prediction;
  logic predictor_lookup,predictor_accept,predictor_ready,predictor_resolve,predictor_flush,predictor_invalidate,predictor_recovery;
  logic[63:0] predicted_pc_q,predicted_backend_token_q,predicted_target_q,predicted_next_q;
  logic[31:0] predicted_instruction_q;
  logic predicted_taken_q,predicted_actual_valid_q;
  logic[2:0] predicted_dispatch_ahead_q;
  logic[16:0] predicted_retire_distance_q;
  control_kind_t predicted_kind;
  ras_action_t predicted_ras;
  logic accepted_control,accepted_control_taken;
  logic[63:0] accepted_control_token,accepted_control_target,accepted_control_next;

  function automatic logic[7:0] memory_mask(input logic[2:0] size,offset);
    case(size)
      0:return 8'h01<<offset;1:return 8'h03<<offset;2:return 8'h0f<<offset;default:return 8'hff;
    endcase
  endfunction
  function automatic logic[63:0] load_value(input logic[63:0] word,input logic[2:0] offset,kind);
    logic[63:0] value;
    value=word>>(int'(offset)*8);
    case(kind)
      0:return {{56{value[7]}},value[7:0]};1:return {{48{value[15]}},value[15:0]};
      2:return sext32(value[31:0]);3:return value;4:return {56'b0,value[7:0]};
      5:return {48'b0,value[15:0]};6:return {32'b0,value[31:0]};default:return 0;
    endcase
  endfunction
  function automatic logic[63:0] amo_value(input logic[63:0] old_word,operand,input logic[2:0] size,offset,input logic[4:0] op);
    logic[63:0] a,b,v;
    logic[31:0] aw,bw,vw;
    a=old_word>>(int'(offset)*8);b=operand>>(int'(offset)*8);aw=a[31:0];bw=b[31:0];v=0;vw=0;
    if(size==2)begin
      case(op)
        0:vw=aw+bw;1:vw=bw;4:vw=aw^bw;8:vw=aw|bw;12:vw=aw&bw;
        16:vw=$signed(aw)<$signed(bw)?aw:bw;20:vw=$signed(aw)>$signed(bw)?aw:bw;
        24:vw=aw<bw?aw:bw;28:vw=aw>bw?aw:bw;default:;
      endcase
      v={32'b0,vw};
    end else case(op)
      0:v=a+b;1:v=b;4:v=a^b;8:v=a|b;12:v=a&b;
      16:v=$signed(a)<$signed(b)?a:b;20:v=$signed(a)>$signed(b)?a:b;
      24:v=a<b?a:b;28:v=a>b?a:b;default:;
    endcase
    return v<<(int'(offset)*8);
  endfunction
  function automatic logic branch_taken(input issue_t owner);
    logic[63:0] a,b;
    logic unused_owner;
    unused_owner=^owner;
    a=owner.operand[0];b=owner.operand[1];
    if(owner.uop.insn[6:0]!=7'h63)return 1;
    case(owner.uop.insn[14:12])
      0:return a==b;1:return a!=b;4:return $signed(a)<$signed(b);5:return $signed(a)>=$signed(b);
      6:return a<b;7:return a>=b;default:return 0;
    endcase
  endfunction
  function automatic logic[63:0] branch_target(input issue_t owner,input result_t result_value);
    logic[31:0] insn;
    logic unused_fields;
    unused_fields=^{owner,result_value,insn};
    insn=owner.uop.insn;
    if(insn[6:0]==7'h63)return owner.uop.pc+{{51{insn[31]}},insn[31],insn[7],insn[30:25],insn[11:8],1'b0};
    return result_value.next_pc;
  endfunction

  cpu08_decode candidate_decoder(.raw_i(candidate_raw),.pc_i(fetch_pc_q),.csr_i(csr_state_o),.uop_o(decoded_candidate));
  cpu08_decode retired_decoder0(.raw_i(retire0_i.insn),.pc_i(retire0_i.pc),.csr_i(csr_state_o),.uop_o(retired_decode[0]));
  cpu08_decode retired_decoder1(.raw_i(retire1_i.insn),.pc_i(retire1_i.pc),.csr_i(csr_state_o),.uop_o(retired_decode[1]));
  cpu08_execute_units execution(.clk_i,.rst_ni,.issue_i,.ready_o(unit_ready),.result_o(unit_result),
    .result_ready_i(result_ready_i[FU_COUNT-2:0]),.owner_o(unit_owner));
  for(genvar u=0;u<FU_COUNT-1;u++)begin: unit_routing
    assign result_o[u]=unit_result[u];
    assign issue_ready_o[u]=unit_ready[u];
  end
  assign result_o[FU_SERIAL]=serial_result_q;
  assign issue_ready_o[FU_SERIAL]=(bus_state_q==BUS_IDLE)&&!serial_active_q;

  always_comb begin
    accepted0=retire0_i;accepted1=retire1_i;
    if(retire0_i.valid&&retire0_i.trap)accepted0.next_pc=trap_target;
    serial_retirement=retire0_i.valid&&!retire0_i.trap&&serial_active_q&&
      retire0_i.pc==serial_owner_q.uop.pc&&retire0_i.insn==serial_owner_q.uop.raw;
    mret=serial_retirement&&serial_mret_q;sret=serial_retirement&&serial_sret_q;
    retire_count={1'b0,retire0_i.valid&&!retire0_i.trap}+{1'b0,retire1_i.valid&&!retire1_i.trap};
    committed_flags=(retire0_i.valid&&!retire0_i.trap?retire0_i.fflags:5'b0)|
      (retire1_i.valid&&!retire1_i.trap?retire1_i.fflags:5'b0);
    csr_fp_dirty=(retire0_i.valid&&!retire0_i.trap&&retired_decode[0].fp_dirty)||
      (retire1_i.valid&&!retire1_i.trap&&retired_decode[1].fp_dirty);
    csr_commit=serial_retirement&&serial_csr_q;
    serial_instruction=serial_active_q?serial_owner_q.uop.insn:issue_i[FU_SERIAL].uop.insn;
    csr_address=serial_instruction[31:20];
    csr_read=0;csr_write=0;
    if(serial_active_q&&serial_csr_q)begin csr_read=serial_csr_read_q;csr_write=serial_csr_write_q;end
    else if(issue_i[FU_SERIAL].valid&&issue_i[FU_SERIAL].uop.insn[6:0]==7'h73&&
        issue_i[FU_SERIAL].uop.insn[14:12]!=0&&issue_i[FU_SERIAL].uop.insn[14:12]!=4)begin
      csr_read=(serial_instruction[13:12]!=1)||(serial_instruction[11:7]!=0);
      csr_write=(serial_instruction[13:12]==1)||(serial_instruction[19:15]!=0);
    end
    csr_source=serial_instruction[14]?{59'b0,serial_instruction[19:15]}:issue_i[FU_SERIAL].operand[0];
    case(serial_instruction[13:12])
      1:csr_write_value=csr_source;2:csr_write_value=csr_value|csr_source;
      3:csr_write_value=csr_value&~csr_source;default:csr_write_value=0;
    endcase
    csr_input=serial_active_q?serial_csr_data_q:csr_write_value;
    mmu_flush=(retire0_i.valid&&retire0_i.trap)||(serial_retirement&&serial_owner_q.uop.serializing);
    recover=redirect_valid_i||(retire0_i.valid&&retire0_i.trap);
    recovery_pc=retire0_i.valid&&retire0_i.trap?trap_target:redirect_pc_i;
    reservation_clear_o=!rst_ni||mmu_flush;
    halted_o=sleep_q;
  end
  cpu05_csr #(.HART_ID(HART_ID)) csr(.clk_i,.rst_ni,.irq_i,.time_i,.addr_i(csr_address),
    .read_i(csr_read),.write_i(csr_write),.commit_i(csr_commit),.wdata_i(csr_input),
    // Retirement can be many cycles after issue. Only the retained operand
    // belongs to the committing CSR. Immediate forms have a five-bit source.
    .write_op_i(serial_owner_q.uop.insn[13:12]),
    .write_source_seip_i(!serial_owner_q.uop.insn[14] && serial_owner_q.operand[0][9]),
    .rdata_o(csr_value),.illegal_o(csr_illegal),
    .retire_count_i(retire_count),.fp_dirty_i(csr_fp_dirty),.fp_flags_i(committed_flags),
    .trap_i(retire0_i.valid&&retire0_i.trap),.trap_interrupt_i(retire0_i.interrupt_taken),
    .trap_pc_i(retire0_i.pc),.trap_cause_i({1'b0,retire0_i.cause[62:0]}),.trap_value_i(retire0_i.tval),
    .mret_i(mret),.sret_i(sret),.trap_target_o(trap_target),.return_target_o(return_target),
    .interrupt_pending_o(irq_pending),.wake_o(wake),.interrupt_cause_o(irq_cause),.state_o(csr_state_o));

  always_comb begin
    shifted_word=word_data_q>>(int'(fetch_pc_q[2:0])*8);
    candidate_raw=0;candidate_valid=0;fetch_second=half_pending_q;need_fetch=0;
    if(special_valid_q&&special_pc_q==fetch_pc_q)begin candidate_raw=special_raw_q;candidate_valid=1;end
    else if(word_valid_q&&word_va_q=={fetch_pc_q[63:3],3'b0})begin
      candidate_raw=shifted_word[1:0]==3?shifted_word[31:0]:{16'b0,shifted_word[15:0]};
      if(shifted_word[1:0]!=3||fetch_pc_q[2:0]!=6)candidate_valid=1;
      else fetch_second=1;
    end
    candidate=decoded_candidate;
    if(fetch_fault_q||fetch_pc_q[0])begin
      candidate='0;candidate.pc=fetch_fault_q?fault_pc_q:fetch_pc_q;candidate.raw=0;candidate.length=0;
      candidate.privilege=csr_state_o.privilege;candidate.kind=OP_SERIAL;candidate.serializing=1;candidate.fault=1;
      candidate.cause=fetch_fault_q?fault_cause_q:64'd0;candidate.tval=fetch_fault_q?fault_value_q:fetch_pc_q;
      candidate.predicted_pc=candidate.pc;candidate_valid=1;
    end
    if(prediction.valid&&candidate.kind==OP_CONTROL&&!candidate.fault)candidate.predicted_pc=prediction.next_pc;
    interrupt_offer=irq_drain_q&&empty_i&&!interrupt_sent_q&&irq_pending;
    dispatch_valid_o=0;dispatch_o[0]=fifo_q[0];dispatch_o[1]=fifo_q[1];
    if(!sleep_q&&!irq_pending&&!irq_drain_q&&fifo_count_q!=0&&
        (fifo_count_q>=2||fifo_q[0].serializing||fifo_q[0].fault||fifo_q[0].kind==OP_CONTROL))begin
      dispatch_valid_o[0]=1;
      dispatch_valid_o[1]=fifo_count_q>=2&&!fifo_q[0].serializing&&!fifo_q[0].fault;
    end
    if(interrupt_offer)begin
      dispatch_valid_o=2'b01;dispatch_o[0]='0;dispatch_o[0].pc=committed_pc_q;
      dispatch_o[0].predicted_pc=committed_pc_q;dispatch_o[0].privilege=csr_state_o.privilege;
      dispatch_o[0].kind=OP_SERIAL;dispatch_o[0].fault=1;dispatch_o[0].serializing=1;
      dispatch_o[0].interrupt_taken=1;dispatch_o[0].cause={1'b1,irq_cause[62:0]};
    end
    pop_count=0;
    if(!interrupt_offer&&dispatch_valid_o[0]&&dispatch_ready_i[0])begin
      pop_count=1;if(dispatch_valid_o[1]&&dispatch_ready_i[1])pop_count=2;
    end
    enqueue=candidate_valid&&!recover&&!context_block_q&&!sleep_q&&!irq_pending&&!irq_drain_q&&
      (int'(fifo_count_q)-int'(pop_count)<4);
    need_fetch=!candidate_valid&&!context_block_q&&!sleep_q&&!irq_pending&&!irq_drain_q&&!recover&&
      (int'(fifo_count_q)-int'(pop_count)<4);
  end

  always_comb begin
    accepted_control=0;accepted_control_token=0;accepted_control_target=0;accepted_control_next=0;accepted_control_taken=0;
    for(int k=0;k<2;k++)if(unit_result[k].valid&&result_ready_i[k]&&!unit_result[k].fault&&unit_owner[k].uop.kind==OP_CONTROL)begin
      accepted_control=1;accepted_control_token=unit_result[k].token;
      accepted_control_target=branch_target(unit_owner[k],unit_result[k]);
      accepted_control_next=unit_result[k].next_pc;accepted_control_taken=branch_taken(unit_owner[k]);
    end
    predictor_lookup=prediction_enable_i&&candidate_valid&&!fetch_fault_q&&!fetch_pc_q[0]&&!decoded_candidate.fault&&decoded_candidate.kind==OP_CONTROL&&
      !recover&&!context_block_q&&!sleep_q&&!irq_pending&&!irq_drain_q;
    predictor_accept=predictor_lookup&&enqueue&&prediction.valid;
    predictor_invalidate=mmu_flush;
    predictor_flush=!predictor_invalidate&&predictor_debug_o.pending&&
      ((recover&&(predicted_backend_token_q==0||!accepted_control||accepted_control_token<predicted_backend_token_q))||
       (irq_pending&&!irq_drain_q&&predicted_backend_token_q==0));
    predictor_resolve=predictor_debug_o.pending&&!predictor_invalidate&&!predictor_flush&&predicted_actual_valid_q&&
      ((predicted_retire_distance_q==1&&retire0_i.valid&&!retire0_i.trap)||
       (predicted_retire_distance_q==2&&retire1_i.valid&&!retire1_i.trap));
    predicted_kind=predicted_instruction_q[6:0]==7'h63 ?CF_BRANCH:CF_JUMP;
    predicted_ras=ras_hint(predicted_instruction_q);
  end
  cpu07_predictor predictor(.clk_i,.rst_ni,.gshare_i,.flush_i(predictor_flush),.invalidate_i(predictor_invalidate),
    .lookup_valid_i(predictor_lookup),.lookup_accept_i(predictor_accept),.lookup_pc_i(fetch_pc_q),
    .lookup_fallthrough_i(fetch_pc_q+64'(decoded_candidate.length)),.lookup_ready_o(predictor_ready),.prediction_o(prediction),
    .resolve_valid_i(predictor_resolve),.resolve_token_i(predictor_debug_o.pending_token),.resolve_kind_i(predicted_kind),
    .resolve_ras_action_i(predicted_ras),.resolve_taken_i(predicted_taken_q),.resolve_target_i(predicted_target_q),
    .resolve_next_pc_i(predicted_next_q),.recovery_o(predictor_recovery),.debug_o(predictor_debug_o));

  always_comb begin
    mmu_valid=bus_state_q==BUS_XREQ;mmu_result_ready=bus_state_q==BUS_XWAIT;
    access_execute=access_q!=ACCESS_DATA;
    access_store=access_q==ACCESS_DATA&&(data_request_q.kind==MEM_WRITE||data_request_q.kind==MEM_SC||data_request_q.kind==MEM_AMO);
    effective_privilege=csr_state_o.privilege;
    if(access_q==ACCESS_DATA&&csr_state_o.privilege==PRIV_M&&csr_state_o.mstatus[17])effective_privilege=csr_state_o.mstatus[12:11];
    access_bytes=access_q==ACCESS_DATA?(5'd1<<data_request_q.size):5'd2;
    req_valid_o=mmu_memory_valid||bus_state_q==BUS_SEND;
    req_o=mmu_memory_valid?mmu_request:request_q;req_o.id=next_id_q;
    mmu_memory_ready=req_ready_i&&mmu_memory_valid;
    rsp_ready_o=mmu_response_ready||bus_state_q==BUS_WAIT;
  end
  cpu05_mmu mmu(.clk_i,.rst_ni,.valid_i(mmu_valid),.ready_o(mmu_ready),.va_i(access_va_q),
    .store_i(access_store),.execute_i(access_execute),.privilege_i(effective_privilege),.csr_i(csr_state_o),.sfence_i(mmu_flush),
    .valid_o(mmu_result),.ready_i(mmu_result_ready),.pa_o(translated_pa),.fault_o(mmu_fault),.cause_o(mmu_cause),
    .mem_valid_o(mmu_memory_valid),.mem_ready_i(mmu_memory_ready),.mem_req_o(mmu_request),
    .mem_valid_i(rsp_valid_i),.mem_ready_o(mmu_response_ready),.mem_rsp_i(rsp_i),
    .hits_o(tlb_hits),.walks_o(walks),.restarts_o(restarts));
  cpu05_pmp protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),.privilege_i(effective_privilege),
    .address_i(translated_pa),.bytes_i(access_bytes),.write_i(access_store),.execute_i(access_execute),.allow_o(pmp_allow));
  cpu05_pmp word_protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),.privilege_i(effective_privilege),
    .address_i({translated_pa[63:3],3'b0}),.bytes_i(5'd8),.write_i(1'b0),.execute_i(1'b1),.allow_o(word_allow));

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      bus_state_q<=BUS_IDLE;access_q<=ACCESS_FETCH;fifo_count_q<=0;
      for(int k=0;k<4;k++)fifo_q[k]<='0;
      fetch_pc_q<=RESET_PC;committed_pc_q<=RESET_PC;epoch_q<=0;access_epoch_q<=0;access_va_q<=0;access_pc_q<=0;
      context_block_q<=0;sleep_q<=0;irq_drain_q<=0;interrupt_sent_q<=0;
      word_valid_q<=0;word_authorized_q<=0;word_va_q<=0;word_data_q<=0;
      special_valid_q<=0;special_pc_q<=0;special_raw_q<=0;half_pending_q<=0;half_q<=0;
      fetch_fault_q<=0;fault_pc_q<=0;fault_cause_q<=0;fault_value_q<=0;
      serial_owner_q<='0;serial_result_q<='0;serial_active_q<=0;serial_csr_q<=0;
      serial_csr_read_q<=0;serial_csr_write_q<=0;serial_csr_data_q<=0;
      serial_mret_q<=0;serial_sret_q<=0;serial_sleep_q<=0;serial_pa_q<=0;serial_size_q<=0;serial_f3_q<=0;serial_fp_q<=0;
      data_request_q<='0;request_q<='0;next_id_q<=0;active_id_q<=0;outstanding_q<=0;
      retire0_o<='0;retire1_o<='0;fetches_o<=0;dispatch_pairs_o<=0;fetch_discards_o<=0;service_requests_o<=0;context_flushes_o<=0;
      predicted_pc_q<=0;predicted_backend_token_q<=0;predicted_instruction_q<=0;
      predicted_target_q<=0;predicted_next_q<=0;predicted_taken_q<=0;predicted_actual_valid_q<=0;
      predicted_dispatch_ahead_q<=0;predicted_retire_distance_q<=0;
    end else begin
      retire0_o<=accepted0;retire1_o<=accepted1;
      if(retire1_i.valid)committed_pc_q<=accepted1.next_pc;
      else if(retire0_i.valid)committed_pc_q<=accepted0.next_pc;
      if(req_valid_o&&req_ready_i)begin active_id_q<=next_id_q;next_id_q<=next_id_q+1'b1;outstanding_q<=1;end
      if(rsp_valid_i&&rsp_ready_o)begin
`ifndef SYNTHESIS
        assert(outstanding_q&&rsp_i.id==active_id_q)else $fatal(1,"CPU08_RESPONSE_OWNER");
`endif
        outstanding_q<=0;
      end
      if(serial_result_q.valid&&result_ready_i[FU_SERIAL])serial_result_q.valid<=0;
      if(serial_retirement||(retire0_i.valid&&retire0_i.trap))begin
        serial_active_q<=0;serial_csr_q<=0;
        if(serial_retirement&&serial_sleep_q)sleep_q<=1;
      end
      if(sleep_q&&wake)sleep_q<=0;

      if(pop_count!=0)begin
        for(int k=0;k<4;k++)if(k+int'(pop_count)<4)fifo_q[k]<=fifo_q[k+int'(pop_count)];
        if(pop_count==2)dispatch_pairs_o<=dispatch_pairs_o+1;
      end
      fifo_count_q<=fifo_count_q-{1'b0,pop_count}+3'(enqueue);
      if(enqueue)begin
        fifo_q[int'(fifo_count_q)-int'(pop_count)]<=candidate;
        fetch_pc_q<=candidate.predicted_pc;
        if(special_valid_q&&special_pc_q==fetch_pc_q)special_valid_q<=0;
        if(candidate.serializing||candidate.fault)context_block_q<=1;
        if(fetch_fault_q)fetch_fault_q<=0;
      end
      if(irq_pending&&!irq_drain_q)begin
        irq_drain_q<=1;fifo_count_q<=0;context_block_q<=0;
      end
      if(interrupt_offer&&dispatch_valid_o[0]&&dispatch_ready_i[0])interrupt_sent_q<=1;
      if(irq_drain_q&&empty_i&&!irq_pending&&!interrupt_sent_q)begin
        irq_drain_q<=0;fetch_pc_q<=committed_pc_q;epoch_q<=epoch_q+1;
        word_valid_q<=0;special_valid_q<=0;half_pending_q<=0;fetch_fault_q<=0;
      end

      if(predictor_accept)begin
        predicted_pc_q<=fetch_pc_q;predicted_instruction_q<=candidate.insn;predicted_backend_token_q<=0;
        predicted_actual_valid_q<=0;
        // Position, rather than PC equality, distinguishes concurrent loop
        // iterations. Dispatch transfers older FIFO entries into the backend;
        // only accepted retirement reduces the total number ahead of us.
        predicted_dispatch_ahead_q<=fifo_count_q-{1'b0,pop_count};
        predicted_retire_distance_q<={1'b0,backend_occupancy_i}+17'(fifo_count_q)-17'(retire_count)+17'd1;
      end
      if(predictor_debug_o.pending&&predicted_backend_token_q==0&&pop_count!=0)begin
        if(predicted_dispatch_ahead_q<3'(pop_count))begin
          predicted_backend_token_q<=allocation_i[predicted_dispatch_ahead_q[0]].token;
`ifndef SYNTHESIS
          assert(allocation_i[predicted_dispatch_ahead_q[0]].valid&&
            allocation_i[predicted_dispatch_ahead_q[0]].uop.pc==predicted_pc_q)
            else $fatal(1,"CPU08_PREDICTION_DISPATCH_OWNER");
`endif
        end else predicted_dispatch_ahead_q<=predicted_dispatch_ahead_q-3'(pop_count);
      end
      if(accepted_control&&accepted_control_token==predicted_backend_token_q)begin
        predicted_target_q<=accepted_control_target;predicted_next_q<=accepted_control_next;predicted_taken_q<=accepted_control_taken;
        predicted_actual_valid_q<=1;
      end
      if(predictor_debug_o.pending&&!predictor_flush&&!predictor_invalidate)begin
        if(predictor_resolve)begin
`ifndef SYNTHESIS
          assert((predicted_retire_distance_q==1?retire0_i.pc:retire1_i.pc)==predicted_pc_q)
            else $fatal(1,"CPU08_PREDICTION_RETIRE_OWNER");
`endif
        end else begin
`ifndef SYNTHESIS
          assert(predicted_retire_distance_q>17'(retire_count))else $fatal(1,"CPU08_PREDICTION_RESULT_MISSING");
`endif
          predicted_retire_distance_q<=predicted_retire_distance_q-17'(retire_count);
        end
      end
      if(predictor_flush||predictor_invalidate||predictor_resolve)begin
        predicted_backend_token_q<=0;predicted_actual_valid_q<=0;predicted_retire_distance_q<=0;
      end

      case(bus_state_q)
        BUS_IDLE:begin
          if(issue_i[FU_SERIAL].valid&&issue_ready_o[FU_SERIAL])begin
            logic[31:0] insn;
            logic[63:0] address,operand;
            logic[2:0] size;
            logic writing,fp_access,atomic_access,legal_access;
            insn=issue_i[FU_SERIAL].uop.insn;
            serial_owner_q<=issue_i[FU_SERIAL];serial_active_q<=1;service_requests_o<=service_requests_o+1;
            serial_csr_q<=0;serial_csr_read_q<=0;serial_csr_write_q<=0;serial_mret_q<=0;serial_sret_q<=0;serial_sleep_q<=0;
            serial_result_q<='0;serial_result_q.token<=issue_i[FU_SERIAL].token;
            serial_result_q.next_pc<=issue_i[FU_SERIAL].uop.pc+64'(issue_i[FU_SERIAL].uop.length);
            if(insn[6:0] inside {7'h03,7'h23,7'h07,7'h27,7'h2f})begin
              writing=insn[6:0]==7'h23||insn[6:0]==7'h27;
              fp_access=insn[6:0]==7'h07||insn[6:0]==7'h27;atomic_access=insn[6:0]==7'h2f;
              address=issue_i[FU_SERIAL].operand[0]+(writing?{{52{insn[31]}},insn[31:25],insn[11:7]}:{{52{insn[31]}},insn[31:20]});
              if(atomic_access)address=issue_i[FU_SERIAL].operand[0];
              operand=issue_i[FU_SERIAL].operand[1];size={1'b0,insn[13:12]};
              legal_access=writing?insn[14:12]<=3:insn[14:12]<=6;
              if(fp_access)legal_access=(insn[14:12]==2||insn[14:12]==3)&&csr_state_o.mstatus[14:13]!=0;
              if(atomic_access)begin
                size=insn[14:12];legal_access=size==2||size==3;
                case(insn[31:27])
                  0,1,3,4,8,12,16,20,24,28:;
                  2:legal_access=legal_access&&insn[24:20]==0;default:legal_access=0;
                endcase
                writing=insn[31:27]!=2;
              end
              if(!legal_access)begin
                serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=2;serial_result_q.tval<={32'b0,issue_i[FU_SERIAL].uop.raw};
              end else if((address&((64'd1<<size)-1))!=0)begin
                serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=writing?64'd6:64'd4;serial_result_q.tval<=address;
              end else begin
                serial_size_q<=size;serial_f3_q<=insn[14:12];serial_fp_q<=fp_access;
                data_request_q<='0;data_request_q.addr<=address;data_request_q.size<=size;
                data_request_q.wdata<=operand<<(int'(address[2:0])*8);
                data_request_q.wstrb<=writing?memory_mask(size,address[2:0]):8'b0;
                data_request_q.kind<=atomic_access?(insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO)):(writing?MEM_WRITE:MEM_READ);
                data_request_q.amo<=atomic_access?insn[31:27]:5'b0;
                access_q<=ACCESS_DATA;access_va_q<=address;access_pc_q<=issue_i[FU_SERIAL].uop.pc;
                access_epoch_q<=epoch_q;bus_state_q<=BUS_XREQ;
              end
            end else begin
              serial_result_q.valid<=1;serial_result_q.serial_flush<=1;
              if(insn[6:0]==7'h0f&&(insn[14:12]==0||insn[14:12]==1))begin end
              else if(insn[6:0]==7'h73&&insn[14:12]!=0&&insn[14:12]!=4)begin
                if(csr_illegal)begin serial_result_q.fault<=1;serial_result_q.cause<=2;serial_result_q.tval<={32'b0,issue_i[FU_SERIAL].uop.raw};end
                else begin
                  serial_csr_q<=1;serial_csr_read_q<=csr_read;serial_csr_write_q<=csr_write;
                  serial_csr_data_q<=csr_write_value;serial_result_q.value<=csr_value;
                end
              end else if(insn==32'h00000073)begin
                serial_result_q.fault<=1;serial_result_q.cause<=csr_state_o.privilege==PRIV_M?64'd11:(csr_state_o.privilege==PRIV_S?64'd9:64'd8);
              end else if(insn==32'h00100073)begin
                serial_result_q.fault<=1;serial_result_q.cause<=3;serial_result_q.tval<=issue_i[FU_SERIAL].uop.pc;
              end else if(insn==32'h30200073&&csr_state_o.privilege==PRIV_M)begin
                serial_mret_q<=1;serial_result_q.next_pc<=csr_state_o.mepc;
              end else if(insn==32'h10200073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[22]))begin
                serial_sret_q<=1;serial_result_q.next_pc<=csr_state_o.sepc;
              end else if(insn==32'h10500073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[21]))begin
                serial_sleep_q<=1;
              end else if((insn&32'hfe007fff)==32'h12000073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[20]))begin end
              else begin serial_result_q.fault<=1;serial_result_q.cause<=2;serial_result_q.tval<={32'b0,issue_i[FU_SERIAL].uop.raw};end
            end
          end else if(need_fetch)begin
            access_q<=fetch_second?ACCESS_SECOND:ACCESS_FETCH;
            access_va_q<=fetch_pc_q+(fetch_second?64'd2:64'd0);access_pc_q<=fetch_pc_q;access_epoch_q<=epoch_q;
            if(fetch_second&&!half_pending_q)half_q<=shifted_word[15:0];
            bus_state_q<=BUS_XREQ;
          end
        end
        BUS_XREQ:if(mmu_ready)bus_state_q<=BUS_XWAIT;
        BUS_XWAIT:if(mmu_result)begin
          if(access_q!=ACCESS_DATA&&(access_epoch_q!=epoch_q||recover))begin
            bus_state_q<=BUS_IDLE;fetch_discards_o<=fetch_discards_o+1;
          end else if(mmu_fault||!pmp_allow)begin
            bus_state_q<=BUS_IDLE;
            if(access_q==ACCESS_DATA)begin
              serial_result_q.valid<=1;serial_result_q.fault<=1;
              serial_result_q.cause<=mmu_fault?mmu_cause:(access_store?64'd7:64'd5);serial_result_q.tval<=access_va_q;
            end else begin
              fetch_fault_q<=1;fault_pc_q<=access_pc_q;fault_cause_q<=mmu_fault?mmu_cause:64'd1;fault_value_q<=access_va_q;
            end
          end else begin
            request_q<='0;request_q.kind<=MEM_READ;
            if(access_q==ACCESS_DATA)begin request_q<=data_request_q;request_q.addr<=translated_pa;serial_pa_q<=translated_pa;end
            else begin
              request_q.instruction<=1;request_q.addr<=word_allow?{translated_pa[63:3],3'b0}:translated_pa;
              request_q.size<=word_allow?3'd3:3'd1;word_authorized_q<=word_allow;
            end
            bus_state_q<=BUS_SEND;
          end
        end
        BUS_SEND:if(req_ready_i)bus_state_q<=BUS_WAIT;
        BUS_WAIT:if(rsp_valid_i)begin
          logic[15:0] halfword;
          halfword=16'(rsp_i.rdata>>(int'(access_va_q[2:0])*8));
          bus_state_q<=BUS_IDLE;
          if(access_q!=ACCESS_DATA&&(access_epoch_q!=epoch_q||recover))fetch_discards_o<=fetch_discards_o+1;
          else if(rsp_i.error)begin
            if(access_q==ACCESS_DATA)begin
              serial_result_q.valid<=1;serial_result_q.fault<=1;
              serial_result_q.cause<=data_request_q.kind==MEM_READ||data_request_q.kind==MEM_LR?64'd5:64'd7;
              serial_result_q.tval<=access_va_q;
            end else begin fetch_fault_q<=1;fault_pc_q<=access_pc_q;fault_cause_q<=1;fault_value_q<=access_va_q;end
          end else if(access_q==ACCESS_DATA)begin
            serial_result_q.valid<=1;serial_result_q.mem_valid<=1;serial_result_q.mem_addr<=serial_pa_q;
            serial_result_q.mem_mask<=memory_mask(serial_size_q,serial_pa_q[2:0]);
            serial_result_q.mem_rdata<=(data_request_q.kind==MEM_READ||data_request_q.kind==MEM_LR||data_request_q.kind==MEM_AMO)?rsp_i.rdata:64'b0;
            serial_result_q.mem_wdata<=data_request_q.wdata;
            serial_result_q.mem_write<=data_request_q.kind==MEM_WRITE||data_request_q.kind==MEM_AMO||(data_request_q.kind==MEM_SC&&rsp_i.sc_success);
            if(data_request_q.kind==MEM_SC)begin
              serial_result_q.value<=rsp_i.sc_success?0:1;if(!rsp_i.sc_success)serial_result_q.mem_mask<=0;
            end else if(data_request_q.kind==MEM_LR||data_request_q.kind==MEM_AMO)begin
              serial_result_q.value<=load_value(rsp_i.rdata,serial_pa_q[2:0],serial_f3_q);
              if(data_request_q.kind==MEM_AMO)serial_result_q.mem_wdata<=amo_value(rsp_i.rdata,data_request_q.wdata,serial_size_q,serial_pa_q[2:0],data_request_q.amo);
            end else if(data_request_q.kind==MEM_READ)begin
              if(serial_fp_q)serial_result_q.value<=serial_f3_q==2?{32'hffff_ffff,32'(rsp_i.rdata>>(int'(serial_pa_q[2:0])*8))}:rsp_i.rdata;
              else serial_result_q.value<=load_value(rsp_i.rdata,serial_pa_q[2:0],serial_f3_q);
            end
          end else begin
            fetches_o<=fetches_o+1;
            if(word_authorized_q)begin word_valid_q<=1;word_va_q<={access_va_q[63:3],3'b0};word_data_q<=rsp_i.rdata;end
            if(access_q==ACCESS_SECOND)begin
              special_valid_q<=1;special_pc_q<=access_pc_q;special_raw_q<={halfword,half_q};half_pending_q<=0;
            end else if(!word_authorized_q)begin
              if(halfword[1:0]==3)begin half_q<=halfword;half_pending_q<=1;end
              else begin special_valid_q<=1;special_pc_q<=access_pc_q;special_raw_q<={16'b0,halfword};end
            end
          end
        end
        default:bus_state_q<=BUS_IDLE;
      endcase

      // Recovery never withdraws an accepted/held external transaction. The
      // epoch prevents that transaction from installing a new fetch word.
      if(recover)begin
        fetch_pc_q<=recovery_pc;epoch_q<=epoch_q+1;fifo_count_q<=0;
        context_block_q<=0;word_valid_q<=0;special_valid_q<=0;half_pending_q<=0;fetch_fault_q<=0;
        context_flushes_o<=context_flushes_o+1;
        if(retire0_i.valid&&retire0_i.trap)begin irq_drain_q<=0;interrupt_sent_q<=0;sleep_q<=0;end
      end
`ifndef SYNTHESIS
      assert(fifo_count_q<=4)else $fatal(1,"CPU08_FETCH_QUEUE_RANGE");
      assert(!dispatch_ready_i[1]||dispatch_ready_i[0])else $fatal(1,"CPU08_DISPATCH_PREFIX");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni) req_valid_o&&!req_ready_i |=> req_valid_o&&$stable(req_o));
  assert property(@(posedge clk_i) disable iff(!rst_ni) serial_result_q.valid&&!result_ready_i[FU_SERIAL] |=> serial_result_q.valid&&$stable(serial_result_q));
`endif
  logic unused_observations;
  assign unused_observations=^{return_target,tlb_hits,walks,restarts,predictor_ready,predictor_recovery,shifted_word,serial_owner_q,irq_cause,serial_instruction,prediction};
endmodule
