`timescale 1ns/1ps
package cpu11_pkg;
  typedef enum logic[1:0] {MEM_CONSERVATIVE, MEM_BLIND, MEM_STORE_SET} memory_policy_t;
  typedef struct packed {
    logic valid,head,issued,done;
    logic[63:0] token;
    cpu08_pkg::uop_t uop;
    logic[2:0] source_ready;
    logic[2:0][63:0] operand,source_token;
  } live_t;
  typedef struct packed {
    logic[63:0] pc,address,token,epoch;
    logic[2:0] size;
    logic prefetch;
  } fetch_req_t;
  typedef struct packed {
    logic[63:0] address,token,epoch,word;
    logic[2:0] size;
    logic fault,dropped;
    logic[63:0] cause,tval;
  } fetch_rsp_t;
  typedef struct packed {
    logic[63:0] token,va;
    logic store;
    logic[2:0] size;
  } translate_req_t;
  typedef struct packed {
    logic[63:0] token,pa;
    logic fault;
    logic[63:0] cause,tval;
  } translate_rsp_t;
  typedef struct packed {
    logic[63:0] token;
    cpu05_pkg::mem_req_t request;
  } data_req_t;
  typedef struct packed {
    logic[63:0] token;
    cpu05_pkg::mem_rsp_t response;
  } data_rsp_t;
  typedef struct packed {
    logic valid;
    logic[2:0] kind; // 0 load launch, 1 store authorization, 2 completion, 3 replay
    logic[63:0] token,pc,pa,value,related_token;
    logic store,forwarded,partial,unknown_older,head,fault;
    logic[63:0] cause,tval;
    logic[7:0] mask,forward_mask;
    logic[7:0][63:0] byte_source;
  } memory_event_t;
  typedef struct packed {
    logic[63:0] allocated,loads,stores,translations,forwarded,partial_forwards;
    logic[63:0] unknown_bypasses,data_waits,address_first,data_first,violations,replays;
    logic[63:0] predicted_waits,predictor_trains,predictor_merges,stale_predictions;
    logic[63:0] cache_hits,cache_misses,merged_misses,stale_returns,snoop_replays;
    logic[63:0] serial_waits,store_services,full_stalls;
    logic[15:0] occupancy,max_occupancy,mshr_occupancy,max_mshr_occupancy;
  } memory_debug_t;
  function automatic logic ordinary_memory(input cpu08_pkg::uop_t u);
    logic unused_uop;unused_uop=^u;
    return !u.fault&&!u.serializing&&(u.insn[6:0]==7'h03||u.insn[6:0]==7'h23||u.insn[6:0]==7'h07||u.insn[6:0]==7'h27);
  endfunction
  function automatic logic is_store(input cpu08_pkg::uop_t u);
    logic unused_uop;unused_uop=^u;
    return u.insn[6:0]==7'h23||u.insn[6:0]==7'h27;
  endfunction
  function automatic logic[63:0] memory_immediate(input cpu08_pkg::uop_t u);
    logic unused_uop;unused_uop=^u;
    if(is_store(u))return {{52{u.insn[31]}},u.insn[31:25],u.insn[11:7]};
    return {{52{u.insn[31]}},u.insn[31:20]};
  endfunction
  function automatic logic[7:0] byte_mask(input logic[2:0] size,offset);
    case(size)
      0:return 8'h01<<offset;1:return 8'h03<<offset;2:return 8'h0f<<offset;default:return 8'hff;
    endcase
  endfunction
  function automatic logic[63:0] extend_load(input cpu08_pkg::uop_t u,input logic[63:0] word,input logic[2:0] offset);
    logic[63:0] v;logic unused_uop;unused_uop=^u;
    v=word>>(int'(offset)*8);
    if(u.insn[6:0]==7'h07)return u.insn[14:12]==2?{32'hffff_ffff,v[31:0]}:v;
    case(u.insn[14:12])
      0:return {{56{v[7]}},v[7:0]};1:return {{48{v[15]}},v[15:0]};2:return cpu05_pkg::sext32(v[31:0]);
      3:return v;4:return {56'b0,v[7:0]};5:return {48'b0,v[15:0]};6:return {32'b0,v[31:0]};default:return 0;
    endcase
  endfunction
endpackage
