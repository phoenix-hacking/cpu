`timescale 1ns/1ps
module cpu05_arch_unit_tb;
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
    if(!condition)$fatal(1,"CPU05_ARCH %s",message);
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
  initial begin
    mutate_tlb_permission=$test$plusargs("MUTATE_TLB_PERMISSION");
    instruction=0;operand_a=0;operand_b=0;compressed=0;csr_addr=0;
    pcfg=0;paddr=0;address=0;bytes=1;write_access=0;execute_access=0;privilege=PRIV_M;
    translation_state='0; translation_state.satp=64'h8000000000000001;
    translation_state.pmpcfg[0]=8'h1f;translation_state.pmpaddr[0]='1;
    repeat(3)@(negedge clk);rst_n=1;
    arithmetic(rr(7'h3b,0,0),64'h123456787fffffff,1,64'hffffffff80000000,"ADDW sign extension");
    arithmetic(rr(7'h3b,0,7'h20),0,1,'1,"SUBW");
    arithmetic(32'h03f09193,1,0,64'h8000000000000000,"SLLI six bits");
    arithmetic(32'h41f0d19b,64'hffffffff80000000,0,'1,"SRAIW");
    arithmetic(rr(7'h33,1,1),64'hfffffffffffffffe,3,'1,"MULH signed");
    arithmetic(rr(7'h33,2,1),64'hfffffffffffffffe,'1,64'hfffffffffffffffe,"MULHSU");
    arithmetic(rr(7'h33,3,1),'1,'1,64'hfffffffffffffffe,"MULHU");
    arithmetic(rr(7'h33,4,1),64'h8000000000000000,'1,64'h8000000000000000,"DIV overflow");
    arithmetic(rr(7'h33,6,1),64'h8000000000000000,'1,0,"REM overflow");
    arithmetic(rr(7'h33,4,1),42,0,'1,"DIV zero");
    arithmetic(rr(7'h33,6,1),64'h8000000000000017,0,64'h8000000000000017,"REM zero");
    arithmetic(rr(7'h3b,5,1),64'hffffffff,1,'1,"DIVUW sign extension");
    arithmetic(rr(7'h3b,5,1),64'hffffffff,2,64'h7fffffff,"DIVUW");
    for(int n=0;n<256;n++)begin
      logic[63:0] a,b;
      logic[127:0] p;
      a={$urandom,$urandom};b={$urandom,$urandom};p=shift_product(a,b);
      arithmetic(rr(7'h33,0,1),a,b,p[63:0],"random shift-add MUL");
      arithmetic(rr(7'h33,3,1),a,b,p[127:64],"random shift-add MULHU");
    end
    ccase(16'h6000,0,32'h00043403); ccase(16'h2000,0,32'h00043407);
    ccase(16'he000,0,32'h00843023); ccase(16'ha000,0,32'h00843027);
    ccase(16'h2085,0,32'h0010809b); ccase(16'h2001,1,0);
    ccase(16'h1082,0,32'h02009093); ccase(16'h9401,0,32'h42045413);
    ccase(16'h9c01,0,32'h4084043b); ccase(16'h9c21,0,32'h0084043b);
    ccase(16'h6082,0,32'h00013083); ccase(16'h2002,0,32'h00013007);
    ccase(16'ha002,0,32'h00013027); ccase(16'h4002,1,0); ccase(16'h0000,1,0);
    for(int encoding=0;encoding<65536;encoding++)begin
      bit reference_legal;
      bit[31:0] reference_instruction;
      compressed=16'(encoding);
      reference_instruction=cpu05_ref_pkg::expand64(16'(encoding),reference_legal);
      #1;
      check(compressed_illegal==!reference_legal && (!reference_legal || expanded==reference_instruction),
        $sformatf("exhaustive RV64C raw=%h DUT=%h/%0d reference=%h/%0d",compressed,expanded,!compressed_illegal,reference_instruction,reference_legal));
      compressed_checks++;
      if(reference_legal)compressed_legal++;
    end
    csr_load(12'h301,MISA_VALUE);csr_load(12'hf14,3);csr_load(12'hc01,12345);
    csr_load(12'h3a1,0,1);csr_load(12'h001,0,1);
    csr_store(12'h300,64'h2000);csr_store(12'h002,3);csr_load(12'h003,64'h60);
    @(negedge clk);fp_dirty=1;fp_flags=1;@(negedge clk);fp_dirty=0;csr_load(12'h003,64'h61);
    csr_store(12'h320,5);csr_store(12'hb00,99);repeat(3)@(negedge clk);csr_load(12'hc00,99);
    csr_store(12'h3a0,64'h1a);csr_load(12'h3a0,64'h18);
    csr_store(12'h3b0,64'hff);csr_store(12'h3a0,64'h9f);csr_store(12'h3b0,64'h88);csr_load(12'h3b0,64'hff);
    csr_store(12'h300,64'h1000);check(csr_state.mstatus[12:11]==PRIV_U,"reserved MPP WARL");csr_checks++;
    csr_store(12'h302,64'h2000);csr_store(12'h105,64'h801);csr_store(12'h305,64'h1001);
    csr_store(12'h341,64'h40000001);csr_store(12'h300,64'h0880);
    @(negedge clk);mret=1;@(negedge clk);mret=0;
    check(csr_state.privilege==PRIV_S && csr_state.mstatus[3],"MRET privilege stack");csr_checks++;
    csr_load(12'h300,0,1);csr_store(12'h100,64'h2);
    @(negedge clk);trap=1;trap_cause=13;trap_pc=64'h40001234;trap_value=64'h40008000;#1;
    check(trap_target==64'h800,"delegated exception direct target");csr_checks++;
    @(negedge clk);trap=0;
    check(csr_state.privilege==PRIV_S&&csr_state.scause==13&&csr_state.sepc==64'h40001234&&csr_state.mstatus[8]&&csr_state.mstatus[5],"delegated trap state");csr_checks++;
    @(negedge clk);sret=1;@(negedge clk);sret=0;
    check(csr_state.privilege==PRIV_S&&csr_state.mstatus[1],"SRET restores SIE");csr_checks++;
    csr_store(12'h100,0);csr_store(12'h141,64'h1235);
    @(negedge clk);sret=1;@(negedge clk);sret=0;
    check(csr_state.privilege==PRIV_U&&return_target==csr_state.mepc,"SRET to U");csr_checks++;
    csr_load(12'h140,0,1);
    @(negedge clk);trap=1;trap_cause=2;trap_pc=64'h1234;trap_value=64'hdead;
    @(negedge clk);trap=0;
    check(csr_state.privilege==PRIV_M&&csr_state.mcause==2&&csr_state.mepc==64'h1234&&csr_state.mstatus[12:11]==PRIV_U,"U exception to M");csr_checks++;
    csr_store(12'h304,64'ha88);csr_store(12'h300,8);
    @(negedge clk);irq=12'ha88;#1;check(irq_pending&&irq_cause==11&&wake,"interrupt priority");csr_checks++;
    irq=12'h088;#1;check(irq_pending&&irq_cause==3,"software before timer");csr_checks++;
    irq=12'h080;#1;check(irq_pending&&irq_cause==7,"timer pending");csr_checks++;
    irq=0;
    pcfg=0;paddr=0;pcase(0,8,0,0,PRIV_M,1);pcase(0,8,0,0,PRIV_U,0);
    paddr[0]=54'h400;pcfg[0]=8'h0f; // TOR [0,0x1000)
    pcase(64'hff8,8,1,0,PRIV_U,1);pcase(64'hffc,8,0,0,PRIV_U,0);
    paddr[1]=54'h7ff;pcfg[1]=8'h1f; // broad later entry cannot rescue partial first match
    pcase(64'hffc,8,0,0,PRIV_S,0);
    pcfg[0]=8'h89;pcase(64'h100,4,1,0,PRIV_M,0);pcase(64'h100,4,0,0,PRIV_M,1);
    pcfg=0;paddr=0;pcfg[0]=8'h13;paddr[0]=54'h800; // NA4
    pcase(64'h2000,4,1,0,PRIV_U,1);pcase(64'h2000,8,0,0,PRIV_U,0);
    pcfg[0]=8'h1f;paddr[0]='1;pcase(64'hfffffffffffff8,8,0,1,PRIV_S,1);pcase(64'h100000000000000,1,0,0,PRIV_M,0);
    memory[64'h1008]=64'h801;memory[64'h2000]=64'hc01;memory[64'h3008]=64'h200008cf;
    translation(64'h40001234,0,0,PRIV_S,0,0,64'h80002234);
    translation(64'h40001234,1,0,PRIV_S,0,0,64'h80002234);
    check(hits==1,"DTLB hit after walk");translation_checks++;
    translation(64'h40001234,0,1,PRIV_S,0,0,64'h80002234);
    prior_allowed_pa=opa;
    memory[64'h3008]=64'h200008c7;fence();permission_boundary=1;
    translation(64'h40001234,0,1,PRIV_S,1,12,0);permission_boundary=0;
    memory[64'h3008]=64'h200008cb;fence();translation(64'h40001234,1,0,PRIV_S,1,15,0);
    memory[64'h3008]=64'h20000849;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    translation_state.mstatus[19]=1;translation(64'h40001234,0,0,PRIV_S,0,0,64'h80002234);
    memory[64'h3008]=64'h200008df;translation_state.mstatus[19]=0;fence();
    translation(64'h40001234,0,0,PRIV_U,0,0,64'h80002234);
    translation(64'h40001234,0,0,PRIV_S,1,13,0);
    translation_state.mstatus[18]=1;translation(64'h40001234,0,0,PRIV_S,0,0,64'h80002234);
    translation(64'h40001234,0,1,PRIV_S,1,12,0);
    translation_state.mstatus[18]=0;
    memory[64'h3008]=64'h2000088f;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    memory[64'h3008]=64'h2000084f;fence();translation(64'h40001234,1,0,PRIV_S,1,15,0);
    memory[64'h3008]=64'h200008c5;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    memory[64'h3008]=64'h80000000200008cf;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    translation(64'h0000008000000000,0,0,PRIV_S,1,13,0);
    memory[64'h3008]=64'h200008cf;inject_error_address=64'h2000;fence();translation(64'h40001234,0,0,PRIV_S,1,5,0);inject_error_address='1;
    memory[64'h2000]=64'h200000cf;fence();translation(64'h40001234,0,0,PRIV_S,0,0,64'h80001234);
    memory[64'h2000]=64'h200004cf;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    memory[64'h1008]=64'h200000cf;fence();translation(64'h40001234,0,0,PRIV_S,0,0,64'h80001234);
    memory[64'h1008]=64'h200004cf;fence();translation(64'h40001234,0,0,PRIV_S,1,13,0);
    memory[64'h1008]=64'h801;memory[64'h2000]=64'hc01;memory[64'h3008]=64'h200008cf;
    translation_state.pmpcfg[0]=0;fence();translation(64'h40001234,0,0,PRIV_S,1,5,0);translation_state.pmpcfg[0]=8'h1f;
    fence();response_delay=12;
    @(negedge clk);tva=64'h40001234;ts=0;te=0;tp=PRIV_S;tv=1;
    do @(posedge clk);while(!tr);@(negedge clk);tv=0;
    while(!(busy&&held_request.addr==64'h3008))@(negedge clk);
    memory[64'h3008]=64'h200010cf;tf=1;@(negedge clk);tf=0;
    while(!ov)@(negedge clk);
    check(!ofault&&opa==64'h80004234&&restart_count==1,"fence restarts accepted stale leaf read");translation_checks++;
    @(negedge clk);response_delay=3;
    translation_state.satp[59:44]=16'h1234;memory[64'h3008]=64'h200018cf;
    translation(64'h40001234,0,0,PRIV_S,0,0,64'h80006234);
    translation_state.satp[59:44]=0;translation(64'h40001234,0,0,PRIV_S,0,0,64'h80004234);
    translation(64'hfffffffffffffffe,0,0,PRIV_M,0,0,64'hfffffffffffffffe);
    if(mutate_tlb_permission&&!tlb_mutation_used)$fatal(1,"CPU05_TLB_MUTATION_MISSED");
    $display("CHECKED CPU05_ARCH checks=%0d integer=%0d compressed=%0d compressed_legal=%0d csr=%0d pmp=%0d translation=%0d walks=%0d hits=%0d restarts=%0d memory_reads=%0d",checks,integer_checks,compressed_checks,compressed_legal,csr_checks,pmp_checks,translation_checks,walk_count,hits,restart_count,memory_reads);
    $finish;
  end
  initial begin #1000000;$fatal(1,"CPU05_ARCH watchdog");end
  logic unused_signals;
  assign unused_signals=^{simple,rd_write,control,taken,alu_next,alu_target,csr_state,held_request};
endmodule
