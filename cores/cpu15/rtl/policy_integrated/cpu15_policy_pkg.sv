`timescale 1ns/1ps
package cpu15_policy_pkg;
  localparam logic[11:0] CSR_POLICY_CONTROL=12'h7c0,CSR_POLICY_DOMAIN=12'h7c1;
  typedef struct packed {
    logic[1:0] control;
    logic[11:0] label;
    logic[15:0] domain;
    logic[1:0] effective_privilege;
    logic value_enable,runahead_enable;
    logic write_commit;
    logic[11:0] address;
    logic[63:0] write_value;
  } policy_debug_t;
endpackage
