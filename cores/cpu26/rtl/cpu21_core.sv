`timescale 1ns/1ps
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
  cfg_t cfg;
  logic stopping,admit;
  entry_t q[Q];
  beat_t beat[Q];
  slots_t older[Q],issued[CH];
  assign cfg_error_o=cfg.trcd!=8'(RCD) || cfg.interval!=8'(REFI) ||
                     cfg.banks!=4'(BANKS) || (cfg.hashed && !cfg.two_channels);
  assign restart_ready_o=rst_n && !stopping && !cfg_error_o && !(&epoch_o);
  assign admit=rst_n && !cfg_error_o && !stopping && !(restart_i && restart_ready_o);
  always_ff @(posedge clk) begin
    if(!rst_n) begin cfg<=cfg_i; epoch_o<=0; stopping<=0; restarted_o<=0; end
    else begin
      restarted_o<=0;
      if(restart_i && restart_ready_o) stopping<=1;
      if(stopping && status_o.occupied==0) begin
        stopping<=0; restarted_o<=1; epoch_o<=epoch_o+1'b1;
      end
    end
  end
  cpu21_rwq queue(.clk,.rst_n,.admit_i(admit),.cfg_i(cfg),.epoch_i(epoch_o),
    .req_valid_i,.req_ready_o,.req_i,.rsp_valid_o,.rsp_ready_i,.rsp_o,
    .q_o(q),.older_o(older),.beat_o(beat),.issued_i(issued),.rd_data_i,
    .occupied_o(status_o.occupied));
  for(genvar c=0;c<CH;c++) begin : channel
    cpu21_cmd_sched #(.CHANNEL(1'(c))) sched(.clk,.rst_n(rst_n && !cfg_error_o),
      .cfg_i(cfg),.q_i(q),.beat_i(beat),.older_i(older),.cmd_o(cmd_o[c]),
      .issued_o(issued[c]),.urgent_o(status_o.urgent[c]),.drain_o(status_o.draining[c]),
      .maintenance_o(status_o.maintenance[c]));
  end
`ifndef SYNTHESIS
  assert property (@(posedge clk) disable iff(!rst_n)
    rsp_valid_o && !rsp_ready_i |=> rsp_valid_o && $stable(rsp_o));
  assert property (@(posedge clk) disable iff(!rst_n)
    !(|(issued[0] & issued[1])));
  assert property (@(posedge clk) disable iff(!rst_n)
    restarted_o |-> status_o.occupied==0);
`endif
endmodule
