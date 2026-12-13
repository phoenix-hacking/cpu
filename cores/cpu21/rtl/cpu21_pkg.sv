`timescale 1ns/1ps
package cpu21_pkg;
  localparam int Q=8, CH=2, RANKS=2, BANKS=8, NB=16;
  // One controller cycle per tick. All constraints are minimum edge distances.
  localparam int RCD=4, RP=4, RAS=9, RTP=3, WR=6, RRD_S=2, RRD_L=4,
                 FAW=12, CCD_S=2, CCD_L=3, RTW=4, WTR=5, SWITCH=3,
                 RFC=12, REFI=128, LEAD=32, AGE=24, BATCH=4;
  typedef enum logic [2:0] {NOP, ACT, PRE, READ, WRITE, REF} op_t;
  typedef struct packed {
    logic [1:0] domain;
    logic [5:0] hart;
    logic [15:0] epoch,generation;
    logic [7:0] tid;
  } key_t;
  typedef struct packed {
    key_t key;
    logic [31:0] addr;
    logic [4:0] len;
    logic write;
    logic [15:0] mask;
    logic [127:0] data;
  } req_t;
  typedef struct packed {key_t key; logic error; logic [127:0] data;} rsp_t;
  typedef struct packed {
    logic channel,rank;
    logic [2:0] bank;
    logic [11:0] row;
    logic [4:0] col;
    logic [2:0] offset;
  } loc_t;
  typedef struct packed {
    op_t op;
    logic rank;
    logic [2:0] bank;
    logic [11:0] row;
    logic [4:0] col;
    logic [63:0] data;
    logic [7:0] mask;
    key_t key;
  } cmd_t;
  typedef struct packed {
    logic two_channels,hashed,closed_page,bounded,half_queue;
    logic [7:0] trcd,interval;
    logic [3:0] banks;
  } cfg_t;
  typedef logic [Q-1:0] slots_t;
  typedef struct packed {
    logic valid,done,await_read;
    req_t req;
    logic [4:0] cursor;
    logic [7:0] age;
    rsp_t rsp;
  } entry_t;
  typedef struct packed {
    logic active;
    loc_t loc;
    logic [3:0] count;
    cmd_t cmd;
  } beat_t;
  typedef struct packed {
    logic opened,closing,can_pre,can_act,can_read,can_write;
    logic [11:0] row;
  } bank_t;
  typedef struct packed {
    logic [3:0] occupied;
    logic [CH-1:0] urgent,draining;
    logic [CH-1:0][RANKS-1:0] maintenance;
  } status_t;
  function automatic logic legal(req_t r,logic [15:0] epoch);
    logic [32:0] end_addr;
    end_addr={1'b0,r.addr}+33'(r.len);
    return r.key.epoch==epoch && r.len!=0 && r.len<=16 &&
           r.addr>=32'h8000_0000 && end_addr<=33'h0_8100_0000;
  endfunction
endpackage
