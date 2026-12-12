`timescale 1ns/1ps
module cpu16_fixture #(parameter int VLEN=256, LANES=2, WRITE_BANKS=2) (cpu16_if bus);
  cpu16_core #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) dut(
    .clk_i(bus.clk), .rst_ni(bus.rst_n),
    .cmd_valid_i(bus.offer), .cmd_ready_o(bus.ready), .cmd_i(bus.item.cmd),
    .done_valid_o(bus.done_valid), .done_ready_i(bus.done_ready), .done_o(bus.done),
    .req_valid_o(bus.req_valid), .req_ready_i(bus.req_ready), .req_o(bus.req),
    .rsp_valid_i(bus.rsp_valid), .rsp_ready_o(bus.rsp_ready), .rsp_i(bus.rsp),
    .stale_o(bus.stale), .vtype_o(bus.vtype), .vl_o(bus.vl), .vstart_o(bus.vstart)
  );
  initial begin
    repeat (3000000) @(posedge bus.clk);
    $fatal(1,"CPU16_WATCHDOG");
  end
endmodule
