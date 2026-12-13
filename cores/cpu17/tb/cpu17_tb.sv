`timescale 1ns/1ps
// Collision sweep through the implemented arithmetic cluster, two vector
// engines and the five real return banks. Retirement is checked separately
// with complete programs in cpu17_program_tb.
module cpu17_tb #(parameter bit USE_UVM=0);
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  bit clk,rst_n,finished;
  always #5 clk=~clk;
  int unsigned seed,epoch;
  issue_t op[2][FU_COUNT];
  logic [PORTS-1:0] grant[2];
  logic [FU_COUNT-1:0] take[2],reserved[2],fire[2];
  logic [1:0] vfire,vready;
  result_t result[2][FU_COUNT],serial[2];
  owner_t owner[2][FU_COUNT];
  cpu17_execution dut(.clk_i(clk),.rst_ni(rst_n),.epoch_i(epoch),.issue_i(op),.grant_o(grant),
    .serial_fire_i(vfire),.serial_i(serial),.serial_ready_o(vready),.result_o(result),
    .ready_i(take),.owner_o(owner),.reserved_o(reserved));
  for (genvar h=0;h<2;h++) begin: vector_service
    cpu16_pkg::command_t cmd;
    cpu16_pkg::completion_t done;
    logic ready,valid;
    assign cmd='{epoch:epoch,tag:op[h][FU_SERIAL].token,pc:op[h][FU_SERIAL].uop.pc,
                 insn:op[h][FU_SERIAL].uop.insn,default:'0};
    assign vfire[h]=ready && op[h][FU_SERIAL].valid && !reserved[h][FU_SERIAL];
    assign fire[h]={vfire[h],grant[h]};
    cpu17_vector vector(.clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(vfire[h]),.cmd_ready_o(ready),
      .cmd_i(cmd),.beat_i('0),.beat_grant_i(1'b1),.done_valid_o(valid),.done_ready_i(vready[h]),.done_o(done),
      .req_ready_i(1'b0),.rsp_valid_i(1'b0),.rsp_i('0));
    assign serial[h]='{valid:valid,token:done.tag,value:done.scalar,next_pc:done.pc+4,
                       fault:done.trap,flags:done.fflags,default:'0};
    always @(posedge clk) if (rst_n && valid)
      if (done.epoch!=epoch || done.rd!=owner[h][FU_SERIAL].rd ||
          done.pc!=owner[h][FU_SERIAL].pc) $fatal(1,"CPU17_VECTOR_IDENTITY");
  end
  int trials;
  task automatic pair_test(int kind,bit same_pc,same_tag,both);
    int p;
    logic [1:0] got,ack;
    issue_t expected_op[2];
    logic [63:0] answer[2];
    p=kind==0 ? FU_ALU0 : kind==1 ? FU_FP : FU_SERIAL;
    got=0;
    for(int h=0;h<2;h++) begin
      issue_t x;
      x='0;
      x.valid=1;
      x.token=64'(seed)+64'(trials)*4+64'(h==1 && !same_tag);
      x.uop.pc=64'h80000000+64'(trials)*8+64'(h==1 && !same_pc)*4;
      x.uop.length=4;
      x.uop.destination_valid=1;
      x.uop.destination=5'(10+h);
      case(kind)
        0:begin
          x.uop.insn={12'd5,5'd1,3'd0,x.uop.destination,7'h13};
          x.operand[0]=64'(h)*27+64'(trials);
          answer[h]=x.operand[0]+5;
        end
        1:begin
          x.uop.kind=OP_FP;
          x.uop.destination_fp=1;
          x.uop.insn={7'd0,5'd2,5'd1,3'd0,x.uop.destination,7'h53};
          x.operand[0]=h==0 ? 64'hffffffff3f800000 : 64'hffffffff40000000;
          x.operand[1]=x.operand[0];
          answer[h]=h==0 ? 64'hffffffff40000000 : 64'hffffffff40800000;
        end
        default:begin
          x.uop.kind=OP_SERIAL;
          x.uop.insn={2'b11,10'd16,5'(3+h),3'd7,x.uop.destination,7'h57};
          answer[h]=64'(3+h);
        end
      endcase
      x.uop.raw=x.uop.insn;
      op[h][p]=x;
      expected_op[h]=x;
    end
    while (!(&got)) begin
      @(posedge clk);
      for (int h=0;h<2;h++) if(fire[h][p]) begin
        if(got[h]) $fatal(1,"CPU17_DUPLICATE_ISSUE");
        got[h]=1;
      end
      @(negedge clk);
      for (int h=0;h<2;h++) if(got[h]) op[h][p]='0;
    end
    while (!result[0][p].valid || !result[1][p].valid) @(negedge clk);
    repeat (2) @(negedge clk);
    ack=0;
    while(!(&ack)) begin
      take[0][p]=!ack[0];
      take[1][p]=both || ack[0];
      @(posedge clk);
      for (int h=0;h<2;h++) if(take[h][p]) begin
        result_t r;
        owner_t id;
        issue_t x;
        x=expected_op[h];
        r=result[h][p];
        id=owner[h][p];
        if (ack[h] || !reserved[h][p] || !r.valid || r.fault || r.flags!=0 ||
            r.token!=x.token || r.value!==answer[h] || r.next_pc!=x.uop.pc+4 ||
            id.hart!=bit'(h) || id.epoch!=epoch || id.pc!=x.uop.pc ||
            id.token!=x.token || !id.writes || id.fp!=(kind==1) || id.rd!=5'(10+h))
          $fatal(1,"CPU17_PAIR_DATA hart=%0d kind=%0d expected=%h got=%h",h,kind,answer[h],r.value);
        ack[h]=1;
      end
      @(negedge clk);
    end
    for (int h=0;h<2;h++) begin
      take[h]=0;
      if (reserved[h]!=0 || result[h][p].valid) $fatal(1,"CPU17_PAIR_LEAK");
    end
    trials++;
  endtask
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=17;
    epoch=seed+32'h17000000;
    repeat(4) @(negedge clk);
    rst_n=1;
    for(int k=0;k<3;k++)
      for(int m=0;m<8;m++) pair_test(k,m[2],m[1],m[0]);
    $display("CPU17_PAIRS_PASS seed=%0d pairs=%0d",seed,trials);
    finished=1;
    if (!USE_UVM) $finish;
  end
  initial begin
    repeat(2000) @(posedge clk);
    $fatal(1,"CPU17_PAIR_WATCHDOG");
  end
endmodule
