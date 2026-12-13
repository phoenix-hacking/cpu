`timescale 1ns/1ps
// M/S/U privilege with RV64 WARL state. All CSR/return/trap changes commit at
// the oldest instruction boundary. Unsupported counters/CSRs trap explicitly.
module cpu15_policy_csr #(
  parameter logic [63:0] HART_ID=0
)(
  input logic [5:0] tile_id_i,
  input logic clk_i,rst_ni,
  input logic [11:0] irq_i,
  input logic [63:0] time_i,
  input logic [11:0] addr_i,
  input logic read_i,write_i,commit_i,
  input logic [63:0] wdata_i,
  output logic [63:0] rdata_o,
  output logic illegal_o,
  input logic [2:0] retire_count_i,
  input logic fp_dirty_i, vector_dirty_i,
  input logic [4:0] fp_flags_i,
  input logic trap_i,trap_interrupt_i,
  input logic [63:0] trap_pc_i,trap_cause_i,trap_value_i,
  input logic mret_i,sret_i,
  output logic [63:0] trap_target_o,return_target_o,
  output logic interrupt_pending_o,wake_o,
  output logic [63:0] interrupt_cause_o,
  output cpu05_pkg::csr_state_t state_o,
  output cpu15_policy_pkg::policy_debug_t policy_debug_o
);
  import cpu05_pkg::*;import cpu15_policy_pkg::*;
  logic custom_csr,base_illegal;
  logic[63:0] base_read;
  logic[1:0] control_q;
  logic[11:0] label_q;
  assign custom_csr=addr_i==CSR_POLICY_CONTROL||addr_i==CSR_POLICY_DOMAIN;
  cpu23_hypervisor_csr #(.HART_ID(HART_ID)) architectural_csr(.tile_id_i,
    .clk_i,.rst_ni,.irq_i,.time_i,.addr_i,
    .read_i(read_i&&!custom_csr),.write_i(write_i&&!custom_csr),.commit_i,.wdata_i,
    .rdata_o(base_read),.illegal_o(base_illegal),.retire_count_i,.fp_dirty_i,.vector_dirty_i,.fp_flags_i,
    .trap_i,.trap_interrupt_i,.trap_pc_i,.trap_cause_i,.trap_value_i,.mret_i,.sret_i,
    .trap_target_o,.return_target_o,.interrupt_pending_o,.wake_o,.interrupt_cause_o,.state_o);
  always_comb begin
    illegal_o=custom_csr?((read_i||write_i)&&state_o.privilege!=PRIV_M):base_illegal;
    rdata_o=base_read;
    if(custom_csr)begin
      rdata_o=0;
      if(state_o.privilege==PRIV_M)
        rdata_o=addr_i==CSR_POLICY_CONTROL?{62'b0,control_q}:{52'b0,label_q};
    end
    policy_debug_o='0;policy_debug_o.control=control_q;policy_debug_o.label=label_q;
    policy_debug_o.write_commit=custom_csr&&commit_i&&write_i&&!illegal_o;
    policy_debug_o.address=addr_i;policy_debug_o.write_value=wdata_i;
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin control_q<=2'b11;label_q<=0;end
    else if(policy_debug_o.write_commit)begin
      if(addr_i==CSR_POLICY_CONTROL)control_q<=wdata_i[1:0];
      else label_q<=wdata_i[11:0];
    end
  end
endmodule
