`timescale 1ns/1ps
package cpu16_pkg;
  // Commands have already reached the irrevocable scalar head. The owner
  // supplies the architectural scalar operands and a reset generation.
  typedef struct packed {
    logic [31:0] epoch;
    logic [63:0] tag;
    logic [63:0] pc;
    logic [31:0] insn;
    logic [63:0] rs1, rs2;
    logic [2:0] frm;
  } command_t;

  typedef struct packed {
    logic [31:0] epoch;
    logic [63:0] tag;
    logic [15:0] element;
    logic [2:0] field;
  } element_id_t;

  typedef struct packed {
    element_id_t id;
    logic write;
    logic [1:0] size;
    logic [63:0] addr, data;
  } request_t;

  typedef struct packed {
    element_id_t id;
    logic [63:0] data;
    logic fault;
    logic [5:0] cause;
  } response_t;

  typedef struct packed {
    logic [31:0] epoch;
    logic [63:0] tag, pc;
    logic trap;
    logic [5:0] cause;
    logic [63:0] tval;
    logic [4:0] rd;
    logic [63:0] scalar;
    logic [4:0] fflags;
  } completion_t;

  typedef enum logic [4:0] {
    INVALID, CONFIGURE, ADD, SUB, AND_OP, OR_OP, XOR_OP, MINU, MAXU,
    GATHER, SLIDE_UP, SLIDE_DOWN, REDUCE, COMPRESS, LOAD, STORE, VECTOR_CSR, FLOAT_OP,
    FP_REDUCE, GATHER16, SLIDE1_UP, SLIDE1_DOWN
  } op_t;

  typedef struct packed {
    logic strided, indexed, fof;
    logic [1:0] data_size, index_size;
    logic [2:0] nf;
    logic [3:0] spacing;
    logic [15:0] length;
  } memory_t;

  function automatic logic vector_csr(input logic [11:0] addr);
    return addr inside {12'h008,12'h009,12'h00a,12'h00f,12'hc20,12'hc21,12'hc22};
  endfunction

  // LOAD-FP and STORE-FP share major opcodes with vector memory.
  function automatic logic vector_instruction(input logic [31:0] raw);
    logic unused;
    unused = ^{raw[19:15],raw[11:7]};
    case (raw[6:0])
      7'h07,7'h27: return raw[14:12] inside {0,5,6,7};
      7'h57: return 1;
      7'h73: return raw[13:12] != 0 && vector_csr(raw[31:20]);
      default: return 0;
    endcase
  endfunction

  typedef struct packed {
    op_t op;
    logic [4:0] vd, vs1, vs2;
    logic unmasked, scalar_src, immediate_src, fp_insert;
    logic [2:0] reduction_fn;
    logic [5:0] fp_fn;
    memory_t mem;
  } decoded_t;

  function automatic logic [63:0] width_mask(input logic [1:0] size);
    case (size)
      0: return 64'hff;
      1: return 64'hffff;
      2: return 64'hffff_ffff;
      default: return '1;
    endcase
  endfunction
endpackage
