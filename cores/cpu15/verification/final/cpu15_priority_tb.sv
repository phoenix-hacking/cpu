`timescale 1ns/1ps
// Extract the production decision blocks verbatim. Drive their input boundary
// directly, including combinations excluded by the upstream controller.
// This isolates age arbitration. It does not establish upstream reachability.
module cpu15_priority_tb;
  localparam int ENTRIES=16, WRITE_PORTS=2;
  localparam bit OP_CONTROL=1;
  typedef struct packed { logic kind; logic[63:0] predicted_pc; } uop_t;
  typedef struct packed { logic[63:0] next_pc; } metadata_t;
  typedef struct packed {
    logic valid; logic[63:0] token; uop_t uop; metadata_t metadata;
  } slot_t;
  typedef struct packed { logic[63:0] token,next_pc; logic fault; } offer_t;
  slot_t queue_q[ENTRIES], queue_d[ENTRIES];
  offer_t completion_offer[WRITE_PORTS],durable_result_o[WRITE_PORTS];
  logic[1:0] provisional_accept,durable_accept_o;
  int head_q,head_d,tail_d,count_d,removed;
  function automatic int age_slot(int head, int count);
    return (head+count)%ENTRIES;
  endfunction
  logic replay_valid_i,value_replay_valid,effective_replay_valid,value_prediction_query_valid_o;
  logic[63:0] replay_token_i,replay_pc_i,value_replay_token,value_replay_pc,
    effective_replay_token,effective_replay_pc,value_prediction_query_token_o;
  logic flush_i,retiring_flush,selective_wait,selective_fire,redirect_valid_o,redirect_inclusive_o;
  logic[63:0] redirect_pc_o,redirect_token_o;
  wire backend_redirect=redirect_valid_o,backend_inclusive=redirect_inclusive_o;
  wire[63:0] backend_pc=redirect_pc_o,backend_token=redirect_token_o;
  logic service_redirect,ra_redirect;
  logic[63:0] service_pc,ra_redirect_pc,ra_redirect_token;
  wire recover_valid_o,recover_inclusive_o;
  wire[63:0] recover_pc_o,recover_token_o;
  wire recover=flush_i||redirect_valid_o,retire_flush=retiring_flush;
  wire[63:0] branch_token=redirect_token_o;
  wire recovery_inclusive=redirect_inclusive_o;
  `include "recovery.svh"

  int tests;
  task automatic trial(input int head, br, vp, ls, flags);
    int first, kept, index;
    bit want_redirect, inclusive;
    logic[63:0] pc, token;
    // A service trap/IRQ and a controller restore are independently selectable
    // at the outer mux. In real operation both are qualified upstream.
    head_q=head;
    for (int age=0;age<ENTRIES;age++) begin
      index=age_slot(head,age);
      queue_q[index]='0;
      queue_q[index].valid=1;
      queue_q[index].token=64'(age+1);
      queue_q[index].uop.kind=(age==br);
      queue_q[index].metadata.next_pc=64'hf0;
    end
    provisional_accept=2'b11;
    completion_offer[0].token=64'(br+1);
    completion_offer[0].fault=flags[0];
    completion_offer[0].next_pc=64'hb0;
    completion_offer[1].token=64'(int'((br+8)%ENTRIES+1));
    completion_offer[1].fault=0;
    completion_offer[1].next_pc=64'hb4;
    value_replay_valid=flags[1];
    value_replay_token=64'(vp+1);
    value_replay_pc=64'hc0;
    replay_valid_i=ls!=ENTRIES;
    replay_token_i=64'(ls+1);
    replay_pc_i=64'hd0;
    value_prediction_query_valid_o=flags[2];
    value_prediction_query_token_o=value_replay_token;
    retiring_flush=flags[3];
    service_redirect=flags[3];
    service_pc=flags[4]?64'h1c0:64'h180;
    ra_redirect=flags[5];
    ra_redirect_pc=64'he0;
    ra_redirect_token=64'd8;
    flush_i=ra_redirect;
    selective_wait=0;
    selective_fire=0;
    #1;
    // Oracle scans logical ages, independent of the RTL's port/physical order.
    first=ENTRIES;
    inclusive=0;
    pc=0;
    token=0;
    for (int age=0;age<ENTRIES;age++) if(first==ENTRIES) begin
      if(age==ls && !(flags[2]&&ls==vp))begin first=age;inclusive=1;pc=64'hd0;end
      else if(age==vp&&flags[1])begin first=age;inclusive=1;pc=64'hc0;end
      else if(age==br&&!flags[0])begin first=age;pc=64'hb0;end
    end
    kept=first==ENTRIES?ENTRIES:first+int'(!inclusive);
    want_redirect=first<ENTRIES;
    if(want_redirect)token=64'(first+1);
    if(flags[5])begin want_redirect=1;token=8;inclusive=1;pc=64'he0;kept=0;end
    if(flags[3])begin want_redirect=1;token=0;inclusive=1;pc=flags[4]?64'h1c0:64'h180;kept=0;end
    if({recover_valid_o,recover_inclusive_o,recover_token_o,recover_pc_o}!=={want_redirect,inclusive,token,pc})
      $fatal(1,"CPU15_PRIORITY_REDIRECT br=%0d vp=%0d ls=%0d flags=%0d",br,vp,ls,flags);
    if(count_d!=kept || tail_d!=age_slot(head,kept))$fatal(1,"CPU15_PRIORITY_COUNT");
    for(int age=0;age<ENTRIES;age++)
      if(queue_d[age_slot(head,age)].valid!=(age<kept))$fatal(1,"CPU15_PRIORITY_KILL");
    if(!flush_i)for(int p=0;p<2;p++)
      if(durable_accept_o[p]!=(completion_offer[p].token<=64'(kept)))$fatal(1,"CPU15_PRIORITY_ACCEPT");
    tests++;
  endtask
  initial begin
    tests=0;
    for(int head=0;head<16;head+=5)
      for(int br=0;br<16;br++)for(int vp=0;vp<16;vp++)if(br!=vp)
        for(int ls=0;ls<=16;ls++)if(ls!=br)
          for(int mask=0;mask<64;mask++)trial(head,br,vp,ls,mask);
    if(tests!=983040)$fatal(1,"CPU15_PRIORITY_INVENTORY");
    $display("CPU15_PRIORITY_PASS cases=%0d heads=4 age_pairs=240 order_inputs=16 flags=64",tests);
    $finish;
  end
endmodule
