`timescale 1ns/1ps
module cpu05_backlog4_mmu_tb;
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off PROCASSINIT */
  import cpu05_pkg::*;
  logic clk=0;always #5 clk=~clk;
  logic rst_n=0,tv=0,tr,te=0,ts=0,tf=0,ov,ofault,accept_result=1;
  logic[63:0] tva=0,opa,ocause;
  csr_state_t state;
  logic mqv,mqr,mrv=0,mrr;
  mem_req_t mq,pending_req;
  mem_rsp_t mr;
  logic[63:0] hits,walks,restarts;
  logic[63:0] memory[logic[63:0]];
  bit busy=0,hold_response=0,gate_request=0,corrupt;
  int gate_level=0,delay_count=0,response_delay=3,cycles=0,checks=0,cells=0,requests=0;
  logic[63:0] fail_address='1;
  cpu05_mmu dut(.clk_i(clk),.rst_ni(rst_n),.valid_i(tv),.ready_o(tr),.va_i(tva),
    .store_i(ts),.execute_i(te),.privilege_i(PRIV_S),.csr_i(state),.sfence_i(tf),
    .valid_o(ov),.ready_i(accept_result),.pa_o(opa),.fault_o(ofault),.cause_o(ocause),
    .mem_valid_o(mqv),.mem_ready_i(mqr),.mem_req_o(mq),.mem_valid_i(mrv),.mem_ready_o(mrr),.mem_rsp_i(mr),
    .hits_o(hits),.walks_o(walks),.restarts_o(restarts));
  assign mqr=rst_n&&!busy&&!mrv&&!(gate_request&&int'(dut.level)==gate_level);
  task automatic check(input bit condition,input string message);
    checks++;if(!condition)$fatal(1,"CPU05_B4_MMU_ORACLE %s",message);
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin busy=0;mrv<=0;mr<='0;cycles=0;end
    else begin
      cycles++;if(cycles>20000)$fatal(1,"CPU05_B4_MMU_TIMEOUT");
      if(mrv&&mrr)mrv<=0;
      if(mqv&&mqr)begin
        check(!busy,"one accepted walker request");busy=1;pending_req=mq;requests++;
        check(mq.kind==MEM_READ&&mq.size==3,"PTW emits physical doubleword reads");
        delay_count=response_delay;mr<='0;mr.id<=mq.id;
        mr.rdata<=memory.exists(mq.addr)?memory[mq.addr]:64'b0;mr.error<=mq.addr==fail_address;
      end else if(busy&&!hold_response)begin
        if(delay_count>0)delay_count--;
        else begin busy=0;mrv<=1;end
      end
    end
  end
  task automatic reset_case;
    @(negedge clk);rst_n=0;tv=0;tf=0;hold_response=0;gate_request=0;accept_result=1;fail_address='1;
    state='0;state.pmpcfg[0]=8'h1f;state.pmpaddr[0]='1;state.satp=64'h8001000000000001;
    memory.delete();repeat(3)@(negedge clk);rst_n=1;
  endtask
  task automatic mapping(input logic[63:0] va,root,pa,input int leaf_level,input bit global_map,malformed);
    logic[63:0] path[3],leaf;
    path[2]=root+64'(va[38:30])*8;
    path[1]=root+4096+64'(va[29:21])*8;
    path[0]=root+8192+64'(va[20:12])*8;
    memory[path[2]]=(((root+4096)>>12)<<10)|1;
    memory[path[1]]=(((root+8192)>>12)<<10)|1;
    leaf=((pa>>12)<<10)|64'hcf|(global_map?64'h20:0);
    if(malformed&&leaf_level>0)leaf|=64'h400;
    memory[path[leaf_level]]=leaf;
  endtask
  task automatic start(input logic[63:0] va,input bit instruction);
    @(negedge clk);tva=va;te=instruction;tv=1;
    do @(posedge clk);while(!tr);
    @(negedge clk);tv=0;
  endtask
  task automatic finish(input logic[63:0] pa,input bit bad,input logic[63:0] cause);
    int timeout;logic[63:0] observed;
    timeout=0;while(!ov&&timeout<2000)begin @(negedge clk);timeout++;end
    observed=opa;if(corrupt&&cells==0)observed^=64'h1000;
    check(timeout<2000&&ofault==bad&&(bad?ocause==cause:observed==pa),
      $sformatf("VA=%h got=%h fault=%0d cause=%0d expected=%h fault=%0d cause=%0d",tva,observed,ofault,ocause,pa,bad,cause));
    accept_result=1;@(negedge clk);@(negedge clk);
  endtask
  task automatic fence;
    @(negedge clk);tf=1;@(negedge clk);tf=0;
  endtask
  task automatic fence_case(input int scope,phase,global_map,reuse,requester);
    logic[63:0] va,old_pa,new_pa,root,before_restart,before_hits;
    int target_level,timeout;
    reset_case();va=64'h40201234;old_pa=64'h80000000;new_pa=64'h90000000;root=64'h1000;
    mapping(va,root,old_pa,0,global_map!=0,0);
    before_restart=restarts;before_hits=hits;
    if(phase<2)begin
      start(va,requester!=0);finish(old_pa+(va&4095),0,0);
      if(phase==1)begin accept_result=0;start(va,requester!=0);end
    end else begin
      target_level=2-(phase-2)/2;gate_level=target_level;
      gate_request=(phase%2==0);hold_response=(phase%2!=0&&target_level==2);
      start(va,requester!=0);timeout=0;
      while(!(int'(dut.level)==target_level&&int'(dut.state)==(phase%2==0?1:2))&&timeout<2000)begin
        if(phase%2!=0&&int'(dut.level)==target_level)hold_response=1;
        @(negedge clk);timeout++;
      end
      check(timeout<2000,"requested live walk phase reached");
      check(!tr,"busy walker rejects second translation");
    end
    if(reuse==2)begin root=64'h4000;state.satp=64'h8001000000000004;end
    else if(reuse==1)state.satp=64'h8002000000000001;
    mapping(va,root,new_pa,0,global_map!=0,0);
    // All four architectural rs1/rs2 scopes use this conservative flush pin.
    // The full-core suite separately executes all four encodings.
    fence();gate_request=0;hold_response=0;
    if(phase==1)finish(old_pa+(va&4095),0,0);
    if(phase<2)start(va,requester!=0);
    finish(new_pa+(va&4095),0,0);
    check(restarts==before_restart+64'(phase>=2),"one stale accepted epoch is drained and restarted");
    if(phase==1)check(hits==before_hits+1,"hit result is completed before scope fence takes effect");
    start(va,requester!=0);finish(new_pa+(va&4095),0,0);
    $display("B4_CELL group=fence key=%0d/%0d/%0d/%0d/%0d",scope,phase,global_map,reuse,requester);cells++;
  endtask
  task automatic boundary_case(input int leaf,boundary,length,malformed,requester);
    logic[63:0] va,mask,pa;
    bit bad;
    reset_case();mask=(64'd1<<(12+9*leaf))-1;
    va=64'h40000000+(boundary==0?0:mask-(length==0?1:3));
    mapping(va,4096,64'h80000000,leaf,0,malformed!=0);pa=64'h80000000+(va&mask);
    bad=malformed!=0&&leaf>0;
    start(va,requester!=0);finish(pa,bad,requester!=0?12:13);
    if(boundary!=0)begin
      // Last halfword and the independent next-page translation used by a
      // crossing 32-bit fetch. Actual instruction assembly is tested at core.
      va=(va|mask)+1;mapping(va,4096,64'hc0000000,leaf,0,malformed!=0);
      fence();start(va,requester!=0);finish(64'hc0000000+(va&mask),bad,requester!=0?12:13);
    end
    $display("B4_CELL group=page key=%0d/%0d/%0d/%0d/%0d",leaf,boundary,length,malformed,requester);cells++;
  endtask
  task automatic pressure_case(input int requester,pressure,error_level);
    logic[63:0] va;int start_requests;
    reset_case();va=64'h40201234;mapping(va,4096,64'h80000000,0,0,0);
    response_delay=pressure==0?0:pressure==1?7:31;
    case(error_level)
      1:fail_address=4096+64'(va[38:30])*8;
      2:fail_address=8192+64'(va[29:21])*8;
      3:fail_address=12288+64'(va[20:12])*8;
      default:fail_address='1;
    endcase
    start_requests=requests;start(va,requester!=0);
    if(pressure==2)begin
      check(!tr,"bounded single-walk resource saturated");
      repeat(5)begin @(negedge clk);check(!tr,"saturation held while endpoint delays");end
    end
    finish(64'h80000234,error_level!=0,requester!=0?1:5);
    check(requests-start_requests==(error_level==0?3:error_level),"error terminates at exact independent walk level");
    $display("B4_CELL group=ptw_delay key=%0d/%0d/%0d",requester,pressure,error_level);cells++;
  endtask
  initial begin
    corrupt=$test$plusargs("CORRUPT_MMU");
    for(int scope=0;scope<4;scope++)for(int phase=0;phase<8;phase++)for(int g=0;g<2;g++)
      for(int reuse=0;reuse<3;reuse++)for(int requester=0;requester<2;requester++)fence_case(scope,phase,g,reuse,requester);
    for(int leaf=0;leaf<3;leaf++)for(int boundary=0;boundary<2;boundary++)for(int length=0;length<2;length++)
      for(int malformed=0;malformed<2;malformed++)for(int requester=0;requester<2;requester++)boundary_case(leaf,boundary,length,malformed,requester);
    for(int requester=0;requester<2;requester++)for(int pressure=0;pressure<3;pressure++)for(int error_level=0;error_level<4;error_level++)pressure_case(requester,pressure,error_level);
    $display("CPU05_B4_MMU_PASS cells=%0d checks=%0d requests=%0d",cells,checks,requests);$finish;
  end
endmodule
