`timescale 1ns/1ps
// Two resident threads, one eight-lane issue grant and one eight-lane
// retirement grant. Latency in one thread cannot hold the other's ports.
// A read-only data port is shared by the two queues of in-flight loads.
module cpu27_engine import cpu27_pkg::*; #(parameter int N=256)(
  input logic clk,rst_n,run_i,input logic [15:0] epoch_i,
  input config_t policy_i[2],input logic [3:0] count_i[2],
  input uop_t bundle_i[2][8],input control_t recover_i[2],
  output logic [3:0] accepted_o[2],output id_t rename_o[2][8],
  output retire_t commit_o[2][8],output stats_t status_o[2],
  output logic [1:0] trap_o,output id_t trap_id_o[2],
  output issue_t launch_o[2][8],output logic empty_o,
  input logic [7:0] device_i,output logic read_o,input logic read_ready_i,
  output cpu23_pkg::dma_t request_o,input logic response_i,
  input cpu23_pkg::completion_t data_i
);
  result_t results[2][8];
  logic [7:0] ack[2],stale[2],pending[2];
  logic [63:0] address[2][8];
  logic [N-1:0] eligible[2],live[2];
  logic [1:0] runnable,occupied,launch,retiring,busy;
  logic turn,retire_turn,mem_turn,sent;
  logic [3:0] owner;
  logic [7:0] device[2][8];
  logic selected,oldest;
  logic found;
  logic [3:0] candidate;
  cpu23_pkg::dma_t outstanding;
  for(genvar h=0;h<2;h++) begin: thread
    cpu27_window #(.N(N),.HART(1'(h))) window(
      .clk,.rst_n,.enable_i(run_i),.grant_i(launch[h]),.commit_i(retiring[h]),
      .epoch_i,.cfg_i(policy_i[h]),.count_i(count_i[h]),.dispatch_i(bundle_i[h]),
      .accepted_o(accepted_o[h]),.rename_o(rename_o[h]),.ctrl_i(recover_i[h]),
      .wb_i(results[h]),.wb_accept_o(ack[h]),.stale_o(stale[h]),
      .issue_o(launch_o[h]),.retire_o(commit_o[h]),.trap_o(trap_o[h]),.trap_id_o(trap_id_o[h]),
      .stats_o(status_o[h]),.live_o(live[h]),.ready_o(eligible[h]),
      .active_o(),.promote_o(),.free_o(),.arch_o());
    always_comb begin
      busy[h]=|pending[h];
      for(int l=0;l<8;l++) busy[h]|=results[h][l].valid;
    end
    assign occupied[h]=|live[h];
    assign runnable[h]=(|eligible[h]) && !busy[h];
  end
  assign empty_o=!(|occupied || |busy || sent || read_o);
  assign selected=runnable[turn] ? turn : ~turn;
  assign oldest=occupied[retire_turn] ? retire_turn : ~retire_turn;
  assign launch=run_i && (|runnable) ? (2'b01<<selected) : 0;
  assign retiring=run_i && (|occupied) ? (2'b01<<oldest) : 0;
  // Register a request before exposing valid. Keep both the full identity
  // and the translated command stable until that exact response drains.
  always_comb begin
    found=0;candidate=0;
    for(int k=0;k<2;k++) for(int l=0;l<8;l++) begin
      if(!found && pending[mem_turn^1'(k)][l]) begin
        candidate={mem_turn^1'(k),3'(l)};found=1;
      end
    end
  end
  assign request_o=outstanding;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      turn<=0;retire_turn<=0;mem_turn<=0;sent<=0;read_o<=0;owner<=0;outstanding<='0;
      for(int h=0;h<2;h++) begin
        pending[h]<=0;
        for(int l=0;l<8;l++) begin results[h][l]<='0;address[h][l]<=0;device[h][l]<=0;end
      end
    end else begin
      if(|launch) turn<=~selected;
      if(|retiring) retire_turn<=~oldest;
      for(int h=0;h<2;h++) for(int l=0;l<8;l++) begin
        if(ack[h][l] || stale[h][l]) results[h][l].valid<=0;
        if(launch_o[h][l].valid) begin
          logic [63:0] value;
          logic load;
          value=execute(launch_o[h][l]);
          load=launch_o[h][l].uop.op==LD;
          results[h][l].id<=launch_o[h][l].id;
          results[h][l].valid<=!load || |value[2:0];
          results[h][l].last<=1;
          results[h][l].fault<=launch_o[h][l].uop.op==ILLEGAL || (load && |value[2:0]) ||
            (launch_o[h][l].uop.op==BEQ && value[0] && launch_o[h][l].uop.imm[1]);
          results[h][l].data<=value;
          pending[h][l]<=load && value[2:0]==0;
          device[h][l]<=device_i;
          address[h][l]<=value;
        end
      end
      if(!sent && !read_o && found) begin
        cpu23_pkg::dma_t req;
        req='0;
        req.did=24'(device[candidate[3]][candidate[2:0]]);
        req.tag=results[candidate[3]][candidate[2:0]].id.seq[15:0];
        req.iova=address[candidate[3]][candidate[2:0]];
        outstanding<=req;read_o<=1;owner<=candidate;
      end
      if(read_o && read_ready_i) begin sent<=1;read_o<=0;end
      if(response_i && sent) begin
        pending[owner[3]][owner[2:0]]<=0;
        results[owner[3]][owner[2:0]].data<=data_i.data;
        results[owner[3]][owner[2:0]].fault<=data_i.cause!=0 || data_i.owner!=outstanding;
        results[owner[3]][owner[2:0]].valid<=1;
        sent<=0;mem_turn<=~owner[3];
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n) read_o && !read_ready_i |=> read_o && $stable(request_o));
  assert property(@(posedge clk) disable iff(!rst_n) $onehot0(launch) && $onehot0(retiring));
`endif
endmodule
