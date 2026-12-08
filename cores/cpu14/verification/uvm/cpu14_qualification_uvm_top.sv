`timescale 1ns/1ps
module cpu14_qualification_uvm_top;
  import uvm_pkg::*;
  import cpu14_qualification_uvm_pkg::*;
  cpu14_qualification_if controls();
  cpu14_qualification_backend_harness harness(controls);
  initial begin
    uvm_config_db#(virtual cpu14_qualification_if)::set(null,"*","vif",controls);
    run_test("cpu14_qualification_test");
  end
endmodule
