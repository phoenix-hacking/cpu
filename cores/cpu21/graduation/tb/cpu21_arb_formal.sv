`timescale 1ns/1ps
// Formal cut at the controller port. A symbolic recipient may stall
// forever or return any key, including a corrupt or duplicate response.
// Load timing and the actual controller are checked in the SV campaigns.
module cpu21_core import cpu21_pkg::*; (
  input logic clk,rst_n,
  input cfg_t cfg_i, output logic cfg_error_o,
  input logic restart_i, output logic restart_ready_o,restarted_o,
  output logic [15:0] epoch_o,
  input logic req_valid_i, output logic req_ready_o, input req_t req_i,
  output logic rsp_valid_o, input logic rsp_ready_i, output rsp_t rsp_o,
  output cmd_t cmd_o[CH], input logic [63:0] rd_data_i[CH],
  output status_t status_o
);
  assign req_ready_o=rd_data_i[0][0];
  assign rsp_valid_o=rd_data_i[0][1];
  assign rsp_o={rd_data_i[0][49:2],rd_data_i[0][50],128'b0};
  assign cfg_error_o=0;
  assign status_o='0;
endmodule

module cpu21_arb_formal import cpu21_pkg::*; (
  input logic clk,rst_n,
  input logic [15:0] valid,
  input logic [3:0] watch,
  input logic [50:0] sink,
  input key_t keys[16],
  output logic bad,stalled,overlap,offered,fault
);
  logic [63:0] rd[2];
  req_t requests[32],accepted;
  rsp_t completed;
  logic [31:0] ready,reply;
  logic issue,complete;
  assign rd[0]={13'b0,sink};
  assign rd[1]=0;
  for(genvar h=0;h<16;h++) begin
    assign requests[h]='{key:keys[h],default:'0};
    assign requests[h+16]='0;
  end
  cpu21_mesh_arb arb(.clk_i(clk),.rst_ni(rst_n),.cfg_i('0),.valid_i({16'b0,valid}),
    .ready_o(ready),.requests_i(requests),.reply_o(reply),.completed_o(completed),
    .accepted_o(accepted),.issue_o(issue),.complete_o(complete),.cmd_o(),.rd_data_i(rd),
    .status_o(),.idle_o(),.fault_o(fault));
  wire [3:0] target=completed.key.hart[3:0];
  wire [3:0] win=arb.chosen;
  wire eligible=!arb.parked || valid[arb.held];
  assign stalled=|valid && !issue;
  assign overlap=issue && complete && win!=target;
  assign offered=issue;
  logic [3:0] prev,watched;
  logic [15:0] live;
  key_t prior_key;
  logic reset,invalid,tracking,held,won,granted;
  always_ff @(posedge clk) begin
    prev<=win; watched<=watch;
    reset<=!rst_n;
    held<=stalled;won<=issue;
    tracking<=eligible && valid[watch] && !(issue && win==watch);
    granted<=issue && win==watch && !(complete && target==watch);
    prior_key<=keys[watch];
    live<=(arb.outstanding | ready[15:0]) & ~reply[15:0];
    invalid<=!eligible || fault ||
      (issue && (arb.outstanding[win] || accepted.key.hart!={2'b0,win})) ||
      (complete && (!arb.outstanding[target] || completed.key!=arb.keys[target] || completed.error));
  end
  always_comb begin
    bad=(ready!=(issue ? 32'd1<<win : 0)) || (reply!=(complete ? 32'd1<<target : 0)) ||
        (issue!=(|valid && sink[0])) || complete!=sink[1] ||
        (eligible && issue && (!valid[win] || accepted.key!=keys[win]));
    if(reset) bad|=fault || arb.parked || |arb.outstanding;
    else begin
      bad|=(invalid && !fault) || arb.outstanding!=live ||
           (granted && arb.keys[watched]!=prior_key) || (held && win!=prev);
      // Distance from the selected home to a continuously valid watcher
      // strictly decreases at every other grant. Stalls preserve distance.
      if(tracking && valid[watched] && won)
        bad|=(4'(watched-win)>=4'(watched-prev));
    end
  end
endmodule
