`timescale 1ns/1ps
package cpu06_pkg;
  typedef enum logic [1:0] {MSI_I, MSI_S, MSI_M} msi_t;
  typedef struct packed {
    msi_t state;
    logic [63:0] base;
    logic [127:0] data;
  } cache_entry_t;
  typedef enum logic [2:0] {L1_PEEK, L1_SHARE, L1_INVALIDATE,
                            L1_INSTALL_S, L1_INSTALL_M} l1_op_t;
  typedef struct packed {
    l1_op_t op;
    logic [63:0] addr;
    logic [127:0] data;
  } l1_cmd_t;
  typedef struct packed {
    logic hit;
    cache_entry_t entry;
  } l1_rsp_t;
  // Event emitted exactly once at the transaction's serialization point.
  // A held response does not create another event.
  typedef struct packed {
    logic valid;
    logic [63:0] serial;
    logic [1:0] master;
    cpu05_pkg::mem_req_t request;
    cpu05_pkg::mem_rsp_t response;
    logic [63:0] old_word, new_word;
    logic l1_hit, peer_hit, dirty_intervention, invalidated;
  } coherence_event_t;
  localparam logic [63:0] MSIP_BASE=64'h0200_0000;
  localparam logic [63:0] DMA_BASE=64'h2000_0000;
  localparam logic [63:0] DMA_LIMIT=64'h2000_4000;
endpackage
