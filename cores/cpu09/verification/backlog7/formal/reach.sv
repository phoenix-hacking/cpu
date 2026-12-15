`timescale 1ns/1ps
// Reset-reachable cover and actual-RTL mutation observer. Completed responses
// remain valid with identical payload until accepted, including across flush.
module cpu09_backlog7_reach #(parameter int CHECK=0)(
  input logic clk_i,input logic [2:0] program_kind,input logic [1:0] offer,
  input logic [4:0] accept_unit,complete_unit,input logic commit,flush,
  input logic [7:0] symbolic_data,
  output logic [15:0] witness,output logic detected
);
  import cpu05_pkg::*;import cpu08_pkg::*;
  logic rst=0,past_valid=0;
  always_ff @(posedge clk_i)begin rst<=1;past_valid<=1;end
  uop_t operation[2];logic [1:0] valid,ready;
  issue_t issue[5],pending[5];result_t response[5];
  logic [4:0] pending_valid,finished,unit_ready,result_ready;
  retire_t retire0,retire1;logic redirect,empty;logic [63:0] redirect_pc,x[32],f[32];
  allocation_t allocation[2];backend_debug_t debug;logic [3:0] sent,retired;
  function automatic uop_t instruction(input logic [3:0] n);
    uop_t u;u='0;u.pc=64'(n)*4;u.raw=32'h13;u.insn=32'h13;u.length=4;
    u.kind=n[0]?OP_ALU:OP_MDU;u.destination_valid=1;u.destination=5'(1+n[0]);u.predicted_pc=0;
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
    if(program_kind==7)begin u.kind=OP_FP;u.destination_fp=1;u.destination=1;end
    return u;
  endfunction
  cpu09_backend #(.ENTRIES(2)) dut(
    .clk_i,.rst_ni(rst),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
    .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),
    .commit_ready_i(commit),.flush_i(flush),.retire0_o(retire0),.retire1_o(retire1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocation),.debug_o(debug));
  always_comb begin
    valid={offer[1]&&offer[0]&&sent<5,offer[0]&&sent<6};
    for(int lane=0;lane<2;lane++)operation[lane]=instruction(sent+4'(lane));
    for(int p=0;p<5;p++)begin
      unit_ready[p]=accept_unit[p]&&!pending_valid[p];response[p]='0;
      response[p].valid=pending_valid[p]&&(finished[p]||complete_unit[p]);
      response[p].token=pending[p].token;response[p].value={56'b0,symbolic_data}^pending[p].token;
      response[p].next_pc=pending[p].uop.pc+4;
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst)begin
      witness<=0;sent<=0;retired<=0;pending_valid<=0;finished<=0;
      for(int p=0;p<5;p++)pending[p]<='0;
    end else begin
      if(past_valid)begin assume($stable(program_kind));assume($stable(symbolic_data));end
      sent<=sent+4'(allocation[0].valid)+4'(allocation[1].valid);
      retired<=retired+4'(retire0.valid)+4'(retire1.valid);
      for(int p=0;p<5;p++)begin
        if(issue[p].valid&&unit_ready[p])begin pending_valid[p]<=1;pending[p]<=issue[p];end
        if(response[p].valid&&!result_ready[p])finished[p]<=1;
        if(response[p].valid&&result_ready[p])begin pending_valid[p]<=0;finished[p]<=0;end
      end
      witness[0]<=witness[0]||(dut.count_q==2&&!dut.rob_q[dut.head_q].done&&dut.rob_q[!dut.head_q].done);
      witness[1]<=witness[1]||(retire0.valid&&retire0.trap&&retired==1);
      witness[2]<=witness[2]||(retire0.valid&&retire0.trap&&dut.count_q==2&&dut.rob_q[!dut.head_q].accepted);
      witness[3]<=witness[3]||allocation[1].valid;
      witness[4]<=witness[4]||retire1.valid;
      witness[5]<=witness[5]||(dut.count_q==2&&dut.rob_q[0].uop.destination_valid&&dut.rob_q[1].uop.destination_valid&&
        !dut.rob_q[0].uop.destination_fp&&!dut.rob_q[1].uop.destination_fp&&dut.rob_q[0].uop.destination==dut.rob_q[1].uop.destination);
      witness[6]<=witness[6]||(issue[0].valid&&!unit_ready[0]);
      witness[7]<=witness[7]||debug.result_conflicts!=0;
      witness[8]<=witness[8]||debug.stale_results!=0;
      witness[9]<=witness[9]||issue[FU_FP].valid;
      witness[10]<=witness[10]||(sent==6&&empty&&retired==6);
      witness[11]<=witness[11]||(redirect&&dut.count_q==2&&!dut.rob_q[dut.head_q].done&&program_kind==6);
      for(int i=0;i<2;i++)begin
        if(dut.rob_q[i].valid&&dut.rob_q[i].ready[0]&&dut.rob_q[i].source_token[0]!=0&&
          !(dut.rob_q[0].valid&&dut.rob_q[0].token==dut.rob_q[i].source_token[0])&&
          !(dut.rob_q[1].valid&&dut.rob_q[1].token==dut.rob_q[i].source_token[0]))witness[12]<=1;
        if(retire0.valid&&!retire0.trap&&retire0.rd_write&&dut.rob_d[i].valid&&dut.rob_d[i].uop.destination_valid&&
          !dut.rob_d[i].uop.destination_fp&&dut.rob_d[i].uop.destination==retire0.rd&&
          dut.xmap_q[retire0.rd]!=0&&dut.xmap_q[retire0.rd]!=dut.rob_q[dut.head_q].token&&
          dut.rob_d[i].token==dut.xmap_q[retire0.rd]&&
          dut.xmap_d[retire0.rd]==dut.rob_d[i].token)witness[13]<=1;
        if(dut.count_q==2&&dut.rob_q[0].uop.destination_valid&&dut.rob_q[1].uop.destination_valid&&
          dut.rob_q[0].uop.destination_fp&&dut.rob_q[1].uop.destination_fp&&
          dut.rob_q[0].uop.destination==dut.rob_q[1].uop.destination)witness[14]<=1;
        for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p]&&dut.rob_q[i].valid&&dut.rob_q[i].accepted&&!dut.rob_q[i].done&&
          response[p].token!=dut.rob_q[i].token&&response[p].token[0]==dut.rob_q[i].token[0]&&
          dut.rob_d[i].valid&&dut.rob_d[i].token==dut.rob_q[i].token&&!dut.rob_d[i].done)witness[15]<=1;
      end
    end
  end
  // A different observer is used for each actual RTL mutant. It uses ordered
  // live versions or stored result identity, never the mutated predicate itself.
  logic bad_map,bad_lifetime;
  always_comb begin
    bad_map=0;bad_lifetime=0;
    for(int r=0;r<4;r++)begin
      logic [63:0] expected;
      expected=0;
      for(int i=0;i<2;i++)if(dut.rob_q[i].valid&&dut.rob_q[i].uop.destination_valid&&!dut.rob_q[i].uop.destination_fp&&
        dut.rob_q[i].uop.destination==5'(r)&&r!=0&&dut.rob_q[i].token>expected)expected=dut.rob_q[i].token;
      bad_map|=dut.xmap_q[r]!=expected;
    end
    for(int i=0;i<2;i++)if(dut.rob_d[i].valid&&dut.rob_d[i].done)bad_lifetime|=dut.rob_d[i].result.token!=dut.rob_d[i].token;
    detected=rst&&((CHECK==1&&bad_map)||(CHECK==2&&bad_lifetime));
    if(CHECK!=0)assert(!detected);
  end
  if(CHECK==0)for(genvar n=0;n<16;n++)begin: reached
    always_ff @(posedge clk_i)if(rst)cover(witness[n]);
  end
endmodule
