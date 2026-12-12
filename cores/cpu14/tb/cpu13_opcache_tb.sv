`timescale 1ns/1ps
// Accepted-input reference ledger. Expected payloads come from a separate fresh
// decoder; expected hit identity, lifetime, delivery and accounting do not read
// DUT tags, payload arrays, pending state, or template/context helper functions.
module cpu13_opcache_tb;
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu13_decode_pkg::*;
  localparam int SETS=2,WAYS=2;
  logic clk,rst_n,enable,lookup_valid,flush,cancel,hit;
  logic[63:0] epoch,owner;logic[3:0] valid_slots,fault_slots,consume,decoder_active;
  logic[31:0] raw[4];logic[63:0] pc[4];logic[2:0] length[4];
  csr_state_t csr_state;
  uop_t decoded[4],fresh[4],stale_payload[4];
  opcache_debug_t debug_state,expected_debug;
  opcache_event_t events[OPCACHE_EVENTS],expected_events[OPCACHE_EVENTS];
  typedef struct packed {
    bit valid;logic[3:0] mask,branches;logic[3:0][63:0] pc;
    logic[3:0][31:0] raw;logic[3:0][2:0] length;
    decode_context_t context_key;logic[63:0] code_epoch;
  } record_t;
  record_t resident[SETS][WAYS],pending_record;
  bit pending_valid,context_valid,prior_valid,prior_hit;
  decode_context_t prior_context;
  int next_victim[SETS];logic[63:0] next_id,pending_id,pending_owner,pending_epoch;
  longint unsigned checks,deliveries,installs,rejections;
  int seed,event_count,last_install_way;bit negative_inject,negative_used;
  cpu13_opcache #(.SETS(SETS),.WAYS(WAYS)) dut(.clk_i(clk),.rst_ni(rst_n),.enable_i(enable),
    .lookup_valid_i(lookup_valid),.flush_i(flush),.cancel_i(cancel),.frontend_epoch_i(epoch),.owner_i(owner),
    .slot_valid_i(valid_slots),.slot_fault_i(fault_slots),.consume_i(consume),.raw_i(raw),.pc_i(pc),.length_i(length),
    .csr_i(csr_state),.decoded_o(decoded),.hit_o(hit),.decoder_active_o(decoder_active),.debug_o(debug_state),.events_o(events));
  for(genvar lane=0;lane<4;lane++)begin: fresh_reference
    cpu08_decode reference_decoder(.raw_i(raw[lane]),.pc_i(pc[lane]),.csr_i(csr_state),.uop_o(fresh[lane]));
  end
  function automatic decode_context_t context_of(input csr_state_t state_value);
    decode_context_t value;
    value='0;value.satp=state_value.satp;value.privilege=state_value.privilege;value.fs=state_value.mstatus[14:13];
    for(int p=0;p<PMP_ENTRIES;p++)begin value.pmpcfg[p]=state_value.pmpcfg[p];value.pmpaddr[p]=state_value.pmpaddr[p];end
    return value;
  endfunction
  function automatic int set_index(input logic[63:0] address_value);
    return int'((address_value/64'd2)%64'(SETS));
  endfunction
  function automatic opcache_event_t record_event(input opcache_kind_t kind,input record_t rec,
      input logic[63:0] id_value,owner_value,epoch_value);
    opcache_event_t value;
    value='0;value.valid=1;value.kind=kind;value.mask=rec.mask;value.branches=rec.branches;
    value.id=id_value;value.owner=owner_value;value.frontend_epoch=epoch_value;value.code_epoch=rec.code_epoch;
    value.pc=rec.pc;value.raw=rec.raw;value.length=rec.length;value.context_key=rec.context_key;
    value.set_index=8'(set_index(rec.pc[0]));return value;
  endfunction
  task automatic push_event(input opcache_event_t value);
    if(event_count>=OPCACHE_EVENTS)$fatal(1,"CPU13_OPCACHE_REFERENCE_EVENT_OVERFLOW");
    expected_events[event_count]=value;event_count++;
  endtask
  task automatic clear_reference();
    expected_debug='0;pending_valid=0;context_valid=0;prior_valid=0;prior_hit=0;prior_context='0;
    pending_record='0;pending_id=0;pending_owner=0;pending_epoch=0;next_id=1;
    for(int s=0;s<SETS;s++)begin next_victim[s]=0;for(int w=0;w<WAYS;w++)resident[s][w]='0;end
  endtask
  task automatic cycle(input int demanded_hit=-1);
    decode_context_t context_now;
    bit context_change,expected_hit,accept_fill,cacheable,observed_hit;
    int s,w,selected_way;
    opcache_event_t ev;record_t candidate;
    logic[3:0] expected_active;
    #1;
    context_now=context_of(csr_state);context_change=context_valid&&context_now!=prior_context;
    expected_hit=0;selected_way=-1;s=set_index(pc[0]);
    if(rst_n&&enable&&lookup_valid&&valid_slots!=0&&fault_slots==0&&!flush&&!context_change)begin
      for(int j=0;j<WAYS;j++)begin
        bit equal_identity;
        equal_identity=resident[s][j].valid&&resident[s][j].mask==valid_slots&&
          resident[s][j].context_key==context_now&&resident[s][j].code_epoch==expected_debug.code_epoch;
        for(int lane=0;lane<4;lane++)if(valid_slots[lane])begin
          if(resident[s][j].pc[lane]!=pc[lane]||resident[s][j].raw[lane]!=raw[lane]||resident[s][j].length[lane]!=length[lane])equal_identity=0;
        end
        if(equal_identity)begin if(expected_hit)$fatal(1,"CPU13_OPCACHE_REFERENCE_DUPLICATE");expected_hit=1;selected_way=j;end
      end
    end
    if(demanded_hit>=0&&expected_hit!=1'(demanded_hit))$fatal(1,"CPU13_OPCACHE_SCENARIO_NOT_REACHED want=%0d got=%b",demanded_hit,expected_hit);
    observed_hit=hit;
    // A checker negative samples an obsolete synchronized-code representation
    // after a real fill, invalidation and changed instruction bytes. No DUT or
    // independent expected ledger state is modified.
    if(negative_inject&&$test$plusargs("OPCACHE_STALE_NEGATIVE"))begin observed_hit=1;negative_used=1;end
    if(observed_hit!==expected_hit)$fatal(1,"CPU13_OPCACHE_STALE_CODE hit=%b expected=%b code_epoch=%0d",observed_hit,expected_hit,expected_debug.code_epoch);
    expected_active=(rst_n&&lookup_valid&&!expected_hit&&!flush)?valid_slots:4'b0;
    if(decoder_active!==expected_active)$fatal(1,"CPU13_OPCACHE_DECODER_ACTIVITY");
    if(rst_n&&debug_state!==expected_debug)$fatal(1,"CPU13_OPCACHE_ACCOUNTING before got=%h expected=%h",debug_state,expected_debug);
    if(rst_n&&lookup_valid&&!flush)for(int lane=0;lane<4;lane++)if(valid_slots[lane])begin
      uop_t observed;
      observed=decoded[lane];
      if(negative_inject&&$test$plusargs("OPCACHE_STALE_NEGATIVE"))observed=stale_payload[lane];
      if(observed!==fresh[lane])$fatal(1,"CPU13_OPCACHE_DECODE_EQUIVALENCE lane=%0d got=%h expected=%h",lane,observed,fresh[lane]);
      checks++;
    end
    event_count=0;for(int e=0;e<OPCACHE_EVENTS;e++)expected_events[e]='0;
    if(!rst_n)clear_reference();
    else begin
      expected_debug.cycles++;
      if(flush||context_change)begin
        for(int set_number=0;set_number<SETS;set_number++)begin
          next_victim[set_number]=0;for(int j=0;j<WAYS;j++)resident[set_number][j].valid=0;
        end
        expected_debug.code_epoch++;expected_debug.invalidations++;
        if(context_change)expected_debug.context_invalidations++;
        ev='0;ev.valid=1;ev.kind=OC_INVALIDATE;ev.reason=flush?OC_REASON_CODE:OC_REASON_CONTEXT;
        ev.frontend_epoch=epoch;ev.code_epoch=expected_debug.code_epoch;ev.context_key=context_now;push_event(ev);
      end
      if(pending_valid)begin
        accept_fill=enable&&!flush&&!context_change&&!cancel&&pending_epoch==epoch&&
          pending_record.context_key==context_now&&pending_record.code_epoch==expected_debug.code_epoch;
        ev=record_event(accept_fill?OC_INSTALL:OC_REJECT,pending_record,pending_id,pending_owner,pending_epoch);
        if(accept_fill)begin
          s=set_index(pending_record.pc[0]);w=-1;
          for(int j=0;j<WAYS;j++)if(resident[s][j].valid&&resident[s][j].pc[0]==pending_record.pc[0])w=j;
          if(w<0)for(int j=WAYS-1;j>=0;j--)if(!resident[s][j].valid)w=j;
          if(w<0)w=next_victim[s];
          if(resident[s][w].valid)expected_debug.replacements++;
          resident[s][w]=pending_record;next_victim[s]=(w+1)%WAYS;
          ev.way=8'(w);expected_debug.fill_installs++;installs++;last_install_way=w;
        end else begin
          expected_debug.fill_rejects++;rejections++;
          if(flush)ev.reason=OC_REASON_CODE;
          else if(context_change||pending_record.context_key!=context_now)ev.reason=OC_REASON_CONTEXT;
          else if(cancel)ev.reason=OC_REASON_RECOVERY;
          else if(!enable)ev.reason=OC_REASON_DISABLED;
          else ev.reason=OC_REASON_EPOCH;
        end
        push_event(ev);pending_valid=0;
      end
      if(lookup_valid&&valid_slots!=0&&!flush)begin
        expected_debug.lookups++;if(expected_hit)expected_debug.hits++;else expected_debug.misses++;
        candidate='0;candidate.valid=1;candidate.mask=valid_slots;candidate.context_key=context_now;candidate.code_epoch=expected_debug.code_epoch;
        for(int lane=0;lane<4;lane++)begin
          candidate.pc[lane]=pc[lane];candidate.raw[lane]=raw[lane];candidate.length[lane]=length[lane];
          candidate.branches[lane]=valid_slots[lane]&&fresh[lane].kind==OP_CONTROL;
        end
        ev=record_event(OC_LOOKUP,candidate,next_id,owner,epoch);ev.hit=expected_hit;
        if(expected_hit)ev.way=8'(selected_way);push_event(ev);
        if(expected_active!=0)expected_debug.decoder_active_cycles++;
        for(int lane=0;lane<4;lane++)if(expected_active[lane])expected_debug.decoder_active_lanes++;
        if(consume!=0)begin
          ev.kind=OC_CONSUME;ev.accepted=consume;push_event(ev);
          for(int lane=0;lane<4;lane++)if(consume[lane])begin
            expected_debug.decoded_operations++;deliveries++;
            if(expected_hit)expected_debug.hit_operations++;else expected_debug.fresh_operations++;
          end
          if(prior_valid&&prior_hit!=expected_hit)expected_debug.source_switches++;
          prior_valid=1;prior_hit=expected_hit;
          cacheable=enable&&!expected_hit&&!cancel&&fault_slots==0;
          for(int lane=0;lane<4;lane++)if(valid_slots[lane]&&fresh[lane].fault)cacheable=0;
          if(cacheable)begin
            pending_valid=1;pending_record=candidate;pending_id=next_id;pending_owner=owner;pending_epoch=epoch;
            ev=record_event(OC_CAPTURE,candidate,next_id,owner,epoch);ev.accepted=consume;push_event(ev);
            expected_debug.fill_captures++;
          end
          next_id++;
        end
      end
      context_valid=1;prior_context=context_now;
      expected_debug.occupancy=0;expected_debug.valid_slots=0;expected_debug.fragmented_slots=0;
      for(int set_number=0;set_number<SETS;set_number++)for(int j=0;j<WAYS;j++)if(resident[set_number][j].valid)begin
        expected_debug.occupancy++;
        for(int lane=0;lane<4;lane++)if(resident[set_number][j].mask[lane])expected_debug.valid_slots++;else expected_debug.fragmented_slots++;
      end
    end
    for(int e=0;e<OPCACHE_EVENTS;e++)if(events[e]!==expected_events[e])
      $fatal(1,"CPU13_OPCACHE_OWNER_EVENT index=%0d got=%h expected=%h",e,events[e],expected_events[e]);
    checks+=64'(OPCACHE_EVENTS+3);
    #3;clk=1;#1;
    if(debug_state!==expected_debug)$fatal(1,"CPU13_OPCACHE_ACCOUNTING after got=%h expected=%h",debug_state,expected_debug);
    #5;clk=0;
  endtask
  task automatic reset_case();
    rst_n=0;lookup_valid=0;valid_slots=0;fault_slots=0;consume=0;flush=0;cancel=0;enable=1;epoch=1;owner=1;negative_inject=0;
    csr_state='0;csr_state.privilege=PRIV_M;csr_state.mstatus[14:13]=3;
    // Reset clears registered counters only at the edge; retain old reference
    // until cycle() has sampled the old state and then applies the reset.
    cycle();rst_n=1;cycle();
  endtask
  task automatic group_bytes(input int tag,size=4,branch_slot=-1,lengths=0);
    logic[63:0] cursor;
    cursor=64'h80000000+64'(tag*32);valid_slots=4'((1<<size)-1);fault_slots=0;
    for(int lane=0;lane<4;lane++)begin
      pc[lane]=cursor;length[lane]=((lengths>>lane)&1)!=0?3'd2:3'd4;
      if(length[lane]==2)raw[lane]=32'h0285; // C.ADDI x5,1.
      else if((lane&1)==0)raw[lane]=(32'(tag+1)<<12)|(32'(5+lane)<<7)|32'h37;
      else raw[lane]=(32'(tag&2047)<<20)|(32'(4+lane)<<15)|(32'(4+lane)<<7)|32'h13;
      if(lane==branch_slot)begin raw[lane]=32'h00000463;length[lane]=4;end
      cursor+=64'(length[lane]);
    end
    lookup_valid=1;consume=valid_slots;owner++;
  endtask
  task automatic quiet_cycle();
    lookup_valid=0;consume=0;valid_slots=0;cycle();
  endtask
  task automatic warm(input int tag,size=4,branch_slot=-1,lengths=0);
    group_bytes(tag,size,branch_slot,lengths);cycle(0);quiet_cycle();
  endtask
  initial begin
    clk=0;rst_n=0;enable=1;lookup_valid=0;flush=0;cancel=0;epoch=1;owner=1;
    valid_slots=0;fault_slots=0;consume=0;csr_state='0;checks=0;deliveries=0;installs=0;rejections=0;seed=1;
    negative_inject=0;negative_used=0;for(int lane=0;lane<4;lane++)begin raw[lane]=0;pc[lane]=0;length[lane]=4;stale_payload[lane]='0;end
    clear_reference();void'($value$plusargs("SEED=%d",seed));
    for(int transition=0;transition<4;transition++)for(int stalled=0;stalled<3;stalled++)
      for(int redirected=0;redirected<2;redirected++)for(int size=1;size<=4;size++)begin
        reset_case();
        if((transition&2)!=0)warm(1,size,-1,5);
        if((transition&1)!=0)warm(2,size,-1,10);
        group_bytes(1,size,-1,5);consume=0;repeat(stalled==2?3:stalled)cycle((transition>>1)&1);
        consume=valid_slots;cycle((transition>>1)&1);
        group_bytes(2,size,-1,10);cancel=1'(redirected);
        // Actual redirected delivery is suppressed by the frontend. The cache
        // must reject the old pending fill and report no phantom enqueue.
        if(redirected!=0)begin epoch++;consume=0;end
        cycle(transition&1);cancel=0;
        if(redirected!=0)begin consume=valid_slots;cycle(transition&1);end
        quiet_cycle();
        $display("CPU13_MATRIX id=CPU13-V006 group=handoff cell=transition=%0d,stall=%0d,redirect=%0d,size=%0d checks=1",transition,stalled,redirected,size);
      end
    for(int occupancy=0;occupancy<=2;occupancy++)for(int branch_slot=-1;branch_slot<4;branch_slot++)
      for(int size=1;size<=4;size++)for(int lengths=0;lengths<2;lengths++)for(int victim=0;victim<2;victim++)if(branch_slot<size)begin
        reset_case();for(int n=0;n<occupancy;n++)warm(20+n,4,-1,0);
        group_bytes(30,size,branch_slot,lengths==0?0:15);cycle(0);quiet_cycle();
        group_bytes(30,size,branch_slot,lengths==0?0:15);cycle(1);quiet_cycle();
        // Drive the independent round-robin owner to each victim, then check
        // both the replaced-way payload and the other surviving way.
        warm(40,4,-1,0);warm(41,4,-1,0);
        if(next_victim[0]!=victim)warm(42,4,-1,0);
        warm(43,size,branch_slot,lengths==0?0:15);
        if(last_install_way!=victim)$fatal(1,"CPU13_OPCACHE_VICTIM_NOT_REACHED");
        group_bytes(43,size,branch_slot,lengths==0?0:15);cycle(1);quiet_cycle();
        group_bytes(int'((resident[0][1-victim].pc[0]-64'h80000000)/32));cycle(1);quiet_cycle();
        $display("CPU13_MATRIX id=CPU13-V007 group=layout_replacement cell=occupancy=%0d,branch=%0d,size=%0d,lengths=%0d,victim=%0d checks=2",occupancy,branch_slot,size,lengths,victim);
      end
    for(int phase=0;phase<3;phase++)for(int old_length=2;old_length<=4;old_length+=2)
      for(int new_length=2;new_length<=4;new_length+=2)for(int arrival=0;arrival<2;arrival++)begin
        reset_case();group_bytes(50,2,-1,old_length==2?3:0);cycle(0);
        for(int lane=0;lane<4;lane++)stale_payload[lane]=fresh[lane];
        if(phase!=1)quiet_cycle();
        if(phase==2)begin group_bytes(50,2,-1,old_length==2?3:0);consume=0;cycle(1);end
        flush=1;lookup_valid=0;consume=0;cycle();flush=0;if(arrival!=0)epoch++;
        group_bytes(50,2,-1,new_length==2?3:0);
        // Changed bytes at the synchronized PC, including a length change.
        raw[0]=new_length==2?32'h0289:32'h00228293;length[0]=3'(new_length);
        pc[1]=pc[0]+64'(new_length);negative_inject=1;cycle(0);negative_inject=0;quiet_cycle();
        lookup_valid=1;valid_slots=3;consume=3;cycle(1);quiet_cycle();
        $display("CPU13_MATRIX id=CPU13-V009 group=code_epoch cell=phase=%0d,old_length=%0d,new_length=%0d,arrival=%0d checks=1",phase,old_length,new_length,arrival);
      end
    for(int context_case=0;context_case<7;context_case++)for(int pending_phase=0;pending_phase<2;pending_phase++)
      for(int permission=0;permission<2;permission++)for(int alias_case=0;alias_case<2;alias_case++)begin
        reset_case();group_bytes(60);cycle(0);if(pending_phase==0)quiet_cycle();
        case(context_case)
          0:csr_state.satp=64'h8000000000080000;
          1:csr_state.satp=64'h8000100000000000;
          2:csr_state.privilege=PRIV_S;
          3:csr_state.mstatus[14:13]=1;
          4:csr_state.pmpcfg[0]=8'h9b;
          5:csr_state.pmpaddr[0]=54'h00000000010000;
          6:csr_state.fcsr[7:5]=3'b011;
          default:begin end
        endcase
        group_bytes(alias_case!=0?61:60);if(permission!=0)fault_slots=4'b0001;
        cycle(context_case==6&&pending_phase==0&&permission==0&&alias_case==0?1:0);quiet_cycle();
        // A changed FRM must be restored even on a genuine hit; FS and all
        // protection/translation identity fields must prevent stale reuse.
        $display("CPU13_MATRIX id=CPU13-V010 group=context_identity cell=context=%0d,pending=%0d,permission_fault=%0d,alias=%0d checks=1",context_case,pending_phase,permission,alias_case);
      end
    for(int p=0;p<PMP_ENTRIES;p++)for(int field=0;field<2;field++)begin
      reset_case();warm(62);if(field==0)csr_state.pmpcfg[p]=8'h80;else csr_state.pmpaddr[p]=54'(p+1);
      group_bytes(62);cycle(0);quiet_cycle();
      $display("CPU13_MATRIX id=CPU13-V010 group=pmp_identity cell=entry=%0d,field=%0d checks=1",p,field);
    end
    for(int phase=0;phase<4;phase++)for(int old_epoch=0;old_epoch<2;old_epoch++)
      for(int source=0;source<2;source++)for(int action=0;action<5;action++)begin
        reset_case();if(phase==2)begin warm(70);warm(71);end
        if(source!=0)warm(72);
        if(phase==1||phase==2)begin group_bytes(73);cycle(0);end
        if(phase==3)begin group_bytes(74);consume=0;cycle(0);end
        group_bytes(72);consume=0;if(old_epoch!=0)epoch++;
        case(action)0:rst_n=0;1:flush=1;2:cancel=1;3:csr_state.satp=64'h80000000000abcde;4:enable=0;default:begin end endcase
        cycle();rst_n=1;flush=0;cancel=0;enable=1;quiet_cycle();
        group_bytes(72);cycle();quiet_cycle();
        $display("CPU13_MATRIX id=CPU13-V012 group=ownership cell=phase=%0d,old_epoch=%0d,source=%0d,action=%0d checks=1",phase,old_epoch,source,action);
      end
    if($test$plusargs("OPCACHE_STALE_NEGATIVE")&&!negative_used)$fatal(1,"CPU13_OPCACHE_NEGATIVE_NOT_REACHED");
    if(checks==0||deliveries==0||installs==0||rejections==0)$fatal(1,"CPU13_OPCACHE_INVENTORY");
    $display("CPU13_OPCACHE_PASS checks=%0d deliveries=%0d installs=%0d rejects=%0d seed=%0d",checks,deliveries,installs,rejections,seed);$finish;
  end
endmodule
