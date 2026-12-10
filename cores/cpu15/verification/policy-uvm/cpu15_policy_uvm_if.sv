`timescale 1ns/1ps
// Testbench-only command and passive public architectural observation channel.
interface cpu15_policy_uvm_if;
  import cpu05_pkg::*;
  import cpu15_policy_ref_pkg::*;
  import cpu15_policy_pkg::*;
  bit request=0,done=0;
  int command=0,seed=1,width=6;
  event sample;
  int sample_kind,profile;
  logic[63:0] sample_time;
  rv64_memory initial_image;
  retire_t retire_record[6];
  policy_debug_t policy_before,policy_after;
  bit store_accepted;
  mem_req_t store_request;
  int prediction_admitted,prediction_uses;
endinterface
