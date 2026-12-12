`timescale 1ns/1ps
module cpu16_tb #(parameter int VLEN=256, LANES=2, WRITE_BANKS=2);
  import cpu16_test_pkg::*;
  bit clk;
  always #5 clk = ~clk;
  cpu16_if bus(clk);
  cpu16_fixture #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) fixture(bus);
  reference model;
  campaign plan;
  always @(posedge clk) model.tick(bus.observe());
  initial begin
    if (!$value$plusargs("SEED=%d",bus.seed)) bus.seed = 1;
    bus.vlen = VLEN;
    model = new(VLEN);
    plan = new(VLEN,bus.seed);
    plan.build();
    bus.initialize();
    foreach (plan.items[i]) bus.execute(plan.items[i]);
    model.finish(plan.items.size());
    $display("CPU16_PASS vlen=%0d lanes=%0d seed=%0d banks=%0d config=%0d masked=%0d restart=%0d",
      VLEN,LANES,bus.seed,WRITE_BANKS,plan.config_bins,plan.mask_cases,plan.restart_cases);
    $finish;
  end
endmodule
