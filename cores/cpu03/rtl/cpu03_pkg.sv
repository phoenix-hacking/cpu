`timescale 1ns/1ps
package cpu03_pkg;
  // The queries are architectural byte ranges; line queries gate allocation.
  typedef struct packed {
    logic valid;
    logic [31:0] addr;
    logic [4:0] size;
    logic write;
    logic execute;
  } access_t;
  typedef struct packed {
    logic allow;
    logic cacheable;
  } access_result_t;
  typedef struct packed {
    logic [1:0] privilege;
    logic [31:0] csr_rdata;
    logic csr_illegal, mret_illegal, wfi_illegal;
    logic irq_pending;
    logic [31:0] irq_cause;
    logic [31:0] trap_vector, mret_pc;
    logic irq_wake;
    logic halt_req, resume, step;
  } priv_rsp_t;
  typedef struct packed {
    logic csr_valid;
    logic [11:0] csr_addr;
    logic [2:0] csr_funct3;
    logic [31:0] csr_source;
    logic csr_read, csr_write, csr_commit;
    logic mret_commit, retire_success;
    logic trap_valid, trap_interrupt;
    logic [31:0] trap_pc, trap_cause, trap_tval;
    logic [31:0] boundary_pc;
    logic sleeping, debug_halted;
  } priv_req_t;
  typedef struct packed {
    logic busy, request, hit, miss, writeback, refill, uncached;
    logic install, invalidate;
    logic [63:0] generation, owner_generation;
    logic [31:0] owner_addr, victim_addr;
    logic [1:0] beat;
    logic [63:0] hits, misses, writebacks, refill_words, bus_reads, bus_writes;
  } cache_debug_t;
  typedef struct packed {
    cpu02_pkg::cpu02_debug_t pipe;
    cache_debug_t icache, dcache;
    logic m_busy, m_done, maintenance, maintenance_error;
    logic [63:0] m_wait_cycles, fences;
    logic [1:0] privilege;
    logic sleeping, debug_halted;
  } cpu03_debug_t;
endpackage
