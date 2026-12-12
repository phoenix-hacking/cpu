`timescale 1ns/1ps
// Whole-group decoded-operation cache. Every lookup comes AFTER current byte
// authorization and compares the actual aligned bytes; it cannot grant execute
// permission or bypass translation. The decoder inputs are held at NOP on hits.
module cpu13_opcache #(
  parameter int SETS=4,WAYS=2
)(
  input logic clk_i,rst_ni,enable_i,lookup_valid_i,flush_i,cancel_i,
  input logic[63:0] frontend_epoch_i,owner_i,
  input logic[3:0] slot_valid_i,slot_fault_i,consume_i,
  input logic[31:0] raw_i[4],input logic[63:0] pc_i[4],input logic[2:0] length_i[4],
  input cpu05_pkg::csr_state_t csr_i,
  output cpu08_pkg::uop_t decoded_o[4],output logic hit_o,
  output logic[3:0] decoder_active_o,
  output cpu13_decode_pkg::opcache_debug_t debug_o,
  output cpu13_decode_pkg::opcache_event_t events_o[cpu13_decode_pkg::OPCACHE_EVENTS]
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu13_decode_pkg::*;
  typedef struct packed {
    logic valid;
    logic[3:0] mask,branches;
    logic[3:0][63:0] pc;
    logic[3:0][31:0] raw;
    logic[3:0][2:0] length;
    decode_context_t context_key;
    logic[63:0] code_epoch;
    uop_t[3:0] payload;
  } entry_t;
  typedef struct packed {
    logic valid;
    logic[63:0] id,owner,frontend_epoch;
    entry_t entry;
  } pending_t;
  entry_t entries_q[SETS][WAYS],entries_d[SETS][WAYS];
  int unsigned victim_q[SETS],victim_d[SETS];
  pending_t pending_q,pending_d;
  decode_context_t context_q,context_d,current_context;
  logic context_valid_q,context_valid_d,context_changed;
  logic[63:0] code_epoch_q,code_epoch_d,next_id_q,next_id_d;
  logic prior_source_valid_q,prior_source_valid_d,prior_source_hit_q,prior_source_hit_d;
  opcache_debug_t counters_q,counters_d;
  uop_t fresh[4];logic[31:0] decoder_raw[4];logic[63:0] decoder_pc[4];
  int lookup_set,lookup_way;
  int unsigned event_count_used;

  function automatic int set_of(input logic[63:0] pc);
    return int'((pc>>1)%64'(SETS));
  endfunction
  function automatic opcache_event_t pending_event(input opcache_kind_t kind,input pending_t p);
    opcache_event_t e;
    logic unused_pending;unused_pending=^p;
    e='0;e.valid=1;e.kind=kind;e.id=p.id;e.owner=p.owner;e.frontend_epoch=p.frontend_epoch;
    e.code_epoch=p.entry.code_epoch;e.mask=p.entry.mask;e.branches=p.entry.branches;
    e.pc=p.entry.pc;e.raw=p.entry.raw;e.length=p.entry.length;e.context_key=p.entry.context_key;
    e.set_index=8'(set_of(p.entry.pc[0]));
    return e;
  endfunction

  assign current_context=decode_context(csr_i);
  assign context_changed=context_valid_q&&current_context!=context_q;
  always_comb begin : lookup
    logic equal_group;
    lookup_set=set_of(pc_i[0]);lookup_way=-1;equal_group=0;hit_o=0;
    if(rst_ni&&enable_i&&lookup_valid_i&&slot_valid_i!=0&&slot_fault_i==0&&!flush_i&&!context_changed)begin
      for(int way=0;way<WAYS;way++)begin
        equal_group=entries_q[lookup_set][way].valid&&entries_q[lookup_set][way].mask==slot_valid_i&&
          entries_q[lookup_set][way].context_key==current_context&&entries_q[lookup_set][way].code_epoch==code_epoch_q;
        for(int lane=0;lane<4;lane++)if(slot_valid_i[lane])
          equal_group&=entries_q[lookup_set][way].pc[lane]==pc_i[lane]&&
            entries_q[lookup_set][way].raw[lane]==raw_i[lane]&&entries_q[lookup_set][way].length[lane]==length_i[lane];
        if(equal_group&&lookup_way<0)begin hit_o=1;lookup_way=way;end
      end
    end
  end
  for(genvar lane=0;lane<4;lane++)begin: decoder_lanes
    assign decoder_active_o[lane]=rst_ni&&lookup_valid_i&&slot_valid_i[lane]&&!hit_o&&!flush_i;
    assign decoder_raw[lane]=decoder_active_o[lane]?raw_i[lane]:32'h0000_0013;
    assign decoder_pc[lane]=decoder_active_o[lane]?pc_i[lane]:64'b0;
    cpu08_decode decoder(.raw_i(decoder_raw[lane]),.pc_i(decoder_pc[lane]),.csr_i,.uop_o(fresh[lane]));
  end
  always_comb begin : source_selection
    for(int lane=0;lane<4;lane++)begin
      decoded_o[lane]='0;
      if(rst_ni&&slot_valid_i[lane])begin
        decoded_o[lane]=fresh[lane];
        if(hit_o)decoded_o[lane]=restore_template(entries_q[lookup_set][lookup_way].payload[lane],pc_i[lane],csr_i);
      end
    end
  end

  always_comb begin : transition
    int n,install_set,install_way;
    logic cacheable,install_allowed,unused_indices;
    opcache_event_t e;
    entry_t candidate;
    pending_t captured;
    counters_d=counters_q;pending_d=pending_q;context_d=current_context;context_valid_d=1;
    code_epoch_d=code_epoch_q;next_id_d=next_id_q;
    prior_source_valid_d=prior_source_valid_q;prior_source_hit_d=prior_source_hit_q;
    for(int set_index=0;set_index<SETS;set_index++)begin
      victim_d[set_index]=victim_q[set_index];
      for(int way=0;way<WAYS;way++)entries_d[set_index][way]=entries_q[set_index][way];
    end
    for(int k=0;k<OPCACHE_EVENTS;k++)events_o[k]='0;
    n=0;install_set=0;install_way=-1;e='0;candidate='0;captured='0;cacheable=0;install_allowed=0;
    counters_d.cycles++;
    if(rst_ni&&(flush_i||context_changed))begin
      for(int set_index=0;set_index<SETS;set_index++)begin
        victim_d[set_index]=0;
        for(int way=0;way<WAYS;way++)entries_d[set_index][way].valid=0;
      end
      code_epoch_d=code_epoch_q+1;counters_d.invalidations++;
      if(context_changed)counters_d.context_invalidations++;
      e='0;e.valid=1;e.kind=OC_INVALIDATE;e.reason=flush_i?OC_REASON_CODE:OC_REASON_CONTEXT;
      e.frontend_epoch=frontend_epoch_i;e.code_epoch=code_epoch_d;e.context_key=current_context;
      events_o[n]=e;n++;
    end
    if(rst_ni&&pending_q.valid)begin
      install_allowed=enable_i&&!flush_i&&!context_changed&&!cancel_i&&
        pending_q.frontend_epoch==frontend_epoch_i&&pending_q.entry.context_key==current_context&&
        pending_q.entry.code_epoch==code_epoch_q;
      e=pending_event(install_allowed?OC_INSTALL:OC_REJECT,pending_q);
      if(install_allowed)begin
        install_set=set_of(pending_q.entry.pc[0]);install_way=-1;
        // Replace an existing starting-PC group before choosing an invalid way.
        for(int way=0;way<WAYS;way++)if(entries_d[install_set][way].valid&&
          entries_d[install_set][way].pc[0]==pending_q.entry.pc[0]&&install_way<0)install_way=way;
        if(install_way<0)for(int way=0;way<WAYS;way++)if(!entries_d[install_set][way].valid&&install_way<0)install_way=way;
        if(install_way<0)install_way=int'(victim_q[install_set]);
        if(entries_d[install_set][install_way].valid)counters_d.replacements++;
        entries_d[install_set][install_way]=pending_q.entry;
        victim_d[install_set]=(int'(install_way)+1)%WAYS;
        e.way=8'(install_way);counters_d.fill_installs++;
      end else begin
        counters_d.fill_rejects++;
        if(flush_i)e.reason=OC_REASON_CODE;
        else if(context_changed||pending_q.entry.context_key!=current_context)e.reason=OC_REASON_CONTEXT;
        else if(cancel_i)e.reason=OC_REASON_RECOVERY;
        else if(!enable_i)e.reason=OC_REASON_DISABLED;
        else e.reason=OC_REASON_EPOCH;
      end
      events_o[n]=e;n++;pending_d.valid=0;
    end
    if(rst_ni&&lookup_valid_i&&slot_valid_i!=0&&!flush_i)begin
      counters_d.lookups++;if(hit_o)counters_d.hits++;else counters_d.misses++;
      e='0;e.valid=1;e.kind=OC_LOOKUP;e.hit=hit_o;e.id=next_id_q;e.owner=owner_i;
      e.frontend_epoch=frontend_epoch_i;e.code_epoch=code_epoch_d;e.context_key=current_context;
      e.mask=slot_valid_i;e.set_index=8'(lookup_set);if(hit_o)e.way=8'(lookup_way);
      for(int lane=0;lane<4;lane++)begin
        e.pc[lane]=pc_i[lane];e.raw[lane]=raw_i[lane];e.length[lane]=length_i[lane];
        if(slot_valid_i[lane])e.branches[lane]=decoded_o[lane].kind==OP_CONTROL;
      end
      events_o[n]=e;n++;
      if(decoder_active_o!=0)counters_d.decoder_active_cycles++;
      for(int lane=0;lane<4;lane++)if(decoder_active_o[lane])counters_d.decoder_active_lanes++;
      if(consume_i!=0)begin
        e.kind=OC_CONSUME;e.accepted=consume_i;events_o[n]=e;n++;
        for(int lane=0;lane<4;lane++)if(consume_i[lane])begin
          counters_d.decoded_operations++;
          if(hit_o)counters_d.hit_operations++;else counters_d.fresh_operations++;
        end
        if(prior_source_valid_q&&prior_source_hit_q!=hit_o)counters_d.source_switches++;
        prior_source_valid_d=1;prior_source_hit_d=hit_o;next_id_d=next_id_q+1;
        cacheable=enable_i&&!hit_o&&!cancel_i&&slot_fault_i==0;
        candidate='0;candidate.valid=1;candidate.mask=slot_valid_i;candidate.context_key=current_context;candidate.code_epoch=code_epoch_d;
        for(int lane=0;lane<4;lane++)begin
          candidate.pc[lane]=pc_i[lane];candidate.raw[lane]=raw_i[lane];candidate.length[lane]=length_i[lane];
          candidate.payload[lane]=decode_template(fresh[lane]);
          candidate.branches[lane]=slot_valid_i[lane]&&fresh[lane].kind==OP_CONTROL;
          if(slot_valid_i[lane]&&fresh[lane].fault)cacheable=0;
        end
        if(cacheable)begin
          captured='0;captured.valid=1;captured.id=next_id_q;captured.owner=owner_i;
          captured.frontend_epoch=frontend_epoch_i;captured.entry=candidate;pending_d=captured;
          e=pending_event(OC_CAPTURE,captured);e.accepted=consume_i;events_o[n]=e;n++;
          counters_d.fill_captures++;
        end
      end
    end
    // The combinational source selector introduces no handoff bubble. Report
    // zero explicitly rather than counting ordinary downstream backpressure.
    counters_d.source_switch_bubbles=0;
    counters_d.occupancy=0;counters_d.valid_slots=0;counters_d.fragmented_slots=0;
    for(int set_index=0;set_index<SETS;set_index++)for(int way=0;way<WAYS;way++)if(entries_d[set_index][way].valid)begin
      counters_d.occupancy++;
      for(int lane=0;lane<4;lane++)begin
        if(entries_d[set_index][way].mask[lane])counters_d.valid_slots++;
        else counters_d.fragmented_slots++;
      end
    end
    counters_d.code_epoch=code_epoch_d;event_count_used=n;unused_indices=^{install_set,install_way};
  end
  assign debug_o=counters_q;
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      pending_q<='0;context_q<='0;context_valid_q<=0;code_epoch_q<=0;next_id_q<=1;
      prior_source_valid_q<=0;prior_source_hit_q<=0;counters_q<='0;
      for(int set_index=0;set_index<SETS;set_index++)begin
        victim_q[set_index]<=0;
        for(int way=0;way<WAYS;way++)entries_q[set_index][way]<='0;
      end
    end else begin
      pending_q<=pending_d;context_q<=context_d;context_valid_q<=context_valid_d;code_epoch_q<=code_epoch_d;next_id_q<=next_id_d;
      prior_source_valid_q<=prior_source_valid_d;prior_source_hit_q<=prior_source_hit_d;counters_q<=counters_d;
      for(int set_index=0;set_index<SETS;set_index++)begin
        victim_q[set_index]<=victim_d[set_index];
        for(int way=0;way<WAYS;way++)entries_q[set_index][way]<=entries_d[set_index][way];
      end
`ifndef SYNTHESIS
      assert(event_count_used<=OPCACHE_EVENTS)else $fatal(1,"CPU13_OPCACHE_EVENT_OVERFLOW");
      assert((consume_i&~slot_valid_i)==0)else $fatal(1,"CPU13_OPCACHE_CONSUME_MASK");
      assert(consume_i==0||lookup_valid_i&&!flush_i)else $fatal(1,"CPU13_OPCACHE_PHANTOM_CONSUME");
      for(int lane=1;lane<4;lane++)assert(!consume_i[lane]||consume_i[lane-1])else $fatal(1,"CPU13_OPCACHE_CONSUME_PREFIX");
      assert(!hit_o||decoder_active_o==0)else $fatal(1,"CPU13_OPCACHE_DECODER_ON_HIT");
      assert(code_epoch_q!=64'hffff_ffff_ffff_ffff&&next_id_q!=64'hffff_ffff_ffff_ffff)else $fatal(1,"CPU13_OPCACHE_LIFETIME_EXHAUSTED");
`endif
    end
  end
`ifndef SYNTHESIS
  initial assert(SETS>=1&&SETS<=16&&WAYS>=1&&WAYS<=4)else $fatal(1,"CPU13_OPCACHE_PARAMETERS");
`endif
  logic unused_lookup_indices;
  assign unused_lookup_indices=^{lookup_set,lookup_way};
endmodule
