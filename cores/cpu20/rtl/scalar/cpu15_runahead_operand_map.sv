`timescale 1ns/1ps
`default_nettype none
// CPU15 additive derivative of the qualified poison map. Operand observations
// expose actual stored source values/poison to independent integration checkers.
module cpu15_runahead_operand_map #(
  parameter int REGS=16, OWNER_W=128, XLEN=64,
  parameter int INDEX_W=(REGS>1)?$clog2(REGS):1
) (
  input logic clk, rst_n, active_i, clear_i,
  input logic alloc_valid_i,
  input logic [INDEX_W-1:0] alloc_index_i,
  input logic [OWNER_W-1:0] alloc_owner_i,
  input logic [XLEN-1:0] alloc_value_i,
  input logic alloc_poison_i,
  input logic execute_valid_i,
  output logic execute_ready_o, execute_accepted_o, execute_rejected_o,
  input logic [1:0] operation_i,
  input logic source0_used_i, source1_used_i,
  input logic [INDEX_W-1:0] source0_index_i, source1_index_i,
  input logic [OWNER_W-1:0] source0_owner_i, source1_owner_i,
  input logic [XLEN-1:0] immediate_i,
  input logic force_poison_i, destination_write_i,
  input logic [INDEX_W-1:0] destination_index_i,
  input logic [OWNER_W-1:0] destination_owner_i,
  output logic [XLEN-1:0] source0_value_o, source1_value_o,
  output logic source0_poison_o, source1_poison_o,
  output logic [XLEN-1:0] result_value_o,
  output logic result_poison_o, address_request_o,
  output logic branch_valid_o, branch_taken_o
);
  logic valid_q[REGS], poison_q[REGS];
  logic [OWNER_W-1:0] owner_q[REGS];
  logic [XLEN-1:0] value_q[REGS];
  logic source0_bad, source1_bad, destination_matches;
  logic [XLEN-1:0] a, b, calculated;
`ifndef SYNTHESIS
  initial begin
    if (REGS<2 || (REGS&(REGS-1))!=0 || INDEX_W!=$clog2(REGS) || OWNER_W<1 || XLEN<1)
      $fatal(1,"CPU15_RA_POISON_PARAMETERS");
  end
`endif
  always_comb begin
    a=source0_used_i?value_q[source0_index_i]:'0;
    b=source1_used_i?value_q[source1_index_i]:immediate_i;
    source0_bad=source0_used_i && (!valid_q[source0_index_i] ||
      owner_q[source0_index_i]!=source0_owner_i || poison_q[source0_index_i] ||
      (alloc_valid_i && alloc_index_i==source0_index_i));
    source1_bad=source1_used_i && (!valid_q[source1_index_i] ||
      owner_q[source1_index_i]!=source1_owner_i || poison_q[source1_index_i] ||
      (alloc_valid_i && alloc_index_i==source1_index_i));
    source0_value_o=a; source1_value_o=b;
    source0_poison_o=source0_bad; source1_poison_o=source1_bad;
    destination_matches=!destination_write_i || (valid_q[destination_index_i] &&
      owner_q[destination_index_i]==destination_owner_i &&
      !(alloc_valid_i && alloc_index_i==destination_index_i));
    execute_ready_o=rst_n && active_i && !clear_i;
    execute_accepted_o=execute_valid_i && execute_ready_o && destination_matches;
    execute_rejected_o=execute_valid_i && execute_ready_o && !destination_matches;
    // Mutation anchor: both used operand dependencies propagate invalidity.
    result_poison_o=force_poison_i || source0_bad || source1_bad;
    calculated=a+b;
    case (operation_i)
      2'd1: calculated=a^b;
      2'd2: calculated={{(XLEN-1){1'b0}},a==b};
      default: calculated=a+b;
    endcase
    result_value_o=result_poison_o?'0:calculated;
    address_request_o=execute_accepted_o && operation_i==2'd3 && !result_poison_o;
    branch_valid_o=execute_accepted_o && operation_i==2'd2 && !result_poison_o;
    branch_taken_o=branch_valid_o && a==b;
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i=0;i<REGS;i++) begin valid_q[i]<=0; poison_q[i]<=0; owner_q[i]<='0; value_q[i]<='0; end
    end else if (clear_i) begin
      for (int i=0;i<REGS;i++) begin valid_q[i]<=0; poison_q[i]<=0; owner_q[i]<='0; value_q[i]<='0; end
    end else if (active_i) begin
      if (execute_accepted_o && destination_write_i) begin
        value_q[destination_index_i]<=result_value_o;
        poison_q[destination_index_i]<=result_poison_o;
      end
      if (alloc_valid_i) begin
        valid_q[alloc_index_i]<=1; owner_q[alloc_index_i]<=alloc_owner_i;
        value_q[alloc_index_i]<=alloc_value_i; poison_q[alloc_index_i]<=alloc_poison_i;
      end
    end
  end
endmodule
`default_nettype wire
