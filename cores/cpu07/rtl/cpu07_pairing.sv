`timescale 1ns/1ps
module cpu07_pairing (
  input  logic valid0_i,
  input  logic valid1_i,
  input  logic fault0_i,
  input  logic fault1_i,
  input  logic resources_ready_i,
  input  logic [31:0] instruction0_i,
  input  logic [31:0] instruction1_i,
  output logic pair_o,
  output cpu07_pkg::pair_reason_t reason_o
);
  import cpu07_pkg::*;
  typedef struct packed {
    logic legal;
    logic use_rs1;
    logic use_rs2;
    logic write_rd;
    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd;
  } pairing_decode_t;

  // Input instructions are expanded RV64 instructions. The engine separately
  // rejects illegal compressed encodings and passes their fault bits here.
  // Neither lane may consume a serial unit in this first pairing policy.
  function automatic pairing_decode_t decode(input logic [31:0] insn);
    pairing_decode_t d;
    d = '0;
    d.rd = insn[11:7];
    d.rs1 = insn[19:15];
    d.rs2 = insn[24:20];
    case (insn[6:0])
      7'h37, 7'h17: d.legal = 1'b1;
      7'h13: begin
        d.use_rs1 = 1'b1;
        case (insn[14:12])
          3'b001: d.legal = insn[31:26] == 6'b000000;
          3'b101: d.legal = insn[31:26] == 6'b000000 || insn[31:26] == 6'b010000;
          default: d.legal = 1'b1;
        endcase
      end
      7'h1b: begin
        d.use_rs1 = 1'b1;
        case (insn[14:12])
          3'b000: d.legal = 1'b1;
          3'b001: d.legal = insn[31:25] == 7'b0000000;
          3'b101: d.legal = insn[31:25] == 7'b0000000 || insn[31:25] == 7'b0100000;
          default: d.legal = 1'b0;
        endcase
      end
      7'h33: begin
        d.use_rs1 = 1'b1;
        d.use_rs2 = 1'b1;
        d.legal = insn[31:25] == 0 ||
          (insn[31:25] == 7'b0100000 && (insn[14:12] == 0 || insn[14:12] == 5));
      end
      7'h3b: begin
        d.use_rs1 = 1'b1;
        d.use_rs2 = 1'b1;
        d.legal = (insn[31:25] == 0 &&
          (insn[14:12] == 0 || insn[14:12] == 1 || insn[14:12] == 5)) ||
          (insn[31:25] == 7'b0100000 && (insn[14:12] == 0 || insn[14:12] == 5));
      end
      default: d.legal = 1'b0;
    endcase
    d.write_rd = d.legal && d.rd != 0;
    return d;
  endfunction

  pairing_decode_t older, younger;
  logic unused_older_sources;
  assign unused_older_sources = ^{older.use_rs1, older.use_rs2, older.rs1, older.rs2};
  always_comb begin
    older = decode(instruction0_i);
    younger = decode(instruction1_i);
    reason_o = PAIR_ACCEPT;
    if (!valid0_i || !valid1_i) reason_o = PAIR_MISSING;
    else if (fault0_i) reason_o = PAIR_OLDER_FAULT;
    else if (fault1_i) reason_o = PAIR_YOUNGER_FAULT;
    else if (!older.legal || !younger.legal) reason_o = PAIR_CLASS;
    else if (older.write_rd &&
        ((younger.use_rs1 && younger.rs1 == older.rd) ||
         (younger.use_rs2 && younger.rs2 == older.rd))) reason_o = PAIR_RAW;
    else if (older.write_rd && younger.write_rd && older.rd == younger.rd) reason_o = PAIR_WAW;
    else if (!resources_ready_i) reason_o = PAIR_RESOURCE;
    pair_o = reason_o == PAIR_ACCEPT;
  end
endmodule
