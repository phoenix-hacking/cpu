`timescale 1ns/1ps
module cpu08_backlog7_negative #(parameter int CHECK=3)(input logic clk_i,input logic [2:0] program_kind,input logic [1:0] offer,
 input logic [4:0] accept_unit,complete_unit,input logic commit,flush,input logic [7:0] symbolic_data,input logic [4:0] observed_register,
 output logic [12:0] witness,output logic detected);
 import cpu05_pkg::*;import cpu08_pkg::*;
 logic rst=0,past_valid=0;
 always_ff @(posedge clk_i)begin rst<=1;past_valid<=1;end
 uop_t operation[2];logic [1:0] valid,ready;
 issue_t issue[5],pending[5];result_t response[5];logic [4:0] pending_valid,unit_ready,result_ready;
 retire_t retire0,retire1;logic redirect,empty;logic [63:0] redirect_pc,x[32],f[32];
 allocation_t allocation[2];backend_debug_t debug;logic [3:0] sent,retired;
 function automatic uop_t instruction(input logic [3:0] n);
  uop_t u;u='0;u.pc=64'(n)*4;u.raw=32'h13;u.insn=32'h13;u.length=4;u.kind=n[0]?OP_ALU:OP_MDU;
  u.destination_valid=1;u.destination=5'(1+n[0]);u.predicted_pc=0;
  if(program_kind==1||program_kind==5)begin
   u.kind=program_kind==5?OP_FP:OP_ALU;u.destination_fp=program_kind==5;
   u.source_used[0]=n!=0;u.source_fp[0]=program_kind==5;u.source_reg[0]=5'(2-n[0]);
  end
  if(program_kind==2)begin
   if(n<2)u.destination=1;
   else begin u.destination=2;u.source_used[0]=1;u.source_reg[0]=1;end
  end
  if(program_kind==3&&n==1)begin u.fault=1;u.cause=3;end
  if(program_kind==4&&n==0)begin u.fault=1;u.cause=3;end
  if(program_kind==6&&n==1)u.kind=OP_CONTROL;
  if(program_kind==7)begin u.kind=OP_SERIAL;u.serializing=1;end
  return u;
 endfunction
 cpu08_backend #(.ENTRIES(2)) dut(.clk_i,.rst_ni(rst),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
  .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),.commit_ready_i(commit),.flush_i(flush),
  .retire0_o(retire0),.retire1_o(retire1),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));
 always_comb begin
  valid={offer[1]&&offer[0]&&sent<5,offer[0]&&sent<6};
  for(int lane=0;lane<2;lane++)operation[lane]=instruction(sent+4'(lane));
  for(int unit_id=0;unit_id<5;unit_id++)begin
   unit_ready[unit_id]=accept_unit[unit_id]&&!pending_valid[unit_id];response[unit_id]='0;
   response[unit_id].valid=pending_valid[unit_id]&&complete_unit[unit_id];
   response[unit_id].token=pending[unit_id].token;response[unit_id].value={56'b0,symbolic_data}^pending[unit_id].token;
   response[unit_id].next_pc=pending[unit_id].uop.pc+4;
  end
 end
 always_ff @(posedge clk_i)begin
  if(!rst)begin witness<=0;sent<=0;retired<=0;pending_valid<=0;for(int unit_id=0;unit_id<5;unit_id++)pending[unit_id]<='0;end
  else begin
   if(past_valid)begin assume($stable(program_kind));assume($stable(symbolic_data));end
   sent<=sent+4'(allocation[0].valid)+4'(allocation[1].valid);
   retired<=retired+4'(retire0.valid)+4'(retire1.valid);
   for(int unit_id=0;unit_id<5;unit_id++)begin
    if(issue[unit_id].valid&&unit_ready[unit_id])begin pending_valid[unit_id]<=1;pending[unit_id]<=issue[unit_id];end
    if(response[unit_id].valid&&result_ready[unit_id])pending_valid[unit_id]<=0;
   end
   witness[0]<=witness[0]||(dut.count_q==2&&!dut.q[dut.head_q].done&&dut.q[!dut.head_q].done);
   witness[1]<=witness[1]||(retire0.valid&&retire0.trap&&retired==1);
   witness[2]<=witness[2]||(retire0.valid&&retire0.trap&&dut.count_q==2&&dut.q[!dut.head_q].launched);
   witness[3]<=witness[3]||allocation[1].valid;
   witness[4]<=witness[4]||retire1.valid;
   witness[5]<=witness[5]||debug.waw_stalls!=0;
   witness[6]<=witness[6]||(issue[0].valid&&!unit_ready[0]);
   witness[7]<=witness[7]||debug.result_conflicts!=0;
   witness[8]<=witness[8]||debug.stale_results!=0;
   witness[9]<=witness[9]||issue[FU_FP].valid;
   witness[10]<=witness[10]||(sent==6&&empty&&retired==6);
   witness[11]<=witness[11]||(redirect&&dut.count_q==2&&!dut.q[dut.head_q].done&&program_kind==6);
   for(int i=0;i<2;i++)if(dut.q[i].valid&&dut.q[i].ready[0]&&dut.q[i].source_token[0]!=0&&
     !(dut.q[0].valid&&dut.q[0].token==dut.q[i].source_token[0])&&!(dut.q[1].valid&&dut.q[1].token==dut.q[i].source_token[0]))witness[12]<=1;
  end
 end

 logic [2:0] violation;
 always_comb begin
  logic accepted_younger,accepted_stale;
  violation=0;accepted_younger=0;accepted_stale=0;
  for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p])begin
   logic live;live=0;
   for(int i=0;i<2;i++)if(dut.q[i].valid&&dut.q[i].token==response[p].token)live=1;
   if(!live)accepted_stale=1;
   if(dut.count_q==2&&dut.q[!dut.head_q].token==response[p].token)accepted_younger=1;
  end
  if(dut.q[0].valid&&dut.q[1].valid&&dut.q[0].uop.destination_valid&&dut.q[1].uop.destination_valid&&
   dut.q[0].uop.destination_fp==dut.q[1].uop.destination_fp&&(dut.q[0].uop.destination_fp||dut.q[0].uop.destination!=0))
   violation[0]=dut.q[0].uop.destination==dut.q[1].uop.destination;
  if(dut.count_q==2&&!dut.q[dut.head_q].done&&accepted_younger)
   violation[1]=dut.x_d[observed_register]!=dut.x_q[observed_register]||dut.f_d[observed_register]!=dut.f_q[observed_register];
  if(accepted_stale)for(int i=0;i<2;i++)if(dut.d[i].valid&&dut.d[i].done)
   violation[2]|=dut.d[i].result.token!=dut.d[i].token;
  detected=rst&&(CHECK==3? |violation : violation[CHECK]);
  assert(!detected);
 end
endmodule
