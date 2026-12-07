`timescale 1ns/1ps
package cpu13_decode_pkg;
  localparam int OPCACHE_EVENTS=6;
  // These are architectural translation/protection and decode inputs. Dynamic
  // rename tags, physical register numbers and predictor checkpoints are absent.
  typedef struct packed {
    logic[63:0] satp;
    logic[1:0] privilege,fs;
    logic[cpu05_pkg::PMP_ENTRIES-1:0][7:0] pmpcfg;
    logic[cpu05_pkg::PMP_ENTRIES-1:0][53:0] pmpaddr;
  } decode_context_t;
  typedef enum logic[2:0] {
    OC_LOOKUP,OC_CONSUME,OC_CAPTURE,OC_INSTALL,OC_REJECT,OC_INVALIDATE
  } opcache_kind_t;
  typedef enum logic[2:0] {
    OC_REASON_NONE,OC_REASON_CODE,OC_REASON_CONTEXT,OC_REASON_RECOVERY,
    OC_REASON_DISABLED,OC_REASON_EPOCH
  } opcache_reason_t;
  typedef struct packed {
    logic valid,hit;
    opcache_kind_t kind;
    opcache_reason_t reason;
    logic[3:0] mask,accepted,branches;
    logic[7:0] set_index,way;
    logic[63:0] id,owner,frontend_epoch,code_epoch;
    logic[3:0][63:0] pc;
    logic[3:0][31:0] raw;
    logic[3:0][2:0] length;
    decode_context_t context_key;
  } opcache_event_t;
  typedef struct packed {
    logic[63:0] cycles,lookups,hits,misses;
    logic[63:0] decoder_active_cycles,decoder_active_lanes;
    logic[63:0] decoded_operations,hit_operations,fresh_operations;
    logic[63:0] fill_captures,fill_installs,fill_rejects,replacements;
    logic[63:0] invalidations,context_invalidations;
    logic[63:0] source_switches,source_switch_bubbles;
    logic[15:0] occupancy,valid_slots,fragmented_slots;
    logic[63:0] code_epoch;
  } opcache_debug_t;
  function automatic decode_context_t decode_context(input cpu05_pkg::csr_state_t csr);
    decode_context_t c;
    logic unused_context;unused_context=^csr;
    c='0;c.satp=csr.satp;c.privilege=csr.privilege;c.fs=csr.mstatus[14:13];
    c.pmpcfg=csr.pmpcfg;c.pmpaddr=csr.pmpaddr;
    return c;
  endfunction
  function automatic cpu08_pkg::uop_t decode_template(input cpu08_pkg::uop_t u);
    cpu08_pkg::uop_t t;
    t=u;t.pc=0;t.predicted_pc=0;t.privilege=0;t.frm=0;
    return t;
  endfunction
  function automatic cpu08_pkg::uop_t restore_template(input cpu08_pkg::uop_t t,
      input logic[63:0] pc,input cpu05_pkg::csr_state_t csr);
    cpu08_pkg::uop_t u;
    logic unused_context;unused_context=^csr;
    u=t;u.pc=pc;u.predicted_pc=pc+64'(u.length);u.privilege=csr.privilege;u.frm=csr.fcsr[7:5];
    return u;
  endfunction
endpackage
