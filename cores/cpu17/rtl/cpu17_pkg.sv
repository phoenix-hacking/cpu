`timescale 1ns/1ps
package cpu17_pkg;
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
endpackage
