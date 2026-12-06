`timescale 1ns/1ps
// The driver changes inputs on falling edges. Monitors sample bus handshakes
// on rising edges, and retirement after NBA updates. No DUT hierarchy access.
interface cpu01_uvm_if(input logic clk);
  import cpu01_pkg::*;
  logic rst_n = 0;
  logic req_valid, req_ready = 0, req_write, req_instr;
  logic [31:0] req_addr, req_wdata;
  logic [3:0] req_wstrb;
  logic rsp_valid = 0, rsp_ready, rsp_error = 0;
  logic [31:0] rsp_rdata = 0;
  logic halted;
  logic [31:0] trap_pc, trap_cause, trap_value;
  logic [63:0] cycles, instret;
  cpu01_retire_t retired;

  property request_is_stable;
    @(posedge clk) disable iff (!rst_n)
      req_valid && !req_ready |=> req_valid &&
        $stable({req_addr,req_write,req_instr,req_wdata,req_wstrb});
  endproperty
  a_request_is_stable: assert property(request_is_stable);
  a_response_is_stable: assert property(
    @(posedge clk) disable iff (!rst_n)
    rsp_valid && !rsp_ready |=> rsp_valid && $stable({rsp_rdata,rsp_error}));
  a_aligned_bus: assert property(
    @(posedge clk) disable iff (!rst_n) req_valid |-> req_addr[1:0] == 0);
  a_fetch_is_read: assert property(
    @(posedge clk) disable iff (!rst_n) req_valid && req_instr |-> !req_write);
  a_read_has_no_strobes: assert property(
    @(posedge clk) disable iff (!rst_n) req_valid && !req_write |-> req_wstrb == 0);
  a_x0_not_written: assert property(
    @(posedge clk) disable iff (!rst_n) retired.valid && retired.rd_we |-> retired.rd_addr != 0);
  a_trap_has_no_effect: assert property(
    @(posedge clk) disable iff (!rst_n) retired.valid && retired.trap |->
      !retired.rd_we && retired.mem_wmask == 0);
  a_halt_stops_requests: assert property(
    @(posedge clk) disable iff (!rst_n) halted |-> !req_valid);
endinterface
