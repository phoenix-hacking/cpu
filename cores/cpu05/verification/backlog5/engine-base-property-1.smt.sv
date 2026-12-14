`timescale 1ns/1ps
// Serialized RV64 architectural engine. CPU7 supplies optional pairing and
// next-group prediction; CPU5 ties those hooks off. A pair writes two distinct
// GPRs and emits two ordered retirements on the same clock edge.
module cpu05_engine #(
  parameter logic [63:0] RESET_PC=0,
  parameter logic [63:0] HART_ID=0
)(
  input logic clk_i,rst_ni,
  input logic [11:0] irq_i,
  input logic [63:0] time_i,
  output logic req_valid_o,input logic req_ready_i,
  output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,
  input cpu05_pkg::mem_rsp_t rsp_i,
  output logic reservation_clear_o,
  output cpu05_pkg::retire_t retire0_o,retire1_o,
  output cpu05_pkg::csr_state_t csr_state_o,
  output logic halted_o,
  output logic [1:0] candidate_valid_o,
  output logic [1:0][63:0] candidate_pc_o,
  output logic [1:0][31:0] candidate_insn_o,
  output logic [1:0][2:0] candidate_len_o,
  input logic pair_allow_i,
  input logic pred_valid_i,
  input logic [63:0] pred_pc_i,
  output logic pred_accept_o,pred_cancel_o,
  output logic resolve_valid_o,
  output logic [63:0] resolve_pc_o,resolve_next_pc_o,resolve_target_o,
  output logic resolve_taken_o,
  output logic [31:0] resolve_insn_o,
  output logic [2:0] resolve_len_o,
  output logic resolve_trap_o,
  output logic[31:0] proof_bad,proof_witness,
  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5
);
  import cpu05_pkg::*;
  typedef enum logic[3:0] {BOUNDARY,XREQ,XWAIT,SEND,WAIT_RSP,DECODE,EXECUTE,COMMIT,TRAP,SLEEP} state_t;
  typedef enum logic[1:0] {FETCH0,FETCH2,DATA,PREFETCH} access_t;
  state_t state;
  access_t access_kind;
  logic[63:0] x[32],f[32],pc,order_q;
  logic[31:0] raw0_q,raw1_q,insn0,insn1;
  logic[2:0] len0,len1;
  logic illegal_c0,illegal_c1,slot1_q,pair_q;
  logic[63:0] a0,b0,a1,b1,result0,result1,next0,next1,target0,target1;
  logic alu_legal0,alu_legal1,simple0,simple1,write0,write1,control0,control1,taken0,taken1;
  logic[63:0] fp_result;
  logic[4:0] fp_flags;
  logic fp_to_int,fp_illegal;
  logic[63:0] xlate_va,xlate_pa;
  logic xlate_valid,xlate_ready,xlate_result,xlate_accept,xlate_fault;
  logic[63:0] xlate_cause;
  logic[1:0] access_privilege;
  logic is_store,is_execute;
  logic[4:0] access_bytes;
  logic pmp_allow,word_allow;
  logic mmu_mem_valid,mmu_mem_ready,mmu_rsp_ready;
  mem_req_t mmu_req,request_q,data_request;
  logic[15:0] next_id,active_id;
  logic outstanding;
  logic word_valid,word_full,word_second,word_authorized;
  logic[63:0] word_va,word_pa,word_data;
  logic spec_valid;
  logic[63:0] spec_va,spec_pa,spec_data;
  logic pred_inflight;
  logic[63:0] prediction_q;
  logic[15:0] shifted_word;
  logic[63:0] shifted_second;
  logic[3:0] offset0,offset1;
  logic[63:0] saved_mem_va,saved_mem_pa;
  logic[2:0] saved_f3;
  logic mem_is_fp;
  logic[63:0] trap_cause_q,trap_value_q;
  logic trap_interrupt_q;
  retire_t event0,event1;
  logic csr_read,csr_write,csr_commit,csr_illegal,csr_flag;
  logic[63:0] csr_value,csr_source,csr_wdata,csr_wdata_q,csr_input;
  logic[1:0] retire_count;
  logic fp_dirty_q,return_m_q,return_s_q,flush_q,sleep_q;
  logic mmu_flush;
  logic[63:0] trap_target,return_target,irq_cause;
  logic irq_pending,wake;
  logic[63:0] tlb_hits,walks,restarts;
  logic[63:0] unused_target1;
  logic unused_control;

  function automatic logic[7:0] access_mask(input logic[2:0] size,offset);
    case(size)
      0:return 8'h01<<offset; 1:return 8'h03<<offset;
      2:return 8'h0f<<offset; default:return 8'hff;
    endcase
  endfunction
  function automatic logic[63:0] loaded_value(input logic[63:0] word,input logic[2:0] offset,kind);
    logic[63:0] value;
    value=word>>(int'(offset)*8);
    case(kind)
      0:return {{56{value[7]}},value[7:0]};
      1:return {{48{value[15]}},value[15:0]};
      2:return sext32(value[31:0]);
      3:return value;
      4:return {56'b0,value[7:0]};
      5:return {48'b0,value[15:0]};
      6:return {32'b0,value[31:0]};
      default:return 0;
    endcase
  endfunction
  function automatic logic[63:0] atomic_new(input logic[63:0] old_word,operand,
      input logic[2:0] size,offset,input logic[4:0] op);
    logic[63:0] old_data,new_operand,value;
    logic[31:0] old_w,op_w,result_w;
    old_data=old_word>>(int'(offset)*8); new_operand=operand>>(int'(offset)*8);
    old_w=old_data[31:0]; op_w=new_operand[31:0]; value=0; result_w=0;
    if(size==2)begin
      case(op)
        0:result_w=old_w+op_w; 1:result_w=op_w; 4:result_w=old_w^op_w;
        8:result_w=old_w|op_w; 12:result_w=old_w&op_w;
        16:result_w=($signed(old_w)<$signed(op_w))?old_w:op_w;
        20:result_w=($signed(old_w)>$signed(op_w))?old_w:op_w;
        24:result_w=(old_w<op_w)?old_w:op_w;
        28:result_w=(old_w>op_w)?old_w:op_w;
        default:result_w=0;
      endcase
      value={32'b0,result_w};
    end else case(op)
      0:value=old_data+new_operand; 1:value=new_operand; 4:value=old_data^new_operand;
      8:value=old_data|new_operand; 12:value=old_data&new_operand;
      16:value=($signed(old_data)<$signed(new_operand))?old_data:new_operand;
      20:value=($signed(old_data)>$signed(new_operand))?old_data:new_operand;
      24:value=(old_data<new_operand)?old_data:new_operand;
      28:value=(old_data>new_operand)?old_data:new_operand;
      default:value=0;
    endcase
    return value<<(int'(offset)*8);
  endfunction
  task automatic raise_fault(input logic[63:0] cause,value,input logic interrupt_event);
    trap_cause_q<=cause; trap_value_q<=value; trap_interrupt_q<=interrupt_event;
    state<=TRAP;
  endtask
  task automatic load_group(input logic[63:0] contents,base_va,base_pa,input logic full_word);
    logic[31:0] first,second;
    logic[3:0] bytes0,bytes1,byte_offset;
    first=32'(contents>>(int'(pc[2:0])*8)); bytes0=first[1:0]==3?4:2;
    byte_offset={1'b0,pc[2:0]}+bytes0;
    second=32'(contents>>(int'(byte_offset)*8)); bytes1=second[1:0]==3?4:2;
    raw0_q<=first[1:0]==3?first[31:0]:{16'b0,first[15:0]};
    raw1_q<=second[1:0]==3?second[31:0]:{16'b0,second[15:0]};
    slot1_q<=full_word && byte_offset+bytes1<=8;
    word_data<=contents; word_va<=base_va; word_pa<=base_pa;
    word_valid<=full_word; word_full<=full_word;
    if(bytes0==4 && (!full_word || pc[2:0]==6))begin
      slot1_q<=0; access_kind<=FETCH2; xlate_va<=pc+2; state<=XREQ;
    end else state<=DECODE;
  endtask

  rv64c_decode c0(.insn_i(raw0_q[15:0]),.insn_o(insn0),.illegal_o(illegal_c0));
  rv64c_decode c1(.insn_i(raw1_q[15:0]),.insn_o(insn1),.illegal_o(illegal_c1));
  logic[31:0] decoded0,decoded1;
  assign decoded0=(raw0_q[1:0]==3)?raw0_q:insn0;
  assign decoded1=(raw1_q[1:0]==3)?raw1_q:insn1;
  assign len0=raw0_q[1:0]==3?3'd4:3'd2;
  assign len1=raw1_q[1:0]==3?3'd4:3'd2;
  assign a0=x[decoded0[19:15]]; assign b0=x[decoded0[24:20]];
  assign a1=x[decoded1[19:15]]; assign b1=x[decoded1[24:20]];
  rv64_execute alu0(.insn_i(decoded0),.a_i(a0),.b_i(b0),.pc_i(pc),.length_i(len0),
    .legal_o(alu_legal0),.simple_o(simple0),.rd_write_o(write0),.control_o(control0),
    .taken_o(taken0),.result_o(result0),.next_pc_o(next0),.target_o(target0));
  rv64_execute alu1(.insn_i(decoded1),.a_i(a1),.b_i(b1),.pc_i(pc+{61'b0,len0}),.length_i(len1),
    .legal_o(alu_legal1),.simple_o(simple1),.rd_write_o(write1),.control_o(control1),
    .taken_o(taken1),.result_o(result1),.next_pc_o(next1),.target_o(target1));
  cpu05_fp_execute fp(.insn_i(decoded0),.a_i(f[decoded0[19:15]]),.b_i(f[decoded0[24:20]]),
    .c_i(f[decoded0[31:27]]),.int_i(a0),.frm_i(csr_state_o.fcsr[7:5]),
    .result_o(fp_result),.flags_o(fp_flags),.int_result_o(fp_to_int),.illegal_o(fp_illegal));
  cpu05_csr #(.HART_ID(HART_ID)) csr(.clk_i,.rst_ni,.irq_i,.time_i,
    .addr_i(decoded0[31:20]),.read_i(csr_read),.write_i(csr_write),.commit_i(csr_commit),
    .wdata_i(csr_input),.write_op_i(decoded0[13:12]),.write_source_seip_i(csr_source[9]),
    .rdata_o(csr_value),.illegal_o(csr_illegal),.retire_count_i(retire_count),
    .fp_dirty_i(state==COMMIT && fp_dirty_q),.fp_flags_i(event0.fflags),
    .trap_i(state==TRAP),.trap_interrupt_i(trap_interrupt_q),.trap_pc_i(pc),
    .trap_cause_i(trap_cause_q),.trap_value_i(trap_value_q),
    .mret_i(state==COMMIT && return_m_q),.sret_i(state==COMMIT && return_s_q),
    .trap_target_o(trap_target),.return_target_o(return_target),
    .interrupt_pending_o(irq_pending),.wake_o(wake),.interrupt_cause_o(irq_cause),.state_o(csr_state_o));
  cpu05_mmu mmu(.clk_i,.rst_ni,.valid_i(xlate_valid),.ready_o(xlate_ready),
    .va_i(xlate_va),.store_i(is_store),.execute_i(is_execute),.privilege_i(access_privilege),
    .csr_i(csr_state_o),.sfence_i(mmu_flush),.valid_o(xlate_result),.ready_i(xlate_accept),
    .pa_o(xlate_pa),.fault_o(xlate_fault),.cause_o(xlate_cause),
    .mem_valid_o(mmu_mem_valid),.mem_ready_i(mmu_mem_ready),.mem_req_o(mmu_req),
    .mem_valid_i(rsp_valid_i),.mem_ready_o(mmu_rsp_ready),.mem_rsp_i(rsp_i),
    .hits_o(tlb_hits),.walks_o(walks),.restarts_o(restarts));
  cpu05_pmp protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),
    .privilege_i(access_privilege),.address_i(xlate_pa),.bytes_i(access_bytes),
    .write_i(is_store),.execute_i(is_execute),.allow_o(pmp_allow));
  cpu05_pmp word_protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),
    .privilege_i(access_privilege),.address_i({xlate_pa[63:3],3'b0}),.bytes_i(5'd8),
    .write_i(1'b0),.execute_i(1'b1),.allow_o(word_allow));

  always_comb begin
    candidate_valid_o=0;
    if(state==DECODE)begin
      candidate_valid_o[0]=!(raw0_q[1:0]!=3 && illegal_c0);
      candidate_valid_o[1]=slot1_q && !(raw1_q[1:0]!=3 && illegal_c1);
    end
    candidate_pc_o[0]=pc; candidate_pc_o[1]=pc+{61'b0,len0};
    candidate_insn_o[0]=decoded0; candidate_insn_o[1]=decoded1;
    candidate_len_o[0]=len0; candidate_len_o[1]=len1;
    pred_accept_o=(state==DECODE)&&candidate_valid_o[0]&&pred_valid_i;
    pred_cancel_o=(state==TRAP)&&pred_inflight;
    resolve_valid_o=(state==COMMIT)&&pred_inflight;
    resolve_pc_o=pc; resolve_next_pc_o=pair_q?event1.next_pc:event0.next_pc;
    resolve_target_o=control0?target0:resolve_next_pc_o;
    resolve_taken_o=control0&&taken0;
    resolve_insn_o=decoded0; resolve_len_o=len0; resolve_trap_o=(state==TRAP);
    xlate_valid=(state==XREQ); xlate_accept=(state==XWAIT);
    is_execute=(access_kind!=DATA);
    is_store=(access_kind==DATA)&&(data_request.kind==MEM_WRITE||data_request.kind==MEM_SC||data_request.kind==MEM_AMO);
    access_privilege=csr_state_o.privilege;
    if(access_kind==DATA && csr_state_o.privilege==PRIV_M && csr_state_o.mstatus[17])
      access_privilege=csr_state_o.mstatus[12:11];
    access_bytes=(access_kind==DATA)?(5'd1<<data_request.size):5'd2;
    req_valid_o=mmu_mem_valid||(state==SEND);
    req_o=mmu_mem_valid?mmu_req:request_q;
    req_o.id=next_id;
    mmu_mem_ready=req_ready_i&&mmu_mem_valid;
    rsp_ready_o=mmu_rsp_ready||(state==WAIT_RSP);
    csr_read=0; csr_write=0;
    if((state==EXECUTE||state==COMMIT) && decoded0[6:0]==7'h73 && decoded0[14:12]!=0 && decoded0[14:12]!=4)begin
      csr_read=(decoded0[13:12]!=1)||(decoded0[11:7]!=0);
      csr_write=(decoded0[13:12]==1)||(decoded0[19:15]!=0);
    end
    csr_source=decoded0[14]?{59'b0,decoded0[19:15]}:a0;
    case(decoded0[13:12])
      1:csr_wdata=csr_source; 2:csr_wdata=csr_value|csr_source;
      3:csr_wdata=csr_value&~csr_source; default:csr_wdata=0;
    endcase
    csr_input=(state==COMMIT)?csr_wdata_q:csr_wdata;
    csr_commit=(state==COMMIT)&&csr_flag;
    retire_count=(state==COMMIT)?(pair_q?2'd2:2'd1):2'd0;
    mmu_flush=(state==COMMIT)&&flush_q;
    reservation_clear_o=!rst_ni || state==TRAP || ((state==COMMIT)&&(flush_q||return_m_q||return_s_q));
    halted_o=(state==SLEEP);
    shifted_word=16'(rsp_i.rdata>>(int'(xlate_va[2:0])*8));
    offset0={1'b0,pc[2:0]}; offset1=offset0+{1'b0,len0};
    shifted_second=word_data>>(int'(offset1)*8);
    unused_target1=target1;
    unused_control=control1^taken1^write1^word_full^word_second^word_authorized;
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      state<=BOUNDARY; access_kind<=FETCH0; pc<=RESET_PC; order_q<=0;
      raw0_q<=0; raw1_q<=0; slot1_q<=0; pair_q<=0;
      xlate_va<=0; request_q<='0; data_request<='0; next_id<=0; active_id<=0; outstanding<=0;
      word_valid<=0; word_full<=0; word_second<=0; word_authorized<=0;
      word_va<=0; word_pa<=0; word_data<=0; spec_valid<=0; spec_va<=0; spec_pa<=0; spec_data<=0;
      pred_inflight<=0; prediction_q<=0; saved_mem_va<=0; saved_mem_pa<=0;
      saved_f3<=0; mem_is_fp<=0; trap_cause_q<=0; trap_value_q<=0; trap_interrupt_q<=0;
      event0<='0; event1<='0; retire0_o<='0; retire1_o<='0;
      csr_flag<=0; csr_wdata_q<=0; fp_dirty_q<=0; return_m_q<=0; return_s_q<=0; flush_q<=0; sleep_q<=0;
      for(int k=0;k<32;k++)begin x[k]<=0; f[k]<=0; end
    end else begin
      retire0_o.valid<=0; retire1_o.valid<=0;
      if(req_valid_o&&req_ready_i)begin active_id<=next_id; next_id<=next_id+1; outstanding<=1; end
      if(rsp_valid_i&&rsp_ready_o)begin
`ifndef SYNTHESIS
        assert(outstanding && rsp_i.id==active_id) else $fatal(1,"CPU05_RESPONSE_OWNER");
`endif
        outstanding<=0;
      end
      case(state)
        BOUNDARY:begin
          csr_flag<=0; fp_dirty_q<=0; return_m_q<=0; return_s_q<=0; flush_q<=0; sleep_q<=0;
          pair_q<=0; slot1_q<=0; trap_interrupt_q<=0;
          if(irq_pending)begin raw0_q<=0; raise_fault(irq_cause,0,1); end
          else if(pc[0])begin raw0_q<=0; raise_fault(0,pc,0); end
          else if(spec_valid && {pc[63:3],3'b0}==spec_va)begin
            spec_valid<=0; load_group(spec_data,spec_va,spec_pa,1);
          end else if(word_valid && {pc[63:3],3'b0}==word_va)load_group(word_data,word_va,word_pa,1);
          else begin
            raw0_q<=0; spec_valid<=0; access_kind<=FETCH0; xlate_va<=pc; state<=XREQ;
          end
        end
        XREQ:if(xlate_ready)state<=XWAIT;
        XWAIT:if(xlate_result)begin
          if(xlate_fault||!pmp_allow)begin
            if(access_kind==PREFETCH)begin spec_valid<=0; state<=EXECUTE; end
            else begin
              if(access_kind!=DATA)raw0_q<=0;
              raise_fault(xlate_fault?xlate_cause:(is_execute?64'd1:(is_store?64'd7:64'd5)),xlate_va,0);
            end
          end else begin
            request_q<='0; request_q.kind<=MEM_READ;
            if(access_kind==DATA)begin
              request_q<=data_request; request_q.addr<=xlate_pa; saved_mem_pa<=xlate_pa;
            end else begin
              request_q.instruction<=1;
              request_q.addr<=word_allow?{xlate_pa[63:3],3'b0}:xlate_pa;
              request_q.size<=word_allow?3'd3:3'd1;
              word_authorized<=word_allow;
            end
            state<=SEND;
          end
        end
        SEND:if(req_ready_i)state<=WAIT_RSP;
        WAIT_RSP:if(rsp_valid_i)begin
          if(rsp_i.error)begin
            if(access_kind==PREFETCH)begin spec_valid<=0; state<=EXECUTE; end
            else begin
              if(access_kind!=DATA)raw0_q<=0;
              raise_fault(access_kind==DATA?(data_request.kind==MEM_READ||data_request.kind==MEM_LR?64'd5:64'd7):64'd1,xlate_va,0);
            end
          end else case(access_kind)
            FETCH0:load_group(rsp_i.rdata,{pc[63:3],3'b0},{request_q.addr[63:3],3'b0},word_authorized);
            FETCH2:begin
              raw0_q<={shifted_word[15:0],raw0_q[15:0]}; slot1_q<=0;
              word_valid<=0; state<=DECODE;
            end
            PREFETCH:begin
              spec_valid<=word_authorized;
              spec_data<=rsp_i.rdata; spec_va<={prediction_q[63:3],3'b0}; spec_pa<={request_q.addr[63:3],3'b0};
              state<=EXECUTE;
            end
            DATA:begin
              event0.mem_valid<=1; event0.mem_addr<=saved_mem_pa;
              event0.mem_mask<=access_mask(data_request.size,saved_mem_pa[2:0]);
              event0.mem_rdata<=(data_request.kind==MEM_READ||data_request.kind==MEM_LR||data_request.kind==MEM_AMO)?rsp_i.rdata:64'b0;
              event0.mem_wdata<=data_request.wdata;
              event0.mem_write<=data_request.kind==MEM_WRITE||data_request.kind==MEM_AMO||(data_request.kind==MEM_SC&&rsp_i.sc_success);
              if(data_request.kind==MEM_SC)begin
                event0.rd_write<=decoded0[11:7]!=0; event0.rd_data<=rsp_i.sc_success?0:1;
                event0.mem_rdata<=0;
                if(!rsp_i.sc_success)event0.mem_mask<=0;
              end else if(data_request.kind==MEM_LR||data_request.kind==MEM_AMO)begin
                event0.rd_write<=decoded0[11:7]!=0;
                event0.rd_data<=loaded_value(rsp_i.rdata,saved_mem_pa[2:0],saved_f3);
                if(data_request.kind==MEM_AMO)event0.mem_wdata<=atomic_new(rsp_i.rdata,data_request.wdata,data_request.size,saved_mem_pa[2:0],data_request.amo);
              end else if(data_request.kind==MEM_READ)begin
                if(mem_is_fp)begin
                  event0.fp_write<=1;
                  event0.fd_data<=saved_f3==2?{32'hffffffff,32'(rsp_i.rdata>>(int'(saved_mem_pa[2:0])*8))}:rsp_i.rdata;
                end else begin
                  event0.rd_write<=decoded0[11:7]!=0;
                  event0.rd_data<=loaded_value(rsp_i.rdata,saved_mem_pa[2:0],saved_f3);
                end
              end
              state<=COMMIT;
            end
          endcase
        end
        DECODE:begin
          pair_q<=pair_allow_i && candidate_valid_o==2'b11 && simple0&&simple1;
          if(pred_accept_o)begin
            pred_inflight<=1; prediction_q<=pred_pc_i;
            access_kind<=PREFETCH; xlate_va<=pred_pc_i; state<=XREQ;
          end else state<=EXECUTE;
        end
        EXECUTE:begin
          event0<='0; event0.valid<=1; event0.order<=order_q; event0.pc<=pc;
          event0.insn<=raw0_q; event0.length<=len0; event0.privilege<=csr_state_o.privilege;
          event0.next_pc<=pc+{61'b0,len0}; event0.rd<=decoded0[11:7]; event0.fd<=decoded0[11:7];
          event1<='0;
          if(raw0_q[1:0]!=3 && illegal_c0)raise_fault(2,{32'b0,raw0_q},0);
          else if(alu_legal0)begin
            event0.rd_write<=write0&&decoded0[11:7]!=0; event0.rd_data<=result0; event0.next_pc<=next0;
            if(pair_q)begin
              event1.valid<=1; event1.order<=order_q+1; event1.pc<=pc+{61'b0,len0};
              event1.insn<=raw1_q; event1.length<=len1; event1.privilege<=csr_state_o.privilege;
              event1.rd<=decoded1[11:7]; event1.rd_write<=decoded1[11:7]!=0;
              event1.rd_data<=result1; event1.next_pc<=next1;
            end
            state<=COMMIT;
          end else case(decoded0[6:0])
            7'h03,7'h23,7'h07,7'h27,7'h2f:begin
              logic[63:0] address,operand;
              logic[2:0] size;
              logic writing,fp_access,atomic_access,legal_access;
              writing=(decoded0[6:0]==7'h23||decoded0[6:0]==7'h27);
              fp_access=(decoded0[6:0]==7'h07||decoded0[6:0]==7'h27);
              atomic_access=(decoded0[6:0]==7'h2f);
              address=a0+(writing?{{52{decoded0[31]}},decoded0[31:25],decoded0[11:7]}:{{52{decoded0[31]}},decoded0[31:20]});
              if(atomic_access)address=a0;
              operand=fp_access?f[decoded0[24:20]]:b0;
              size={1'b0,decoded0[13:12]};
              legal_access=writing?(decoded0[14:12]<=3):(decoded0[14:12]<=6);
              if(fp_access)legal_access=(decoded0[14:12]==2||decoded0[14:12]==3)&&csr_state_o.mstatus[14:13]!=0;
              if(atomic_access)begin
                size=decoded0[14:12];
                legal_access=(size==2||size==3);
                case(decoded0[31:27])
                  0,1,3,4,8,12,16,20,24,28:;
                  2:legal_access=legal_access&&decoded0[24:20]==0;
                  default:legal_access=0;
                endcase
                writing=(decoded0[31:27]!=2);
              end
              if(!legal_access)raise_fault(2,{32'b0,raw0_q},0);
              else if((address&((64'd1<<size)-1))!=0)raise_fault(writing?64'd6:64'd4,address,0);
              else begin
                saved_mem_va<=address; xlate_va<=address; saved_f3<=decoded0[14:12];
                mem_is_fp<=fp_access; fp_dirty_q<=fp_access;
                data_request<='0; data_request.addr<=address; data_request.size<=size;
                data_request.wdata<=operand<<(int'(address[2:0])*8);
                data_request.wstrb<=writing?access_mask(size,address[2:0]):8'b0;
                if(atomic_access)begin
                  data_request.kind<=decoded0[31:27]==2?MEM_LR:(decoded0[31:27]==3?MEM_SC:MEM_AMO);
                  data_request.amo<=decoded0[31:27];
                end else data_request.kind<=writing?MEM_WRITE:MEM_READ;
                access_kind<=DATA; state<=XREQ;
              end
            end
            7'h43,7'h47,7'h4b,7'h4f,7'h53:begin
              if(csr_state_o.mstatus[14:13]==0||fp_illegal)raise_fault(2,{32'b0,raw0_q},0);
              else begin
                fp_dirty_q<=1; event0.fflags<=fp_flags;
                if(fp_to_int)begin event0.rd_write<=decoded0[11:7]!=0; event0.rd_data<=fp_result; end
                else begin event0.fp_write<=1; event0.fd_data<=fp_result; end
                state<=COMMIT;
              end
            end
            7'h0f:begin
              if(decoded0[14:12]==0||decoded0[14:12]==1)begin flush_q<=1; state<=COMMIT; end
              else raise_fault(2,{32'b0,raw0_q},0);
            end
            7'h73:begin
              if(decoded0[14:12]!=0 && decoded0[14:12]!=4)begin
                if(csr_illegal)raise_fault(2,{32'b0,raw0_q},0);
                else begin csr_flag<=1; csr_wdata_q<=csr_wdata; flush_q<=1; event0.rd_write<=decoded0[11:7]!=0; event0.rd_data<=csr_value; state<=COMMIT; end
              end else if(decoded0==32'h00000073)raise_fault(csr_state_o.privilege==PRIV_M?64'd11:(csr_state_o.privilege==PRIV_S?64'd9:64'd8),0,0);
              else if(decoded0==32'h00100073)raise_fault(3,pc,0);
              else if(decoded0==32'h30200073 && csr_state_o.privilege==PRIV_M)begin
                return_m_q<=1; flush_q<=1; event0.next_pc<=csr_state_o.mepc; state<=COMMIT;
              end else if(decoded0==32'h10200073 && csr_state_o.privilege!=PRIV_U && !(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[22]))begin
                return_s_q<=1; flush_q<=1; event0.next_pc<=csr_state_o.sepc; state<=COMMIT;
              end else if(decoded0==32'h10500073 && csr_state_o.privilege!=PRIV_U && !(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[21]))begin
                sleep_q<=1; state<=COMMIT;
              end else if((decoded0&32'hfe007fff)==32'h12000073 && csr_state_o.privilege!=PRIV_U && !(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[20]))begin
                flush_q<=1; state<=COMMIT;
              end else raise_fault(2,{32'b0,raw0_q},0);
            end
            default:raise_fault(2,{32'b0,raw0_q},0);
          endcase
        end
        COMMIT:begin
          retire0_o<=event0; retire1_o<=event1;
          if(event0.rd_write)x[event0.rd]<=event0.rd_data;
          if(event0.fp_write)f[event0.fd]<=event0.fd_data;
          if(pair_q&&event1.rd_write)x[event1.rd]<=event1.rd_data;
          pc<=pair_q?event1.next_pc:event0.next_pc;
          order_q<=order_q+(pair_q?64'd2:64'd1);
          pred_inflight<=0;
          if(flush_q)begin word_valid<=0; spec_valid<=0; end
          else if(pred_inflight && prediction_q!=(pair_q?event1.next_pc:event0.next_pc))spec_valid<=0;
          state<=sleep_q?SLEEP:BOUNDARY;
        end
        TRAP:begin
          retire0_o<='0; retire0_o.valid<=1; retire0_o.order<=order_q; retire0_o.pc<=pc;
          retire0_o.insn<=raw0_q; retire0_o.length<=(trap_interrupt_q||trap_cause_q==0||trap_cause_q==1||trap_cause_q==12)?3'd0:len0; retire0_o.privilege<=csr_state_o.privilege;
          retire0_o.next_pc<=trap_target; retire0_o.trap<=1; retire0_o.interrupt_taken<=trap_interrupt_q;
          retire0_o.cause<={trap_interrupt_q,trap_cause_q[62:0]}; retire0_o.tval<=trap_value_q;
          order_q<=order_q+1; pc<=trap_target; word_valid<=0; spec_valid<=0;
          pred_inflight<=0; state<=BOUNDARY;
        end
        SLEEP:if(wake)state<=BOUNDARY;
        default:state<=BOUNDARY;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni) req_valid_o&&!req_ready_i |=> req_valid_o&&$stable(req_o));
  assert property(@(posedge clk_i) disable iff(!rst_ni) x[0]==0);
`endif
  logic unused_observe;
  assign unused_observe=^{unused_target1,unused_control,shifted_second,alu_legal1,
    saved_mem_va,return_target,tlb_hits,walks,restarts};
  // CPU5 is the unpaired wrapper. Arithmetic/CSR/translation helper results
  // are conservative symbolic cutpoints, never hard-coded success values.
  logic formal_seen=0;
  always_ff @(posedge clk_i)begin
    formal_seen<=1;
    if(!formal_seen)assume(!rst_ni);
    assume(!pair_allow_i);assume(!pred_valid_i);
    if(!rst_ni)begin proof_bad<=0;proof_witness<=0;end
    else begin
      proof_bad<=0;
      if(pair_q||event1.valid||retire1_o.valid||pred_inflight)proof_bad[0]<=1;
      if(state==COMMIT&&(!event0.valid||event0.order!=order_q||event0.pc!=pc))proof_bad[1]<=1;
      if(state==COMMIT&&event0.rd_write&&event0.rd==0)proof_bad[3]<=1;
      if(access_kind==DATA&&(state==XREQ||state==XWAIT||state==SEND||state==WAIT_RSP))begin
        if(!event0.valid||event0.order!=order_q||event0.pc!=pc||event0.rd!=decoded0[11:7])proof_bad[1]<=1;
        if(event0.rd_write&&event0.rd==0)proof_bad[3]<=1;
      end

      if(state==TRAP&&(csr_commit||retire_count!=0||!reservation_clear_o))proof_bad[2]<=1;
      if(x[0]!=0)proof_bad[3]<=1;
      if(formal_seen&&$past(rst_ni))begin
        if($past(state==XWAIT&&xlate_result&&(xlate_fault||!pmp_allow)&&access_kind!=PREFETCH))begin
          if(state!=TRAP||trap_value_q!=$past(xlate_va)||trap_interrupt_q)proof_bad[2]<=1;
          if(trap_cause_q!=$past(xlate_fault?xlate_cause:(is_execute?64'd1:(is_store?64'd7:64'd5))))proof_bad[2]<=1;
        end
        if($past(state==WAIT_RSP&&rsp_valid_i&&rsp_i.error&&access_kind!=PREFETCH))begin
          if(state!=TRAP||trap_value_q!=$past(xlate_va)||trap_interrupt_q)proof_bad[2]<=1;
        end
        if($past(state==EXECUTE&&raw0_q[1:0]!=3&&illegal_c0))begin
          if(state!=TRAP||trap_cause_q!=2||trap_value_q!={32'b0,$past(raw0_q)}||trap_interrupt_q)proof_bad[2]<=1;
        end
        if($past(state==BOUNDARY&&irq_pending))begin
          if(state!=TRAP||trap_cause_q!=$past(irq_cause)||!trap_interrupt_q)proof_bad[2]<=1;
        end

        if($past(state==COMMIT))begin
          if(retire0_o!=$past(event0)||pc!=$past(event0.next_pc)||order_q!=$past(order_q)+1)proof_bad[1]<=1;
        end
        if($past(state==TRAP))begin
          if(!retire0_o.valid||!retire0_o.trap||retire1_o.valid||retire0_o.rd_write||retire0_o.fp_write||retire0_o.mem_valid)proof_bad[2]<=1;
          if(retire0_o.pc!=$past(pc)||retire0_o.order!=$past(order_q)||retire0_o.cause!={$past(trap_interrupt_q),$past(trap_cause_q[62:0])}||retire0_o.tval!=$past(trap_value_q))proof_bad[2]<=1;
          if(order_q!=$past(order_q)+1||word_valid||spec_valid||pred_inflight)proof_bad[2]<=1;
        end
        if(retire0_o.valid&&!$past(state==TRAP||state==COMMIT))proof_bad[1]<=1;
      end
      proof_witness[0]<=proof_witness[0]||retire0_o.valid&&!retire0_o.trap;
      proof_witness[1]<=proof_witness[1]||retire0_o.valid&&retire0_o.interrupt_taken;
      proof_witness[2]<=proof_witness[2]||state==WAIT_RSP&&access_kind==DATA&&rsp_valid_i&&rsp_i.error;
      proof_witness[3]<=proof_witness[3]||state==XWAIT&&xlate_result&&xlate_fault;
      proof_witness[4]<=proof_witness[4]||state==EXECUTE&&raw0_q[1:0]!=3&&illegal_c0;
      proof_witness[5]<=proof_witness[5]||retire0_o.valid&&retire0_o.mem_valid&&retire0_o.mem_write;
      proof_witness[6]<=proof_witness[6]||state==EXECUTE&&decoded0[6:0]==7'h73&&csr_illegal;
      proof_witness[7]<=proof_witness[7]||state==COMMIT&&return_m_q;
    end
  end

assign proof_target0=proof_bad[0];
assign proof_target1=proof_bad[1];
assign proof_target2=proof_bad[2];
assign proof_target3=proof_bad[3];
assign proof_target4=proof_bad[4];
assign proof_target5=proof_bad[5];

logic formal_reset_seen=0;
  always_ff @(posedge clk_i) begin
    formal_reset_seen<=1;
    if(!formal_reset_seen) assume(!rst_ni);
  end
  always_comb if(formal_reset_seen) assert(proof_bad[3:0]==0);
always_comb cover(formal_reset_seen&&proof_witness[0]);
always_comb cover(formal_reset_seen&&proof_witness[1]);
always_comb cover(formal_reset_seen&&proof_witness[2]);
always_comb cover(formal_reset_seen&&proof_witness[3]);
always_comb cover(formal_reset_seen&&proof_witness[4]);
always_comb cover(formal_reset_seen&&proof_witness[5]);
always_comb cover(formal_reset_seen&&proof_witness[6]);
always_comb cover(formal_reset_seen&&proof_witness[7]);

endmodule
