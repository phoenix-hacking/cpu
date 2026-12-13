`timescale 1ns/1ps
package cpu18_pkg;
  typedef logic [7:0] mask_t;
  typedef logic [127:0] line_t;
  typedef enum logic [2:0] {GETS, GETM, PUTS, PUTM, DROP_DATA, RECALL} op_t;
  typedef struct packed {
    op_t op;
    logic [11:0] addr;  // offset within the coherent page
    logic [63:0] data;
    mask_t bytes;
    logic [7:0] tag;
    logic hart,direct,try_only;
  } req_t;
  typedef struct packed {
    logic [15:0] epoch;
    logic [15:0] generation;
    logic [1:0] tid;
    logic [2:0] home,src;
    logic [7:0] line,tag;
    logic hart;
  } key_t;
  typedef struct packed {
    key_t key;
    logic retry;
    line_t data;
  } rsp_t;
  typedef struct packed {
    logic valid,is_data;
    key_t key;
    logic [2:0] agent;
    line_t data;
  } packet_t;
  typedef struct packed {
    mask_t probe,ack;
    logic data,grant;
  } flow_t;
  typedef struct packed {
    logic valid;
    logic [7:0] line;
    mask_t copies;
    logic modified;
    logic [2:0] owner;
  } meta_t;
  typedef struct packed {
    logic valid;
    logic [7:0] line;
    logic dirty;
    line_t data;
  } copy_t;
  typedef struct packed {
    req_t req;
    key_t key;
    logic [7:0] target;
    mask_t probes;
    logic need_data,direct,replace_line,downgrade;
    logic [2:0] source;
  } work_t;
  typedef struct packed {
    logic start,busy,grant,discard,got_data,forward,eligible;
    work_t work;
    mask_t probe,ack,waiting;
    line_t received;
    meta_t before_state;
    logic llc_hit;
    line_t old_mem;
  } event_t;
  typedef struct packed {
    logic valid;
    meta_t meta;
    copy_t [7:0] l2;
    logic llc_valid;
    line_t llc,backing;
  } review_t;
  typedef struct packed {
    logic [31:0] grants,blocked,invalidations,transfers,retries,probes;
  } pmu_t;
  function automatic logic [2:0] home_of(logic [7:0] line,logic hashed);
    return line[2:0] ^ (hashed ? line[7:5] : 3'd0);
  endfunction
  function automatic logic [2:0] choose(mask_t candidates,logic [2:0] first);
    logic [2:0] choice;
    choice=first;
    for(int i=7;i>=0;i--) if(candidates[first+3'(i)]) choice=first+3'(i);
    return choice;
  endfunction
  function automatic line_t written(line_t prior,req_t r);
    line_t result;
    result=prior;
    for(int i=0;i<8;i++) if(r.bytes[i]) result[64*r.addr[3]+8*i+:8]=r.data[8*i+:8];
    return result;
  endfunction
endpackage
