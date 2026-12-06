`timescale 1ns/1ps
// CPU1 teaching interfaces. This retirement record is not an RVFI claim.
package cpu01_pkg;
  typedef enum logic [3:0] {
    ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU,
    ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND, ALU_COPY_B
  } alu_op_e;

  typedef enum logic [3:0] {
    OP_ALU, OP_LUI, OP_AUIPC, OP_JAL, OP_JALR, OP_BRANCH,
    OP_LOAD, OP_STORE, OP_FENCE, OP_ECALL, OP_EBREAK
  } op_kind_e;

  typedef struct packed {
    logic illegal;
    op_kind_e kind;
    alu_op_e alu_op;
    logic use_imm;
    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd;
    logic [2:0] funct3;
    logic [31:0] imm;
  } decode_t;

  typedef struct packed {
    logic valid;
    logic [63:0] order;
    logic [31:0] pc;
    logic [31:0] next_pc;
    logic [31:0] insn;
    logic trap;
    logic [31:0] cause;
    logic [31:0] tval;
    logic rd_we;
    logic [4:0] rd_addr;
    logic [31:0] rd_wdata;
    logic [31:0] mem_addr;  // Effective byte address, before bus alignment.
    logic [3:0] mem_rmask; // Byte lanes in the aligned 32-bit bus word.
    logic [3:0] mem_wmask;
    logic [31:0] mem_rdata;
    logic [31:0] mem_wdata;
  } cpu01_retire_t;

  localparam logic [31:0] CAUSE_INSN_MISALIGNED = 32'd0;
  localparam logic [31:0] CAUSE_INSN_ACCESS = 32'd1;
  localparam logic [31:0] CAUSE_ILLEGAL = 32'd2;
  localparam logic [31:0] CAUSE_BREAKPOINT = 32'd3;
  localparam logic [31:0] CAUSE_LOAD_MISALIGNED = 32'd4;
  localparam logic [31:0] CAUSE_LOAD_ACCESS = 32'd5;
  localparam logic [31:0] CAUSE_STORE_MISALIGNED = 32'd6;
  localparam logic [31:0] CAUSE_STORE_ACCESS = 32'd7;
  // A chosen machine-like teaching EEI code; CPU1 has no privileged CSRs.
  localparam logic [31:0] CAUSE_ECALL = 32'd11;
endpackage
