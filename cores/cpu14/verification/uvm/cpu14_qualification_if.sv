`timescale 1ns/1ps
// The class driver owns commands only. The harness owns clocked, public DUT
// observations. sample_id changes only after the independent native ledger
// has checked the preceding accepted edge.
interface cpu14_qualification_if;
  logic clk,rst_n;
  bit command_valid,command_done,command_ready;
  int command_kind,accepted_width,alias_kind,shortage_kind,fault_lane;
  int ready_set,capability_case,skew,chain;
  int mode,policy,read_ports,write_ports;
  int completed_width,completed_alias,completed_shortage,completed_fault;
  int completed_ready_set,completed_capability,completed_skew,completed_chain;
  longint unsigned sample_id,reset_id,case_id,rename_cases,schedule_cases;
  bit flush,recover,inclusive,writeback_enable,commit_ready;
  logic[63:0] cutoff;
  cpu08_pkg::allocation_t allocations[6];
  cpu08_pkg::issue_t issues[cpu08_pkg::FU_COUNT];
  cpu08_pkg::result_t results[cpu08_pkg::FU_COUNT],durable[2];
  logic[cpu08_pkg::FU_COUNT-1:0] issue_accept,result_accept;
  logic[1:0] durable_accept;
  cpu05_pkg::retire_t retired[6];
  logic[63:0] retire_token[6];
  cpu14_scalable_pkg::route_event_t launches[16][3],arrivals[16][3],cancellations[16][3];
  cpu14_scalable_pkg::fabric_wait_event_t waits[16][3];
  cpu14_scalable_pkg::fabric_write_event_t writes[2];
endinterface
