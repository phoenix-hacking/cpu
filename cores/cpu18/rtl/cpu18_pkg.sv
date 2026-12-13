`timescale 1ns/1ps
package cpu18_pkg;
  typedef logic [7:0] mask_t;
  typedef logic [127:0] line_t;
  typedef enum logic [2:0] {GETS, GETM, PUTS, PUTM, DROP_DATA, RECALL, SC_FAIL} op_t;
  typedef struct packed {
    op_t op;
    logic [23:0] addr;  // offset within the coherent aperture
    logic [63:0] data;
    mask_t bytes;
    logic [7:0] tag;
    logic hart,direct,try_only;
    logic atomic;
    logic [4:0] funct; // RISC-V funct5. LR and SC use 2 and 3.
  } req_t;
  typedef struct packed {
    logic [15:0] epoch;
    logic [15:0] generation;
    logic [1:0] tid;
    logic [2:0] home,src;
    logic [19:0] line;
    logic [7:0] tag;
    logic hart;
  } key_t;
  typedef struct packed {
    key_t key;
    logic retry,sc_success;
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
    logic [19:0] line;
    mask_t copies;
    logic modified;
    logic [2:0] owner;
  } meta_t;
  typedef struct packed {
    logic valid;
    logic [19:0] line;
    logic dirty;
    line_t data;
  } copy_t;
  typedef struct packed {
    req_t req;
    key_t key;
    logic [19:0] target;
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
  function automatic logic [2:0] home_of(logic [19:0] line,logic hashed);
    return line[2:0] ^ (hashed ? line[7:5] : 3'd0);
  endfunction
  function automatic logic [2:0] choose(mask_t candidates,logic [2:0] first);
    logic [2:0] choice;
    choice=first;
    for(int i=7;i>=0;i--) if(candidates[first+3'(i)]) choice=first+3'(i);
    return choice;
  endfunction
  function automatic logic [1:0] cache_slot(logic [19:0] line,logic small_mode);
    return {line[4] && !small_mode,line[3]};
  endfunction
  // Operands arrive lane aligned. Sign extension preserves the ordering
  // of unsigned word values as well. Only the selected bytes are merged.
  function automatic logic [63:0] rmw(logic [63:0] old,req_t r);
    logic [63:0] a,b,x;
    logic [31:0] left,right;
    left=r.addr[2] ? old[63:32] : old[31:0];
    right=r.addr[2] ? r.data[63:32] : r.data[31:0];
    a=&r.bytes ? old : {{32{left[31]}},left};
    b=&r.bytes ? r.data : {{32{right[31]}},right};
    case(r.funct)
      0:x=a+b;
      1:x=b;
      4:x=a^b;
      8:x=a|b;
      12:x=a&b;
      16:x=$signed(a)<$signed(b) ? a : b;
      20:x=$signed(a)>$signed(b) ? a : b;
      24:x=a<b ? a : b;
      28:x=a>b ? a : b;
      default:x=old;
    endcase
    return r.addr[2] ? x<<32 : x;
  endfunction
  function automatic line_t written(line_t prior,req_t r);
    line_t result;
    logic [63:0] value;
    value=(r.atomic && r.funct!=3) ? rmw(prior[64*r.addr[3]+:64],r) : r.data;
    result=prior;
    for(int i=0;i<8;i++) if(r.bytes[i]) result[64*r.addr[3]+8*i+:8]=value[8*i+:8];
    return result;
  endfunction
endpackage
