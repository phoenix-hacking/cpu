`timescale 1ns/1ps
package cpu12_pkg;
  localparam int FRONT_EVENTS=32;
  typedef struct packed {
    logic[63:0] history;
    logic[7:0][63:0] ras;
    logic[3:0] ras_count;
  } history_t;
  typedef struct packed {
    logic valid,conditional,indirect;
    logic[63:0] pc,target;
    logic[31:0] instruction;
    logic[2:0] length;
    logic[1:0] provider,alternate;
    logic provider_direction,alternate_direction,predicted_taken,used_alternate;
    logic[5:0] base_index,indirect_index;
    logic[2:0][5:0] index;
    logic[2:0][9:0] tag;
    history_t context_before;
  } branch_meta_t;
  typedef struct packed {
    logic valid,hit,taken;
    logic[63:0] token,epoch,pc,next_pc,control_pc;
    logic[7:0][0:0] branches;
    branch_meta_t[7:0] branch;
    history_t context_before,context_after;
  } prediction_t;
  typedef struct packed {
    logic valid,taken;
    logic[63:0] token,pc,target,next_pc;
    logic[31:0] instruction;
    logic[2:0] length;
    branch_meta_t meta;
  } train_t;
  typedef struct packed {
    logic[63:0] lookups,btb_hits,tagged_hits,allocations,aging,training,rollbacks;
    logic[63:0] alternate_uses,indirect_hits,indirect_misses,ras_underflows,ras_overflows;
    logic[3:0][63:0] provider_hits;
    history_t speculative,committed;
    logic[63:0][1:0] base_counters,fast_counters;
    logic[2:0][63:0] tagged_valid;
    logic[2:0][63:0][9:0] tags;
    logic[2:0][63:0][2:0] counters;
    logic[2:0][63:0][1:0] usefulness;
  } predictor_debug_t;
  typedef enum logic[4:0] {
    FRONT_NONE,FRONT_ALLOC,FRONT_DISPATCH,FRONT_RETIRE,FRONT_DEMAND,FRONT_PREFETCH,
    FRONT_REFILL,FRONT_STALE,FRONT_OVERRIDE,FRONT_DECODE_CORRECT,FRONT_RECOVER,
    FRONT_TRAIN,FRONT_FREE,FRONT_DROP,FRONT_IRQ,FRONT_FENCE,FRONT_DECODE,FRONT_COMMIT,FRONT_PROBE
  } front_kind_t;
  typedef struct packed {
    logic valid;
    front_kind_t kind;
    logic[63:0] id,epoch,token,pc,next_pc,value;
    logic[15:0] mask;
    logic[1:0] provider;
    logic fault,prefetch,taken,late;
  } front_event_t;
  typedef struct packed {
    logic[63:0] cycles,predictions,decoded,dispatched,retired,quad_dispatch;
    logic[63:0] demand_requests,prefetch_requests,prefetch_hits,prefetch_drops,prefetch_useful,prefetch_late;
    logic[63:0] coalesced,refills,stale_refills,fast_overrides,stale_overrides,decode_corrections;
    logic[63:0] recoveries,ftq_stalls,frontend_empty,faults,early_free_attempts;
    logic[15:0] ftq_occupancy,max_ftq_occupancy,inflight_requests,max_inflight_requests;
    logic[7:0] lookahead;
    logic[1:0] path_confidence;
    predictor_debug_t predictor;
  } frontend_debug_t;
  function automatic logic[5:0] folded6(input logic[63:0] history,input int length);
    logic[5:0] v;
    v=0;for(int k=0;k<64;k++)if(k<length)v[k%6]^=history[k];return v;
  endfunction
  function automatic logic[9:0] folded10(input logic[63:0] history,input int length);
    logic[9:0] v;
    v=0;for(int k=0;k<64;k++)if(k<length)v[k%10]^=history[k];return v;
  endfunction
  function automatic int history_length(input int table_number);
    case(table_number)0:return 4;1:return 16;default:return 48;endcase
  endfunction
  function automatic branch_meta_t blank_meta(input logic[63:0] pc,input history_t context_value);
    branch_meta_t m;
    m='0;m.valid=1;m.pc=pc;m.context_before=context_value;m.base_index=pc[6:1];
    m.indirect_index=pc[6:1]^folded6(context_value.history,16);
    for(int t=0;t<3;t++)begin
      m.index[t]=pc[6:1]^folded6(context_value.history,history_length(t));
      m.tag[t]=pc[10:1]^folded10(context_value.history,history_length(t))^(folded10(context_value.history,history_length(t)-1)<<1);
    end
    return m;
  endfunction
  function automatic history_t advance(input history_t previous,input logic[31:0] instruction,
                                       input logic[63:0] pc,input logic[2:0] length,input logic taken);
    history_t h;
    cpu07_pkg::ras_action_t action;
    h=previous;action=cpu07_pkg::ras_hint(instruction);
    if(instruction[6:0]==7'h63)h.history={previous.history[62:0],taken};
    if(action[0]&&h.ras_count!=0)h.ras_count=h.ras_count-1;
    if(action[1])begin
      if(h.ras_count<8)begin h.ras[int'(h.ras_count)]=pc+64'(length);h.ras_count=h.ras_count+1;end
      else begin for(int k=0;k<7;k++)h.ras[k]=h.ras[k+1];h.ras[7]=pc+64'(length);end
    end
    return h;
  endfunction
endpackage
