`timescale 1ns/1ps
// Reset-reachable witnesses and independent actual-RTL mutation observers.
// This environment schedules uops and retains accepted FU jobs across flush.
module cpu10_backlog7_reach #(parameter int CHECK=0)(
  input logic clk_i,input logic [3:0] program_kind,input logic [1:0] offer,
  input logic [4:0] accept_unit,complete_unit,input logic commit,flush,
  input logic [7:0] symbolic_data,
  output logic [19:0] witness,output logic detected
);
  import cpu05_pkg::*;import cpu08_pkg::*;
  logic rst=0,past_valid=0;
  always_ff @(posedge clk_i)begin rst<=1;past_valid<=1;end
  uop_t operation[2];logic [1:0] valid,ready;
  issue_t issue[5],pending[5];result_t response[5];
  logic [4:0] pending_valid,finished,unit_ready,result_ready,pending_destination,pending_fp;
  logic [7:0] pending_physical[5];
  retire_t retire0,retire1;logic redirect,empty;logic [63:0] redirect_pc,x[32],f[32];
  allocation_t allocation[2];backend_debug_t debug;logic [3:0] sent,retired;
  logic branch_seen,reused_before_recovery;logic [7:0] original_physical;
  function automatic uop_t instruction(input logic [3:0] n);
    uop_t u;u='0;u.pc=64'(n)*4;u.raw=32'h13;u.insn=32'h13;u.length=4;
    u.kind=n[0]?OP_ALU:OP_MDU;u.destination_valid=1;u.destination=5'(1+n[0]);u.predicted_pc=0;
    case(program_kind)
      1:begin u.kind=OP_ALU;u.destination=1;end
      2,4:begin
        u.kind=program_kind==4?OP_FP:OP_ALU;u.destination_fp=program_kind==4;
        u.source_used[0]=n!=0;u.source_fp[0]=program_kind==4;u.source_reg[0]=5'(2-n[0]);
      end
      3:begin u.kind=OP_FP;u.destination_fp=1;u.destination=1;end
      5:begin u.kind=OP_ALU;if(n==1)begin u.fault=1;u.cause=3;end end
      6:begin
        u.kind=OP_ALU;u.destination=1;
        if(n==2)begin u.kind=OP_CONTROL;u.destination_valid=0;end
        if(n==3)begin u.kind=OP_MDU;u.destination=2;end
      end
      7:begin if(n==1)u.kind=OP_CONTROL;end
      8,9:begin
        u.kind=n[0]?OP_MDU:OP_ALU;u.destination=n[0]?2:1;
        if(n[0])begin u.source_used[0]=1;u.source_reg[0]=1;end
        if(program_kind==9&&n[0])begin u.kind=OP_SERIAL;u.destination_valid=0;end
      end
      10:begin u.kind=n[0]?OP_FP:OP_ALU;u.destination_fp=n[0];u.destination=1;end
      default:begin end
    endcase
    return u;
  endfunction
  cpu10_backend #(.ENTRIES(2),.INTEGER_REGS(34),.FP_REGS(34)) dut(
    .clk_i,.rst_ni(rst),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
    .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),
    .commit_ready_i(commit),.flush_i(flush),.retire0_o(retire0),.retire1_o(retire1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));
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
      witness<=0;sent<=0;retired<=0;pending_valid<=0;finished<=0;pending_destination<=0;pending_fp<=0;
      branch_seen<=0;reused_before_recovery<=0;original_physical<=0;
      for(int p=0;p<5;p++)begin pending[p]<='0;pending_physical[p]<=0;end
    end else begin
      if(past_valid)begin assume($stable(program_kind));assume($stable(symbolic_data));end
      sent<=sent+4'(allocation[0].valid)+4'(allocation[1].valid);
      retired<=retired+4'(retire0.valid)+4'(retire1.valid);
      for(int p=0;p<5;p++)begin
        if(issue[p].valid&&unit_ready[p])begin
          pending_valid[p]<=1;pending[p]<=issue[p];pending_destination[p]<=0;
          for(int i=0;i<2;i++)if(dut.queue_q[i].valid&&dut.queue_q[i].token==issue[p].token)begin
            pending_destination[p]<=dut.queue_q[i].destination_valid;pending_fp[p]<=dut.queue_q[i].uop.destination_fp;
            pending_physical[p]<=dut.queue_q[i].destination_physical;
          end
        end
        if(response[p].valid&&!result_ready[p])finished[p]<=1;
        if(response[p].valid&&result_ready[p])begin pending_valid[p]<=0;finished[p]<=0;end
      end
      witness[0]<=witness[0]||allocation[1].valid;
      witness[1]<=witness[1]||(dut.count_q==2&&dut.queue_q[0].destination_valid&&dut.queue_q[1].destination_valid&&
        !dut.queue_q[0].uop.destination_fp&&!dut.queue_q[1].uop.destination_fp&&dut.queue_q[0].uop.destination==dut.queue_q[1].uop.destination);
      witness[2]<=witness[2]||(dut.count_q==2&&dut.queue_q[0].destination_valid&&dut.queue_q[1].destination_valid&&
        dut.queue_q[0].uop.destination_fp&&dut.queue_q[1].uop.destination_fp&&dut.queue_q[0].uop.destination==dut.queue_q[1].uop.destination);
      witness[3]<=witness[3]||(allocation[1].valid&&allocation[1].source_token[0]==allocation[0].token);
      witness[4]<=witness[4]||(debug.free_integer==0&&valid[0]&&!ready[0]);
      witness[5]<=witness[5]||(dut.count_q==2&&!dut.queue_q[dut.head_q].done&&dut.queue_q[!dut.head_q].done);
      witness[6]<=witness[6]||((retire0.valid||retire1.valid)&&allocation[0].valid);
      witness[7]<=witness[7]||retire1.valid;
      witness[10]<=witness[10]||(redirect&&dut.count_q==2&&dut.queue_q[dut.head_q].uop.kind==OP_CONTROL&&dut.count_d==1&&
        dut.queue_q[!dut.head_q].destination_valid&&(dut.queue_q[!dut.head_q].uop.destination_fp?dut.fp_free_d[dut.queue_q[!dut.head_q].destination_physical]:dut.integer_free_d[dut.queue_q[!dut.head_q].destination_physical]));
      witness[11]<=witness[11]||(retire0.valid&&redirect&&!retire0.trap&&!dut.queue_q[dut.head_q].metadata.serial_flush&&dut.count_d!=0);
      witness[12]<=witness[12]||(retire0.valid&&retire0.trap&&retired==1);
      witness[13]<=witness[13]||debug.result_conflicts!=0;
      witness[14]<=witness[14]||(sent==6&&empty&&retired==6);
      witness[16]<=witness[16]||(redirect&&dut.count_q==2&&!dut.queue_q[dut.head_q].done&&program_kind==7);
      witness[17]<=witness[17]||(debug.free_fp==0&&valid[0]&&!ready[0]);
      for(int i=0;i<2;i++)if(dut.queue_q[i].valid)begin
        if(dut.queue_q[i].uop.source_used[0]&&dut.queue_q[i].source_token[0]!=0&&
           !(dut.queue_q[0].valid&&dut.queue_q[0].token==dut.queue_q[i].source_token[0])&&
           !(dut.queue_q[1].valid&&dut.queue_q[1].token==dut.queue_q[i].source_token[0]))witness[8]<=1;
        for(int p=0;p<5;p++)if(issue[p].valid&&!unit_ready[p]&&issue[p].token==dut.queue_q[i].token&&dut.queue_q[i].uop.source_used[0])witness[18]<=1;
      end
      for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p]&&pending_destination[p]&&
        (pending_fp[p]?dut.fp_owner_q[pending_physical[p]]:dut.integer_owner_q[pending_physical[p]])>pending[p].token)witness[9]<=1;
      if(retire0.valid&&!retire0.trap&&retire0.rd_write&&dut.integer_owner_q[dut.integer_commit_q[retire0.rd]]!=0&&
        dut.integer_free_d[dut.integer_commit_q[retire0.rd]])witness[15]<=1;
      for(int l=0;l<2;l++)if(allocation[l].valid&&program_kind==6)begin
        if(allocation[l].token==1)original_physical<=allocation[l].physical_destination;
        if(allocation[l].uop.kind==OP_CONTROL)branch_seen<=1;
        if(branch_seen&&allocation[l].physical_destination==original_physical&&allocation[l].token>3)reused_before_recovery<=1;
      end
      if(reused_before_recovery&&redirect&&dut.integer_free_d[original_physical])witness[19]<=1;
    end
  end
  logic bad_free,bad_token;
  always_comb begin
    logic [33:0] protected_x,protected_f;protected_x=0;protected_f=0;
    for(int a=0;a<32;a++)begin protected_x[dut.integer_commit_q[a]]=1;protected_f[dut.fp_commit_q[a]]=1;end
    for(int i=0;i<2;i++)if(dut.queue_q[i].valid&&dut.queue_q[i].destination_valid)begin
      if(dut.queue_q[i].uop.destination_fp)protected_f[dut.queue_q[i].destination_physical]=1;
      else protected_x[dut.queue_q[i].destination_physical]=1;
    end
    bad_free=dut.integer_free_q!=~protected_x||dut.fp_free_q!=~protected_f;
    bad_token=0;
    for(int i=0;i<2;i++)if(dut.queue_d[i].valid&&dut.queue_d[i].done)bad_token|=dut.queue_d[i].metadata.token!=dut.queue_d[i].token;
    detected=rst&&(((CHECK==1||CHECK==2)&&bad_free)||(CHECK==3&&bad_token));
    if(CHECK!=0)assert(!detected);
  end
  if(CHECK==0)for(genvar n=0;n<20;n++)begin: reached
    always_ff @(posedge clk_i)if(rst)cover(witness[n]);
  end
endmodule
