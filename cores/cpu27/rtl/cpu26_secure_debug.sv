`timescale 1ns/1ps
// verified is the trusted ROM's final image and policy verdict.
// Authorization and the principal come from the trusted debug adapter.
module cpu26_secure_debug import cpu26_pkg::*; (
  input logic clk,rst_n,warm_i,busy_i,idle_i,failed_i,
  input debug_req_t debug_i,
  output logic boot_o,halt_o,allow_o,locked_o,test_o
);
  logic same,permitted;
  assign same=debug_i.target==debug_i.principal;
  assign permitted=rst_n && !warm_i && !locked_o && !debug_i.lock && debug_i.auth && same;
  assign test_o=permitted && debug_i.test_enable && debug_i.principal==0;
  always_comb begin
    allow_o=0;
    if(debug_i.start && permitted && !busy_i && idle_i) begin
      case(debug_i.op)
        MBIST: allow_o=test_o && !boot_o;
        INJECT: allow_o=test_o;
        HALT: allow_o=boot_o && debug_i.principal==0;
        RESUME: allow_o=boot_o && debug_i.principal==0 && halt_o;
        REG_READ,REG_WRITE,MEM_READ,MEM_WRITE: allow_o=boot_o && halt_o;
        default: allow_o=0;
      endcase
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin boot_o<=0;halt_o<=0;locked_o<=0;end
    else begin
      if(debug_i.lock) locked_o<=1;
      if(warm_i) begin boot_o<=0;halt_o<=0;end
      else begin
        if(debug_i.verified && !busy_i && !failed_i &&
           !(allow_o && debug_i.op==MBIST)) boot_o<=1;
        if(debug_i.lock || !debug_i.auth) halt_o<=0;
        else if(allow_o && debug_i.op inside {HALT,RESUME}) halt_o<=debug_i.op==HALT;
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) allow_o |-> rst_n && !warm_i && debug_i.auth &&
    !locked_o && !debug_i.lock && debug_i.principal==debug_i.target);
`endif
endmodule
