`timescale 1ns/1ps
// CPU15 machine policy CSRs. Inherited privilege, interrupt, FP and counter
// state remains in CPU11 CSR. New state changes only on oldest CSR commit.
module cpu15_policy_csr #(parameter logic [63:0] HART_ID=0)(
  input logic clk_i,rst_ni,
  input logic [11:0] irq_i,
  input logic [63:0] time_i,
  input logic [63:0] policy_counters_i[12],
  input logic [11:0] addr_i,
  input logic read_i,write_i,commit_i,
  input logic [63:0] wdata_i,
  output logic [63:0] rdata_o,
  output logic illegal_o,
  input logic [2:0] retire_count_i,
  input logic fp_dirty_i,
  input logic [4:0] fp_flags_i,
  input logic trap_i,trap_interrupt_i,
  input logic [63:0] trap_pc_i,trap_cause_i,trap_value_i,
  input logic mret_i,sret_i,
  output logic [63:0] trap_target_o,return_target_o,
  output logic interrupt_pending_o,wake_o,
  output logic [63:0] interrupt_cause_o,
  output cpu05_pkg::csr_state_t state_o,
  output logic [15:0] policy_domain_o,
  output logic [1:0] policy_control_o,
  output logic policy_change_o
);
  import cpu05_pkg::*;
  localparam logic [11:0] MVALUECTL=12'h7c0, MVALUEDOMAIN=12'h7c1;
  logic custom_address,custom_control,custom_counter,custom_denied,inherited_illegal;
  logic [63:0] inherited_value;
  logic [15:0] domain_q;
  logic [1:0] control_q;
  assign custom_control=addr_i==MVALUECTL||addr_i==MVALUEDOMAIN;
  assign custom_counter=addr_i>=12'h7c2&&addr_i<=12'h7cd;
  assign custom_address=custom_control||custom_counter;
  assign custom_denied=state_o.privilege!=PRIV_M||(custom_counter&&write_i);
  assign illegal_o=custom_address?((read_i||write_i)&&custom_denied):inherited_illegal;
  always_comb begin
    rdata_o=inherited_value;
    if(custom_control)rdata_o=addr_i==MVALUECTL?{62'b0,control_q}:{48'b0,domain_q};
    else if(custom_counter)rdata_o=policy_counters_i[int'(addr_i)-int'(12'h7c2)];
  end
  assign policy_control_o=control_q;
  assign policy_domain_o=domain_q;
  // A same-value write is also a policy boundary and requests a table flush.
  assign policy_change_o=rst_ni&&custom_control&&write_i&&commit_i&&!custom_denied&&!trap_i;
  cpu11_csr #(.HART_ID(HART_ID)) inherited(
    .clk_i,.rst_ni,.irq_i,.time_i,.addr_i,
    .read_i(read_i&&!custom_address),.write_i(write_i&&!custom_address),
    .commit_i(commit_i&&!custom_address),.wdata_i,.rdata_o(inherited_value),
    .illegal_o(inherited_illegal),.retire_count_i,.fp_dirty_i,.fp_flags_i,
    .trap_i,.trap_interrupt_i,.trap_pc_i,.trap_cause_i,.trap_value_i,
    .mret_i,.sret_i,.trap_target_o,.return_target_o,.interrupt_pending_o,
    .wake_o,.interrupt_cause_o,.state_o
  );
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin domain_q<=0;control_q<=2'b11;end
    else if(policy_change_o)begin
      if(addr_i==MVALUECTL)control_q<=wdata_i[1:0];
      else domain_q<=wdata_i[15:0];
    end
  end
endmodule
