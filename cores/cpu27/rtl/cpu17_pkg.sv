`timescale 1ns/1ps
package cpu17_pkg;
  localparam logic [63:0] SHARED_BASE=64'h8000_0400;
  localparam int PORTS=cpu08_pkg::FU_SERIAL;
  typedef struct packed {
    logic hart;
    logic [31:0] epoch;
    logic [63:0] ticket;
    logic [15:0] local_id;
  } memory_id_t;
  typedef struct packed {
    memory_id_t owner;
    cpu05_pkg::mem_req_t payload;
  } request_t;
  typedef struct packed {
    memory_id_t owner;
    cpu05_pkg::mem_rsp_t payload;
  } response_t;
  typedef struct packed {
    logic hart;
    logic [31:0] epoch;
    logic [63:0] token, pc;
    logic writes, fp;
    logic [4:0] rd;
  } owner_t;
  function automatic owner_t identify(logic hart,logic [31:0] epoch,cpu08_pkg::issue_t op);
    return '{hart,epoch,op.token,op.uop.pc,op.uop.destination_valid,
             op.uop.destination_fp,op.uop.destination};
  endfunction
  typedef struct packed {
    logic [63:0] fetches, memory, retired, coissue;
    logic [cpu08_pkg::FU_COUNT-1:0][63:0] issues;
  } stats_t;

  typedef struct packed {
    logic math;
    logic [1:0] load_banks;
    cpu16_pkg::op_t op;
    logic [3:0][63:0] lhs,rhs;
    logic [5:0] fp_fn;
    logic dbl,scalar;
    logic [2:0] frm;
    logic [63:0] fs1,old_vd;
  } beat_t;
  typedef struct packed {
    logic [3:0][63:0] value;
    logic [63:0] fp_value;
    logic [4:0] flags;
  } beat_result_t;

  typedef struct packed {
    logic valid,smt;
    logic [1:0][15:0] domain;
    logic [31:0] epoch;
  } switch_t;
  typedef enum logic [1:0] {BRANCH,VALUE_REPLAY,LOAD_REPLAY,FLUSH} recovery_t;
  typedef struct packed {
    logic valid;
    recovery_t kind;
    logic [63:0] token;
  } cut_t;
  typedef struct packed {
    logic valid;
    logic [63:0] token;
  } event_t;
  localparam int RESOURCES=6, SLOTS=8;
  localparam int ROB=0,IQ=1,PRF=2,LSQ=3,MSHR=4,VQ=5;
  typedef logic [RESOURCES-1:0] demand_t;
  typedef logic [RESOURCES-1:0][3:0] counts_t;
  typedef struct packed {
    logic valid,hart;
    logic [31:0] epoch;
    logic [63:0] token;
    demand_t need;
  } credit_t;
  function automatic demand_t classify(cpu08_pkg::uop_t u);
    demand_t d;
    d=0;
    d[ROB]=1;
    d[IQ]=!u.fault && u.kind!=cpu08_pkg::OP_SERIAL;
    d[PRF]=u.destination_valid && (u.destination_fp || u.destination!=0);
    d[LSQ]=cpu11_pkg::ordinary_memory(u);
    d[MSHR]=d[LSQ] && !cpu11_pkg::is_store(u);
    d[VQ]=!u.fault && cpu16_pkg::vector_instruction(u.insn);
    return d;
  endfunction
endpackage
