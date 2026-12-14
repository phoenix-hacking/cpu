`timescale 1ns/1ps
// The production scoreboard backend executes the lesson's exact four decoded
// instructions. Independent expected values and architectural effects are fixed
// here; the DUT retirement helper is never used by the observer.
module cpu08_backlog7_lesson_trace;
 import cpu05_pkg::*; import cpu08_pkg::*;
 logic clk=0,rst=0,commit=1,flush=0;
 logic[1:0] valid,ready;uop_t dispatch[2];
 logic[4:0] unit_ready=31,result_ready;issue_t issue[5];result_t result[5];
 retire_t r0,r1;logic redirect,empty;logic[63:0] redirect_pc,x[32],f[32];
 allocation_t allocation[2];backend_debug_t debug;
 cpu08_backend #(.ENTRIES(4)) dut(.clk_i(clk),.rst_ni(rst),.dispatch_valid_i(valid),.dispatch_i(dispatch),.dispatch_ready_o(ready),
 .issue_ready_i(unit_ready),.issue_o(issue),.result_i(result),.result_ready_o(result_ready),.commit_ready_i(commit),.flush_i(flush),
 .retire0_o(r0),.retire1_o(r1),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));
 logic[63:0] expected_x[32],expected_value[32],tokens[32],pc[32],last_token[2];
 logic[4:0] rd[32];bit fault[32],accepted[32],launched[32],completed[32];
 int writes,allocated,retired,cycles,checks,holes;bit trapped,lesson;
 logic[63:0] div_token,add_token,load_token,young_token;
 function automatic uop_t op(input int n,input int destination,input logic[63:0] value);
  uop_t u;u='0;u.kind=OP_ALU;u.pc=64'h80000000+64'(n)*4;u.raw=32'h13;u.insn=u.raw;u.length=4;u.privilege=3;
  u.destination_valid=1;u.destination=5'(destination);u.predicted_pc=u.pc+4;
  return u;
 endfunction
 task automatic require(input bit okay,input string label);checks++;if(!okay)$fatal(1,"B7_LESSON_%s cycle=%0d",label,cycles);endtask
 task automatic observe_retire(input retire_t r);
  if(r.valid)begin
   require(retired<allocated,"PREFIX");require(r.pc==pc[retired]&&r.order==64'(retired),"ORDER");
   require(completed[retired],"BEFORE_COMPLETION");require(r.trap==fault[retired],"FAULT_OWNER");
   if(r.trap)begin
    require(r.cause==13&&!r.rd_write&&!r.fp_write&&!r.mem_valid,"PRECISE_FAULT");trapped=1;
   end else begin
    require(r.rd==rd[retired]&&r.rd_write&&r.rd_data==expected_value[retired],"VALUE");expected_x[r.rd]=r.rd_data;writes++;
   end
   $display("CPU08_LESSON_RETIRE cycle=%0d order=%0d pc=%h rd=%0d value=%0d trap=%0d cause=%0d",cycles,r.order,r.pc,r.rd,r.rd_data,r.trap,r.cause);
   retired++;
  end
 endtask
 task automatic step;
  #5;
  if(rst)begin
   last_token[0]=0;last_token[1]=0;
   if(lesson&&!dut.q[dut.head_q].done&&dut.count_q>1)begin
    if(dut.q[(int'(dut.head_q)+1)%4].done)begin holes++;require(!r0.valid&&!r1.valid,"COMPLETION_HOLE");end
   end
   observe_retire(r0);if(r0.trap)require(!r1.valid,"YOUNGER_FAULT_WRITE");observe_retire(r1);
   for(int p=0;p<5;p++)begin
    if(issue[p].valid&&unit_ready[p])for(int k=0;k<allocated;k++)if(tokens[k]==issue[p].token)begin
     require(!launched[k],"DUPLICATE_ISSUE");launched[k]=1;
     if(lesson)$display("CPU08_LESSON_ISSUE cycle=%0d unit=%0d token=%0d pc=%h",cycles,p,issue[p].token,issue[p].uop.pc);
    end
    if(result[p].valid&&result_ready[p])for(int k=0;k<allocated;k++)if(tokens[k]==result[p].token)begin
     require(launched[k]&&!completed[k],"COMPLETION_OWNER");completed[k]=1;
     if(lesson)$display("CPU08_LESSON_COMPLETE cycle=%0d token=%0d value=%0d fault=%0d",cycles,result[p].token,result[p].value,result[p].fault);
    end
   end
   for(int lane=0;lane<2;lane++)if(allocation[lane].valid)begin
    require(valid[lane]&&ready[lane],"ALLOCATION");tokens[allocated]=allocation[lane].token;last_token[lane]=allocation[lane].token;
    pc[allocated]=dispatch[lane].pc;rd[allocated]=dispatch[lane].destination;fault[allocated]=dispatch[lane].pc==64'h80000028;
    expected_value[allocated]=dispatch[lane].cause;allocated++;
   end
  end
  clk=1;#5;clk=0;cycles++;
  if(rst)for(int k=0;k<32;k++)require(x[k]==expected_x[k],"ARCHITECTURAL_EFFECT");
  require(cycles<180,"TIMEOUT");
 endtask
 task automatic send(input logic[63:0] token,input int unit_id,input logic[63:0] value,input bit is_fault);
  result[unit_id]='0;result[unit_id].valid=1;result[unit_id].token=token;result[unit_id].value=value;
  result[unit_id].fault=is_fault;result[unit_id].cause=is_fault?13:0;result[unit_id].next_pc=is_fault?64'h80000028:64'h80000030;
  step();for(int p=0;p<5;p++)result[p]='0;
 endtask
 task automatic initialize_register(input int n,input int destination,input logic[63:0] value);
  logic[63:0] token;dispatch[0]=op(n,destination,value);dispatch[0].cause=value;valid=1;step();token=last_token[0];valid=0;
  step();send(token,0,value,0);step();
 endtask
 initial begin
  valid=0;dispatch[0]='0;dispatch[1]='0;for(int p=0;p<5;p++)result[p]='0;
  for(int k=0;k<32;k++)begin expected_x[k]=0;expected_value[k]=0;tokens[k]=0;pc[k]=0;rd[k]=0;fault[k]=0;accepted[k]=0;launched[k]=0;completed[k]=0;end
  writes=0;allocated=0;retired=0;cycles=0;checks=0;holes=0;trapped=0;lesson=0;step();rst=1;
  initialize_register(0,6,84);initialize_register(1,7,7);initialize_register(2,9,7);initialize_register(3,10,9);
  initialize_register(4,12,64'h90000000);initialize_register(5,13,99);
  lesson=1;commit=0;
  dispatch[0]=op(8,5,12);dispatch[0].kind=OP_MDU;dispatch[0].raw=32'h027342b3;dispatch[0].insn=dispatch[0].raw;
  dispatch[0].source_used=3;dispatch[0].source_reg[0]=6;dispatch[0].source_reg[1]=7;dispatch[0].cause=12;
  dispatch[1]=op(9,8,16);dispatch[1].raw=32'h00a48433;dispatch[1].insn=dispatch[1].raw;
  dispatch[1].source_used=3;dispatch[1].source_reg[0]=9;dispatch[1].source_reg[1]=10;dispatch[1].cause=16;
  valid=3;step();div_token=last_token[0];add_token=last_token[1];
  dispatch[0]=op(10,11,0);dispatch[0].kind=OP_SERIAL;dispatch[0].raw=32'h00063583;dispatch[0].insn=dispatch[0].raw;
  dispatch[0].source_used=1;dispatch[0].source_reg[0]=12;dispatch[0].cause=0;
  dispatch[1]=op(11,13,1);dispatch[1].raw=32'h00100693;dispatch[1].insn=dispatch[1].raw;dispatch[1].cause=1;
  valid=3;step();load_token=last_token[0];young_token=last_token[1];valid=0;step();
  send(add_token,0,16,0);send(young_token,1,1,0);commit=1;step();step();
  require(x[5]==0&&x[8]==0&&x[13]==99,"HOLE_STATE");
  send(div_token,2,12,0);step();step();
  require(x[5]==12&&x[8]==16&&x[13]==99,"OLDER_PREFIX");
  send(load_token,4,0,1);step();step();
  require(trapped&&empty&&x[5]==12&&x[8]==16&&x[11]==0&&x[13]==99,"HANDLER_STATE");
  require(holes>0&&allocated==10&&retired==9&&writes==8,"NONVACUITY");
  $display("CPU08_LESSON_PASS allocations=%0d retirements=%0d writes=%0d completion_holes=%0d checks=%0d x5=%0d x8=%0d x11=%0d x13=%0d cause=13",allocated,retired,writes,holes,checks,x[5],x[8],x[11],x[13]);$finish;
 end
endmodule
