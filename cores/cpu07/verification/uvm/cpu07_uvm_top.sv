`timescale 1ns/1ps
module cpu07_uvm_top;
  import uvm_pkg::*;
  import cpu07_uvm_pkg::*;
  cpu07_tb #(.EXTERNAL_CONTROL(1)) fixture();
  initial begin
    uvm_config_db#(virtual cpu07_uvm_if)::set(null,"*","vif",fixture.control);
    run_test();
  end
  initial begin
    #100000000;
    $fatal(1,"CPU07_UVM_WATCHDOG");
  end
endmodule
