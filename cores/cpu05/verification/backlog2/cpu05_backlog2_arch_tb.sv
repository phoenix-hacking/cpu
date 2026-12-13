`timescale 1ns/1ps
module cpu05_backlog2_arch_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  logic clk; initial begin clk=0; forever #5 clk=~clk; end
  logic rst_n=0;
  int checks=0,integer_checks=0,compressed_checks=0,compressed_legal=0,csr_checks=0,pmp_checks=0,translation_checks=0;
  logic[31:0] instruction;
  logic[63:0] operand_a,operand_b,alu_pc=64'h1000,alu_result,alu_next,alu_target;
  logic legal,simple,rd_write,control,taken;
  logic[15:0] compressed;
  logic[31:0] expanded;
  logic compressed_illegal;
  rv64_execute alu(.insn_i(instruction),.a_i(operand_a),.b_i(operand_b),.pc_i(alu_pc),.length_i(3'd4),
    .legal_o(legal),.simple_o(simple),.rd_write_o(rd_write),.control_o(control),.taken_o(taken),
    .result_o(alu_result),.next_pc_o(alu_next),.target_o(alu_target));
  rv64c_decode cdecode(.insn_i(compressed),.insn_o(expanded),.illegal_o(compressed_illegal));
  logic[11:0] csr_addr,irq=0;
  logic csr_read=0,csr_write=0,csr_commit=0,csr_illegal;
  logic[63:0] csr_wdata=0,csr_rdata,trap_pc=0,trap_cause=0,trap_value=0,trap_target,return_target,irq_cause;
  logic trap=0,trap_irq=0,mret=0,sret=0,irq_pending,wake,fp_dirty=0;
  logic[4:0] fp_flags=0;
  csr_state_t csr_state;
  cpu05_csr #(.HART_ID(64'd3)) csr(.clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(64'd12345),
    .addr_i(csr_addr),.read_i(csr_read),.write_i(csr_write),.commit_i(csr_commit),.wdata_i(csr_wdata),
    .write_op_i(2'b01),.write_source_seip_i(1'b0),
    .rdata_o(csr_rdata),.illegal_o(csr_illegal),.retire_count_i(2'd0),.fp_dirty_i(fp_dirty),.fp_flags_i(fp_flags),
    .trap_i(trap),.trap_interrupt_i(trap_irq),.trap_pc_i(trap_pc),.trap_cause_i(trap_cause),.trap_value_i(trap_value),
    .mret_i(mret),.sret_i(sret),.trap_target_o(trap_target),.return_target_o(return_target),
    .interrupt_pending_o(irq_pending),.wake_o(wake),.interrupt_cause_o(irq_cause),.state_o(csr_state));
  logic[15:0][7:0] pcfg;
  logic[15:0][53:0] paddr;
  logic[1:0] privilege;
  logic[63:0] address;
  logic[4:0] bytes;
  logic write_access,execute_access,allow;
  cpu05_pmp pmp(.cfg_i(pcfg),.addr_i(paddr),.privilege_i(privilege),.address_i(address),
    .bytes_i(bytes),.write_i(write_access),.execute_i(execute_access),.allow_o(allow));
  csr_state_t translation_state;
  logic tv=0,tr,te=0,ts=0,tf=0,ov,ofault;
  logic[1:0] tp=PRIV_S;
  logic[63:0] tva=0,opa,ocause;
  logic mqv,mqr,mrv,mrr;
  mem_req_t mq,held_request;
  mem_rsp_t mr;
  logic[63:0] hits,walk_count,restart_count;
  logic[63:0] memory[logic[63:0]];
  logic busy;
  int delay_count,response_delay=3;
  logic[63:0] inject_error_address=64'hffffffffffffffff;
  int memory_reads,cycles;
  int expected_level; bit trace_walk=0; logic[63:0] expected_walk[3];
  bit mutate_tlb_permission,permission_boundary,tlb_mutation_used;
  logic [63:0] prior_allowed_pa;
  cpu05_mmu mmu(.clk_i(clk),.rst_ni(rst_n),.valid_i(tv),.ready_o(tr),.va_i(tva),
    .store_i(ts),.execute_i(te),.privilege_i(tp),.csr_i(translation_state),.sfence_i(tf),
    .valid_o(ov),.ready_i(1'b1),.pa_o(opa),.fault_o(ofault),.cause_o(ocause),
    .mem_valid_o(mqv),.mem_ready_i(mqr),.mem_req_o(mq),.mem_valid_i(mrv),.mem_ready_o(mrr),.mem_rsp_i(mr),
    .hits_o(hits),.walks_o(walk_count),.restarts_o(restart_count));
  assign mqr=!busy&&!mrv&&(cycles%3!=0);
  always @(posedge clk)begin
    if(!rst_n)begin busy<=0; mrv<=0; mr<='0; delay_count<=0; cycles<=0; memory_reads<=0; end
    else begin
      cycles<=cycles+1;
      if(mrv&&mrr)mrv<=0;
      if(mqv&&mqr)begin
        if(trace_walk) begin
          check(expected_level>=0 && mq.addr==expected_walk[expected_level],"independent VPN walk address sequence");
          expected_level--;
        end
        busy<=1; held_request<=mq; delay_count<=response_delay;
        mr<='0; mr.id<=mq.id; mr.error<=mq.addr==inject_error_address;
        mr.rdata<=memory.exists(mq.addr)?memory[mq.addr]:64'b0;
        memory_reads<=memory_reads+1;
      end else if(busy)begin
        if(delay_count==0)begin busy<=0; mrv<=1; end
        else delay_count<=delay_count-1;
      end
    end
  end
  task automatic check(input logic condition,input string message);
    checks++;
    if(!condition)$fatal(1,"CPU05_B2_ARCH %s",message);
  endtask
  function automatic logic[31:0] rr(input logic[6:0] op,input logic[2:0] f3,input logic[6:0] f7);
    return {f7,5'd2,5'd1,f3,5'd3,op};
  endfunction
  task automatic arithmetic(input logic[31:0] insn,input logic[63:0] a,b,expected,input string label_text);
    instruction=insn; operand_a=a; operand_b=b; #1;
    check(legal && alu_result===expected,$sformatf("%s got=%h expected=%h insn=%h",label_text,alu_result,expected,insn));
    integer_checks++;
  endtask
  function automatic logic[127:0] shift_product(input logic[63:0] a,b);
    logic[127:0] p,term;
    p=0; term={64'b0,a};
    for(int k=0;k<64;k++)begin if(b[k])p=p+term; term=term<<1; end
    return p;
  endfunction
  task automatic ccase(input logic[15:0] raw,input logic bad,input logic[31:0] expected);
    compressed=raw; #1;
    check(compressed_illegal==bad && (bad||expanded==expected),$sformatf("compressed %h got=%h bad=%0d",raw,expanded,compressed_illegal));
    compressed_checks++;
  endtask
  task automatic csr_store(input logic[11:0] addr,input logic[63:0] value);
    @(negedge clk); csr_addr=addr; csr_read=1; csr_write=1; csr_commit=1; csr_wdata=value;
    #1; check(!csr_illegal,$sformatf("legal CSR write %h",addr)); csr_checks++;
    @(negedge clk); csr_commit=0; csr_read=0; csr_write=0;
  endtask
  task automatic csr_load(input logic[11:0] addr,input logic[63:0] value,input logic bad=0);
    @(negedge clk); csr_addr=addr; csr_read=1; #1;
    check(csr_illegal==bad && (bad||csr_rdata==value),$sformatf("CSR %h read got=%h expected=%h illegal=%0d",addr,csr_rdata,value,csr_illegal)); csr_checks++;
    @(negedge clk); csr_read=0;
  endtask
  task automatic fence;
    @(negedge clk);tf=1;@(negedge clk);tf=0;
  endtask
  task automatic translation(input logic[63:0] va,input logic st,ex,input logic[1:0] mode,
    input logic bad,input logic[63:0] cause,pa);
    int timeout;
    logic observed_fault;
    logic [63:0] observed_pa,observed_cause;
    @(negedge clk); tva=va;ts=st;te=ex;tp=mode;tv=1;
    do @(posedge clk);while(!tr);
    @(negedge clk);tv=0; timeout=0;
    while(!ov && timeout<1000)begin @(negedge clk);timeout++;end
    observed_fault=ofault;observed_pa=opa;observed_cause=ocause;
    if(mutate_tlb_permission&&permission_boundary&&!tlb_mutation_used)begin
      // The prior translation was executable. Repeat that observed permission
      // after X was revoked and SFENCE.VMA completed, leaving the oracle intact.
      observed_fault=0;observed_pa=prior_allowed_pa;observed_cause=0;tlb_mutation_used=1;
    end
    if(permission_boundary)begin
      checks++;
      if(!(timeout<1000&&observed_fault==bad&&(bad?observed_cause==cause:observed_pa==pa)))
        $fatal(1,"CPU05_TLB_PERMISSION stale permission survived the independently expected post-fence denial");
    end else check(timeout<1000 && observed_fault==bad && (bad?observed_cause==cause:observed_pa==pa),
      $sformatf("translation VA=%h got PA=%h fault=%0d cause=%0d expected PA=%h fault=%0d cause=%0d",va,observed_pa,observed_fault,observed_cause,pa,bad,cause));
    translation_checks++;
    @(negedge clk);
  endtask
  task automatic pcase(input logic[63:0] addr,input logic[4:0] count,input logic wr,ex,
    input logic[1:0] mode,input logic expected);
    address=addr;bytes=count;write_access=wr;execute_access=ex;privilege=mode;#1;
    check(allow==expected,$sformatf("PMP addr=%h bytes=%0d mode=%0d write=%0d execute=%0d",addr,count,mode,wr,ex));pmp_checks++;
  endtask
  // Bit-serial shifts avoid reusing the DUT's variable-shift expression.
  function automatic logic[63:0] int_reference(input int width,operation,amount,input logic[63:0] a,b);
    logic[63:0] x; int n;
    x=a; if(width==32)x={32'b0,a[31:0]};
    if(operation==0)x=x+b;
    else if(operation==1)x=x-b;
    else begin
      n=amount%width;
      repeat(n) begin
        if(operation==2)x={x[62:0],1'b0};
        else if(operation==3)x={1'b0,x[63:1]};
        else if(width==64)x={x[63],x[63:1]};
        else x={32'b0,x[31],x[31:1]};
        if(width==32)x={32'b0,x[31:0]};
      end
    end
    if(width==32)x={{32{x[31]}},x[31:0]};
    return x;
  endfunction
  function automatic logic[63:0] sample_a(input int high,boundary);
    logic[31:0] h,l;
    case(high) 0:h=0;1:h='1;2:h=32'h80000000;3:h=32'h7fffffff;default:h=32'ha55a5aa5;endcase
    case(boundary)0:l=0;1:l=1;2:l='1;3:l=32'h7fffffff;4:l=32'h80000000;5:l=32'h80000001;default:l=32'h7ffffffe;endcase
    return {h,l};
  endfunction
  task automatic setup_walk(input logic[63:0] va,input int leaf_level,input logic[7:0] flags,input int pclass,input int fault);
    logic[63:0] item;
    translation_state='0;translation_state.satp=64'h8000000000000001;
    translation_state.pmpcfg[1]=8'h1f;translation_state.pmpaddr[1]='1;
    memory.delete();inject_error_address='1;
    expected_walk[2]=64'h1000+64'(va[38:30])*8;
    expected_walk[1]=64'h2000+64'(va[29:21])*8;
    expected_walk[0]=64'h3000+64'(va[20:12])*8;
    memory[expected_walk[2]]=64'h801;memory[expected_walk[1]]=64'hc01;
    memory[expected_walk[0]]=64'h200000cf;
    item=64'h20000000|64'(flags);
    case(pclass)
      1:item&=~64'd1;
      2:item=(item&~64'd2)|64'd4;
      3:item|=64'h8000000000000000;
      4:item=(leaf_level==2?64'h801:64'hc01);
      5:item=(leaf_level==2?64'h801:64'hc01)|64'h10;
      6:item=(leaf_level==2?64'h801:64'hc01)|64'h40;
      7:item|=64'h400;
      default:;
    endcase
    memory[expected_walk[leaf_level]]=item;
    if(fault==1)inject_error_address=expected_walk[leaf_level];
    if(fault==2)begin translation_state.pmpcfg[0]=8'h10;translation_state.pmpaddr[0]=54'(expected_walk[leaf_level]>>2);end
    expected_level=2;trace_walk=1;
  endtask
  initial begin
    int cells; logic[63:0] a,b,expectation,va,pa;logic[31:0] insn;logic[6:0] op,f7;
    logic[2:0] f3;logic bad;logic[7:0] flags;int width,amount,read_before,need_reads;
    mutate_tlb_permission=0;permission_boundary=0;prior_allowed_pa=0;cells=0;instruction=0;operand_a=0;operand_b=0;compressed=0;csr_addr=0;
    pcfg=0;paddr=0;address=0;bytes=1;write_access=0;execute_access=0;privilege=PRIV_M;
    translation_state='0;repeat(3)@(negedge clk);rst_n=1;
    for(int w=0;w<2;w++)for(int operation=0;operation<5;operation++)for(int form=0;form<2;form++)
      if(!(operation==1&&form==1))for(int h=0;h<5;h++)for(int bound=0;bound<7;bound++)for(int sh=0;sh<6;sh++)begin
        width=(w!=0)?32:64;case(sh)0:amount=0;1:amount=1;2:amount=31;3:amount=32;4:amount=63;default:amount=127;endcase
        a=sample_a(h,bound);b=64'(amount);op=(w!=0)?((form!=0)?7'h1b:7'h3b):((form!=0)?7'h13:7'h33);
        f3=operation<2?3'd0:operation==2?3'd1:3'd5;f7=(operation==1||operation==4)?7'h20:7'd0;
        if(form!=0)begin
          if(operation==0)insn={12'(amount),5'd1,f3,5'd3,op};
          else if(w!=0)insn={f7,5'(amount%32),5'd1,f3,5'd3,op};
          else insn={6'(operation==4?16:0),6'(amount%64),5'd1,f3,5'd3,op};
        end else insn={f7,5'd2,5'd1,f3,5'd3,op};
        expectation=int_reference(width,operation,amount,a,b);
        arithmetic(insn,a,b,expectation,"word/XLEN boundary matrix");
        $display("B2_CELL group=integer key=%0d/%0d/%0d/%0d/%0d/%0d",w,operation,form,h,bound,sh);cells++;
      end
    // Test each PTE class at every walk level; high canonical addresses have
    // independent VPN-derived bus addresses. Noncanonical VAs issue no walk.
    for(int lev=0;lev<3;lev++)for(int cls=0;cls<8;cls++)for(int canon=0;canon<3;canon++)
      for(int fault=0;fault<3;fault++)for(int access=0;access<3;access++)begin
        va=canon==0?64'h0000000040201234:canon==1?64'hffffffc040201234:64'h0000008040201234;
        fence();setup_walk(va,lev,8'hcf,cls,fault);read_before=memory_reads;
        bad=canon==2||fault!=0||cls inside{1,2,3,5,6}||(cls==4&&lev==0)||(cls==7&&lev>0);
        pa=64'h80000000+(va&((64'd1<<(12+9*lev))-1));
        if(cls==4&&lev>0)pa=64'h80000000+(va&64'hfff);
        if(cls==7&&lev==0)pa=64'h80001000+(va&64'hfff);
        translation(va,access==1,access==2,PRIV_S,bad,canon!=2&&fault!=0?(access==2?64'd1:access==1?64'd7:64'd5):(access==2?64'd12:access==1?64'd15:64'd13),pa);
        need_reads=canon==2?0:(fault==2?2-lev:(cls==4&&lev>0&&fault==0?3:3-lev));
        check(memory_reads-read_before==need_reads,"walk class exact request count and no forbidden request");
        trace_walk=0;$display("B2_CELL group=walk key=%0d/%0d/%0d/%0d/%0d",lev,cls,canon,fault,access);cells++;
      end
    for(int rwxu=0;rwxu<16;rwxu++)for(int ad=0;ad<4;ad++)for(int sum=0;sum<2;sum++)for(int mxr=0;mxr<2;mxr++)
      for(int mode=0;mode<2;mode++)for(int access=0;access<3;access++)for(int hit=0;hit<2;hit++)begin
        bit r,w,x,u,A,D,cacheable,allowed;logic[63:0] hits_before;
        r=rwxu[0];w=rwxu[1];x=rwxu[2];u=rwxu[3];A=ad[0];D=ad[1];
        cacheable=A&&!(w&&!r)&&(access==2?x:(r||x));
        if(hit==0||cacheable)begin
          flags={D,A,1'b0,u,x,w,r,1'b1};va=64'h40201234;
          fence();setup_walk(va,0,flags,0,0);
          if(hit!=0)begin
            translation_state.mstatus[19]=1;
            translation(va,0,access==2,u?PRIV_U:PRIV_S,0,0,64'h80000234);
          end
          translation_state.mstatus[18]=1'(sum);translation_state.mstatus[19]=1'(mxr);
          read_before=memory_reads;hits_before=hits;
          allowed=!(w&&!r)&&(r||x)&&A&&(access!=1||D)&&
            (access==2?x:access==1?w:r||(mxr!=0&&x))&&
            (mode==0?u:!u||(access!=2&&sum!=0));
          expected_level=2;
          translation(va,access==1,access==2,(mode!=0)?PRIV_S:PRIV_U,!allowed,access==2?64'd12:access==1?64'd15:64'd13,64'h80000234);
          check(memory_reads-read_before==(hit!=0?0:3)&&hits-hits_before==64'(hit),"permission observed hit/miss identity");
          trace_walk=0;$display("B2_CELL group=permission key=%0d/%0d/%0d/%0d/%0d/%0d/%0d",rwxu,ad,sum,mxr,mode,access,hit);cells++;
        end
      end
    $display("B2_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
  initial begin #100000000;$fatal(1,"CPU05_B2_WATCHDOG");end
  logic unused_signals;
  assign unused_signals=^{simple,rd_write,control,taken,alu_next,alu_target,csr_state,held_request};
endmodule
