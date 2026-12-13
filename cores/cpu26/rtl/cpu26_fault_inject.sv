`timescale 1ns/1ps
// A zero delay fires on the first cycle after arm. Persistent mode
// re-applies the mask to every write at the selected address.
module cpu26_fault_inject(
  input logic clk,rst_n,enable_i,
  input cpu26_pkg::injection_t plan_i,
  output logic fire_o,stuck_o,output logic [3:0] index_o,
  output logic [71:0] mask_o,output logic [31:0] cycle_o
);
  logic armed,persist;
  logic [15:0] delay_q;
  logic [31:0] now_q;
  assign fire_o=rst_n && enable_i && armed && delay_q==0;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      now_q<=0;cycle_o<=0;index_o<=0;mask_o<=0;
      armed<=0;persist<=0;stuck_o<=0;delay_q<=0;
    end else begin
      now_q<=now_q+1;
      if(!enable_i) begin armed<=0;stuck_o<=0;end
      else if(plan_i.arm) begin
        armed<=1;delay_q<=plan_i.delay_cycles;persist<=plan_i.persistent;
        stuck_o<=0;index_o<=plan_i.index;mask_o<=plan_i.mask;
      end else if(fire_o) begin
        armed<=0;cycle_o<=now_q;stuck_o<=persist;
      end else if(armed) delay_q<=delay_q-1'b1;
    end
  end
endmodule
