`timescale 1ns/1ps
module cpu15_policy_uvm_top #(parameter int WIDTH=6);
  import uvm_pkg::*;
  import cpu15_policy_uvm_pkg::*;
  cpu15_policy_uvm_if controls();
  cpu15_policy_uvm_fixture #(.WIDTH(WIDTH)) fixture(controls);
  initial begin
    controls.width=WIDTH;
    void'($value$plusargs("SEED=%d",controls.seed));
    uvm_config_db#(virtual cpu15_policy_uvm_if)::set(null,"*","vif",controls);
    $display("CPU15_POLICY_UVM_BEGIN width=%0d seed=%0d",WIDTH,controls.seed);
    run_test("policy_test");
  end
endmodule
