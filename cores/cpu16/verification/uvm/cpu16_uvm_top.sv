`timescale 1ns/1ps
module cpu16_uvm_top #(parameter int VLEN=256, LANES=2, WRITE_BANKS=2);
  import uvm_pkg::*;
  import cpu16_uvm_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  cpu16_if bus(clk);
  cpu16_fixture #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) fixture(bus);
  initial begin
    bus.vlen = VLEN;
    if (!$value$plusargs("SEED=%d",bus.seed)) bus.seed = 1;
    uvm_config_db#(virtual cpu16_if)::set(null,"*","vif",bus);
    run_test("cpu16_test");
  end
endmodule
