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
  } command_t;

  typedef struct packed {
    logic [31:0] epoch;
    logic [63:0] tag;
    logic [15:0] element;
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
  } completion_t;

  typedef enum logic [4:0] {
    INVALID, CONFIGURE, ADD, SUB, AND_OP, OR_OP, XOR_OP, MINU, MAXU,
    GATHER, SLIDE_UP, SLIDE_DOWN, RED_SUM, LOAD, STORE
  } op_t;

  typedef struct packed {
    op_t op;
    logic [4:0] vd, vs1, vs2;
    logic unmasked, scalar_src, immediate_src, strided, indexed;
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
