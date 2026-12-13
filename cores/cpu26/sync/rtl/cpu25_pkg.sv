`timescale 1ns/1ps
package cpu25_pkg;
  // Warm resets retain link ledgers. Losing either ledger is terminal.
  typedef struct packed {
    logic reset_tx, reset_rx, lost_state;
    logic drop, drop_ack, bad_ack, hold_frame, release_frame, hold_ack, release_ack;
    logic flip, bad_length;
    logic [9:0] bit_index;
  } control_t;
  typedef struct packed {
    logic up, poison, empty;
    logic [7:0] epoch;
    logic [31:0] admitted, frames, resent, crc_errors, duplicate, delivered;
    logic [31:0] bad_acks, retrains, busy, peak, acks, wire_bits;
  } health_t;
  typedef struct packed {
    logic [3:0] mask;
    logic invalidate;
    logic [3:0] slot;
    logic [19:0] line;
  } probe_t;
  typedef struct packed {
    logic [3:0] mask,dirty;
    logic [19:0] line;
    logic [143:0] data; // retain ECC across replay and ownership handoff
  } supply_t;
  typedef struct packed {
    logic [5:0] tile;
    logic [15:0] generation;
    cpu17_pkg::response_t response;
  } completion_t;
  typedef struct packed {
    logic [31:0] fast,slow,reads,writes,copy_lines;
  } tiers_t;
  localparam int CHANNELS=6;
endpackage
