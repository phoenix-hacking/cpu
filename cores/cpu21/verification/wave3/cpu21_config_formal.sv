`timescale 1ns/1ps
module cpu21_config_formal import cpu21_pkg::*; (
  input logic clk,rst_n,input cfg_t pins,output logic bad
);
  logic admitted,invalid,restart_ready,expected,response;
  cmd_t cmd[2];
  // Independent profile predicate. The pins after the sampling edge
  // are unconstrained, including every policy bit.
  always_ff @(posedge clk)
    if(!rst_n) expected<=({pins.trcd,pins.interval,pins.banks}==20'h04808 &&
      ({pins.two_channels,pins.hashed} inside {2'b00,2'b10,2'b11}));
  cpu21_core core(.clk,.rst_n,.cfg_i(pins),.cfg_error_o(invalid),
    .restart_i(1'b0),.restart_ready_o(restart_ready),.restarted_o(),.epoch_o(),
    .req_valid_i(1'b1),.req_ready_o(admitted),.req_i('0),
    .rsp_valid_o(response),.rsp_ready_i(1'b1),.rsp_o(),.cmd_o(cmd),
    .rd_data_i('{default:'0}),.status_o());
  assign bad=invalid==expected || admitted!=expected || restart_ready!=expected ||
             response || cmd[0].op!=NOP || cmd[1].op!=NOP;
endmodule
