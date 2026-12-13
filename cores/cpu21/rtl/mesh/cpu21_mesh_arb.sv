`timescale 1ns/1ps
// Each active home has an independent response reservation in its bank.
module cpu21_mesh_arb import cpu21_pkg::*; (
  input logic clk_i,rst_ni,input cfg_t cfg_i,
  input logic [31:0] valid_i,output logic [31:0] ready_o,
  input req_t requests_i[32],output logic [31:0] reply_o,
  output rsp_t completed_o,output req_t accepted_o,output logic issue_o,complete_o,
  output cmd_t cmd_o[CH],input logic [63:0] rd_data_i[CH],output status_t status_o,
  output logic idle_o,fault_o
);
  logic [3:0] first,chosen,held;
  logic parked,offer,take,failed;
  key_t keys[16];
  logic [15:0] outstanding;
  wire [3:0] target=completed_o.key.hart[3:0];
  always_comb begin
    chosen=held;
    for(int k=15;k>=0;k--)
      if(!parked && valid_i[{1'b0,first+4'(k)}]) chosen=first+4'(k);
    accepted_o=requests_i[{1'b0,chosen}];
  end
  assign offer=|valid_i[15:0];
  assign issue_o=take && offer;
  assign ready_o=issue_o ? 32'd1<<chosen : 0;
  assign reply_o=complete_o ? 32'd1<<target : 0;
  assign idle_o=!offer && !parked && outstanding==0 && status_o.occupied==0;
  /* verilator lint_off PINCONNECTEMPTY */
  cpu21_core memory(.clk(clk_i),.rst_n(rst_ni),.cfg_i,.cfg_error_o(failed),
    .restart_i(1'b0),.restart_ready_o(),.restarted_o(),.epoch_o(),
    .req_valid_i(offer),.req_ready_o(take),.req_i(accepted_o),
    .rsp_valid_o(complete_o),.rsp_ready_i(1'b1),.rsp_o(completed_o),.cmd_o,.rd_data_i,.status_o);
  /* verilator lint_on PINCONNECTEMPTY */
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin first<=0; held<=0; parked<=0; outstanding<=0; fault_o<=0; end
    else begin
      if(failed || |valid_i[31:16] || (parked && !valid_i[{1'b0,held}])) fault_o<=1;
      parked<=offer && !take;
      held<=chosen;
      if(issue_o) begin
        if(outstanding[chosen] || accepted_o.key.hart!={2'b0,chosen}) fault_o<=1;
        first<=chosen+1'b1;
        outstanding[chosen]<=1;
        keys[chosen]<=accepted_o.key;
      end
      if(complete_o) begin
        if(!outstanding[target] || completed_o.key!=keys[target] || completed_o.error) fault_o<=1;
        outstanding[target]<=0;
      end
    end
  end
`ifndef SYNTHESIS
  assert property (@(posedge clk_i) disable iff(!rst_ni)
    offer && !take |=> offer && $stable(accepted_o));
`endif
endmodule
