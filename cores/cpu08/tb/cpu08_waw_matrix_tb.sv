`timescale 1ns/1ps
// CPU08-V003: writers contend for one architectural name through
// completion, retirement, and same-edge scoreboard clear/reallocation.
// Synthetic FU values isolate producer identity from arithmetic semantics.
module cpu08_waw_matrix_tb;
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
  cpu08_backend #(.ENTRIES(4)) dut(.clk_i(clk),.rst_ni(rst_n),
    .dispatch_valid_i(dv),.dispatch_i(di),.dispatch_ready_o(dr),
    .issue_ready_i(ir),.issue_o(iq),.result_i(rq),.result_ready_o(rr),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire0_o(r0),.retire1_o(r1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug_state));

  task automatic require(input bit condition,input string message);
    checks++;
    if(!condition)$fatal(1,"CPU08_WAW_MATRIX cell=%s cycle=%0d %s",cell_name,cycles,message);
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
  function automatic uop_t writer(input int kind,input int dest);
    bit fp;
    uop_t u;
    fp=kind==4||kind==5;
    u='0;u.pc=pc_next;pc_next+=4;u.predicted_pc=u.pc+4;u.length=4;u.privilege=PRIV_M;
    case(kind)
      0:u.kind=OP_ALU;
      1:u.kind=OP_MDU;
      2,4:u.kind=OP_FP;
      6:u.kind=OP_CONTROL;
      default:u.kind=OP_SERIAL;
    endcase
    u.destination_valid=1;u.destination_fp=fp;u.destination=5'(dest);
    u.insn=32'h13|(32'(dest)<<7);u.raw=u.insn;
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
  function automatic bit name_busy(input bit fp,input int dest);
    return fp?debug_state.fp_busy[dest]:debug_state.integer_busy[dest];
  endfunction
  task automatic run_cell(input int old_kind,input int new_kind,input int state,input bit simultaneous,input int dest);
    uop_t a,b;
    logic[63:0] ta,tb;
    bit fp;
    int timeout_count;
    fp=new_kind==4||new_kind==5;
    cell_name=$sformatf("old=%0d:new=%0d:state=%0d:same=%0d:reg=%0d",old_kind,new_kind,state,simultaneous,dest);
    reset_core();a=writer(old_kind,dest);b=writer(new_kind,dest);ta=0;tb=0;
    b.source_used=3'b111;b.source_fp={3{fp}};b.source_reg={3{5'(dest)}};
    if(state==0)begin
      require(!name_busy(fp,dest),"free name has no reservation");
      dispatch_one(b,tb);
    end else begin
      dispatch_one(a,ta);wait_issue(ta);
      require(name_busy(fp,dest),"executing writer keeps architectural name reserved");
      if(state==2)complete(ta,64'h1122334455667788);
      dv=1;di[0]=b;#1;require(!dr[0],"second writer offered to a reserved architectural name");step();
      require(!seen_allocation[0].valid&&!seen_r0.valid,"second writer blocked while older writer remains live");
      require(name_busy(fp,dest),"completion alone cannot release WAW reservation");
      if(state==1)begin
        complete(ta,64'h1122334455667788);
        require(!seen_allocation[0].valid&&!seen_r0.valid,"completion edge cannot allocate second writer");
      end
      if(!simultaneous)dv=0;
      commit_ready=1;step();commit_ready=0;dv=0;
      require(seen_r0.valid&&seen_r0.pc==a.pc&&!seen_r1.valid,"older writer retires exactly once");
      require((fp?f[dest]:x[dest])==64'h1122334455667788,"older value preserved at retirement");
      if(simultaneous)begin
        require(seen_allocation[0].valid,"retirement frees name for same-edge replacement");
        tb=seen_allocation[0].token;
      end else begin
        require(!name_busy(fp,dest),"retirement releases reservation with no replacement");
        dispatch_one(b,tb);
      end
      require(seen_allocation[0].source_token==0,"replacement reads committed predecessor after retirement");
    end
    require(name_busy(fp,dest),"new writer owns reservation");
    wait_issue(tb);
    require(accepted[tb].operand=={3{state==0?64'd0:64'h1122334455667788}},"new writer sees correct predecessor operands");
    complete(tb,64'hcafef00d76543210);
    require(name_busy(fp,dest),"new completed writer retains reservation until retirement");
    commit_ready=1;timeout_count=0;
    while(!empty&&timeout_count<12)begin step();timeout_count++;end
    require(empty&&!name_busy(fp,dest),"queue and reservation drain together");
    require((fp?f[dest]:x[dest])==64'hcafef00d76543210,"new writer commits exact distinct value");
    require(x[0]==0,"integer zero remains unchanged");
    $display("CPU08_WAW_CELL %s",cell_name);cells++;
  endtask
  initial begin
    rst_n=0;
    @(negedge clk);
    // Zero is excluded only for integer destinations: it never reserves a name.
    // FP f0 is writable and appears in the full FP register sweep.
    for(int new_kind=0;new_kind<7;new_kind++)
      for(int dest=((new_kind==4||new_kind==5)?0:1);dest<32;dest++)begin
        run_cell(-1,new_kind,0,0,dest);
        for(int old_kind=0;old_kind<7;old_kind++)if(((old_kind==4||old_kind==5)==(new_kind==4||new_kind==5)))
          for(int state=1;state<3;state++)for(int same=0;same<2;same++)
            run_cell(old_kind,new_kind,state,1'(same),dest);
      end
    require(cells==3831,"every declared reachable matrix cell executed");
    $display("CPU08_WAW_MATRIX_PASS cells=%0d checks=%0d cycles=%0d",cells,checks,cycles);$finish;
  end
endmodule
