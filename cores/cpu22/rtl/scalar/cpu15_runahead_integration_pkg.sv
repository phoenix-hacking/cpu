`timescale 1ns/1ps
package cpu15_runahead_integration_pkg;
  typedef enum logic [2:0] {
    RA_ALU=0, RA_BRANCH=1, RA_LOAD=2, RA_STORE=3, RA_JUMP=4
  } pseudo_kind_t;
  // valid denotes an actual pre-edge pseudo-retirement handshake. It never
  // becomes an architectural retirement or increments architectural minstret.
  typedef struct packed {
    logic valid;
    logic [279:0] context_owner;
    logic [63:0] fetch_sequence, pc, next_pc;
    logic [31:0] insn;
    pseudo_kind_t kind;
    logic source0_used, source1_used;
    logic [63:0] source0_value, source1_value;
    logic source0_poison, source1_poison;
    logic rd_write;
    logic [4:0] rd;
    logic [63:0] value;
    logic poison, branch_taken, branch_suppressed;
    logic [63:0] address, store_data;
    logic address_poison, data_poison, prefetched;
    logic temporary_store, temporary_reject, temporary_eviction;
    logic [7:0] mask, forward_mask, poison_mask, miss_mask;
  } pseudo_event_t;
endpackage
