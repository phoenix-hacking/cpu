`timescale 1ns/1ps
// Independent ownership/latency matrix; BFM copied from the canonical frontend bench.
// The transport and backend are adversarial protocol BFMs. FTQ references are
// reconstructed from public events, while architectural PC/bytes come from an
// independent byte array. Passive RTL comparisons never supply expected values.
module cpu13_frontend_owner_matrix_tb #(parameter int FTQ=8,BACKING=4);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu12_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000;
  bit opcache_enable;initial opcache_enable=!$test$plusargs("OPCACHE_OFF");
  logic clk;initial clk=0;always #5 clk=~clk;
  logic rst_n,irq_pending,wake,sleeping,prediction,prefetch,fetch_ready,rsp_valid,rsp_ready,fetch_valid;
  logic[7:0] pressure;logic[63:0] irq_cause,redirect_pc,recover_token;
  logic redirect,invalidate,inclusive,empty;
  logic[15:0] occupancy;csr_state_t csr;
  fetch_req_t fetch_req;fetch_rsp_t fetch_rsp;
  logic[3:0] dispatch_valid,dispatch_ready,commit_valid;
  uop_t dispatch[4];retire_t retire_view[4];logic[63:0] retire_token[4],commit_token[4];allocation_t allocation[4];
  issue_t issue[FU_COUNT];result_t result_value[FU_COUNT];logic[FU_COUNT-1:0] issue_ready,result_ready;
  cpu07_pkg::predictor_debug_t legacy_debug;
  frontend_debug_t debug_state;front_event_t events[FRONT_EVENTS],sampled_events[FRONT_EVENTS];
  logic[63:0] fetches,quads,discards,flushes;
  cpu13_frontend #(.FTQ_ENTRIES(FTQ),.BACKING_LATENCY(BACKING)) dut(
    .clk_i(clk),.rst_ni(rst_n),.opcache_enable_i(opcache_enable),.opcache_debug_o(),.opcache_events_o(),.csr_state_i(csr),.irq_pending_i(irq_pending),.wake_i(wake),.sleep_i(sleeping),.irq_cause_i(irq_cause),
    .prediction_enable_i(prediction),.gshare_i(1'b1),.prefetch_enable_i(prefetch),.memory_pressure_i(pressure),
    .fetch_valid_o(fetch_valid),.fetch_ready_i(fetch_ready),.fetch_req_o(fetch_req),.fetch_rsp_valid_i(rsp_valid),.fetch_rsp_ready_o(rsp_ready),.fetch_rsp_i(fetch_rsp),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready),.dispatch_o(dispatch),.retire_i(retire_view),.retire_token_i(retire_token),
    .commit_valid_i(commit_valid),.commit_token_i(commit_token),.allocation_i(allocation),.issue_i(issue),.issue_ready_i(issue_ready),.result_i(result_value),.result_ready_i(result_ready),
    .redirect_valid_i(redirect),.redirect_pc_i(redirect_pc),.recover_token_i(recover_token),.recover_inclusive_i(inclusive),.invalidate_i(invalidate),.empty_i(empty),.backend_occupancy_i(occupancy),
    .predictor_debug_o(legacy_debug),.fetches_o(fetches),.dispatch_pairs_o(quads),.fetch_discards_o(discards),.context_flushes_o(flushes),.frontend_debug_o(debug_state),.events_o(events));
  typedef struct packed {bit valid;int due;fetch_req_t request;logic[63:0] payload;} transit_t;
  typedef struct packed {logic[63:0] token;uop_t uop;int age;bit committed,issued,resolved,direction;logic[63:0] actual;} backend_item_t;
  transit_t transit[32];backend_item_t backend[$];
  retire_t pending_retire[4];logic[63:0] pending_token[4];
  result_t pending_result;
  byte unsigned memory_bytes[8192];
  bit ftq_live[8192],token_live[8192],token_committed[8192];
  int ftq_queued[8192],ftq_owned[8192];logic[63:0] token_region[8192];
  logic[63:0] ftq_epoch[8192],override_old[8192],override_new[8192];bit override_owned[8192];
  int cycle,accepted,retired,wraps,quad_accept,quad_retire,stale_refills,stale_overrides,decode_corrections,prefetches,drops,refills,recoveries,fences;
  int ledger_live,ledger_max,positive_checks,response_count,coalescing_checks;
  int sequence_id,retire_delay,response_delay,ready_limit,retire_limit,branch_number,good_overrides,bad_overrides,override_count,branch_recoveries;
  bit branch_campaign,irq_campaign;
  int branch_outcome_override=-1;
  logic[63:0] matrix_taken_pc;
  int response_order_mode=0;
  int fetch_ready_override=-1,pf_region_limit=-1,pf_region_count,response_order_checks,fetch_capacity_limit=-1;
  logic[63:0] hold_response_token,selected_pf_token,selected_pf_address;
  bit selected_pf_refilled,selected_pf_demanded,selected_pf_used,selected_pf_stale;
  int selected_pf_refill_cycle,selected_pf_demand_cycle,selected_pf_use_cycle;
  logic[63:0] pf_limit_origin,indirect_target=BASE+128;
  bit pf_region_seen[64];
  int matrix_cells,reset_duration=3;
  bit exact_response_delay,hold_issue;
  logic[63:0] manual_recover_token;bit manual_inclusive=1;
  prediction_t sampled_fast_prediction,sampled_slow_prediction;
  bit sampled_lookup_accept,sampled_slow_valid,lookup_live[8192];
  logic[63:0] lookup_epoch[8192],lookup_pc[8192],last_lookup_id;
  int lookup_due[8192],last_lookup_cycle,lookup_checks,lookup_return_checks;
  bit cache_shadow_valid[16];logic[63:0] cache_shadow_address[16],cache_shadow_epoch[16];logic[3:0] cache_shadow_authorized[16];
  bit arb_need_flag;logic[63:0] arb_need_address;int arb_demand_index;
  int irq_cases,irq_retirement_overlap;bit[4:0] irq_prefix_seen;
  bit hold_retirement,hold_responses,drop_prefetch,partial_authorization,manual_flush,fence_flush,block_dispatch;
  logic[63:0] fault_address,expected_retire_pc,manual_target;
  bit fault_enable,fault_seen,check_architecture;
  logic[31:0] rng;
  bit[4:0] prefix_seen;bit[3:0] epoch_case_seen;bit[4:0] degree_seen;bit[1:0] pressure_seen;bit[3:0] confidence_seen;
  bit[FTQ-1:0] occupancy_seen;bit retire_hold_seen,committed_recovery_seen,partial_seen,reset_active_seen;
  logic[63:0] last_alloc,transport_epoch;bit injected_negative;
  string negative_mode;
  bit physical_live[FTQ];logic[63:0] physical_id[FTQ];int physical_slot[8192];
  int slot_wraps,last_physical_slot,owner_prepare,owner_class,owner_reuse,owner_younger,owner_seed;
  logic[63:0] owner_pc,owner_branch_pc,owner_branch_target,owner_id,owner_epoch,owner_fast_next,owner_slow_next;
  int owner_slot,owner_accept_cycle,owner_return_cycle,owner_observed_younger;
  bit owner_return_seen,owner_observed_reuse;
  int owner_return_checks,owner_preserved_checks;
  bit tick_request,tick_done,tick_at_negedge;
  bit cursor_mode,cursor_demand_authority,cursor_delivered[8192];
  logic[63:0] cursor_region_pc[8192],cursor_decode_pc[8192];
  int cursor_scan[8192],cursor_accept_cap=-1,cursor_accept_origin,cursor_jal_prefix;
  logic[63:0] cursor_hold_address,cursor_hold_fetch_address,cursor_partial_control_pc;
  bit cursor_seen[9][8][2][4];
  int cursor_checks,cursor_last_occupancy,cursor_last_wrap,cursor_last_relation[3],cursor_last_pattern;
  bit cursor_last_source[4],cursor_response_accept,cursor_response_prefetch;
  int cursor_probe_flights;


  function automatic logic[31:0] encode_beq(input int delta);
    logic[12:0] immediate;immediate=13'(delta);
    return {immediate[12],immediate[10:5],5'd0,5'd1,3'd0,immediate[4:1],immediate[11],7'h63};
  endfunction
  function automatic string owner_class_name(input int value);
    case(value)0:return "agree";1:return "beneficial";2:return "harmful";3:return "recovery-stale";default:return "consumed-stale";endcase
  endfunction
  // Only legal predictor table contents are prepared. The FTQ, owner queues,
  // transport records and accepted backing pipeline are never deposited.
  task automatic prepare_prediction_state;
    int index;logic[63:0] pc_value;
    if(owner_prepare==1||owner_prepare==3)for(int k=0;k<FTQ;k++)begin
      pc_value=BASE+64'(k*16);index=int'(pc_value[8:4]);
      dut.predictor.btb_q[index]='0;
    end
    if(owner_prepare==1||owner_prepare==3)for(int k=0;k<(owner_prepare==1?FTQ:cursor_jal_prefix);k++)begin
      pc_value=BASE+64'(k*16);index=int'(pc_value[8:4]);
      dut.predictor.btb_q[index]='0;dut.predictor.btb_q[index].valid=1;
      dut.predictor.btb_q[index].tag=pc_value[63:4];dut.predictor.btb_q[index].slot_valid=1;
      dut.predictor.btb_q[index].instruction[0]=encode_jal(16);
      dut.predictor.btb_q[index].length[0]=4;dut.predictor.btb_q[index].target[0]=pc_value+16;
    end
    if(owner_prepare==3&&cursor_partial_control_pc!=0)begin
      index=int'(cursor_partial_control_pc[8:4]);dut.predictor.btb_q[index]='0;
      dut.predictor.btb_q[index].valid=1;dut.predictor.btb_q[index].tag=cursor_partial_control_pc[63:4];
      dut.predictor.btb_q[index].slot_valid=1;dut.predictor.btb_q[index].instruction[0]=encode_beq(8);
      dut.predictor.btb_q[index].length[0]=4;dut.predictor.btb_q[index].target[0]=cursor_partial_control_pc+8;
      dut.predictor.fast_q[cursor_partial_control_pc[6:1]]=0;dut.predictor.base_q[cursor_partial_control_pc[6:1]]=0;
    end
    if(owner_prepare==2)begin
      index=int'(owner_pc[8:4]);dut.predictor.btb_q[index]='0;
      dut.predictor.btb_q[index].valid=1;dut.predictor.btb_q[index].tag=owner_pc[63:4];
      dut.predictor.btb_q[index].slot_valid=8'b01000000;
      dut.predictor.btb_q[index].instruction[6]=encode_beq(int'(owner_branch_target-owner_branch_pc));
      dut.predictor.btb_q[index].length[6]=4;dut.predictor.btb_q[index].target[6]=owner_branch_target;
      dut.predictor.fast_q[owner_branch_pc[6:1]]=0;
      dut.predictor.base_q[owner_branch_pc[6:1]]=owner_class==0?0:3;
      for(int t=0;t<3;t++)for(int k=0;k<64;k++)dut.predictor.table_q[t][k]='0;
    end
    owner_prepare=0;
  endtask

  task automatic observe_owner_return;
    int younger,override_events,stale_events;
    for(int slot=0;slot<FTQ;slot++)begin
      assert(dut.regions_q[slot].valid==physical_live[slot])else $fatal(1,"CPU12_MATRIX_PHYSICAL_LIVE");
      if(physical_live[slot])begin
        assert(dut.regions_q[slot].id==physical_id[slot]&&
          int'(dut.regions_q[slot].references)==ftq_queued[int'(physical_id[slot])]+ftq_owned[int'(physical_id[slot])])
          else $fatal(1,"CPU12_MATRIX_PHYSICAL_REFERENCE");
        owner_preserved_checks++;
      end
    end
    if(owner_id!=0&&sampled_slow_valid&&sampled_slow_prediction.token==owner_id)begin
      assert(!owner_return_seen&&cycle==owner_accept_cycle+BACKING&&
        sampled_slow_prediction.epoch==owner_epoch&&sampled_slow_prediction.pc==owner_pc&&
        sampled_slow_prediction.next_pc==owner_slow_next)else $fatal(1,"CPU12_MATRIX_BACKING_IDENTITY");
      younger=0;for(int slot=0;slot<FTQ;slot++)if(physical_live[slot]&&physical_id[slot]>owner_id)younger++;
      owner_observed_younger=younger;
      owner_observed_reuse=physical_live[owner_slot]&&physical_id[owner_slot]!=owner_id;
      assert(younger==owner_younger&&owner_observed_reuse==1'(owner_reuse))
        else $fatal(1,"CPU12_MATRIX_BACKING_PRECONDITION class=%0d latency=%0d reuse=%0d/%0d depth=%0d/%0d token=%0d slot=%0d replacement=%0d",
          owner_class,BACKING,owner_observed_reuse,owner_reuse,younger,owner_younger,owner_id,owner_slot,physical_id[owner_slot]);
      if(owner_reuse!=0)assert(physical_id[owner_slot]>owner_id&&physical_live[owner_slot])
        else $fatal(1,"CPU12_MATRIX_REPLACEMENT_OWNER_REQUIRED");
      override_events=0;stale_events=0;
      for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid&&sampled_events[k].token==owner_id)begin
        if(sampled_events[k].kind==FRONT_OVERRIDE)begin
          override_events++;
          assert(sampled_events[k].id==owner_id&&sampled_events[k].value==owner_fast_next&&sampled_events[k].next_pc==owner_slow_next)
            else $fatal(1,"CPU12_MATRIX_OVERRIDE_PAYLOAD");
        end
        if(sampled_events[k].kind==FRONT_STALE&&sampled_events[k].late)stale_events++;
      end
      assert(override_events==((owner_class==1||owner_class==2)?1:0)&&stale_events==(owner_class>=3?1:0))
        else $fatal(1,"CPU12_MATRIX_OVERRIDE_CLASS class=%0d override=%0d stale=%0d",owner_class,override_events,stale_events);
      owner_return_seen=1;owner_return_cycle=cycle;owner_return_checks++;
    end
  endtask

  function automatic string cursor_pattern_name(input int pattern_value);
    case(pattern_value)
      0:return "000";1:return "001";2:return "010";3:return "011";
      4:return "100";5:return "101";6:return "110";default:return "111";
    endcase
  endfunction
  function automatic string cursor_source_name(input int source_value);
    case(source_value)0:return "fetch";1:return "provider";2:return "dispatch";default:return "retirement";endcase
  endfunction
  // R is the oldest live reference owner, D the oldest undelivered region,
  // F the oldest undelivered region whose two candidate scans have not ended,
  // and P the next monotonic allocation identity. P is each empty sentinel.
  // Expected state comes exclusively from accepted public event history.
  task automatic observe_cursor_state;
    logic[63:0] r,d,f,p;int id_value;bit source[4],first_uncommitted;
    if(cursor_mode)begin
      p=last_alloc+1;r=p;d=p;f=p;
      for(int slot=0;slot<FTQ;slot++)if(physical_live[slot])begin
        id_value=int'(physical_id[slot]);
        assert(ftq_live[id_value]&&dut.regions_q[slot].delivered==cursor_delivered[id_value]&&
          dut.regions_q[slot].cursor==cursor_decode_pc[id_value]&&
          int'(dut.regions_q[slot].prefetch_cursor)==cursor_scan[id_value])
          else $fatal(1,"CPU12_CURSOR_EVENT_REFINEMENT id=%0d delivered=%0d/%0d scan=%0d/%0d cursor=%h/%h",
            id_value,dut.regions_q[slot].delivered,cursor_delivered[id_value],
            dut.regions_q[slot].prefetch_cursor,cursor_scan[id_value],dut.regions_q[slot].cursor,cursor_decode_pc[id_value]);
        if(physical_id[slot]<r)r=physical_id[slot];
        if(!cursor_delivered[id_value]&&physical_id[slot]<d)d=physical_id[slot];
        if(!cursor_delivered[id_value]&&cursor_scan[id_value]<2&&physical_id[slot]<f)f=physical_id[slot];
      end
      assert(r<=d&&d<=f&&f<=p)else $fatal(1,"CPU12_CURSOR_PARTIAL_ORDER");
      cursor_last_occupancy=ledger_live;cursor_last_wrap=slot_wraps!=0?1:0;
      cursor_last_relation[0]=r<d?1:0;cursor_last_relation[1]=d<f?1:0;cursor_last_relation[2]=f<p?1:0;
      cursor_last_pattern=4*cursor_last_relation[0]+2*cursor_last_relation[1]+cursor_last_relation[2];
      source[0]=fetch_valid&&!fetch_ready;
      source[1]=0;
      for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].due<=cycle&&
        (hold_responses||transit[k].request.token==hold_response_token||
          (cursor_hold_address!=0&&(transit[k].request.address&~64'd7)==cursor_hold_address)))source[1]=1;
      source[2]=(dispatch_valid&~dispatch_ready)!=0;
      source[3]=0;first_uncommitted=1;
      for(int k=0;k<backend.size();k++)if(!backend[k].committed&&first_uncommitted)begin
        source[3]=hold_retirement&&backend[k].age>=retire_delay&&
          (backend[k].uop.kind!=OP_CONTROL||backend[k].resolved);
        first_uncommitted=0;
      end
      for(int k=0;k<4;k++)cursor_last_source[k]=source[k];
      cursor_checks+=5;
      for(int source_value=0;source_value<4;source_value++)
        if(source[source_value]&&!cursor_seen[ledger_live][cursor_last_pattern][cursor_last_wrap][source_value])begin
          assert(ledger_live!=0||(cursor_last_pattern==0&&source_value<2))
            else $fatal(1,"CPU12_CURSOR_EMPTY_EXCLUSION");
          assert(ledger_live==0||cursor_last_pattern!=0)else $fatal(1,"CPU12_CURSOR_LIVE_SENTINEL_EXCLUSION");
          cursor_seen[ledger_live][cursor_last_pattern][cursor_last_wrap][source_value]=1;
          $display("CPU12_MATRIX id=CPU12-V001 group=joint-cursors cell=occupancy=%0d,pattern=%s,wrap=%0d,backpressure=%s checks=%0d",
            ledger_live,cursor_pattern_name(cursor_last_pattern),cursor_last_wrap,cursor_source_name(source_value),5+ledger_live);
          matrix_cells++;
        end
    end
  endtask

  covergroup coverage with function sample(int prefix_value,int degree_value,int pressure_value,int confidence_value,int occupancy_value);
    option.per_instance=1;
    prefix_cp:coverpoint prefix_value{bins legal[]={[0:4]};}
    degree_cp:coverpoint degree_value{bins legal[]={[0:4]};}
    pressure_cp:coverpoint pressure_value{bins low={0};bins high={[3:255]};}
    confidence_cp:coverpoint confidence_value{bins legal[]={[0:3]};}
    occupancy_cp:coverpoint occupancy_value{bins legal[]={[1:FTQ]};}
  endgroup
  coverage cv=new;
  function automatic logic[31:0] encode_jal(input int delta);
    logic[20:0] immediate;logic unused_immediate;unused_immediate=^delta;
    immediate=21'(delta);unused_immediate^=^immediate;return {immediate[20],immediate[10:1],immediate[11],immediate[19:12],5'b0,7'h6f};
  endfunction
  function automatic logic[31:0] raw_at(input logic[63:0] address);
    int offset_value;logic[31:0] v;
    offset_value=int'((address-BASE)%8192);v=0;
    for(int b=0;b<4;b++)v[b*8+:8]=memory_bytes[(offset_value+b)%8192];return v;
  endfunction
  function automatic logic[63:0] actual_next(input uop_t u,input bit taken);
    logic unused_uop;unused_uop=^u;
    if(u.insn[6:0]==7'h67)return indirect_target;
    if(u.insn[6:0]==7'h6f)return u.pc+{{43{u.insn[31]}},u.insn[31],u.insn[19:12],u.insn[20],u.insn[30:21],1'b0};
    if(u.insn[6:0]==7'h63&&taken)return u.pc+{{51{u.insn[31]}},u.insn[31],u.insn[7],u.insn[30:25],u.insn[11:8],1'b0};
    return u.pc+64'(u.length);
  endfunction
  task automatic put32(input int offset_value,input logic[31:0] v);
    for(int b=0;b<4;b++)memory_bytes[offset_value+b]=v[b*8+:8];
  endtask
  task automatic make_program;
    for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
    put32(2,32'h0010_0093);put32(14,32'h0010_8093);put32(30,32'h0010_8093);put32(62,32'h0010_8093);
    put32(96,encode_jal(8));put32(128,encode_jal(-128));
  endtask
  function automatic bit ledger_can_free(input int id_value);
    return id_value>=0&&id_value<8192&&ftq_live[id_value]&&ftq_queued[id_value]==0&&ftq_owned[id_value]==0;
  endfunction
  function automatic bit refill_is_current(input front_event_t e,input logic[63:0] current_epoch);
    logic unused_event;unused_event=^e;
    return e.epoch==current_epoch&&e.id<8192&&ftq_live[int'(e.id)];
  endfunction
  task automatic monitor_events;
    front_event_t e;int id_value,token_value;logic unused_event;
    if(sampled_slow_valid)begin
      if(negative_mode=="matrix_lookup"&&!injected_negative)begin sampled_slow_prediction.epoch^=64'd1;injected_negative=1;end
      assert(sampled_slow_prediction.token<8192&&lookup_live[int'(sampled_slow_prediction.token)]&&
        lookup_epoch[int'(sampled_slow_prediction.token)]==sampled_slow_prediction.epoch&&
        lookup_pc[int'(sampled_slow_prediction.token)]==sampled_slow_prediction.pc&&
        lookup_due[int'(sampled_slow_prediction.token)]==cycle)
        else $fatal(1,"CPU12_BACKING_ACCEPTED_LOOKUP_OWNER token=%0d cycle=%0d due=%0d",sampled_slow_prediction.token,cycle,lookup_due[int'(sampled_slow_prediction.token)]);
      lookup_live[int'(sampled_slow_prediction.token)]=0;lookup_return_checks++;
    end
    for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid)begin
      e=sampled_events[k];id_value=int'(e.id);token_value=int'(e.token);
      assert(id_value>=0&&id_value<8192&&token_value>=0&&token_value<8192)else $fatal(1,"FRONT_TEST_LEDGER_RANGE");
      if(cursor_mode)begin
        if(e.kind==FRONT_PROBE)assert(int'(e.mask)==cursor_probe_flights)
          else $fatal(1,"CPU12_CURSOR_PROBE_PHYSICAL_COUNT observed=%0d expected=%0d",e.mask,cursor_probe_flights);
        if(e.kind==FRONT_REFILL&&!e.fault)begin
          assert(cursor_response_accept&&e.token==fetch_rsp.token&&e.epoch==fetch_rsp.epoch&&
            e.pc==fetch_rsp.address&&e.value==fetch_rsp.word&&e.prefetch==cursor_response_prefetch)
            else $fatal(1,"CPU12_CURSOR_AUTHORITY_PHYSICAL_RESPONSE");
          if(!cursor_response_prefetch)cursor_demand_authority=1;
        end
        if(e.kind==FRONT_FENCE)cursor_demand_authority=0;
        if(e.kind==FRONT_PROBE&&e.prefetch)begin
          assert(ftq_live[id_value]&&!cursor_delivered[id_value]&&cursor_scan[id_value]<2&&
            e.pc==(cursor_region_pc[id_value]&~64'd15)+64'(cursor_scan[id_value])*8)
            else $fatal(1,"CPU12_CURSOR_SCANNER_CANDIDATE");
          // Resident/coalesced/outside-page candidates complete a scan just
          // like a new request. Missing demand authority or reserved capacity
          // prevents completion, even though the probe remains observable.
          if(cursor_demand_authority&&cursor_probe_flights<3)cursor_scan[id_value]++;
        end
      end
      if(e.kind==FRONT_REFILL&&!e.fault)begin
        int index_value;index_value=int'((e.pc>>3)%16);
        if(!cache_shadow_valid[index_value]||cache_shadow_address[index_value]!=(e.pc&~64'd7)||cache_shadow_epoch[index_value]!=e.epoch)cache_shadow_authorized[index_value]=0;
        cache_shadow_valid[index_value]=1;cache_shadow_address[index_value]=e.pc&~64'd7;cache_shadow_epoch[index_value]=e.epoch;cache_shadow_authorized[index_value]|=e.mask[3:0];
      end
      if(e.kind==FRONT_RECOVER||e.kind==FRONT_FENCE)for(int index_value=0;index_value<16;index_value++)cache_shadow_valid[index_value]=0;
      if(selected_pf_token!=0)begin
        if(e.kind==FRONT_REFILL&&e.token==selected_pf_token)begin selected_pf_refilled=1;selected_pf_refill_cycle=cycle;end
        if(e.kind==FRONT_STALE&&e.token==selected_pf_token)selected_pf_stale=1;
        if(e.kind==FRONT_PROBE&&!e.prefetch&&e.provider==2&&e.token==selected_pf_token)begin selected_pf_demanded=1;selected_pf_demand_cycle=cycle;end
        if(e.kind==FRONT_DECODE&&(e.pc&~64'd7)==(selected_pf_address&~64'd7)&&!selected_pf_stale)begin
          assert(selected_pf_refilled)else $fatal(1,"CPU12_PREFETCH_USE_BEFORE_REFILL");selected_pf_used=1;selected_pf_use_cycle=cycle;
        end
      end
      case(e.kind)
        FRONT_ALLOC:begin
          assert(!ftq_live[id_value]&&e.id>last_alloc)else $fatal(1,"FRONT_FTQ_EARLY_REUSE");
          assert(sampled_lookup_accept==prediction)else $fatal(1,"CPU12_FAST_ACCEPTANCE_ENABLE");
          if(sampled_lookup_accept)begin
            assert(sampled_fast_prediction.valid&&sampled_fast_prediction.token==e.id&&sampled_fast_prediction.epoch==e.epoch&&sampled_fast_prediction.pc==e.pc)
              else $fatal(1,"CPU12_FAST_ACCEPTED_LOOKUP_OWNER");
            lookup_live[id_value]=1;lookup_epoch[id_value]=e.epoch;lookup_pc[id_value]=e.pc;lookup_due[id_value]=cycle+BACKING;
            last_lookup_id=e.id;last_lookup_cycle=cycle;lookup_checks++;
          end
          assert(e.value<64'(FTQ)&&!physical_live[int'(e.value)])else $fatal(1,"CPU12_MATRIX_PHYSICAL_EARLY_REUSE");
          if(last_physical_slot>=0&&int'(e.value)<=last_physical_slot)slot_wraps++;
          last_physical_slot=int'(e.value);physical_live[int'(e.value)]=1;physical_id[int'(e.value)]=e.id;physical_slot[id_value]=int'(e.value);
          if(owner_pc!=0&&e.pc==owner_pc&&owner_id==0)begin
            owner_id=e.id;owner_slot=int'(e.value);owner_epoch=e.epoch;owner_accept_cycle=cycle;
            assert(sampled_fast_prediction.next_pc==owner_fast_next&&dut.predictor.slow_lookup.next_pc==owner_slow_next)
              else $fatal(1,"CPU12_MATRIX_ACCEPTED_PREDICTIONS");
          end
          cursor_region_pc[id_value]=e.pc;cursor_decode_pc[id_value]=e.pc;cursor_scan[id_value]=0;cursor_delivered[id_value]=0;
          ftq_live[id_value]=1;ftq_epoch[id_value]=e.epoch;ftq_queued[id_value]=0;ftq_owned[id_value]=0;
          ledger_live++;last_alloc=e.id;if(e.id>64'(FTQ))wraps++;
        end
        FRONT_DECODE:begin
          logic[31:0] decoded_raw;int decoded_length;
          assert(ftq_live[id_value]&&e.epoch==ftq_epoch[id_value])else $fatal(1,"FRONT_DECODE_REGION");ftq_queued[id_value]++;
          decoded_raw=raw_at(e.pc);decoded_length=decoded_raw[1:0]==3?4:2;
          cursor_decode_pc[id_value]=e.pc+64'(decoded_length);
          if(cursor_decode_pc[id_value]>=(cursor_region_pc[id_value]&~64'd15)+16||
            e.next_pc!=cursor_decode_pc[id_value]||decoded_raw[6:0]==7'h6f||decoded_raw[6:0]==7'h67)
            cursor_delivered[id_value]=1;
        end
        FRONT_DISPATCH:begin
          assert(ftq_live[id_value]&&ftq_queued[id_value]>0&&!token_live[token_value])else $fatal(1,"FRONT_DISPATCH_REFERENCE");
          ftq_queued[id_value]--;ftq_owned[id_value]++;token_live[token_value]=1;token_committed[token_value]=0;token_region[token_value]=e.id;
        end
        FRONT_IRQ:begin
          assert(e.id==0&&!token_live[token_value])else $fatal(1,"FRONT_IRQ_OWNER");
          token_live[token_value]=1;token_committed[token_value]=0;token_region[token_value]=0;
        end
        FRONT_COMMIT:begin
          assert(token_live[token_value]&&token_region[token_value]==e.id)else $fatal(1,"FRONT_COMMIT_OWNER");token_committed[token_value]=1;
        end
        FRONT_RETIRE:begin
          assert(token_live[token_value]&&token_committed[token_value]&&token_region[token_value]==e.id)else $fatal(1,"FRONT_RETIRE_OWNER");
          token_live[token_value]=0;if(id_value!=0)ftq_owned[id_value]--;
          if(override_owned[id_value]&&raw_at(e.pc)[6:0]==7'h63)begin
            if(e.next_pc==override_new[id_value]&&override_old[id_value]!=override_new[id_value])good_overrides++;
            if(e.next_pc==override_old[id_value]&&override_old[id_value]!=override_new[id_value])bad_overrides++;
            override_owned[id_value]=0;
          end
        end
        FRONT_RECOVER,FRONT_FENCE:begin
          transport_epoch=e.epoch+1;
          for(int slot=0;slot<FTQ;slot++)if(physical_live[slot])cursor_delivered[int'(physical_id[slot])]=1;
          for(int j=1;j<8192;j++)begin
            ftq_queued[j]=0;
            if(!e.late&&token_live[j]&&!token_committed[j]&&(e.token==0||64'(j)>e.token||(e.taken&&64'(j)==e.token)))begin
              if(token_region[j]!=0)ftq_owned[int'(token_region[j])]--;token_live[j]=0;
            end else if(token_live[j]&&token_committed[j])committed_recovery_seen=1;
          end
          recoveries++;if(e.kind==FRONT_FENCE)fences++;
        end
        FRONT_FREE:begin
          assert(ledger_can_free(id_value))else $fatal(1,"FRONT_FTQ_EARLY_REUSE");ftq_live[id_value]=0;ledger_live--;
          assert(e.value<64'(FTQ)&&physical_live[int'(e.value)]&&physical_id[int'(e.value)]==e.id)
            else $fatal(1,"CPU12_MATRIX_PHYSICAL_FREE_OWNER");physical_live[int'(e.value)]=0;
        end
        FRONT_STALE:begin if(e.late)stale_overrides++;else stale_refills++;end
        FRONT_DECODE_CORRECT:begin
          decode_corrections++;transport_epoch=e.epoch+1;
          for(int slot=0;slot<FTQ;slot++)if(physical_live[slot]&&physical_id[slot]>=e.id)cursor_delivered[int'(physical_id[slot])]=1;
        end
        FRONT_OVERRIDE:begin
          transport_epoch=e.epoch+1;override_count++;override_owned[id_value]=1;override_old[id_value]=e.value;override_new[id_value]=e.next_pc;
          for(int slot=0;slot<FTQ;slot++)if(physical_live[slot]&&physical_id[slot]>e.id)cursor_delivered[int'(physical_id[slot])]=1;
        end
        FRONT_PREFETCH:prefetches++;
        FRONT_DROP:drops++;
        FRONT_REFILL:begin
          assert(refill_is_current(e,transport_epoch))else $fatal(1,"FRONT_OBSOLETE_REFILL");refills++;
        end
        default:;
      endcase
      unused_event=^e;positive_checks++;
    end
    assert(ledger_live>=0&&ledger_live<=FTQ)else $fatal(1,"FRONT_FTQ_CONSERVATION");
    if(ledger_live>ledger_max)ledger_max=ledger_live;
    if(ledger_live>0)occupancy_seen[ledger_live-1]=1;
  endtask
  task automatic tick(input bit already_at_negedge=0);
    tick_at_negedge=already_at_negedge;tick_request=1;
    wait(tick_done);tick_request=0;wait(!tick_done);
  endtask
  initial begin : clocked_bfm_worker
    tick_done=0;
    forever begin
      wait(tick_request);tick_implementation(tick_at_negedge);tick_done=1;
      wait(!tick_request);tick_done=0;
    end
  end
  task automatic tick_implementation(input bit already_at_negedge);
    int response_slot,transport_slot,commit_count,prefix_limit,popped,pushed,accepted_flights;logic sample_fetch;
    fetch_req_t sample_request;uop_t sample_dispatch[4];logic[3:0] sample_accept;allocation_t sample_allocation[4];
    backend_item_t item;retire_t newly_retired[4];logic[63:0] newly_token[4];
    if(!already_at_negedge)@(negedge clk);rst_n=1;cycle++;rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
    if(owner_prepare!=0)prepare_prediction_state();
    for(int k=0;k<4;k++)begin
      retire_view[k]=pending_retire[k];retire_token[k]=pending_token[k];pending_retire[k]='0;pending_token[k]=0;
      commit_token[k]=0;newly_retired[k]='0;newly_token[k]=0;allocation[k]='0;
    end
    commit_valid=0;commit_count=0;redirect=manual_flush;redirect_pc=manual_target;recover_token=manual_flush?manual_recover_token:0;inclusive=manual_flush?manual_inclusive:1;invalidate=fence_flush;
    if(!hold_retirement)for(int k=0;k<backend.size();k++)if(!backend[k].committed&&commit_count<retire_limit)begin
      if(backend[k].age>=retire_delay&&(backend[k].uop.kind!=OP_CONTROL||backend[k].resolved))begin
        commit_valid[commit_count]=1;commit_token[commit_count]=backend[k].token;
        newly_token[commit_count]=backend[k].token;newly_retired[commit_count]='0;newly_retired[commit_count].valid=1;
        newly_retired[commit_count].pc=backend[k].uop.pc;newly_retired[commit_count].insn=backend[k].uop.raw;
        newly_retired[commit_count].length=backend[k].uop.length;newly_retired[commit_count].next_pc=backend[k].actual;
        newly_retired[commit_count].trap=backend[k].uop.fault;newly_retired[commit_count].cause=backend[k].uop.cause;newly_retired[commit_count].tval=backend[k].uop.tval;
        commit_count++;if(backend[k].uop.fault)break;
      end else break;
    end
    for(int p=0;p<FU_COUNT;p++)begin issue[p]='0;result_value[p]='0;end
    result_value[0]=pending_result;pending_result='0;
    if(!manual_flush&&!fence_flush&&result_value[0].valid)for(int k=0;k<backend.size();k++)
      if(backend[k].token==result_value[0].token&&backend[k].uop.predicted_pc!=backend[k].actual)begin
        redirect=1;redirect_pc=backend[k].actual;recover_token=backend[k].token;inclusive=0;branch_recoveries++;
      end
    for(int k=0;k<backend.size();k++)if(!hold_issue&&!backend[k].issued&&backend[k].uop.kind==OP_CONTROL)begin
      issue[0].valid=1;issue[0].token=backend[k].token;issue[0].uop=backend[k].uop;issue[0].operand[0]=backend[k].uop.insn[6:0]==7'h67 ? indirect_target:(backend[k].direction?0:1);
      pending_result.valid=1;pending_result.token=backend[k].token;pending_result.next_pc=backend[k].actual;break;
    end
    // Architectural observations retain committed owners one extra edge in
    // this BFM, just like the real service boundary. The backend occupancy has
    // already removed them when deciding whether interrupt drain is complete.
    occupancy=0;
    for(int k=0;k<backend.size();k++)if(!backend[k].committed)occupancy++;
    empty=occupancy==0;
    prefix_limit=block_dispatch?0:ready_limit;if(prefix_limit>16-backend.size())prefix_limit=16-backend.size();
    if(cursor_accept_cap>=0&&prefix_limit>cursor_accept_cap-(accepted-cursor_accept_origin))
      prefix_limit=cursor_accept_cap-(accepted-cursor_accept_origin);
    if(prefix_limit<0)prefix_limit=0;
    dispatch_ready=4'((1<<prefix_limit)-1);fetch_ready=fetch_ready_override<0?(rng[0]||rng[2]):1'(fetch_ready_override);
    if(cursor_hold_fetch_address!=0&&(fetch_req.address&~64'd7)==cursor_hold_fetch_address)fetch_ready=0;
    accepted_flights=0;for(int k=0;k<32;k++)if(transit[k].valid)accepted_flights++;
    if(fetch_capacity_limit>=0&&accepted_flights>=fetch_capacity_limit)fetch_ready=0;
    if(pf_region_limit>=0&&fetch_req.prefetch&&fetch_req.address>=pf_limit_origin+(64'(pf_region_limit)+1)*16)fetch_ready=0;
    for(int k=0;k<4;k++)begin allocation[k].valid=dispatch_valid[k]&&dispatch_ready[k];allocation[k].token=64'(sequence_id+k);allocation[k].uop=dispatch[k];end
    rsp_valid=0;fetch_rsp='0;response_slot=-1;
    if(!hold_responses)begin
      if(response_order_mode==0)begin
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token&&
          (cursor_hold_address==0||(transit[k].request.address&~64'd7)!=cursor_hold_address)&&transit[k].due<=cycle)begin response_slot=k;if(rng[3])break;end
      end else begin
        // Choose an owner across ALL accepted requests, then wait for that
        // exact owner's original due time. Selecting only mature owners can
        // silently turn a requested descending order back into oldest-first.
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token&&
          (cursor_hold_address==0||(transit[k].request.address&~64'd7)!=cursor_hold_address)&&(response_slot<0||
          (response_order_mode==1?transit[k].request.token<transit[response_slot].request.token:
                                  transit[k].request.token>transit[response_slot].request.token)))response_slot=k;
        if(response_slot>=0&&transit[response_slot].due>cycle)response_slot=-1;
      end
    end
    if(response_slot>=0)begin
      if(response_order_mode!=0)begin
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token&&
          (cursor_hold_address==0||(transit[k].request.address&~64'd7)!=cursor_hold_address))begin
          assert(response_order_mode==1?transit[response_slot].request.token<=transit[k].request.token:transit[response_slot].request.token>=transit[k].request.token)
            else $fatal(1,"CPU12_RESPONSE_OWNER_ORDER");
          response_order_checks++;
        end
      end
      rsp_valid=1;fetch_rsp.address=transit[response_slot].request.address;fetch_rsp.epoch=transit[response_slot].request.epoch;
      fetch_rsp.token=transit[response_slot].request.token;fetch_rsp.size=partial_authorization?1:3;
      fetch_rsp.word=transit[response_slot].payload;
      fetch_rsp.dropped=transit[response_slot].request.prefetch&&drop_prefetch;
      if(fault_enable&&(fetch_rsp.address&~64'd1)==fault_address&&!fetch_rsp.dropped)begin fetch_rsp.fault=1;fetch_rsp.cause=12;fetch_rsp.tval=fault_address;end
    end
    #1;
    // Allocation uses the actual accepted prefix, after frontend combinational
    // outputs have settled in response to this cycle's ready/recovery inputs.
    for(int k=0;k<4;k++)begin allocation[k].valid=dispatch_valid[k]&&dispatch_ready[k];allocation[k].token=64'(sequence_id+k);allocation[k].uop=dispatch[k];end
    #1;sampled_fast_prediction=dut.fast_prediction;sampled_slow_prediction=dut.slow_prediction;
    sampled_lookup_accept=dut.prediction_accept;sampled_slow_valid=dut.slow_valid;
    sample_fetch=fetch_valid&&fetch_ready;sample_request=fetch_req;sample_accept=dispatch_valid&dispatch_ready;
    for(int k=0;k<4;k++)begin sample_dispatch[k]=dispatch[k];sample_allocation[k]=allocation[k];end
    for(int k=0;k<FRONT_EVENTS;k++)begin
      sampled_events[k]=events[k];
      if(!injected_negative&&negative_mode=="early_ftq_reuse"&&events[k].valid&&events[k].kind==FRONT_ALLOC)
        for(int id_value=1;id_value<8192;id_value++)if(!injected_negative&&ftq_live[id_value]&&(ftq_queued[id_value]+ftq_owned[id_value])>0)begin
          sampled_events[k].id=64'(id_value);injected_negative=1;
        end
      if(!injected_negative&&negative_mode=="obsolete_refill"&&events[k].valid&&events[k].kind==FRONT_REFILL)begin
        sampled_events[k].epoch=events[k].epoch+1;injected_negative=1;
      end
    end
    cursor_probe_flights=0;for(int k=0;k<32;k++)if(transit[k].valid)cursor_probe_flights++;
    if(cursor_mode)assert(int'(debug_state.inflight_requests)==cursor_probe_flights)
      else $fatal(1,"CPU12_CURSOR_PHYSICAL_REQUEST_LEDGER");
    cursor_response_accept=response_slot>=0&&rsp_valid&&rsp_ready;
    cursor_response_prefetch=response_slot>=0?transit[response_slot].request.prefetch:0;
    if(cursor_response_accept)cursor_probe_flights--;
    if(sample_fetch)cursor_probe_flights++;
    observe_owner_return();observe_cursor_state();
    @(posedge clk);
    monitor_events();
    popped=0;
    for(int k=0;k<4;k++)if(retire_view[k].valid)begin
      assert(backend.size()>0&&backend[0].token==retire_token[k])else $fatal(1,"FRONT_BFM_RETIRE_ORDER");
      item=backend.pop_front();popped++;retired++;
      if(check_architecture&&!retire_view[k].trap)begin
        assert(retire_view[k].pc==expected_retire_pc)else $fatal(1,"FRONT_ARCH_PC expected=%h got=%h",expected_retire_pc,retire_view[k].pc);
        expected_retire_pc=item.actual;
      end
      if(retire_view[k].trap&&!item.uop.interrupt_taken)begin
        assert(retire_view[k].pc==BASE+14&&retire_view[k].tval==BASE+16)else $fatal(1,"FRONT_STRADDLING_FAULT_PC");fault_seen=1;
      end
    end
    if(popped==4)quad_retire++;
    for(int k=0;k<backend.size();k++)begin
      backend[k].age++;
      for(int c=0;c<4;c++)if(commit_valid[c]&&commit_token[c]==backend[k].token)backend[k].committed=1;
      if(issue[0].valid&&issue[0].token==backend[k].token)backend[k].issued=1;
      if(result_value[0].valid&&result_value[0].token==backend[k].token)backend[k].resolved=1;
    end
    if(redirect||invalidate)begin
      for(int k=backend.size()-1;k>=0;k--)if(!backend[k].committed&&(recover_token==0||backend[k].token>recover_token||(inclusive&&backend[k].token==recover_token)))backend.delete(k);
      if(check_architecture&&recover_token==0)expected_retire_pc=manual_target;
    end
    pushed=0;
    for(int k=0;k<4;k++)if(sample_accept[k])begin
      logic[31:0] expected_raw;expected_raw=raw_at(sample_dispatch[k].pc);
      if(!sample_dispatch[k].fault)begin
        if(expected_raw[1:0]!=3)expected_raw[31:16]=0;
        assert(sample_dispatch[k].raw==expected_raw&&sample_dispatch[k].length==(expected_raw[1:0]==3?4:2))
          else $fatal(1,"FRONT_BYTE_ORACLE pc=%h expected=%h got=%h",sample_dispatch[k].pc,expected_raw,sample_dispatch[k].raw);
      end else if(sample_dispatch[k].interrupt_taken)begin
        assert(irq_campaign&&empty&&sample_dispatch[k].pc==expected_retire_pc&&sample_dispatch[k].cause==64'h8000_0000_0000_0003)
          else $fatal(1,"FRONT_IRQ_RETIRE_BOUNDARY expected=%h got=%h",expected_retire_pc,sample_dispatch[k].pc);
        assert(popped>=1&&popped<=4)else $fatal(1,"FRONT_IRQ_RETIRE_OVERLAP_REQUIRED");
        irq_cases++;irq_retirement_overlap++;irq_prefix_seen[popped]=1;
      end else begin assert(sample_dispatch[k].tval==fault_address)else $fatal(1,"FRONT_PRECISE_FETCH_FAULT");end
      item='0;item.token=sample_allocation[k].token;item.uop=sample_dispatch[k];item.direction=1;
      if(item.uop.insn[6:0]==7'h63)begin item.direction=branch_outcome_override>=0?(branch_outcome_override!=0&&item.uop.pc==matrix_taken_pc):(cycle<1800?branch_number[0]:rng[9]);branch_number++;end
      item.actual=actual_next(sample_dispatch[k],item.direction);
      backend.push_back(item);pushed++;accepted++;
    end
    prefix_seen[pushed]=1;if(pushed==4)quad_accept++;sequence_id+=pushed;
    for(int k=0;k<4;k++)begin pending_retire[k]=newly_retired[k];pending_token[k]=newly_token[k];end
    if(response_slot>=0&&rsp_ready)begin transit[response_slot].valid=0;response_count++;if(partial_authorization)partial_seen=1;end
    if(sample_fetch)begin
      if(sample_request.prefetch&&sample_request.address>=pf_limit_origin+16&&sample_request.address<pf_limit_origin+1024)begin
        int region_number;region_number=int'((sample_request.address-pf_limit_origin)/16);
        if(!pf_region_seen[region_number])begin pf_region_seen[region_number]=1;pf_region_count++;end
      end
      transport_slot=-1;
      for(int k=0;k<32;k++)begin
        if(!transit[k].valid&&transport_slot<0)transport_slot=k;
        if(transit[k].valid&&transit[k].request.epoch==sample_request.epoch&&
          (transit[k].request.address&~64'd7)==(sample_request.address&~64'd7))$fatal(1,"FRONT_DUPLICATE_OUTSTANDING_WORD");
      end
      assert(transport_slot>=0)else $fatal(1,"FRONT_TRANSPORT_OVERFLOW");
      transit[transport_slot].valid=1;transit[transport_slot].request=sample_request;
      for(int b=0;b<8;b++)transit[transport_slot].payload[b*8+:8]=memory_bytes[int'(((sample_request.address&~64'd7)-BASE+64'(b))%8192)];transit[transport_slot].due=cycle+response_delay+(exact_response_delay?0:int'(rng[6:4]));coalescing_checks++;
    end
    #1;
    assert(debug_state.lookahead<=4&&debug_state.inflight_requests<=4)else $fatal(1,"FRONT_LOOKAHEAD_BOUNDS");
    degree_seen[debug_state.lookahead[2:0]]=1;confidence_seen[debug_state.path_confidence]=1;pressure_seen[pressure>=3]=1;
    cv.sample(pushed,int'(debug_state.lookahead),int'(pressure),int'(debug_state.path_confidence),ledger_live);
  endtask
  task automatic flush_to(input logic[63:0] target_value,input bit fence_value);
    manual_target=target_value;manual_flush=1;fence_flush=fence_value;tick();manual_flush=0;fence_flush=0;
  endtask
  task automatic initialize;
    cursor_demand_authority=0;cursor_partial_control_pc=0;cursor_hold_address=0;cursor_hold_fetch_address=0;cursor_accept_cap=-1;cursor_accept_origin=accepted;
    for(int id=0;id<8192;id++)begin cursor_region_pc[id]=0;cursor_decode_pc[id]=0;cursor_scan[id]=0;cursor_delivered[id]=0;end
    owner_id=0;owner_pc=0;owner_return_seen=0;owner_prepare=0;owner_slot=-1;owner_accept_cycle=-1;owner_return_cycle=-1;
    owner_observed_younger=-1;owner_observed_reuse=0;last_physical_slot=-1;slot_wraps=0;
    for(int slot=0;slot<FTQ;slot++)begin physical_live[slot]=0;physical_id[slot]=0;end
    for(int id=0;id<8192;id++)physical_slot[id]=-1;
    rst_n=0;exact_response_delay=0;hold_issue=0;manual_recover_token=0;manual_inclusive=1;last_lookup_id=0;last_lookup_cycle=0;irq_pending=0;wake=0;sleeping=0;prediction=1;prefetch=1;pressure=0;irq_cause=0;redirect=0;invalidate=0;inclusive=1;recover_token=0;redirect_pc=BASE;
    fetch_ready=0;rsp_valid=0;fetch_rsp='0;dispatch_ready=0;commit_valid=0;csr='0;csr.privilege=PRIV_M;csr.mstatus[14:13]=2'b11;issue_ready='1;result_ready='1;
    empty=1;occupancy=0;pending_result='0;sequence_id=1;expected_retire_pc=BASE;manual_target=BASE;rng=32'h1234_5678;
    hold_retirement=0;hold_responses=0;drop_prefetch=0;partial_authorization=0;manual_flush=0;fence_flush=0;block_dispatch=0;
    fetch_ready_override=-1;fetch_capacity_limit=-1;hold_response_token=0;selected_pf_token=0;selected_pf_address=0;selected_pf_refilled=0;selected_pf_demanded=0;selected_pf_used=0;selected_pf_stale=0;selected_pf_refill_cycle=-1;selected_pf_demand_cycle=-1;selected_pf_use_cycle=-1;pf_region_limit=-1;pf_region_count=0;pf_limit_origin=BASE+8192;for(int n=0;n<64;n++)pf_region_seen[n]=0;
    fault_enable=0;fault_address=0;fault_seen=0;check_architecture=1;response_delay=3;retire_delay=12;ready_limit=4;retire_limit=4;
    for(int k=0;k<32;k++)transit[k]='0;
    for(int k=0;k<4;k++)begin retire_view[k]='0;retire_token[k]=0;commit_token[k]=0;allocation[k]='0;pending_retire[k]='0;pending_token[k]=0;end
    for(int p=0;p<FU_COUNT;p++)begin issue[p]='0;result_value[p]='0;end
    for(int j=0;j<8192;j++)begin lookup_live[j]=0;lookup_epoch[j]=0;lookup_pc[j]=0;lookup_due[j]=0;ftq_live[j]=0;ftq_queued[j]=0;ftq_owned[j]=0;token_live[j]=0;token_committed[j]=0;token_region[j]=0;ftq_epoch[j]=0;override_owned[j]=0;override_old[j]=0;override_new[j]=0;end
    for(int j=0;j<16;j++)begin cache_shadow_valid[j]=0;cache_shadow_address[j]=0;cache_shadow_epoch[j]=0;cache_shadow_authorized[j]=0;end
    backend.delete();ledger_live=0;last_alloc=0;transport_epoch=0;make_program();rng^=32'(owner_seed);repeat(reset_duration)@(posedge clk);
  endtask
  task automatic owner_nop_program;
    for(int offset_value=0;offset_value<8192;offset_value+=4)put32(offset_value,32'h00000013);
  endtask
  function automatic bit owner_all_resolved;
    bit resolved_value;resolved_value=backend.size()==FTQ;
    for(int k=0;k<backend.size();k++)if(!backend[k].resolved)resolved_value=0;
    return resolved_value;
  endfunction
  task automatic owner_retire_prefix(input int wanted);
    int before_value,pending,remaining;
    before_value=retired;sleeping=1;ready_limit=0;
    for(int n=0;n<100&&retired-before_value<wanted;n++)begin
      pending=0;for(int k=0;k<backend.size();k++)if(backend[k].committed)pending++;
      remaining=wanted-(retired-before_value)-pending;
      retire_limit=remaining>4?4:remaining;hold_retirement=remaining==0;tick();
    end
    hold_retirement=1;
    for(int n=0;n<32&&ledger_live>FTQ-wanted;n++)tick();
    assert(retired-before_value==wanted&&backend.size()==FTQ-wanted&&ledger_live==FTQ-wanted)
      else $fatal(1,"CPU12_MATRIX_OLDER_REFERENCE_PREPARATION");
  endtask
  task automatic owner_prepare_case;
    int before_value;
    initialize();owner_nop_program();prediction=1;prefetch=1;
    fetch_ready_override=1;exact_response_delay=1;response_delay=1+(owner_seed%2);retire_delay=0;
    if(owner_reuse!=0)begin
      // All eight old FTQ entries acquire actual decoded/backend references.
      // One direct jump per region makes those references independently held.
      for(int k=0;k<FTQ;k++)put32(k*16,encode_jal(16));
      owner_prepare=1;hold_retirement=1;ready_limit=4;
      for(int n=0;n<600&&!owner_all_resolved();n++)tick();
      assert(owner_all_resolved()&&ledger_live==FTQ)else $fatal(1,"CPU12_MATRIX_REAL_OLDER_OWNERS");
      owner_retire_prefix(owner_younger);
      assert(slot_wraps==0)else $fatal(1,"CPU12_MATRIX_WARMUP_ALLOCATION_BOUNDARY");
      // Preserve the remaining older tokens through an explicit redirect. All
      // free physical positions came from the actually retired prefix above.
      check_architecture=0;manual_recover_token=64'(sequence_id);manual_inclusive=1;
      flush_to(BASE+1024,0);
      owner_pc=BASE+1024;
    end else owner_pc=BASE+(64'(FTQ)-64'd1-64'(owner_younger))*64'd16;
    owner_branch_pc=owner_pc+12;owner_branch_target=BASE+2048;
    put32(int'(owner_branch_pc-BASE),encode_beq(int'(owner_branch_target-owner_branch_pc)));
    owner_fast_next=owner_pc+16;owner_slow_next=owner_class==0?owner_fast_next:owner_branch_target;
    matrix_taken_pc=owner_branch_pc;branch_outcome_override=owner_class==1?1:0;
    hold_responses=1;hold_retirement=1;ready_limit=0;sleeping=0;owner_prepare=2;
    before_value=owner_return_checks;
    for(int n=0;n<64&&owner_id==0;n++)tick();
    assert(owner_id!=0&&!owner_return_seen&&owner_return_checks==before_value)
      else $fatal(1,"CPU12_MATRIX_ACCEPTED_LOOKUP_REQUIRED");
  endtask
  task automatic owner_finish_execution(input int before_retired,input int before_good,input int before_bad);
    int required,remaining;
    required=(FTQ-owner_younger)*4+1;
    hold_responses=0;hold_retirement=0;retire_limit=1;retire_delay=1;ready_limit=4;
    for(int n=0;n<1200&&retired-before_retired<required;n++)begin
      remaining=required-(retired-before_retired)-backend.size();
      ready_limit=remaining>4?4:(remaining<0?0:remaining);tick();
    end
    assert(retired-before_retired==required)else $fatal(1,"CPU12_MATRIX_OVERRIDE_EXECUTION_PROGRESS");
    assert(expected_retire_pc==(owner_class==1?owner_branch_target+4:owner_fast_next+4))
      else $fatal(1,"CPU12_MATRIX_OVERRIDE_ARCHITECTURAL_TARGET");
    if(owner_class==1)assert(good_overrides==before_good+1&&bad_overrides==before_bad)
      else $fatal(1,"CPU12_MATRIX_BENEFICIAL_OVERRIDE_REQUIRED");
    if(owner_class==2)assert(bad_overrides==before_bad+1&&good_overrides==before_good)
      else $fatal(1,"CPU12_MATRIX_HARMFUL_OVERRIDE_REQUIRED");
  endtask
  task automatic owner_drain_stale;
    int pending;
    // The checked return may have left new undelivered replacement regions.
    // Cancel those only after their identity/data checks, preserving every
    // actually accepted backend owner through its youngest real cutoff.
    sleeping=1;manual_recover_token=backend.size()>0?backend[backend.size()-1].token:0;manual_inclusive=0;
    flush_to(BASE+4096,0);
    hold_responses=0;hold_retirement=0;retire_limit=4;ready_limit=0;
    for(int n=0;n<240;n++)begin
      tick();pending=0;for(int k=0;k<32;k++)if(transit[k].valid)pending++;
      if(ledger_live==0&&backend.size()==0&&pending==0&&!fetch_valid&&debug_state.inflight_requests==0)break;
    end
    pending=0;for(int k=0;k<32;k++)if(transit[k].valid)pending++;
    assert(ledger_live==0&&backend.size()==0&&pending==0&&!fetch_valid&&debug_state.inflight_requests==0)
      else $fatal(1,"CPU12_MATRIX_STALE_COMPLETE_DRAIN");
  endtask
  task automatic cursor_prime_wrap;
    int pending;
    prediction=0;prefetch=0;ready_limit=0;hold_retirement=1;hold_responses=1;fetch_ready_override=1;
    for(int n=0;n<24&&ledger_live<FTQ;n++)tick();
    assert(ledger_live==FTQ&&slot_wraps==0&&last_physical_slot==FTQ-1)
      else $fatal(1,"CPU12_CURSOR_REAL_WRAP_PRIME");
    sleeping=1;flush_to(BASE,1);hold_responses=0;
    for(int n=0;n<100;n++)begin
      tick();pending=0;for(int k=0;k<32;k++)if(transit[k].valid)pending++;
      if(ledger_live==0&&pending==0&&!fetch_valid&&debug_state.inflight_requests==0)break;
    end
    assert(ledger_live==0&&!fetch_valid&&debug_state.inflight_requests==0&&slot_wraps==0)
      else $fatal(1,"CPU12_CURSOR_WRAP_TRANSPORT_DRAIN");
  endtask

  function automatic bit cursor_resolved_prefix(input int wanted);
    bit value;value=backend.size()>=wanted;
    for(int k=0;k<backend.size()&&k<wanted;k++)
      if(backend[k].uop.kind==OP_CONTROL&&!backend[k].resolved)value=0;
    return value;
  endfunction

  task automatic cursor_retire_count(input int wanted,input int wanted_occupancy);
    int before_value,pending,remaining;
    before_value=retired;sleeping=1;ready_limit=0;
    for(int n=0;n<100&&retired-before_value<wanted;n++)begin
      pending=0;for(int k=0;k<backend.size();k++)if(backend[k].committed)pending++;
      remaining=wanted-(retired-before_value)-pending;
      retire_limit=remaining>4?4:remaining;hold_retirement=remaining==0;tick();
    end
    hold_retirement=1;
    for(int n=0;n<32&&ledger_live>wanted_occupancy;n++)tick();
    assert(retired-before_value==wanted&&ledger_live==wanted_occupancy)
      else $fatal(1,"CPU12_CURSOR_REAL_RETIRE_PREFIX wanted=%0d retired=%0d occupancy=%0d/%0d",wanted,retired-before_value,ledger_live,wanted_occupancy);
  endtask

  task automatic cursor_nonempty_case(input int pattern_value,input int wanted_occupancy,input int wrap_value,input int source_value);
    int prefix,target_id,base_id,last_id;logic[63:0] target_pc;bit prepared,all_scanned,first_held;
    initialize();
    if(wrap_value!=0)cursor_prime_wrap();
    owner_nop_program();base_id=int'(last_alloc);last_id=base_id+FTQ;
    if(pattern_value==4||pattern_value==5||pattern_value==6)prefix=FTQ-1;
    else if(pattern_value==7)prefix=FTQ-2;
    else prefix=FTQ-wanted_occupancy;
    target_id=base_id+prefix+1;target_pc=BASE+64'(prefix)*16;
    cursor_jal_prefix=pattern_value==4?FTQ:prefix;
    for(int k=0;k<cursor_jal_prefix;k++)put32(k*16,encode_jal(16));
    if(pattern_value!=4&&source_value==2)begin
      // At low occupancy a two-entry ordinary bundle is intentionally not
      // offered. A genuine correctly predicted NT control at its head makes
      // dispatch pressure observable without finishing this partial region.
      cursor_partial_control_pc=target_pc;put32(int'(target_pc-BASE),encode_beq(8));
      branch_outcome_override=0;
    end
    owner_prepare=pattern_value==4?1:3;
    prediction=1;prefetch=pattern_value!=1&&pattern_value!=5;pressure=0;hold_retirement=1;hold_responses=0;
    ready_limit=4;retire_delay=0;exact_response_delay=1;response_delay=2+(owner_seed%2);
    fetch_ready_override=1;cursor_accept_origin=accepted;
    cursor_accept_cap=pattern_value==4?(source_value==2?FTQ-1:FTQ):(prefix+(source_value==2?0:2));
    // Full-joint patterns use actual delivered older references, one partial
    // demand region, and either a completed scan prefix or an unscanned tail.
    // The oldest first word can be held until a genuine prefetch offer has
    // been created, preserving that physical obligation through later decode.
    first_held=pattern_value==4||
      (source_value==0&&prefetch&&prefix>0&&(pattern_value!=2||wanted_occupancy==1));
    if(first_held)begin
      cursor_hold_address=target_pc;
      if(source_value!=1)cursor_hold_fetch_address=target_pc+8;
    end else begin
      cursor_hold_address=target_pc+8;
      if((pattern_value==1||pattern_value==5)&&source_value==0)cursor_hold_fetch_address=target_pc+8;
      if(pattern_value==2&&source_value==0)cursor_hold_fetch_address=BASE+64'(FTQ-1)*16+8;
    end
    sleeping=0;prepared=0;
    for(int n=0;n<800&&!prepared;n++)begin
      tick();
      if(ftq_live[target_id]&&cursor_scan[target_id]>=2)begin
        if(first_held)cursor_hold_address=source_value==1?target_pc+8:0;
        if((pattern_value==3||pattern_value==7)&&source_value==0&&prefix==0)begin
          fetch_ready_override=0;
          if(fetch_valid)prefetch=0;
        end else if(pattern_value==3||pattern_value==7)prefetch=0;
      end
      all_scanned=1;
      if(pattern_value==2)for(int id_value=target_id;id_value<=last_id;id_value++)
        if(!ftq_live[id_value]||cursor_scan[id_value]<2)all_scanned=0;
      prepared=ledger_live==FTQ&&ftq_live[target_id]&&
        ftq_queued[target_id]+ftq_owned[target_id]>=(pattern_value==4?1:2)&&
        cursor_delivered[target_id]==(pattern_value==4)&&
        ((pattern_value==1||pattern_value==5)?cursor_scan[target_id]==0:cursor_scan[target_id]>=2)&&all_scanned&&
        accepted-cursor_accept_origin==cursor_accept_cap&&
        cursor_resolved_prefix(pattern_value==4?cursor_accept_cap:prefix);
      if(source_value==0)prepared&=fetch_valid&&
        (fetch_ready_override==0||(cursor_hold_fetch_address!=0&&(fetch_req.address&~64'd7)==cursor_hold_fetch_address));
      if(source_value==1)begin
        bit held_mature;held_mature=0;
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].due<=cycle&&
          (transit[k].request.address&~64'd7)==cursor_hold_address)held_mature=1;
        prepared&=held_mature;
      end
    end
    assert(prepared)else $fatal(1,"CPU12_CURSOR_SHAPE_PREPARATION pattern=%s occupancy=%0d wrap=%0d source=%0d live=%0d target=%0d refs=%0d delivered=%0d scan=%0d accepted=%0d backend=%0d held=%0d address=%h degree=%0d",
      cursor_pattern_name(pattern_value),wanted_occupancy,wrap_value,source_value,ledger_live,target_id,
      ftq_queued[target_id]+ftq_owned[target_id],cursor_delivered[target_id],cursor_scan[target_id],accepted-cursor_accept_origin,backend.size(),fetch_valid,fetch_req.address,debug_state.lookahead);
    cursor_retire_count(FTQ-wanted_occupancy,wanted_occupancy);
    sleeping=0;ready_limit=0;hold_retirement=1;tick();
    assert(cursor_last_occupancy==wanted_occupancy&&cursor_last_wrap==wrap_value&&cursor_last_source[source_value]&&cursor_last_pattern==pattern_value)
      else $fatal(1,"CPU12_CURSOR_JOINT_BOUNDARY pattern=%s/%s occupancy=%0d/%0d wrap=%0d/%0d source=%0d present=%0d",
        cursor_pattern_name(cursor_last_pattern),cursor_pattern_name(pattern_value),cursor_last_occupancy,wanted_occupancy,cursor_last_wrap,wrap_value,source_value,cursor_last_source[source_value]);
  endtask

  task automatic cursor_empty_case(input int wrap_value,input int source_value);
    initialize();if(wrap_value!=0)cursor_prime_wrap();owner_nop_program();
    prediction=0;prefetch=0;sleeping=0;ready_limit=0;hold_retirement=1;
    hold_responses=1;fetch_ready_override=source_value==0?0:1;
    for(int n=0;n<40&&ledger_live<FTQ;n++)tick();
    assert(ledger_live==FTQ)else $fatal(1,"CPU12_CURSOR_EMPTY_SETUP");
    sleeping=1;flush_to(BASE,0);
    for(int n=0;n<40&&ledger_live!=0;n++)tick();
    repeat(8)tick();
    assert(cursor_last_occupancy==0&&cursor_last_wrap==wrap_value&&cursor_last_source[source_value]&&
      cursor_last_relation[0]==0&&cursor_last_relation[1]==0&&cursor_last_relation[2]==0)
      else $fatal(1,"CPU12_CURSOR_EMPTY_TRANSPORT_OWNER");
  endtask

  // Joint pattern 010 at occupancies 7 and 6 is a real cancellation transient.
  // Four completed JAL owners first hold physical slots while four younger,
  // undelivered regions finish both prefetch scans. Releasing the four older
  // owners then admits a fifth scanned region and three younger regions. Its
  // real backing correction cancels the latter three, with one physical free
  // on that edge. No FTQ, cache, transport, cursor or reference state is set.
  task automatic cursor_cancel_case(input int wanted_occupancy,input int source_value);
    int before_retired,oldest_id,selected_id,selected_due,overrides,selected_frees;
    logic[63:0] oldest_pc,selected_pc,selected_epoch;
    bit prepared,scan_complete,held_provider,observed;
    assert(BACKING==4&&FTQ==8&&(wanted_occupancy==6||wanted_occupancy==7))
      else $fatal(1,"CPU12_CURSOR_CANCEL_CONFIGURATION");
    initialize();owner_nop_program();
    for(int k=0;k<4;k++)put32(k*16,encode_jal(16));
    // Four compressed instructions in the first returned word keep a real
    // four-entry FIFO offer valid even after FTQ occupancy falls below eight.
    oldest_id=5;oldest_pc=BASE+64;selected_id=9;selected_pc=BASE+128;
    for(int b=64;b<72;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
    put32(140,encode_beq(int'(BASE+512-(BASE+140))));
    cursor_jal_prefix=4;owner_prepare=3;
    prediction=1;prefetch=1;pressure=0;hold_retirement=1;retire_delay=0;
    hold_responses=0;fetch_ready_override=1;exact_response_delay=1;response_delay=1;
    cursor_accept_origin=accepted;cursor_accept_cap=source_value==2?4:8;ready_limit=4;
    // This accepted response remains an actual provider obligation and keeps
    // the oldest region only partly delivered throughout the measured edge.
    cursor_hold_address=oldest_pc+8;
    // Fetch pressure is a different real request: the selected fifth region's
    // second word has been scanned and offered, but has not been accepted.
    if(source_value==0)cursor_hold_fetch_address=selected_pc+8;
    prepared=0;
    for(int n=0;n<800&&!prepared;n++)begin
      tick();scan_complete=1;
      for(int id=oldest_id;id<selected_id;id++)
        if(!ftq_live[id]||cursor_delivered[id]||cursor_scan[id]!=2)scan_complete=0;
      held_provider=0;
      for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].due<=cycle&&
        (transit[k].request.address&~64'd7)==cursor_hold_address)held_provider=1;
      prepared=ledger_live==8&&last_alloc==8&&slot_wraps==0&&scan_complete&&held_provider&&
        ftq_queued[oldest_id]+ftq_owned[oldest_id]==4&&
        accepted-cursor_accept_origin==cursor_accept_cap&&cursor_resolved_prefix(4)&&
        debug_state.lookahead==4;
    end
    assert(prepared)else $fatal(1,"CPU12_CURSOR_CANCEL_PRIME live=%0d last=%0d refs=%0d scan=%0d/%0d/%0d/%0d degree=%0d accepted=%0d",
      ledger_live,last_alloc,ftq_queued[oldest_id]+ftq_owned[oldest_id],
      cursor_scan[5],cursor_scan[6],cursor_scan[7],cursor_scan[8],debug_state.lookahead,accepted-cursor_accept_origin);
    assert((source_value==2&&ftq_queued[oldest_id]==4)||(source_value!=2&&ftq_owned[oldest_id]==4))
      else $fatal(1,"CPU12_CURSOR_CANCEL_OLDEST_REFERENCE");
    // Legal predictor metadata controls an accepted lookup which does not yet
    // exist. The old JAL context has no conditional history, so fast NT and
    // backing taken choose distinct next PCs for this actual later owner.
    owner_pc=selected_pc;owner_branch_pc=selected_pc+12;owner_branch_target=BASE+512;
    owner_class=1;owner_prepare=2;owner_id=0;
    before_retired=retired;ready_limit=0;retire_limit=4;hold_retirement=0;tick();
    assert(commit_valid==4'b1111)else $fatal(1,"CPU12_CURSOR_CANCEL_RAW_PREFIX");
    // Leave the generic accepted-lookup ledger active, but do not arm the
    // separate V003 observer, whose unrelated expected class is unset here.
    owner_pc=0;hold_retirement=1;tick();
    assert(retired-before_retired==4&&last_alloc==64'(selected_id)&&lookup_live[selected_id]&&
      lookup_pc[selected_id]==selected_pc&&slot_wraps>0)
      else $fatal(1,"CPU12_CURSOR_CANCEL_LOOKUP_ACCEPTANCE");
    selected_due=lookup_due[selected_id];selected_epoch=lookup_epoch[selected_id];
    assert(selected_due==cycle+BACKING)else $fatal(1,"CPU12_CURSOR_CANCEL_LOOKUP_DUE");
    while(cycle<selected_due)tick();
    overrides=0;selected_frees=0;
    for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid)begin
      if(sampled_events[k].kind==FRONT_OVERRIDE&&sampled_events[k].id==64'(selected_id))begin
        overrides++;
        assert(sampled_events[k].epoch==selected_epoch&&sampled_events[k].pc==selected_pc&&
          sampled_events[k].next_pc==BASE+512)
          else $fatal(1,"CPU12_CURSOR_CANCEL_OVERRIDE_PAYLOAD");
      end
      if(sampled_events[k].kind==FRONT_FREE&&sampled_events[k].id>64'(selected_id))selected_frees++;
    end
    assert(sampled_slow_valid&&sampled_slow_prediction.token==64'(selected_id)&&
      sampled_slow_prediction.epoch==selected_epoch&&sampled_slow_prediction.pc==selected_pc&&
      overrides==1&&selected_frees==1&&ledger_live==7&&last_alloc==12&&
      cursor_scan[selected_id]==2&&retired-before_retired==4)
      else $fatal(1,"CPU12_CURSOR_CANCEL_REAL_TRANSITION overrides=%0d frees=%0d live=%0d last=%0d selected_scan=%0d",
        overrides,selected_frees,ledger_live,last_alloc,cursor_scan[selected_id]);
    // A sleeping reclaim edge suppresses new allocation and gets from seven
    // to six owners. The measured edge is awake: actual dispatch-valid is
    // sleep-gated. Sampling precedes that edge's new allocation and next free.
    if(wanted_occupancy==6)begin sleeping=1;tick();end
    sleeping=0;tick();observed=cursor_last_occupancy==wanted_occupancy;
    assert(cursor_last_pattern==2&&cursor_last_wrap==1&&cursor_last_source[source_value])
      else $fatal(1,"CPU12_CURSOR_CANCEL_JOINT_STATE occupancy=%0d pattern=%0d source=%0d stalled=%0d",
        cursor_last_occupancy,cursor_last_pattern,source_value,cursor_last_source[source_value]);
    assert(observed)else $fatal(1,"CPU12_CURSOR_CANCEL_OBSERVATION");
  endtask

  function automatic bit cursor_normal_legal(input int live_value,input int pattern_value,input int source_value);
    int strict_count;strict_count=(pattern_value&1)+((pattern_value>>1)&1)+((pattern_value>>2)&1);
    if(live_value==0)return pattern_value==0&&source_value<2;
    return pattern_value!=0&&live_value>=strict_count&&(pattern_value!=2||live_value<=5);
  endfunction
  function automatic bit cursor_legal(input int live_value,input int pattern_value,input int wrap_value,input int source_value);
    return cursor_normal_legal(live_value,pattern_value,source_value)||
      (pattern_value==2&&(live_value==6||live_value==7)&&wrap_value==1);
  endfunction
  task automatic cursor_matrix;
    int defined,missing;
    assert(FTQ==8&&BACKING==4)else $fatal(1,"CPU12_CURSOR_MATRIX_CONFIGURATION");
    cursor_mode=1;
    for(int wrap_value=0;wrap_value<2;wrap_value++)begin
      for(int source_value=0;source_value<2;source_value++)cursor_empty_case(wrap_value,source_value);
      for(int pattern_value=1;pattern_value<8;pattern_value++)for(int live_value=1;live_value<=FTQ;live_value++)
        for(int source_value=0;source_value<4;source_value++)if(cursor_normal_legal(live_value,pattern_value,source_value))
          cursor_nonempty_case(pattern_value,live_value,wrap_value,source_value);
      if(wrap_value==1)for(int live_value=6;live_value<=7;live_value++)
        for(int source_value=0;source_value<4;source_value++)cursor_cancel_case(live_value,source_value);
    end
    defined=0;missing=0;
    for(int live_value=0;live_value<=FTQ;live_value++)for(int pattern_value=0;pattern_value<8;pattern_value++)
      for(int wrap_value=0;wrap_value<2;wrap_value++)for(int source_value=0;source_value<4;source_value++)
        if(cursor_legal(live_value,pattern_value,wrap_value,source_value))begin
          defined++;
          if(!cursor_seen[live_value][pattern_value][wrap_value][source_value])begin
            missing++;
            $display("CPU12_CURSOR_MISSING occupancy=%0d pattern=%s wrap=%0d source=%s",live_value,cursor_pattern_name(pattern_value),wrap_value,cursor_source_name(source_value));
          end
        end
    assert(matrix_cells==defined&&missing==0)else $fatal(1,"CPU12_CURSOR_MATRIX_INVENTORY cells=%0d defined=%0d missing=%0d",matrix_cells,defined,missing);
    $display("CPU12_FRONTEND_OWNER_MATRIX_PASS latency=%0d cells=%0d ownership_checks=%0d backing_checks=%0d preserved_checks=%0d cursor_checks=%0d",
      BACKING,matrix_cells,positive_checks,owner_return_checks,owner_preserved_checks,cursor_checks);
  endtask

`ifdef CPU_STANDALONE
  `include "tb/cpu12_consumed_stale_tasks.svh"
`else
`ifdef CPU_STANDALONE
  `include "tb/cpu12_consumed_stale_tasks.svh"
`else
  `include "cores/cpu14/tb/cpu12_consumed_stale_tasks.svh"
`endif
`endif

  task automatic override_matrix;
    int before_checks,before_retired,before_good,before_bad,before_returns,before_preserved,expected_cells;
    assert(FTQ==8&&BACKING>=1&&BACKING<=8)else $fatal(1,"CPU12_MATRIX_CONFIGURATION");
    for(int classification=0;classification<4;classification++)for(int reuse_value=0;reuse_value<2;reuse_value++)
      for(int younger_value=0;younger_value<FTQ;younger_value++)begin
        bit legal;
        legal=classification<3?(reuse_value==0&&younger_value<BACKING):
          (BACKING>=2&&younger_value<=BACKING-2&&(reuse_value==0||younger_value>=1));
        if(legal)begin
          owner_class=classification;owner_reuse=reuse_value;owner_younger=younger_value;
          before_checks=positive_checks;before_retired=retired;before_good=good_overrides;before_bad=bad_overrides;
          before_returns=owner_return_checks;before_preserved=owner_preserved_checks;
          owner_prepare_case();
          if(owner_class==3)begin
            if(owner_reuse==0)begin
              repeat(owner_younger)tick();
              // The redirect occurs after exactly the requested younger
              // allocations and strictly before this accepted lookup is due.
              assert(cycle+1<owner_accept_cycle+BACKING)else $fatal(1,"CPU12_MATRIX_STALE_RECOVERY_CAUSALITY");
              flush_to(BASE+4096,0);sleeping=1;
            end else begin
              // The old lookup dies; the freed physical slot is reached only
              // after genuine allocation into every intervening free position.
              assert(BACKING>=owner_younger+2&&owner_younger>=1)else $fatal(1,"CPU12_MATRIX_REUSE_CAUSALITY");
              flush_to(BASE+4096,0);
            end
          end
          for(int n=0;n<BACKING+16&&!owner_return_seen;n++)tick();
          assert(owner_return_seen&&owner_return_checks==before_returns+1&&owner_preserved_checks>before_preserved)
            else $fatal(1,"CPU12_MATRIX_BACKING_RETURN_REQUIRED");
          if(owner_class==3)owner_drain_stale();
          else owner_finish_execution(before_retired,before_good,before_bad);
          assert(positive_checks>before_checks)else $fatal(1,"CPU12_MATRIX_OWNER_VACUITY");
          $display("CPU12_MATRIX id=CPU12-V003 group=backing-l%0d cell=class=%s,latency=%0d,reuse=%0d,younger=%0d checks=%0d",
            BACKING,owner_class_name(owner_class),BACKING,owner_reuse,owner_younger,
            positive_checks-before_checks+owner_preserved_checks-before_preserved+owner_return_checks-before_returns);
          matrix_cells++;
        end
      end
    expected_cells=3*BACKING+(BACKING>=2?BACKING-1:0)+(BACKING>=3?BACKING-2:0);
    assert(matrix_cells==expected_cells)else $fatal(1,"CPU12_MATRIX_OVERRIDE_INVENTORY");
    consumed_stale_matrix();
    $display("CPU12_FRONTEND_OWNER_MATRIX_PASS latency=%0d cells=%0d ownership_checks=%0d backing_checks=%0d preserved_checks=%0d",
      BACKING,matrix_cells,positive_checks,owner_return_checks,owner_preserved_checks);
  endtask

  initial begin
    tick_request=0;tick_at_negedge=0;
    if(!$value$plusargs("SEED=%d",owner_seed))owner_seed=1;
    negative_mode="";branch_campaign=0;irq_campaign=0;
    if($test$plusargs("MATRIX_OVERRIDE"))override_matrix();
    else if($test$plusargs("MATRIX_CURSORS"))cursor_matrix();
    else $fatal(1,"CPU12_OWNER_MATRIX_MODE_REQUIRED");
    $finish;
  end
  logic unused_observations;assign unused_observations=^{legacy_debug,fetches,quads,discards,flushes,debug_state,confidence_seen,occupancy_seen};
endmodule
