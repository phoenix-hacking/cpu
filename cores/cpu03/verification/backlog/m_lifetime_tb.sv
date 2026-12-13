`timescale 1ns/1ps
// Exhaustive finite execution-phase product for the real iterative M unit.
// Expected arithmetic uses direct SV operators, not the DUT shift/add/divider.
module cpu03_m_lifetime_tb;
  logic clk, rst_n=0, abort_op=0, req=0, req_ready, rsp, rsp_ready=0, busy;
  logic [2:0] operation=0;
  logic [31:0] lhs=0,rhs=0,result;
  int cells=0, compared=0, idle_edges=0;
  initial begin clk=0; forever #5 clk=!clk; end
  rv32m_iterative dut(.clk_i(clk),.rst_ni(rst_n),.abort_i(abort_op),
    .req_valid_i(req),.req_ready_o(req_ready),.op_i(operation),.lhs_i(lhs),.rhs_i(rhs),
    .rsp_valid_o(rsp),.rsp_ready_i(rsp_ready),.result_o(result),.busy_o(busy));
  function automatic logic [31:0] oracle(input int op,input logic [31:0] a,b);
    logic signed [63:0] sa,sb,product;
    logic [63:0] ua,ub,up;
    sa={{32{a[31]}},a};sb={{32{b[31]}},b};ua={32'b0,a};ub={32'b0,b};
    case(op)
      0:begin up=ua*ub;return up[31:0];end
      1:begin product=sa*sb;return product[63:32];end
      2:begin product=sa*$signed(ub);return product[63:32];end
      3:begin up=ua*ub;return up[63:32];end
      4:if(b==0)return '1;else if(a=='h80000000 && b=='hffffffff)return a;else return 32'($signed(a)/$signed(b));
      5:if(b==0)return '1;else return a/b;
      6:if(b==0)return a;else if(a=='h80000000 && b=='hffffffff)return 0;else return 32'($signed(a)%$signed(b));
      default:if(b==0)return a;else return a%b;
    endcase
  endfunction
  task automatic issue(input int op,input logic [31:0] a,b);
    @(negedge clk);req=1;operation=3'(op);lhs=a;rhs=b;
    #1;if(!req_ready || busy || rsp)$fatal(1,"M_LIFETIME_ALLOCATE");
    @(negedge clk);req=0;
    if(!busy || rsp || req_ready)$fatal(1,"M_LIFETIME_OWNER");
  endtask
  task automatic reuse(input int op,input logic [31:0] a,b,input int hold);
    logic [31:0] expected;
    expected=oracle(op,a,b);
    issue(op,a,b);
    for(int cycle=0;cycle<32;cycle++)begin
      if(!busy || rsp || req_ready)$fatal(1,"M_LIFETIME_EARLY_RESULT cycle=%0d",cycle);
      @(negedge clk);
    end
    if(busy || !rsp || req_ready || result!==expected)$fatal(1,"M_LIFETIME_RESULT op=%0d got=%h expected=%h",op,result,expected);
    repeat(hold)begin
      @(negedge clk);
      if(busy || !rsp || req_ready || result!==expected)$fatal(1,"M_LIFETIME_HELD_RESULT");
    end
    rsp_ready=1;@(negedge clk);rsp_ready=0;
    if(busy || rsp || !req_ready)$fatal(1,"M_LIFETIME_CONSUME");
    compared++;
  endtask
  task automatic run_cell(input int op,age,input bit reset_action,accept_on_kill);
    bit old_result;
    rst_n=0;req=0;rsp_ready=0;abort_op=0;repeat(2)@(negedge clk);rst_n=1;
    issue(op,32'h81234567,32'h00000007);
    repeat(age)@(negedge clk);
    old_result=rsp;
    if(old_result!=(age>=32) || busy!=(age<32))$fatal(1,"M_LIFETIME_ANTECEDENT age=%0d",age);
    // Offer a colliding replacement request as the old owner is canceled.
    // The request is ignored on reset and explicitly backpressured on abort.
    req=1;operation=3'((op+3)%8);lhs=32'hcafebabe;rhs=32'h101;
    rsp_ready=accept_on_kill;
    if(reset_action)rst_n=0;else abort_op=1;
    #1;if(!reset_action && req_ready)$fatal(1,"M_LIFETIME_ABORT_ACCEPT");
    @(negedge clk);
    if(busy || rsp)$fatal(1,"M_LIFETIME_CANCEL op=%0d age=%0d reset=%0d",op,age,reset_action);
    req=0;rsp_ready=0;abort_op=0;rst_n=1;#1;
    if(!req_ready)$fatal(1,"M_LIFETIME_RELEASE");
    repeat(3)begin @(negedge clk);if(rsp || busy || !req_ready)$fatal(1,"M_LIFETIME_GHOST");idle_edges++;end
    // Different op, operands and result make a retained old response visible.
    reuse((op+1)%8,32'hffffffe9+32'(age),32'd3+32'(op),accept_on_kill ? 0 : 7);
    $display("CPU03_M_LIFETIME_CELL op=%0d age=%0d action=%0d ready=%0d held=%0d hits=1",op,age,reset_action,accept_on_kill,old_result);
    cells++;
  endtask
  initial begin
    repeat(2)@(negedge clk);rst_n=1;
    for(int op=0;op<8;op++)for(int age=0;age<40;age++)
      for(int action=0;action<2;action++)for(int ready=0;ready<2;ready++)
        run_cell(op,age,action!=0,ready!=0);
    if(cells!=1280 || compared!=1280 || idle_edges!=3840)$fatal(1,"M_LIFETIME_COUNT");
    $display("CPU03_M_LIFETIME_PASS cells=1280 compared=1280 idle_edges=3840");$finish;
  end
  initial begin #10000000;$fatal(1,"M_LIFETIME_TIMEOUT");end
endmodule
