`timescale 1ns/1ps
// CPU09-V003: all architectural names, current/younger map owners, and
// retirement with no rename, a consumer, or a writer/consumer rename bundle.
// Synthetic FU values isolate producer identity from arithmetic semantics.
module cpu09_map_matrix_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic[1:0] dv,dr;
  uop_t di[2];
  logic[FU_COUNT-1:0] ir,rr;
  issue_t iq[FU_COUNT];
  result_t rq[FU_COUNT];
  logic commit_ready,flush,redirect,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t r0,r1,seen_r0,seen_r1;
  allocation_t allocation[2],seen_allocation[2];
  backend_debug_t debug_state;
  issue_t accepted[longint unsigned];
  int accepted_port[longint unsigned];
  logic[63:0] pc_next=64'h80000000;
  int checks=0,cells=0,cycles=0;
  string cell_name;
  cpu09_backend #(.ENTRIES(4)) dut(.clk_i(clk),.rst_ni(rst_n),
    .dispatch_valid_i(dv),.dispatch_i(di),.dispatch_ready_o(dr),
    .issue_ready_i(ir),.issue_o(iq),.result_i(rq),.result_ready_o(rr),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire0_o(r0),.retire1_o(r1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug_state));

  task automatic require(input bit condition,input string message);
    checks++;
    if(!condition)$fatal(1,"CPU09_MAP_MATRIX cell=%s cycle=%0d %s",cell_name,cycles,message);
  endtask
  task automatic step;
    #1;
    seen_r0=r0;seen_r1=r1;
    for(int lane=0;lane<2;lane++)seen_allocation[lane]=allocation[lane];
    for(int p=0;p<FU_COUNT;p++)if(iq[p].valid&&ir[p])begin
      require(!accepted.exists(iq[p].token),"duplicate accepted issue");
      accepted[iq[p].token]=iq[p];accepted_port[iq[p].token]=p;
    end
    @(posedge clk);cycles++;
    #1;
    require(!redirect,"unexpected recovery");
    @(negedge clk);
  endtask
  task automatic reset_core;
    rst_n=0;dv=0;di[0]='0;di[1]='0;ir='1;commit_ready=0;flush=0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    accepted.delete();accepted_port.delete();
    repeat(3)step();rst_n=1;step();
    require(empty&&debug_state.occupancy==0,"reset empty state");
    for(int r=0;r<32;r++)require(x[r]==0&&f[r]==0,"reset architectural values");
  endtask
  function automatic uop_t writer(input bit fp,input int dest);
    uop_t u;
    u='0;u.pc=pc_next;pc_next+=4;u.predicted_pc=u.pc+4;u.length=4;u.privilege=PRIV_M;
    u.kind=fp?OP_FP:OP_ALU;u.destination_valid=1;u.destination_fp=fp;u.destination=5'(dest);
    u.insn=32'h13|(32'(dest)<<7);u.raw=u.insn;
    return u;
  endfunction
  function automatic uop_t reader(input bit fp,input int source);
    uop_t u;
    u=writer(fp,source==31?30:31);
    u.source_used=3'b111;u.source_fp={3{fp}};
    u.source_reg={3{5'(source)}};
    return u;
  endfunction
  task automatic dispatch_one(input uop_t u,output logic[63:0] token);
    dv=1;di[0]=u;di[1]='0;step();dv=0;
    require(seen_allocation[0].valid&&!seen_allocation[1].valid,"single dispatch accepted");
    token=seen_allocation[0].token;
  endtask
  task automatic wait_issue(input logic[63:0] token);
    int wait_cycles;
    wait_cycles=0;
    while(!accepted.exists(token)&&wait_cycles<12)begin step();wait_cycles++;end
    require(accepted.exists(token),"ready operation eventually issued");
  endtask
  task automatic complete(input logic[63:0] token,input logic[63:0] value);
    int port_id;
    wait_issue(token);port_id=accepted_port[token];
    rq[port_id]='0;rq[port_id].valid=1;rq[port_id].token=token;rq[port_id].value=value;
    rq[port_id].next_pc=accepted[token].uop.pc+4;
    #1;require(rr[port_id],"uncontended response accepted");step();rq[port_id]='0;
  endtask
  task automatic run_cell(input bit fp,input int dest,input bit younger,input int rename_mode);
    uop_t a,b,c,d;
    logic[63:0] ta,tb,tc,td,expected_owner,expected_value;
    int timeout_count;
    bit zero;
    zero=!fp&&dest==0;
    cell_name=$sformatf("ns=%s:reg=%0d:owner=%s:rename=%0d",fp?"fp":"int",dest,
                       zero?"zero":(younger?"younger":"self"),rename_mode);
    reset_core();a=writer(fp,dest);b=writer(fp,dest);c=writer(fp,dest);d=reader(fp,dest);
    dispatch_one(a,ta);tb=0;tc=0;td=0;
    if(younger)dispatch_one(b,tb);
    complete(ta,64'h1122334455667788);
    if(younger)wait_issue(tb);
    require((fp?dut.fmap_q[dest]:dut.xmap_q[dest])==(zero?64'd0:(younger?tb:ta)),"pre-retire owner");
    commit_ready=1;
    if(rename_mode==1)begin dv=1;di[0]=d;end
    if(rename_mode==2)begin dv=3;di[0]=c;di[1]=d;end
    step();dv=0;commit_ready=0;
    require(seen_r0.valid&&seen_r0.pc==a.pc&&!seen_r1.valid,"single older writer retirement");
    require(seen_r0.rd_write==(!fp&&!zero)&&seen_r0.fp_write==fp,"retirement destination class");
    require((fp?f[dest]:x[dest])==(zero?64'd0:64'h1122334455667788),"older value committed exactly");
    expected_owner=zero?64'd0:(younger?tb:64'd0);
    if(rename_mode==2)begin
      require(seen_allocation[0].valid&&seen_allocation[1].valid,"writer/reader contiguous rename");
      tc=seen_allocation[0].token;td=seen_allocation[1].token;
      expected_owner=zero?64'd0:tc;
      require(seen_allocation[1].source_token=={3{expected_owner}},"same-edge writer precedes all consumer sources");
    end else if(rename_mode==1)begin
      require(seen_allocation[0].valid&&!seen_allocation[1].valid,"same-edge consumer rename");
      td=seen_allocation[0].token;
      require(seen_allocation[0].source_token=={3{expected_owner}},"retirement retains only youngest pending owner");
    end
    require((fp?dut.fmap_q[dest]:dut.xmap_q[dest])==expected_owner,"post-retire map follows live youngest writer");
    if(rename_mode==0)begin
      dispatch_one(d,td);
      require(seen_allocation[0].source_token=={3{expected_owner}},"later consumer sees post-retire map");
    end
    if(younger)complete(tb,64'h8877665544332211);
    if(rename_mode==2)complete(tc,64'hcafef00d76543210);
    wait_issue(td);
    expected_value=zero?64'd0:(rename_mode==2?64'hcafef00d76543210:
                              (younger?64'h8877665544332211:64'h1122334455667788));
    require(accepted[td].operand=={3{expected_value}},"consumer captures independently expected youngest value");
    require(accepted[td].source_token=={3{expected_owner}},"consumer retains exact youngest lifetime");
    complete(td,64'h5a5ac3c396966969);
    commit_ready=1;timeout_count=0;
    while(!empty&&timeout_count<12)begin step();timeout_count++;end
    require(empty,"queue drained after map transition");
    require((fp?f[int'(d.destination)]:x[int'(d.destination)])==64'h5a5ac3c396966969,"consumer value committed");
    require((fp?dut.fmap_q[dest]:dut.xmap_q[dest])==0,"map clears after last writer retirement");
    require(x[0]==0&&dut.xmap_q[0]==0,"integer zero never owns a producer");
    $display("CPU09_MAP_CELL %s",cell_name);cells++;
  endtask
  initial begin
    rst_n=0;
    @(negedge clk);
    for(int fp=0;fp<2;fp++)for(int dest=0;dest<32;dest++)
      for(int younger=0;younger<2;younger++)if(fp!=0||dest!=0||younger==0)
        for(int rename_mode=0;rename_mode<3;rename_mode++)run_cell(1'(fp),dest,1'(younger),rename_mode);
    require(cells==381,"every declared reachable matrix cell executed");
    $display("CPU09_MAP_MATRIX_PASS cells=%0d checks=%0d cycles=%0d",cells,checks,cycles);$finish;
  end
endmodule
