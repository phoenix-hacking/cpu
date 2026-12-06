`timescale 1ns/1ps
package cpu02_pkg;
  // Combinational observations are sampled immediately BEFORE a rising edge.
  // Stage bits [0:4] are IF, ID, EX, MEM, WB. A sequence ID is allocated per
  // accepted instruction fetch; killed requests can therefore leave ID gaps.
  typedef struct packed {
    logic [4:0] stage_valid;
    logic [31:0] if_pc, id_pc, ex_pc, mem_pc, wb_pc;
    logic [31:0] if_insn, id_insn, ex_insn, mem_insn, wb_insn;
    logic [63:0] if_seq, id_seq, ex_seq, mem_seq, wb_seq;
    logic if_fire, id_fire, ex_fire, mem_fire, wb_fire;
    logic id_stall, ex_stall, mem_stall;
    logic load_use_stall;
    // 0 = retained operand, 1 = current WB, 2 = youngest older MEM result.
    logic [1:0] forward_rs1, forward_rs2;
    logic redirect;
    logic [31:0] redirect_pc;
    logic [63:0] redirect_seq;
    logic fetch_discard;
    logic [63:0] discard_seq;
    logic if_request_held, if_response_pending;
    logic trap_pending, store_authorized;
    logic [63:0] load_stall_cycles, mem_forward_cycles, wb_forward_cycles;
    logic [63:0] redirects, fetch_discards;
  } cpu02_debug_t;
endpackage
