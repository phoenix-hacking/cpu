`timescale 1ns/1ps
module cpu14_dtlb_tb #(
  parameter int ENTRIES=4,PORTS=1
);
  /* verilator lint_off BLKSEQ */ // Ordered independent testbench ledgers.
  import cpu05_pkg::*;import cpu11_pkg::*;
  logic clk;initial clk=0;always #5 clk=~clk;
  logic rst_n=0,invalidate=0,req_valid=0,req_ready,rsp_valid,rsp_ready=0;
  logic lower_valid,lower_ready=1,lower_rsp_valid=0,lower_rsp_ready;
  csr_state_t csr;
  translate_req_t req,lower_req;
  translate_rsp_t rsp,lower_rsp;
  logic lookup,fill,denied,walk;logic[1:0] occupancy;
  logic[63:0] accepted,hits,misses,fills,faults,port_stalls,walk_stalls,under_walk,flushes;
  translate_req_t owner[512];translate_rsp_t expected[512];
  bit known[512],submitted[512],walked[512],seen[512];
  int next_token=1,checks=0,cells=0,seed=1,observed_accepts,observed_responses;
  bit mutate_value,mutate_owner;
  cpu14_dtlb #(.ENTRIES(ENTRIES),.PORTS(PORTS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.csr_i(csr),.invalidate_i(invalidate),
    .req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),.rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .lower_valid_o(lower_valid),.lower_ready_i(lower_ready),.lower_req_o(lower_req),
    .lower_rsp_valid_i(lower_rsp_valid),.lower_rsp_ready_o(lower_rsp_ready),.lower_rsp_i(lower_rsp),
    .lookup_o(lookup),.fill_o(fill),.port_denied_o(denied),.walk_busy_o(walk),.response_occupancy_o(occupancy),
    .accepted_o(accepted),.hits_o(hits),.misses_o(misses),.fills_o(fills),.faults_o(faults),
    .port_stalls_o(port_stalls),.walk_stalls_o(walk_stalls),.hits_under_walk_o(under_walk),.context_flushes_o(flushes));
  task automatic check(input bit ok,input string id);
    checks++;assert(ok)else $fatal(1,"%s",id);
  endtask
  always @(posedge clk)if(rst_n)begin
    if(req_valid&&req_ready)begin
      check(req.token<512&&known[int'(req.token)]&&!submitted[int'(req.token)],"CPU14_DTLB_ACCEPT_OWNER");
      submitted[int'(req.token)]=1;observed_accepts++;
    end
    if(lower_valid&&lower_ready)begin
      check(lower_req.token<512&&submitted[int'(lower_req.token)]&&!walked[int'(lower_req.token)],"CPU14_DTLB_LOWER_OWNER");
      check(lower_req==owner[int'(lower_req.token)],"CPU14_DTLB_LOWER_REQUEST");walked[int'(lower_req.token)]=1;
    end
    if(rsp_valid&&rsp_ready)begin
      logic[63:0] observed_token,observed_pa;
      observed_token=rsp.token;observed_pa=rsp.pa;
      if(mutate_owner)observed_token=511;
      if(mutate_value)observed_pa^=1;
      check(observed_token<512&&submitted[int'(observed_token)]&&!seen[int'(observed_token)],"CPU14_DTLB_OWNER_ORACLE");
      check(observed_pa==expected[int'(observed_token)].pa,"CPU14_DTLB_PA_ORACLE");
      check(rsp.fault==expected[int'(observed_token)].fault&&rsp.cause==expected[int'(observed_token)].cause&&rsp.tval==expected[int'(observed_token)].tval,"CPU14_DTLB_PROTECTION_ORACLE");
      seen[int'(observed_token)]=1;observed_responses++;
    end
  end
  task automatic step;@(posedge clk);#1;endtask
  task automatic prepare(input logic[63:0] va,input logic[2:0] size,input bit store,
    input logic[63:0] pa,input bit fault,output int token);
    token=next_token++;check(token<511,"CPU14_DTLB_TEST_CAPACITY");
    owner[token]='0;owner[token].token=64'(token);owner[token].va=va;owner[token].size=size;owner[token].store=store;
    expected[token]='0;expected[token].token=64'(token);expected[token].pa=pa;expected[token].fault=fault;
    if(fault)begin expected[token].cause=store?15:13;expected[token].tval=va;end
    known[token]=1;
  endtask
  task automatic offer(input int token);
    int bound;bit handshake;
    req=owner[token];req_valid=1;bound=0;handshake=0;
    while(!handshake)begin #1;handshake=req_ready;step();bound++;check(bound<32,"CPU14_DTLB_REQUEST_TIMEOUT");end
    req_valid=0;
  endtask
  task automatic return_walk(input int token);
    int bound;bit handshake;
    bound=0;while(!walked[token])begin step();bound++;check(bound<32,"CPU14_DTLB_MISS_EXPECTED");end
    lower_rsp=expected[token];lower_rsp_valid=1;handshake=0;bound=0;
    while(!handshake)begin #1;handshake=lower_rsp_ready;step();bound++;check(bound<32,"CPU14_DTLB_RETURN_TIMEOUT");end
    lower_rsp_valid=0;
  endtask
  task automatic receive(input int token);
    int bound;bound=0;rsp_ready=1;
    while(!seen[token])begin step();bound++;check(bound<32,"CPU14_DTLB_RESPONSE_TIMEOUT");end
    rsp_ready=0;
  endtask
  task automatic access(input string name,input logic[63:0] va,input logic[2:0] size,input bit store,
    input logic[63:0] pa,input bit fault,input bit expect_hit);
    int token;logic[63:0] old_hits,old_misses;
    old_hits=hits;old_misses=misses;prepare(va,size,store,pa,fault,token);offer(token);
    if(!expect_hit)return_walk(token);
    receive(token);
    check(hits-old_hits==64'(expect_hit)&&misses-old_misses==64'(!expect_hit),"CPU14_DTLB_EXACT_KEY_ORACLE");
    cells++;$display("CPU14_DTLB_CELL name=%s entries=%0d ports=%0d hit=%0d token=%0d",name,ENTRIES,PORTS,expect_hit,token);
  endtask
  task automatic clear_context;
    invalidate=1;step();invalidate=0;step();
  endtask
  initial begin
    int a,b,c;logic[63:0] before_fills,before_stalls,before_hits;
    observed_accepts=0;observed_responses=0;
    mutate_value=$test$plusargs("MUTATE_VALUE");mutate_owner=$test$plusargs("MUTATE_OWNER");
    if($value$plusargs("SEED=%d",seed))begin end
    csr='0;csr.privilege=PRIV_M;req='0;lower_rsp='0;
    for(int i=0;i<512;i++)begin known[i]=0;submitted[i]=0;walked[i]=0;seen[i]=0;owner[i]='0;expected[i]='0;end
    repeat(3)step();rst_n=1;step();
    access("cold",64'h40001000,0,0,64'h80010000,0,0);
    access("exact",64'h40001000,0,0,64'h80010000,0,1);
    csr.mcycle=64'(seed+17);csr.minstret=5;csr.mip=8;step();
    access("unrelated-csr",64'h40001000,0,0,64'h80010000,0,1);
    access("byte-offset",64'h40001001,0,0,64'h80010001,0,0);
    access("size",64'h40001000,3,0,64'h80010000,0,0);
    access("direction",64'h40001000,3,1,64'h80010000,0,0);
    access("fault-first",64'h40002000,3,0,0,1,0);
    access("fault-repeat",64'h40002000,3,0,0,1,0);
    for(int context_field=0;context_field<5;context_field++)begin
      clear_context();access($sformatf("context-%0d-prime",context_field),64'h40001000,0,0,64'h80010000,0,0);
      case(context_field)
        0:csr.privilege=PRIV_S;
        1:csr.mstatus^=64'h40000;
        2:csr.satp^=64'h8000000000000001;
        3:csr.pmpcfg[0]^=8'h0b;
        4:csr.pmpaddr[0]^=54'h20004000;
        default:;
      endcase
      step();access($sformatf("context-%0d-miss",context_field),64'h40001000,0,0,64'h80010000,0,0);
    end
    clear_context();prepare(64'h40003000,3,0,64'h80030000,0,a);offer(a);
    lower_ready=0;csr.satp^=1;step();csr.satp^=1;step();lower_ready=1;
    before_fills=fills;return_walk(a);receive(a);
    check(fills==before_fills,"CPU14_DTLB_RESTORED_CONTEXT_FILL");
    access("context-restored",64'h40003000,3,0,64'h80030000,0,0);
    clear_context();prepare(64'h40004000,3,0,64'h80040000,0,a);offer(a);
    before_fills=fills;invalidate=1;return_walk(a);invalidate=0;receive(a);
    check(fills==before_fills,"CPU14_DTLB_INVALIDATE_FILL");
    access("invalidate-return",64'h40004000,3,0,64'h80040000,0,0);
    clear_context();access("parallel-prime",64'h40005000,3,0,64'h80050000,0,0);
    prepare(64'h40006000,3,0,64'h80060000,0,a);offer(a);
    access("hit-under-walk",64'h40005000,3,0,64'h80050000,0,1);
    prepare(64'h40005000,3,0,64'h80050000,0,b);
    before_stalls=port_stalls;before_hits=hits;
    req=owner[b];req_valid=1;lower_rsp=expected[a];lower_rsp_valid=1;#1;
    check(lower_rsp_ready&&fill,"CPU14_DTLB_COLLISION_FILL");
    check(req_ready==(PORTS==2)&&denied==(PORTS==1),"CPU14_DTLB_PORT_ORACLE");
    step();lower_rsp_valid=0;
    if(PORTS==1)begin check(!submitted[b],"CPU14_DTLB_DENIED_OWNER");offer(b);end
    else req_valid=0;
    check(occupancy==2,"CPU14_DTLB_COLLISION_OWNERS");
    repeat(3)step();receive(a);receive(b);
    check(port_stalls-before_stalls==64'(PORTS==1)&&hits-before_hits==1,"CPU14_DTLB_COLLISION_ACCOUNTING");
    cells++;$display("CPU14_DTLB_CELL name=lookup-fill entries=%0d ports=%0d hit=1 token=%0d",ENTRIES,PORTS,b);
    prepare(64'h40005000,3,0,64'h80050000,0,a);offer(a);
    prepare(64'h40005000,3,0,64'h80050000,0,b);offer(b);
    prepare(64'h40005000,3,0,64'h80050000,0,c);req=owner[c];req_valid=1;#1;
    check(!req_ready&&occupancy==2,"CPU14_DTLB_RESPONSE_PRESSURE");repeat(2)step();
    rsp_ready=1;#1;check(req_ready,"CPU14_DTLB_RESPONSE_RELEASE");step();req_valid=0;
    receive(b);receive(c);
    cells++;$display("CPU14_DTLB_CELL name=response-retention entries=%0d ports=%0d hit=1 token=%0d",ENTRIES,PORTS,c);
    check(!walk&&occupancy==0&&accepted==64'(observed_accepts)&&observed_accepts==observed_responses,"CPU14_DTLB_FINAL_LEDGER");
    check(under_walk==64'(1+(PORTS==2?1:0))&&faults==2,"CPU14_DTLB_REQUIRED_ACTIVITY");
    $display("CPU14_DTLB_PASS seed=%0d entries=%0d ports=%0d cells=%0d checks=%0d accepted=%0d hits=%0d misses=%0d fills=%0d faults=%0d collisions=%0d under_walk=%0d",seed,ENTRIES,PORTS,cells,checks,accepted,hits,misses,fills,faults,port_stalls,under_walk);
    $finish;
  end
endmodule
