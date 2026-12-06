`timescale 1ns/1ps
module cpu08_execute_unit_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  logic clk,rst_n=0,ready,result_ready;
  initial begin clk=0;forever #5 clk=~clk;end
  issue_t issue;
  result_t result_value;
  logic[63:0] random_state,next_token;
  int operations,holds,resets,illegal_operations,busy_cycles,request_blocks;
  cpu08_muldiv dut(.clk_i(clk),.rst_ni(rst_n),.issue_i(issue),.ready_o(ready),
    .result_o(result_value),.result_ready_i(result_ready));
  function automatic logic[63:0] random64();
    random_state^=random_state<<13;random_state^=random_state>>7;random_state^=random_state<<17;
    return random_state;
  endfunction
  function automatic logic[63:0] expected(input logic word_op,input logic[2:0] function_code,input logic[63:0] a,b);
    logic signed[127:0] wide_a,wide_b;
    logic signed[255:0] product;
    logic[63:0] value;
    logic[31:0] word_value;
    wide_a=$signed({{64{a[63]}},a});wide_b=$signed({{64{b[63]}},b});
    if(function_code==2)wide_b=$signed({64'b0,b});
    if(function_code==3)begin wide_a=$signed({64'b0,a});wide_b=$signed({64'b0,b});end
    product=wide_a*wide_b;value=0;word_value=0;
    if(word_op)begin
      case(function_code)
        0:word_value=a[31:0]*b[31:0];
        4:begin
          if(b[31:0]==0)word_value='1;
          else if(a[31:0]==32'h80000000&&b[31:0]==32'hffffffff)word_value=32'h80000000;
          else word_value=$signed(a[31:0])/$signed(b[31:0]);
        end
        5:word_value=b[31:0]==0?'1:a[31:0]/b[31:0];
        6:begin
          if(b[31:0]==0)word_value=a[31:0];
          else if(a[31:0]==32'h80000000&&b[31:0]==32'hffffffff)word_value=0;
          else word_value=$signed(a[31:0])%$signed(b[31:0]);
        end
        7:word_value=b[31:0]==0?a[31:0]:a[31:0]%b[31:0];
        default:;
      endcase
      return {{32{word_value[31]}},word_value};
    end
    case(function_code)
      0:value=product[63:0];1,2,3:value=product[127:64];
      4:begin
        if(b==0)value='1;
        else if(a==64'h8000000000000000&&b==64'hffffffffffffffff)value=a;
        else value=$signed(a)/$signed(b);
      end
      5:value=b==0?'1:a/b;
      6:begin
        if(b==0)value=a;
        else if(a==64'h8000000000000000&&b==64'hffffffffffffffff)value=0;
        else value=$signed(a)%$signed(b);
      end
      7:value=b==0?a:a%b;
      default:;
    endcase
    return value;
  endfunction
  task automatic run_operation(input logic word_op,input logic[2:0] function_code,input logic[63:0] a,b,input int hold_cycles);
    result_t saved;
    logic[63:0] want;
    int elapsed;
    @(negedge clk);while(!ready)@(negedge clk);
    issue='0;issue.valid=1;issue.token=next_token;next_token++;
    issue.uop.pc=64'h80000020;issue.uop.length=4;
    issue.uop.insn={7'd1,5'd2,5'd1,function_code,5'd3,word_op?7'h3b:7'h33};
    issue.uop.raw=issue.uop.insn;issue.operand[0]=a;issue.operand[1]=b;
    want=expected(word_op,function_code,a,b);
    @(negedge clk);issue.valid=0;elapsed=0;
    while(!result_value.valid&&elapsed<70)begin
      if(ready)$fatal(1,"CPU08_MDU_READY_DURING_EXECUTION");
      @(negedge clk);elapsed++;busy_cycles++;
    end
    if(!result_value.valid)$fatal(1,"CPU08_MDU_TIMEOUT");
    if(result_value.token!=issue.token||result_value.next_pc!=64'h80000024)
      $fatal(1,"CPU08_MDU_OWNER");
    if(word_op&&function_code inside {1,2,3})begin
      if(!result_value.fault||result_value.cause!=2||result_value.tval!={32'b0,issue.uop.raw})$fatal(1,"CPU08_MDU_ILLEGAL");
      illegal_operations++;
    end else begin
      if(result_value.fault||result_value.value!=want)
        $fatal(1,"CPU08_MDU_VALUE word=%b function=%0d a=%h b=%h got=%h expected=%h",word_op,function_code,a,b,result_value.value,want);
      operations++;
    end
    saved=result_value;
    repeat(hold_cycles)begin
      @(negedge clk);
      if(result_value!==saved||ready)$fatal(1,"CPU08_MDU_HELD_RESULT");
      holds++;
    end
    issue.valid=0;result_ready=1;
    @(negedge clk);result_ready=0;
    if(result_value.valid||!ready)$fatal(1,"CPU08_MDU_RESULT_DRAIN");
  endtask
  task automatic request_backpressure;
    result_t saved;
    logic[63:0] first_token,second_token;
    int elapsed;
    @(negedge clk);while(!ready)@(negedge clk);
    issue='0;issue.valid=1;issue.token=next_token;next_token++;
    first_token=issue.token;
    issue.uop.pc=64'h80000020;issue.uop.length=4;
    issue.uop.insn=32'h0220c1b3;issue.uop.raw=issue.uop.insn;
    issue.operand[0]=64'd1234567;issue.operand[1]=64'd17;
    @(negedge clk);
    issue.token=next_token;next_token++;second_token=issue.token;
    issue.uop.insn=32'h0220b1b3;issue.uop.raw=issue.uop.insn;
    issue.operand[0]=64'hfedcba9876543210;issue.operand[1]=64'h0123456789abcdef;
    elapsed=0;
    while(!result_value.valid&&elapsed<70)begin
      if(ready)$fatal(1,"CPU08_MDU_REQUEST_ACCEPTED_WHILE_BUSY");
      request_blocks++;elapsed++;@(negedge clk);
    end
    if(!result_value.valid||result_value.token!=first_token||result_value.value!=expected(0,4,1234567,17))
      $fatal(1,"CPU08_MDU_FIRST_CHAIN_RESULT");
    operations++;saved=result_value;
    repeat(5)begin
      @(negedge clk);
      if(result_value!==saved||ready)$fatal(1,"CPU08_MDU_REQUEST_HELD_RESULT");
      request_blocks++;holds++;
    end
    result_ready=1;@(negedge clk);result_ready=0;
    if(!ready)$fatal(1,"CPU08_MDU_SECOND_REQUEST_NOT_READY");
    // The second request is held continuously until this actual acceptance.
    @(negedge clk);issue.valid=0;elapsed=0;
    while(!result_value.valid&&elapsed<70)begin @(negedge clk);elapsed++;busy_cycles++;end
    if(!result_value.valid||result_value.token!=second_token||result_value.value!=expected(0,3,64'hfedcba9876543210,64'h0123456789abcdef))
      $fatal(1,"CPU08_MDU_SECOND_CHAIN_RESULT");
    operations++;result_ready=1;@(negedge clk);result_ready=0;
  endtask
  task automatic reset_operation(input int phase);
    @(negedge clk);issue='0;issue.valid=1;issue.token=next_token;next_token++;
    issue.uop.insn=32'h0220c1b3;issue.uop.raw=issue.uop.insn;issue.uop.length=4;
    issue.operand[0]=64'h8123456789abcdef;issue.operand[1]=7;
    @(negedge clk);issue.valid=0;
    repeat(phase)@(negedge clk);
    rst_n=0;result_ready=0;issue='0;
    repeat(2)@(negedge clk);
    if(result_value.valid||!ready)$fatal(1,"CPU08_MDU_RESET_OWNER");
    rst_n=1;resets++;
    repeat(3)begin @(negedge clk);if(result_value.valid)$fatal(1,"CPU08_MDU_GHOST_AFTER_RESET");end
    run_operation(0,4,64'd177,64'd3,2);
  endtask
  task automatic reset_held_result;
    @(negedge clk);issue='0;issue.valid=1;issue.token=next_token;next_token++;
    issue.uop.insn=32'h0220c1b3;issue.uop.raw=issue.uop.insn;issue.uop.length=4;
    issue.operand[0]=5;issue.operand[1]=0;
    @(negedge clk);issue.valid=0;
    while(!result_value.valid)@(negedge clk);
    repeat(3)@(negedge clk);
    rst_n=0;issue='0;
    repeat(2)@(negedge clk);
    if(result_value.valid||!ready)$fatal(1,"CPU08_MDU_RESET_HELD_RESULT");
    rst_n=1;resets++;
    repeat(3)begin @(negedge clk);if(result_value.valid)$fatal(1,"CPU08_MDU_HELD_GHOST_AFTER_RESET");end
    run_operation(1,7,64'h00000000fffffffb,7,2);
  endtask
  initial begin
    logic[63:0] corners[12];
    int seed;
    seed=1;void'($value$plusargs("SEED=%d",seed));
    random_state=64'(seed)|1;next_token=1;issue='0;result_ready=0;
    operations=0;holds=0;resets=0;illegal_operations=0;busy_cycles=0;request_blocks=0;
    corners[0]=0;corners[1]=1;corners[2]='1;corners[3]=64'h8000000000000000;
    corners[4]=64'h7fffffffffffffff;corners[5]=64'hffffffff80000000;corners[6]=64'h0000000080000000;
    corners[7]=64'h00000000ffffffff;corners[8]=64'h000000007fffffff;corners[9]=2;
    corners[10]=64'h0123456789abcdef;corners[11]=64'hfedcba9876543210;
    repeat(4)@(negedge clk);rst_n=1;
    for(int word_op=0;word_op<2;word_op++)for(int fn=0;fn<8;fn++)begin
      if(word_op!=0&&fn inside {1,2,3})begin
        run_operation(1,3'(fn),corners[3],corners[2],3);
      end else begin
        for(int a=0;a<12;a++)for(int b=0;b<12;b++)run_operation(1'(word_op),3'(fn),corners[a],corners[b],(a+b)%7);
        repeat(128)run_operation(1'(word_op),3'(fn),random64(),random64(),int'(random64()%7));
      end
    end
    for(int phase=0;phase<64;phase+=4)reset_operation(phase);
    reset_held_result();
    request_backpressure();
    $display("CPU08_EXECUTE_PASS operations=%0d illegal=%0d holds=%0d resets=%0d busy_cycles=%0d request_blocks=%0d seed=%0d",operations,illegal_operations,holds,resets,busy_cycles,request_blocks,seed);
    $finish;
  end
endmodule
