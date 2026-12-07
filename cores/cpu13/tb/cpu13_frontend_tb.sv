`timescale 1ns/1ps
// The transport and backend are adversarial protocol BFMs. FTQ references are
// reconstructed from public events, while architectural PC/bytes come from an
// independent byte array. No internal DUT queue is read by a checker.
module cpu13_frontend_tb #(parameter int FTQ=8,BACKING=4);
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
  int matrix_cells,reset_duration=3,matrix_seed;
  bit tick_request,tick_done,tick_at_negedge;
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
          // Sequential allocation with prediction disabled does not accept a
          // predictor lookup. Never invent a backing owner for that allocation.
          assert(sampled_lookup_accept==prediction)else $fatal(1,"CPU12_FAST_ACCEPTED_LOOKUP_ENABLE");
          if(sampled_lookup_accept)begin
            assert(sampled_fast_prediction.valid&&sampled_fast_prediction.token==e.id&&sampled_fast_prediction.epoch==e.epoch&&sampled_fast_prediction.pc==e.pc)
              else $fatal(1,"CPU12_FAST_ACCEPTED_LOOKUP_OWNER");
            lookup_live[id_value]=1;lookup_epoch[id_value]=e.epoch;lookup_pc[id_value]=e.pc;lookup_due[id_value]=cycle+BACKING;
            last_lookup_id=e.id;last_lookup_cycle=cycle;lookup_checks++;
          end
          ftq_live[id_value]=1;ftq_epoch[id_value]=e.epoch;ftq_queued[id_value]=0;ftq_owned[id_value]=0;
          ledger_live++;last_alloc=e.id;if(e.id>64'(FTQ))wraps++;
        end
        FRONT_DECODE:begin
          assert(ftq_live[id_value]&&e.epoch==ftq_epoch[id_value])else $fatal(1,"FRONT_DECODE_REGION");ftq_queued[id_value]++;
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
        end
        FRONT_STALE:begin if(e.late)stale_overrides++;else stale_refills++;end
        FRONT_DECODE_CORRECT:begin decode_corrections++;transport_epoch=e.epoch+1;end
        FRONT_OVERRIDE:begin transport_epoch=e.epoch+1;override_count++;override_owned[id_value]=1;override_old[id_value]=e.value;override_new[id_value]=e.next_pc;end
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
  // One clocked BFM worker preserves exactly the same edge protocol for every
  // campaign. Calling this worker avoids duplicating a large timed task into
  // each generated simulator coroutine; no checker or stimulus is skipped.
  task automatic tick(input bit already_at_negedge=0);
    tick_at_negedge=already_at_negedge;tick_request=1;wait(tick_done);tick_request=0;wait(!tick_done);
  endtask
  initial begin : clocked_bfm_worker
    tick_done=0;
    forever begin wait(tick_request);tick_implementation(tick_at_negedge);tick_done=1;wait(!tick_request);tick_done=0;end
  end
  task automatic tick_implementation(input bit already_at_negedge);
    int response_slot,transport_slot,commit_count,prefix_limit,popped,pushed,accepted_flights;logic sample_fetch;
    fetch_req_t sample_request;uop_t sample_dispatch[4];logic[3:0] sample_accept;allocation_t sample_allocation[4];
    backend_item_t item;retire_t newly_retired[4];logic[63:0] newly_token[4];
    if(!already_at_negedge)@(negedge clk);rst_n=1;cycle++;rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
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
    dispatch_ready=4'((1<<prefix_limit)-1);fetch_ready=fetch_ready_override<0?(rng[0]||rng[2]):1'(fetch_ready_override);
    accepted_flights=0;for(int k=0;k<32;k++)if(transit[k].valid)accepted_flights++;
    if(fetch_capacity_limit>=0&&accepted_flights>=fetch_capacity_limit)fetch_ready=0;
    if(pf_region_limit>=0&&fetch_req.prefetch&&fetch_req.address>=pf_limit_origin+(64'(pf_region_limit)+1)*16)fetch_ready=0;
    for(int k=0;k<4;k++)begin allocation[k].valid=dispatch_valid[k]&&dispatch_ready[k];allocation[k].token=64'(sequence_id+k);allocation[k].uop=dispatch[k];end
    rsp_valid=0;fetch_rsp='0;response_slot=-1;
    if(!hold_responses)begin
      if(response_order_mode==0)begin
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token&&transit[k].due<=cycle)begin response_slot=k;if(rng[3])break;end
      end else begin
        // Choose an owner across ALL accepted requests, then wait for that
        // exact owner's original due time. Selecting only mature owners can
        // silently turn a requested descending order back into oldest-first.
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token&&(response_slot<0||
          (response_order_mode==1?transit[k].request.token<transit[response_slot].request.token:
                                  transit[k].request.token>transit[response_slot].request.token)))response_slot=k;
        if(response_slot>=0&&transit[response_slot].due>cycle)response_slot=-1;
      end
    end
    if(response_slot>=0)begin
      if(response_order_mode!=0)begin
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.token!=hold_response_token)begin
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
    rst_n=0;exact_response_delay=0;hold_issue=0;manual_recover_token=0;manual_inclusive=1;last_lookup_id=0;last_lookup_cycle=0;irq_pending=0;wake=0;sleeping=0;prediction=1;prefetch=1;pressure=0;irq_cause=0;redirect=0;invalidate=0;inclusive=1;recover_token=0;redirect_pc=BASE;
    fetch_ready=0;rsp_valid=0;fetch_rsp='0;dispatch_ready=0;commit_valid=0;csr='0;csr.privilege=PRIV_M;csr.mstatus[14:13]=2'b11;issue_ready='1;result_ready='1;
    empty=1;occupancy=0;pending_result='0;sequence_id=1;expected_retire_pc=BASE;manual_target=BASE;rng=32'h1234_5678^32'(matrix_seed);
    hold_retirement=0;hold_responses=0;drop_prefetch=0;partial_authorization=0;manual_flush=0;fence_flush=0;block_dispatch=0;
    fetch_ready_override=-1;fetch_capacity_limit=-1;hold_response_token=0;selected_pf_token=0;selected_pf_address=0;selected_pf_refilled=0;selected_pf_demanded=0;selected_pf_used=0;selected_pf_stale=0;selected_pf_refill_cycle=-1;selected_pf_demand_cycle=-1;selected_pf_use_cycle=-1;pf_region_limit=-1;pf_region_count=0;pf_limit_origin=BASE+8192;for(int n=0;n<64;n++)pf_region_seen[n]=0;
    fault_enable=0;fault_address=0;fault_seen=0;check_architecture=1;response_delay=3;retire_delay=12;ready_limit=4;retire_limit=4;
    for(int k=0;k<32;k++)transit[k]='0;
    for(int k=0;k<4;k++)begin retire_view[k]='0;retire_token[k]=0;commit_token[k]=0;allocation[k]='0;pending_retire[k]='0;pending_token[k]=0;end
    for(int p=0;p<FU_COUNT;p++)begin issue[p]='0;result_value[p]='0;end
    for(int j=0;j<8192;j++)begin lookup_live[j]=0;lookup_epoch[j]=0;lookup_pc[j]=0;lookup_due[j]=0;ftq_live[j]=0;ftq_queued[j]=0;ftq_owned[j]=0;token_live[j]=0;token_committed[j]=0;token_region[j]=0;ftq_epoch[j]=0;override_owned[j]=0;override_old[j]=0;override_new[j]=0;end
    for(int j=0;j<16;j++)begin cache_shadow_valid[j]=0;cache_shadow_address[j]=0;cache_shadow_epoch[j]=0;cache_shadow_authorized[j]=0;end
    backend.delete();ledger_live=0;last_alloc=0;transport_epoch=0;make_program();repeat(reset_duration)@(posedge clk);
  endtask
  // All 16 length patterns, 16 branch-position masks, eight starting
  // halfword offsets and both resolved directions. Each cell executes the
  // real frontend; PC and bytes are checked by the ordinary independent BFMs.
  task automatic layout_matrix;
    int start,position,total_end,required_retire,before_retired,before_checks,cell_checks,budget,expected_position;
    logic[31:0] aligned_expected,aligned_observed;
    logic[15:0] short_instruction;logic[31:0] long_instruction;
    logic[63:0] start_pc;
    for(int lengths_value=0;lengths_value<16;lengths_value++)
      for(int branches_value=0;branches_value<16;branches_value++)
        for(int offset_value=0;offset_value<8;offset_value++)
          for(int outcome=0;outcome<=4;outcome++)if(outcome==0||branches_value[outcome-1])begin
            cell_checks=0;total_end=offset_value*2;
            for(int lane=0;lane<4;lane++)total_end+=lengths_value[lane]?4:2;
            // Every legal tuple is checked with a resolved conditional and a
            // direct selected branch. Earlier conditional branches stay NT.
            for(int control=0;control<2;control++)begin
              initialize();prediction=0;prefetch=1;branch_outcome_override=outcome;
              start=64+offset_value*2;position=start;matrix_taken_pc=~64'b0;
              for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
              for(int lane=0;lane<4;lane++)begin
                if(branches_value[lane])begin
                  long_instruction=32'h04000063;short_instruction=16'hc021;
                  if(outcome==lane+1)begin
                    matrix_taken_pc=BASE+64'(position);
                    if(control!=0)begin long_instruction=encode_jal(64);short_instruction=16'ha081;end
                  end
                end else begin long_instruction=32'h00100093;short_instruction=16'h0085;end
                memory_bytes[position]=lengths_value[lane]?long_instruction[7:0]:short_instruction[7:0];
                memory_bytes[position+1]=lengths_value[lane]?long_instruction[15:8]:short_instruction[15:8];
                if(lengths_value[lane])begin memory_bytes[position+2]=long_instruction[23:16];memory_bytes[position+3]=long_instruction[31:24];end
                position+=lengths_value[lane]?4:2;
              end
              // Fifteen compressed warmup operations and one real jump fill
              // all sixteen FIFO entries. Its target uses the requested line
              // offset; the real four-lane aligner can now present the complete
              // candidate bundle while decode is externally backpressured.
              put32(30,encode_jal(start-30));start_pc=BASE+64'(start);
              before_retired=retired;before_checks=positive_checks;ready_limit=0;hold_retirement=1;response_delay=1;fetch_ready_override=1;
              budget=0;
              while(budget<500&&!(dut.aligner.valid_o==4'b1111&&dut.aligner.pc_o[0]==start_pc&&debug_state.decoded==16))begin tick();budget++;end
              assert(dut.aligner.valid_o==4'b1111&&dut.aligner.pc_o[0]==start_pc&&debug_state.decoded==16)
                else $fatal(1,"CPU12_LAYOUT_ALIGNED_BUNDLE lengths=%0d branches=%0d start=%0d outcome=%0d",lengths_value,branches_value,offset_value,outcome);
              expected_position=start;
              for(int lane=0;lane<4;lane++)begin
                aligned_expected=raw_at(BASE+64'(expected_position));if(!lengths_value[lane])aligned_expected[31:16]=0;
                aligned_observed=dut.aligner.raw_o[lane];if(negative_mode=="matrix_byte"&&lane==0)aligned_observed^=32'd1;
                assert(aligned_observed==aligned_expected&&dut.aligner.pc_o[lane]==BASE+64'(expected_position)&&dut.aligner.length_o[lane]==(lengths_value[lane]?3'd4:3'd2))
                  else $fatal(1,"CPU12_LAYOUT_ALIGNED_BYTES lane=%0d",lane);
                positive_checks++;expected_position+=lengths_value[lane]?4:2;
              end
              hold_retirement=0;
              // Include the first target instruction: a result at the selected
              // control alone would not check repaired target byte delivery.
              required_retire=16+(outcome!=0?outcome+1:4);
              retire_delay=3;retire_limit=1;response_delay=1;
              for(int n=0;n<400&&retired-before_retired<required_retire;n++)begin
                ready_limit=required_retire-(retired-before_retired)-backend.size();
                if(ready_limit<0)ready_limit=0;if(ready_limit>4)ready_limit=4;
                tick();
              end
              assert(retired-before_retired==required_retire&&positive_checks>before_checks)
                else $fatal(1,"CPU12_LAYOUT_MATRIX_PROGRESS lengths=%0d branches=%0d start=%0d outcome=%0d control=%0d retired=%0d/%0d",lengths_value,branches_value,offset_value,outcome,control,retired-before_retired,required_retire);
              if(outcome!=0)assert(expected_retire_pc==matrix_taken_pc+66)
                else $fatal(1,"CPU12_LAYOUT_MATRIX_TARGET");
              cell_checks+=positive_checks-before_checks;
            end
            $display("CPU12_MATRIX id=CPU12-V002 group=layout cell=lengths=%0d,branches=%0d,start=%0d,cross=%0d,outcome=%0d checks=%0d",lengths_value,branches_value,offset_value,total_end>16,outcome,cell_checks);
            matrix_cells++;
          end
    branch_outcome_override=-1;
    assert(matrix_cells==6144)else $fatal(1,"CPU12_LAYOUT_MATRIX_INVENTORY");
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  task automatic omitted_branch_matrix;
    int before_checks,before_correction,before_order,before_retired,required_retire,budget;
    logic[31:0] branch_encoding;
    for(int kind=0;kind<5;kind++)for(int order_value=1;order_value<=2;order_value++)for(int regions=0;regions<=4;regions++)begin
      initialize();prediction=1;prefetch=1;response_order_mode=order_value;fetch_ready_override=1;
      ready_limit=0;hold_retirement=1;response_delay=1;pf_limit_origin=BASE+32;pf_region_limit=regions;
      branch_outcome_override=1;matrix_taken_pc=BASE+32;indirect_target=BASE+128;
      for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
      case(kind)
        0:branch_encoding=32'h06000063; // BEQ +96
        1:branch_encoding=encode_jal(96);
        2:branch_encoding=encode_jal(96)|32'h00000080;
        3:branch_encoding=32'h00008067;
        default:branch_encoding=32'h00050067;
      endcase
      put32(32,branch_encoding);before_checks=positive_checks;before_correction=decode_corrections;before_order=response_order_checks;before_retired=retired;
      // Sixteen warmup halfwords fill the real decode FIFO. Candidate branch
      // bytes and the requested exact number of younger prefetch regions can
      // then arrive while branch decode remains externally backpressured.
      budget=0;
      while(budget<600&&(pf_region_count<regions||debug_state.decoded<16))begin tick();budget++;end
      repeat(20)tick();
      assert(pf_region_count==regions&&debug_state.decoded==16&&decode_corrections==before_correction)
        else $fatal(1,"CPU12_OMITTED_PREFETCH_PRECONDITION kind=%0d order=%0d regions=%0d actual=%0d corrections=%0d",kind,order_value,regions,pf_region_count,decode_corrections-before_correction);
      assert(response_order_checks>before_order)else $fatal(1,"CPU12_OMITTED_OWNER_ORDER_VACUOUS");
      pf_region_limit=-1;hold_retirement=0;retire_delay=1;retire_limit=1;required_retire=18;
      for(int n=0;n<600&&retired-before_retired<required_retire;n++)begin
        ready_limit=required_retire-(retired-before_retired)-backend.size();if(ready_limit>4)ready_limit=4;if(ready_limit<0)ready_limit=0;tick();
      end
      assert(retired-before_retired==required_retire&&expected_retire_pc==BASE+130&&decode_corrections>before_correction)
        else $fatal(1,"CPU12_OMITTED_PREFIX_TARGET kind=%0d count=%0d pc=%h",kind,retired-before_retired,expected_retire_pc);
      $display("CPU12_MATRIX id=CPU12-V008 group=omitted cell=type=%0d,order=%0d,regions=%0d checks=%0d",kind,order_value,regions,positive_checks-before_checks);matrix_cells++;
    end
    assert(matrix_cells==50)else $fatal(1,"CPU12_OMITTED_INVENTORY");
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d order_checks=%0d",matrix_cells,positive_checks,response_order_checks);
  endtask
  task automatic control_matrix;
    int before_checks,budget,accepted_flights,expected_degree,selected_slot,observed_degree;
    for(int degree=0;degree<=4;degree++)for(int external_pressure=2;external_pressure<=3;external_pressure++)
      for(int flights=2;flights<=3;flights++)for(int confidence=0;confidence<=3;confidence++)for(int outcome=0;outcome<3;outcome++)begin
        initialize();prediction=1;prefetch=1;fetch_ready_override=1;response_order_mode=0;ready_limit=0;hold_retirement=1;response_delay=1;
        for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
        before_checks=positive_checks;selected_slot=-1;budget=0;
        // Only requests actually accepted by the transport may become selected
        // owners. Keep the warmup FIFO full so a younger word can be timely.
        while(selected_slot<0&&budget<800)begin
          tick();budget++;
          if(debug_state.decoded==16)for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.prefetch&&transit[k].request.address>=BASE+40&&selected_slot<0)selected_slot=k;
        end
        assert(selected_slot>=0&&debug_state.decoded==16)else $fatal(1,"CPU12_CONTROL_ACCEPTED_PREFETCH_PRECONDITION");
        selected_pf_token=transit[selected_slot].request.token;selected_pf_address=transit[selected_slot].request.address;
        hold_responses=1;fetch_capacity_limit=flights;accepted_flights=0;
        for(int n=0;n<100&&accepted_flights<flights;n++)begin
          tick();accepted_flights=0;for(int k=0;k<32;k++)if(transit[k].valid)accepted_flights++;
        end
        assert(accepted_flights==flights&&selected_pf_token!=0&&!selected_pf_refilled&&!selected_pf_demanded)
          else $fatal(1,"CPU12_CONTROL_OWNER_PREFLIGHT flights=%0d expected=%0d",accepted_flights,flights);
        while(debug_state.cycles[4:0]!=31)tick();
        // Explicit legal controller-state preparation. These two reachable
        // metadata registers are deposited at the inactive clock edge. Queue,
        // cache, request, lookup, owner and response state are never fabricated.
        // Natural public-port campaigns separately exercise degree/confidence
        // reachability; this finite group isolates every policy input tuple.
        @(negedge clk);dut.degree_q=8'(degree);dut.confidence_q=2'(confidence);pressure=8'(external_pressure);
        assert(dut.degree_q==8'(degree)&&dut.confidence_q==2'(confidence)&&ledger_live>1)else $fatal(1,"CPU12_CONTROL_METADATA_PRECONDITION");
        expected_degree=degree;
        if(external_pressure>=3||flights>=3||confidence==0)begin if(expected_degree>0)expected_degree--;end
        else if(confidence>=2&&expected_degree<4)expected_degree++;
        tick(1);
        observed_degree=int'(debug_state.lookahead);if(negative_mode=="matrix_control")observed_degree++;
        assert(observed_degree==expected_degree&&debug_state.path_confidence==2'(confidence))
          else $fatal(1,"CPU12_CONTROL_TRANSITION degree=%0d pressure=%0d flights=%0d confidence=%0d got=%0d expected=%0d",degree,external_pressure,flights,confidence,debug_state.lookahead,expected_degree);
        positive_checks++;
        if(outcome==0)begin
          hold_responses=0;
          for(int n=0;n<100&&!selected_pf_refilled;n++)tick();
          assert(selected_pf_refilled&&!selected_pf_demanded)else $fatal(1,"CPU12_CONTROL_TIMELY_OWNER");
          ready_limit=4;hold_retirement=0;
          for(int n=0;n<200&&!selected_pf_used;n++)tick();
          assert(selected_pf_used&&selected_pf_use_cycle>selected_pf_refill_cycle)else $fatal(1,"CPU12_CONTROL_TIMELY_USE");
        end else if(outcome==1)begin
          hold_responses=0;hold_response_token=selected_pf_token;ready_limit=4;hold_retirement=0;
          for(int n=0;n<200&&!selected_pf_demanded;n++)tick();
          assert(selected_pf_demanded&&!selected_pf_refilled)else $fatal(1,"CPU12_CONTROL_LATE_OWNER");
          hold_response_token=0;
          for(int n=0;n<200&&!selected_pf_used;n++)tick();
          assert(selected_pf_used&&selected_pf_demand_cycle<selected_pf_refill_cycle&&selected_pf_refill_cycle<selected_pf_use_cycle)else $fatal(1,"CPU12_CONTROL_LATE_USE");
        end else begin
          check_architecture=0;flush_to(BASE+512,1);hold_responses=0;ready_limit=4;hold_retirement=0;
          for(int n=0;n<100&&!selected_pf_stale;n++)tick();
          assert(selected_pf_stale&&!selected_pf_used&&!selected_pf_refilled)else $fatal(1,"CPU12_CONTROL_USELESS_OWNER");
        end
        $display("CPU12_MATRIX id=CPU12-V013 group=controller cell=degree=%0d,pressure=%0d,flights=%0d,confidence=%0d,outcome=%0d checks=%0d",degree,external_pressure,flights,confidence,outcome,positive_checks-before_checks);matrix_cells++;
      end
    assert(matrix_cells==240)else $fatal(1,"CPU12_CONTROL_INVENTORY");
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  task automatic fence_matrix;
    int before_checks,before_fences,before_retire,budget,active_requests,queued_owners,before_stale;
    bit prepared,commit_observed,retire_observed,fence_observed;
    for(int representation=0;representation<7;representation++)for(int phase=0;phase<3;phase++)for(int changed=0;changed<2;changed++)begin
      initialize();prediction=0;prefetch=1;fetch_ready_override=1;ready_limit=representation>=5?4:0;hold_retirement=1;response_delay=1;
      for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
      before_checks=positive_checks;before_fences=fences;before_retire=retired;before_stale=stale_refills;prepared=0;budget=0;
      // All representation predicates are reconstructed from public accepted
      // requests, refill events and the independent decoded/backend ledger.
      while(!prepared&&budget<300)begin
        tick();budget++;active_requests=0;queued_owners=0;
        for(int k=0;k<32;k++)if(transit[k].valid)active_requests++;
        for(int k=1;k<8192;k++)queued_owners+=ftq_queued[k];
        if(debug_state.refills>0&&active_requests>0)begin
          case(representation)
            0:if(fetch_valid)begin fetch_ready_override=0;prepared=1;end
            1:prepared=1;
            2:begin for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].due<=cycle)prepared=1;end
            3:prepared=debug_state.refills>0;
            4:prepared=queued_owners>0;
            default:prepared=backend.size()>=4;
          endcase
        end
        if(debug_state.refills>0)hold_responses=1;
      end
      assert(prepared&&active_requests>0)else $fatal(1,"CPU12_FENCE_REPRESENTATION representation=%0d active=%0d queued=%0d backend=%0d",representation,active_requests,queued_owners,backend.size());
      repeat(16)tick();
      if(representation==6)begin
        hold_retirement=0;retire_delay=0;retire_limit=1;tick();
        assert(pending_retire[0].valid&&backend[0].committed)else $fatal(1,"CPU12_FENCE_COMMITTED_PRECONDITION");
      end
      check_architecture=0;
      if(phase==0)begin hold_responses=0;tick();hold_responses=1;end
      if(changed!=0)begin csr.satp=64'h8001000000000001;for(int b=0;b<8192;b+=2)memory_bytes[b]=8'h85;end
      if(phase==1)hold_responses=0;
      flush_to(BASE+512,1);
      assert(fences==before_fences+1)else $fatal(1,"CPU12_FENCE_BOUNDARY_WITNESS");
      fetch_ready_override=1;hold_responses=0;hold_retirement=0;ready_limit=4;retire_limit=4;retire_delay=1;
      for(int n=0;n<160&&(retired==before_retire||backend.size()==0||stale_refills==before_stale);n++)tick();
      assert(retired>before_retire&&stale_refills>before_stale&&positive_checks>before_checks)
        else $fatal(1,"CPU12_FENCE_FRESH_PROGRESS representation=%0d phase=%0d",representation,phase);
      $display("CPU12_MATRIX id=CPU12-V011 group=frontend_boundary cell=fence=service_invalidation,representation=%0d,phase=%0d,contextchange=%0d checks=%0d",representation,phase,changed,positive_checks-before_checks);matrix_cells++;
    end
    for(int phase=0;phase<2;phase++)for(int changed=0;changed<2;changed++)begin
      initialize();prediction=0;prefetch=1;fetch_ready_override=1;hold_retirement=1;ready_limit=4;response_delay=1;
      for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
      for(int n=0;n<200&&backend.size()<4;n++)tick();
      assert(backend.size()>=4)else $fatal(1,"CPU12_FENCE_COMMIT_SETUP");
      before_checks=positive_checks;hold_retirement=0;retire_delay=0;retire_limit=1;check_architecture=0;
      if(phase==1)tick();
      if(changed!=0)csr.satp=64'h8002000000000002;
      flush_to(BASE+512,1);commit_observed=0;retire_observed=0;fence_observed=0;
      for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid)begin
        commit_observed|=sampled_events[k].kind==FRONT_COMMIT;
        retire_observed|=sampled_events[k].kind==FRONT_RETIRE;
        fence_observed|=sampled_events[k].kind==FRONT_FENCE;
      end
      assert(fence_observed&&commit_observed&&(phase==0||retire_observed))else $fatal(1,"CPU12_FENCE_COMMIT_EDGE");
      repeat(40)tick();
      $display("CPU12_MATRIX id=CPU12-V011 group=committed_boundary cell=fence=service_invalidation,representation=commit_owner,phase=%0d,contextchange=%0d checks=%0d",phase,changed,positive_checks-before_checks);matrix_cells++;
    end
    assert(matrix_cells==46)else $fatal(1,"CPU12_FENCE_MATRIX_INVENTORY");
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  task automatic reset_matrix;
    int before_checks,before_lookups,before_returns,before_retired,budget,accepted_flights,age_value,response_kind,reset_cycles;
    logic[63:0] selected_lookup,selected_epoch,retained_token;
    bit prepared;
    assert(BACKING==8)else $fatal(1,"CPU12_RESET_MATRIX_BACKING_CONFIGURATION");
    for(int active=0;active<3;active++)for(int age=0;age<=BACKING;age++)for(int mismatch=0;mismatch<2;mismatch++)
      for(int duration=0;duration<3;duration++)if(mismatch==0||age>=(active==0?1:2))begin
        reset_duration=3;initialize();prediction=1;prefetch=1;exact_response_delay=1;response_delay=0;fetch_ready_override=active==0?0:1;
        ready_limit=active==2?4:0;hold_retirement=1;
        for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
        before_checks=positive_checks;before_lookups=lookup_checks;before_returns=lookup_return_checks;prepared=0;budget=0;
        while(!prepared&&budget<100)begin
          tick();budget++;accepted_flights=0;for(int k=0;k<32;k++)if(transit[k].valid)accepted_flights++;
          prepared=last_lookup_cycle==cycle;
          if(active==0)prepared&=backend.size()==0&&accepted_flights==0;
          else begin
            prepared&=debug_state.decoded>0&&debug_state.prefetch_requests>0&&accepted_flights>0;
            if(active==2)prepared&=backend.size()>0;
          end
        end
        assert(prepared)else $fatal(1,"CPU12_RESET_ACTIVE_LOOKUP_PRECONDITION active=%0d decoded=%0d pf=%0d backend=%0d",active,debug_state.decoded,debug_state.prefetch_requests,backend.size());
        selected_lookup=last_lookup_id;selected_epoch=lookup_epoch[int'(selected_lookup)];age_value=0;
        hold_responses=1;fetch_ready_override=0;ready_limit=0;
        if(mismatch!=0)begin
          retained_token=backend.size()>0?backend[backend.size()-1].token:0;
          manual_recover_token=retained_token;manual_inclusive=0;check_architecture=0;flush_to(BASE+256,0);age_value++;
          manual_recover_token=0;manual_inclusive=1;
        end
        while(age_value<age)begin tick();age_value++;end
        assert((transport_epoch!=selected_epoch)==(mismatch!=0))else $fatal(1,"CPU12_RESET_EPOCH_PRECONDITION");
        if(age<BACKING)assert(lookup_live[int'(selected_lookup)])else $fatal(1,"CPU12_RESET_PENDING_LOOKUP_PRECONDITION");
        else assert(!lookup_live[int'(selected_lookup)]&&lookup_return_checks>before_returns)else $fatal(1,"CPU12_RESET_SAVED_RESPONSE_PRECONDITION");
        if(active==2)assert(backend.size()>0)else $fatal(1,"CPU12_RESET_RETIREMENT_OWNER_PRECONDITION");
        response_kind=age==0?0:age==BACKING?2:1;reset_cycles=duration==0?1:duration==1?2:4;
        // Joint cold reset cancels accepted transport ownership and predictor
        // pipeline contents. Cleared old responses are never re-injected.
        // Reused numeric IDs must be explained by fresh accepted lookups and
        // fresh accepted requests; their newly changed instruction image is
        // checked by the ordinary byte and retirement-PC oracles.
        reset_duration=reset_cycles;initialize();before_retired=retired;
        for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h85:8'h00;
        exact_response_delay=1;response_delay=0;fetch_ready_override=1;retire_delay=1;
        for(int n=0;n<80;n++)tick();
        assert(retired>before_retired&&lookup_checks>before_lookups&&lookup_return_checks>before_returns&&last_alloc>1&&
          debug_state.predictor.training==0&&debug_state.predictor.committed.history==0&&debug_state.predictor.committed.ras_count==0)
          else $fatal(1,"CPU12_RESET_FRESH_OWNER_PROGRESS");
        $display("CPU12_MATRIX id=CPU12-V014 group=reset cell=active=%0d,response=%0d,age=%0d,epochmismatch=%0d,duration=%0d checks=%0d",active,response_kind,age,mismatch,reset_cycles,positive_checks-before_checks);matrix_cells++;
      end
    assert(matrix_cells==147)else $fatal(1,"CPU12_RESET_MATRIX_INVENTORY cells=%0d",matrix_cells);
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d lookup_checks=%0d return_checks=%0d",matrix_cells,positive_checks,lookup_checks,lookup_return_checks);
  endtask
  function automatic history_t mapping_advance(input history_t old_state,input logic[31:0] insn,input logic[63:0] address,input bit direction_value);
    history_t h;int count_value,rd,rs1;bit pop,push,rd_link,rs1_link;
    h=old_state;rd=int'(insn[11:7]);rs1=int'(insn[19:15]);rd_link=rd==1||rd==5;rs1_link=rs1==1||rs1==5;pop=0;push=0;
    if(insn[6:0]==7'h63)h.history=(h.history<<1)|64'(direction_value);
    if(insn[6:0]==7'h6f)push=rd_link;
    if(insn[6:0]==7'h67)begin pop=rs1_link&&(!rd_link||rd!=rs1);push=rd_link;end
    count_value=int'(h.ras_count);if(pop&&count_value>0)count_value--;
    if(push)begin
      if(count_value==8)begin for(int k=0;k<7;k++)h.ras[k]=h.ras[k+1];h.ras[7]=address+4;end
      else begin h.ras[count_value]=address+4;count_value++;end
    end
    h.ras_count=4'(count_value);return h;
  endfunction
  function automatic history_t mapping_snapshot(input int depth,input bit wrapped,input int salt);
    history_t h;
    h='0;h.history=wrapped?(64'hfedcba9876543210^64'(salt)):(64'h35^64'(salt));h.ras_count=4'(depth);
    for(int k=0;k<8;k++)h.ras[k]=BASE+64'h1000+64'(k)*16+64'(salt)*256;
    return h;
  endfunction
  task automatic mapping_setup(input logic[31:0] anchor,input int younger);
    int budget;
    initialize();prediction=0;prefetch=1;exact_response_delay=1;response_delay=0;fetch_ready_override=1;hold_retirement=1;hold_issue=1;
    branch_outcome_override=1;matrix_taken_pc=BASE;indirect_target=BASE+4;
    for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
    put32(0,anchor);budget=0;
    while(backend.size()<younger+1&&budget<200)begin
      ready_limit=younger+1-backend.size();if(ready_limit>4)ready_limit=4;tick();budget++;
    end
    assert(backend.size()==younger+1&&backend[0].uop.pc==BASE&&!backend[0].issued&&token_live[int'(backend[0].token)])
      else $fatal(1,"CPU12_MAPPING_ACCEPTED_OWNER_PRECONDITION");ready_limit=0;
  endtask
  task automatic mapping_seed(input logic[63:0] owner_token,input history_t selected,input history_t committed_value);
    int selected_slot;
    selected_slot=-1;
    for(int k=0;k<64;k++)if(dut.owners_q[k].valid&&dut.owners_q[k].token==owner_token)selected_slot=k;
    assert(selected_slot>=0&&token_live[int'(owner_token)]&&selected.ras_count<=8&&committed_value.ras_count<=8)
      else $fatal(1,"CPU12_MAPPING_SEED_OWNER");
    // This is a local checkpoint-selection experiment on a real dispatched
    // owner. Only legal saved history/RAS metadata is prepared; physical FTQ,
    // token ownership, requests, responses, instruction bytes and retirement
    // events are never fabricated. Natural port-only suites separately check
    // how retirement training creates these metadata snapshots.
    @(negedge clk);
    dut.owners_q[selected_slot].meta.context_before=selected;
    dut.predictor.committed_q=committed_value;
    dut.predictor.speculative_q=mapping_snapshot(3,1,31);
  endtask
  task automatic mapping_recover(input int cause,input logic[63:0] owner_token,input history_t expected_state,input logic[63:0] target);
    history_t observed_state;
    // Inputs are driven at the same inactive edge as metadata preparation;
    // the ordinary tick retains all accepted/committed ownership checkers.
    manual_recover_token=cause==2?0:owner_token;manual_inclusive=cause!=0;
    manual_target=target;manual_flush=1;fence_flush=0;tick(1);manual_flush=0;manual_recover_token=0;manual_inclusive=1;
    observed_state=debug_state.predictor.speculative;if(negative_mode=="matrix_mapping")observed_state.history^=64'd1;
    assert(observed_state==expected_state)else $fatal(1,"CPU12_FRONTEND_CHECKPOINT_MAPPING");
    positive_checks++;
  endtask
  task automatic mapping_matrix;
    history_t selected,committed_value,expected_state;logic[63:0] owner_token;logic[31:0] anchor;
    int before_checks;
    for(int cause=0;cause<3;cause++)for(int nesting=0;nesting<3;nesting++)for(int stage=0;stage<4;stage++)for(int wrapped=0;wrapped<2;wrapped++)
      if((cause==0&&stage==2)||(cause==1&&stage<3)||cause==2)begin
        mapping_setup(32'h00000263,nesting+1);owner_token=backend[0].token;before_checks=positive_checks;
        if(stage>0)begin hold_issue=0;tick();end
        if(stage>1)tick();hold_issue=1;
        if(stage==3)begin hold_retirement=0;retire_delay=0;retire_limit=1;tick();hold_retirement=1;assert(pending_retire[0].valid)else $fatal(1,"CPU12_MAPPING_COMMIT_PRECONDITION");end
        selected=mapping_snapshot(2,1'(wrapped),nesting);committed_value=mapping_snapshot(1,1'(wrapped),17);
        mapping_seed(owner_token,selected,committed_value);
        expected_state=cause==2?committed_value:selected;
        if(cause==0)expected_state=mapping_advance(selected,32'h00000263,BASE,1);
        if(cause==2&&stage==3)expected_state=mapping_advance(committed_value,32'h00000263,BASE,1);
        mapping_recover(cause,owner_token,expected_state,cause==0?BASE+4:cause==1?BASE:BASE+512);
        $display("CPU12_MATRIX id=CPU12-V005 group=frontend_mapping cell=cause=%0d,nesting=%0d,stage=%0d,historywrap=%0d checks=%0d",cause,nesting,stage,wrapped,positive_checks-before_checks);matrix_cells++;
      end
    for(int action=0;action<4;action++)for(int depth=0;depth<=8;depth++)for(int age=0;age<2;age++)for(int cause=0;cause<3;cause++)begin
      case(action)0:anchor=encode_jal(4);1:anchor=32'h00008067;2:anchor=encode_jal(4)|32'h80;default:anchor=32'h000082e7;endcase
      mapping_setup(anchor,2);owner_token=backend[0].token;before_checks=positive_checks;hold_issue=0;tick();tick();hold_issue=1;
      assert(backend[0].resolved)else $fatal(1,"CPU12_MAPPING_RESOLVED_OWNER");if(age!=0)repeat(40)tick();
      selected=mapping_snapshot(depth,1,action);committed_value=mapping_snapshot(1,0,23);mapping_seed(owner_token,selected,committed_value);
      expected_state=cause==2?committed_value:selected;if(cause==0)expected_state=mapping_advance(selected,anchor,BASE,1);
      mapping_recover(cause,owner_token,expected_state,cause==0?BASE+4:cause==1?BASE:BASE+512);
      $display("CPU12_MATRIX id=CPU12-V007 group=frontend_mapping cell=action=%0d,depth=%0d,checkpointage=%0d,redirect=%0d checks=%0d",action,depth,age,cause,positive_checks-before_checks);matrix_cells++;
    end
    assert(matrix_cells==264)else $fatal(1,"CPU12_MAPPING_MATRIX_INVENTORY cells=%0d",matrix_cells);
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  function automatic bit shadow_resident(input logic[63:0] address);
    int index_value;index_value=int'((address>>3)%16);
    return cache_shadow_valid[index_value]&&cache_shadow_address[index_value]==(address&~64'd7)&&cache_shadow_epoch[index_value]==transport_epoch&&cache_shadow_authorized[index_value][address[2:1]];
  endfunction
  function automatic logic[63:0] shadow_outstanding(input logic[63:0] address);
    for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.epoch==transport_epoch&&(transit[k].request.address&~64'd7)==(address&~64'd7))return transit[k].request.token;
    return 0;
  endfunction
  task automatic arbitration_matrix;
    int before_checks,budget,flights,region_resident,region_new,chosen_region,chosen_cursor,expected_winner,probe_checks;
    logic[63:0] resident_address,outstanding_address,new_address,candidate_address,expected_address,selected_token;
    fetch_req_t held_request;
    bit prepared,accepted_owner;
    for(int classification=0;classification<3;classification++)for(int full=0;full<2;full++)for(int arrival=0;arrival<2;arrival++)begin
      initialize();prediction=1;prefetch=1;response_delay=1;exact_response_delay=1;fetch_ready_override=1;ready_limit=0;hold_retirement=1;
      for(int b=0;b<8192;b++)memory_bytes[b]=b%2==0?8'h01:8'h00;
      before_checks=positive_checks;selected_token=0;budget=0;resident_address=BASE+32;outstanding_address=BASE+40;
      while(budget<500&&selected_token==0)begin
        tick();budget++;
        if(debug_state.decoded==16)for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request.prefetch&&transit[k].request.address==outstanding_address)selected_token=transit[k].request.token;
      end
      assert(selected_token!=0)else $fatal(1,"CPU12_ARBITRATION_REAL_PREFETCH_PRECONDITION");
      hold_response_token=selected_token;
      for(int n=0;n<100&&!shadow_resident(resident_address);n++)tick();
      assert(shadow_resident(resident_address)&&shadow_outstanding(outstanding_address)==selected_token&&debug_state.decoded==16)
        else $fatal(1,"CPU12_ARBITRATION_REAL_BYTES_PRECONDITION");
      hold_responses=1;flights=0;
      for(int n=0;n<100&&flights<3;n++)begin tick();flights=0;for(int k=0;k<32;k++)if(transit[k].valid)flights++;end
      assert(flights==3)else $fatal(1,"CPU12_ARBITRATION_FULL_ACCEPTED_QUEUE");
      // Stop new optional work, then drain one genuine accepted owner for the
      // nonfull tuple. Every transport owner used by this product is real.
      prefetch=0;
      if(full==0)begin
        hold_responses=0;
        while(flights>2)begin tick();flights=0;for(int k=0;k<32;k++)if(transit[k].valid)flights++;end
        hold_responses=1;
      end
      assert(flights==(full!=0?3:2)&&!fetch_valid)else $fatal(1,"CPU12_ARBITRATION_CAPACITY_PRECONDITION");
      // Transfer one real FIFO instruction to a real backend owner. The
      // isolated aligner request boundary will have an available FIFO slot.
      force dut.aligned_valid=4'b0;ready_limit=1;tick();ready_limit=0;
      assert(backend.size()==1)else $fatal(1,"CPU12_ARBITRATION_REAL_DISPATCH_PRECONDITION");
      region_resident=-1;region_new=-1;new_address=0;
      for(int k=0;k<FTQ;k++)if(dut.regions_q[k].valid&&!dut.regions_q[k].delivered)begin
        if((dut.regions_q[k].prediction.pc&~64'd15)==resident_address)region_resident=k;
        if(region_new<0&&dut.regions_q[k].prediction.pc>=BASE+64&&dut.regions_q[k].id<=dut.regions_q[dut.demand_region].id+4&&
          !shadow_resident(dut.regions_q[k].prediction.pc)&&shadow_outstanding(dut.regions_q[k].prediction.pc)==0)begin region_new=k;new_address=dut.regions_q[k].prediction.pc&~64'd15;end
      end
      assert(region_resident>=0&&region_new>=0&&shadow_outstanding(outstanding_address)==selected_token&&!shadow_resident(new_address))else $fatal(1,"CPU12_ARBITRATION_LIVE_CANDIDATE_PRECONDITION");
      candidate_address=classification==0?new_address:classification==1?resident_address:outstanding_address;
      chosen_region=arrival!=0||classification==0?region_new:region_resident;chosen_cursor=arrival==0&&classification==2?1:0;
      arb_demand_index=classification==0?region_new:region_resident;arb_need_address=candidate_address;arb_need_flag=1'(arrival);
      expected_winner=0;
      if(arrival!=0&&classification==0)expected_winner=1;
      else if(full==0&&(arrival!=0||classification==0))expected_winner=2;
      expected_address=expected_winner==1?candidate_address:(arrival!=0?new_address:candidate_address);
      // Local arbitration-boundary stimulus. Only legal cursor/controller and
      // aligner request inputs are prepared; actual FTQ allocation identity,
      // byte refill provenance and accepted request ownership remain intact.
      // Port-only natural and omitted-control campaigns check composition.
      @(negedge clk);for(int k=0;k<FTQ;k++)dut.regions_q[k].prefetch_cursor=2;
      dut.regions_q[chosen_region].prefetch_cursor=2'(chosen_cursor);dut.degree_q=4;dut.confidence_q=2;prefetch=1;
      force dut.need_fetch=arb_need_flag;force dut.need_address=arb_need_address;force dut.demand_region=arb_demand_index;
      force dut.aligned_valid=4'b0;force dut.aligned_count=3'b0;force dut.aligned_pc[0]=arb_need_address;
      tick(1);probe_checks=0;
      for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid&&sampled_events[k].kind==FRONT_PROBE&&sampled_events[k].prefetch==(arrival==0))begin
        assert(sampled_events[k].pc==candidate_address&&sampled_events[k].provider==2'(classification)&&sampled_events[k].mask==16'(full!=0?3:2))
          else $fatal(1,"CPU12_ARBITRATION_CANDIDATE_CLASS");
        if(classification==2)assert(sampled_events[k].token==selected_token)else $fatal(1,"CPU12_ARBITRATION_COALESCED_OWNER");
        probe_checks++;
      end
      assert(probe_checks==1&&fetch_valid==(expected_winner!=0))else $fatal(1,"CPU12_ARBITRATION_REQUEST_DECISION");
      if(expected_winner!=0)begin
        held_request=fetch_req;if(negative_mode=="matrix_arbitration")held_request.address^=64'd8;
        assert(held_request.address==expected_address&&held_request.prefetch==(expected_winner==2)&&held_request.epoch==transport_epoch&&shadow_outstanding(expected_address)==0)
          else $fatal(1,"CPU12_ARBITRATION_OFFER");
        fetch_ready_override=0;repeat(3)begin tick();assert(fetch_valid&&fetch_req==held_request)else $fatal(1,"CPU12_ARBITRATION_HELD_OWNER");positive_checks++;end
        fetch_ready_override=1;tick();accepted_owner=0;
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].request==held_request)accepted_owner=1;
        assert(accepted_owner)else $fatal(1,"CPU12_ARBITRATION_ACCEPTED_OWNER");
      end
      positive_checks+=probe_checks+1;
      release dut.need_fetch;release dut.need_address;release dut.demand_region;release dut.aligned_valid;release dut.aligned_count;release dut.aligned_pc[0];
      $display("CPU12_MATRIX id=CPU12-V009 group=arbitration cell=classification=%0d,full=%0d,demandarrival=%0d,arbitration=%0d checks=%0d",classification,full,arrival,expected_winner,positive_checks-before_checks);matrix_cells++;
    end
    assert(matrix_cells==12)else $fatal(1,"CPU12_ARBITRATION_MATRIX_INVENTORY");
    $display("CPU12_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  initial begin : campaign
    int before_retire,held_retired;
    tick_request=0;tick_at_negedge=0;matrix_seed=0;void'($value$plusargs("SEED=%d",matrix_seed));
    if(!$value$plusargs("NEGATIVE=%s",negative_mode))negative_mode="";
    initialize();
    if($test$plusargs("MATRIX_LAYOUT"))begin layout_matrix();$finish;end
    if($test$plusargs("MATRIX_OMITTED"))begin omitted_branch_matrix();$finish;end
    if($test$plusargs("MATRIX_CONTROL"))begin control_matrix();$finish;end
    if($test$plusargs("MATRIX_FENCE"))begin fence_matrix();$finish;end
    if($test$plusargs("MATRIX_RESET"))begin reset_matrix();$finish;end
    if($test$plusargs("MATRIX_MAPPING"))begin mapping_matrix();$finish;end
    if($test$plusargs("MATRIX_ARBITRATION"))begin arbitration_matrix();$finish;end
    branch_campaign=$test$plusargs("OVERRIDE");irq_campaign=$test$plusargs("IRQ");
    if(irq_campaign)begin
      for(int final_prefix=1;final_prefix<=4;final_prefix++)begin
        if(final_prefix!=1)initialize();
        hold_retirement=1;retire_delay=0;
        for(int wait_cycle=0;wait_cycle<200&&backend.size()<final_prefix;wait_cycle++)begin
          ready_limit=final_prefix-backend.size();tick();
        end
        assert(backend.size()==final_prefix)else $fatal(1,"FRONT_IRQ_DRAIN_PRECONDITION");
        irq_pending=1;irq_cause=3;ready_limit=4;retire_limit=final_prefix;hold_retirement=0;
        for(int wait_cycle=0;wait_cycle<20&&irq_cases<final_prefix;wait_cycle++)tick();
        assert(irq_cases==final_prefix)else $fatal(1,"FRONT_IRQ_DRAIN_TIMEOUT");
      end
      assert(irq_retirement_overlap==4&&irq_prefix_seen==5'b11110)else $fatal(1,"FRONT_IRQ_BOUNDARY_COVERAGE");
      $display("CPU12_FRONTEND_PASS irq_cases=%0d retirement_overlap=%0d irq_prefix_mask=%0d ownership_checks=%0d",irq_cases,irq_retirement_overlap,irq_prefix_seen,positive_checks);
      $finish;
    end
    if(branch_campaign)begin
      // One conditional at the last slot of its block makes fast/backing region
      // targets directly comparable with independently resolved branch targets.
      for(int offset_value=0;offset_value<48;offset_value+=4)put32(offset_value,32'h0000_0013);
      put32(12,32'h0000_8a63);put32(16,encode_jal(-16));put32(32,encode_jal(-32));
      response_delay=8;retire_delay=8;check_architecture=1;
      for(int n=0;n<3600;n++)begin
        block_dispatch=0;
        for(int k=0;k<backend.size();k++)if(backend[k].uop.insn[6:0]==7'h63)block_dispatch=1;
        if(n!=0&&n%96==0)begin check_architecture=0;flush_to(BASE,0);end else tick();
      end
      assert(good_overrides>0&&bad_overrides>0&&override_count>1&&branch_recoveries>0)
        else $fatal(1,"FRONT_OVERRIDE_COVERAGE_OPEN accepted=%0d good=%0d bad=%0d recovery=%0d",override_count,good_overrides,bad_overrides,branch_recoveries);
      $display("CPU12_FRONTEND_PASS accepted=%0d beneficial=%0d harmful=%0d recoveries=%0d ownership_checks=%0d",override_count,good_overrides,bad_overrides,branch_recoveries,positive_checks);
      $finish;
    end
    for(int iteration=0;iteration<600;iteration++)begin ready_limit=iteration%5;tick();end
    assert(retired>100&&quad_accept>0&&quad_retire>0&&decode_corrections>0&&wraps>0)else $fatal(1,"FRONT_BASELINE_PROGRESS retired=%0d quad=%0d/%0d corrections=%0d wraps=%0d",retired,quad_accept,quad_retire,decode_corrections,wraps);
    // All consumers stop at different times: prediction fills the FTQ while
    // decoded/backend ownership survives a prolonged retirement stall.
    hold_retirement=1;ready_limit=4;tick();held_retired=retired;
    repeat(90)tick();retire_hold_seen=backend.size()>0&&retired==held_retired&&ledger_max==FTQ;
    assert(debug_state.ftq_stalls>0&&ledger_max==FTQ)else $fatal(1,"FRONT_FTQ_PRESSURE_COVERAGE");
    hold_retirement=0;check_architecture=0;flush_to(BASE,0);repeat(80)tick();
    // Preserve an architectural commit whose registered observation has not
    // reached the frontend yet, while a full redirect kills younger ownership.
    hold_retirement=1;repeat(40)tick();hold_retirement=0;retire_limit=1;tick();flush_to(BASE,0);retire_limit=4;repeat(80)tick();
    // FENCE.I / SFENCE / context events share the service invalidation boundary.
    // Old accepted responses are deliberately held until after each boundary.
    for(int phase=0;phase<3;phase++)begin
      hold_responses=1;repeat(15)tick();
      if(phase==1)hold_responses=0; // A response and invalidation share an edge.
      if(phase==2)begin csr.satp=64'h8001_0000_0000_0001;memory_bytes[0]=8'h85;end
      flush_to(BASE,1);hold_responses=0;repeat(60)tick();epoch_case_seen[phase]=1;
    end
    // The policy stays within a demand-authorized page; rejected nonbinding
    // candidates and dropped service prefetches never turn into a demand trap.
    drop_prefetch=1;flush_to(BASE,1);repeat(80)tick();partial_authorization=1;flush_to(BASE,1);repeat(120)tick();
    assert(!fault_seen&&partial_seen)else $fatal(1,"FRONT_NONBINDING_PREFETCH_OR_PARTIAL_PERMISSION");
    drop_prefetch=0;partial_authorization=0;
    // Pressure and predictor agreement drive the bounded lookahead in both
    // directions. Demand must continue at degree zero.
    pressure=8;before_retire=retired;repeat(180)tick();assert(debug_state.lookahead==0&&retired>before_retire)else $fatal(1,"FRONT_ZERO_DEGREE_DEMAND_PROGRESS");
    pressure=0;repeat(280)tick();
    epoch_case_seen[3]=stale_refills>0;
    hold_retirement=1;hold_responses=1;repeat(20)tick();
    reset_active_seen=backend.size()>0&&ledger_live>0;
    assert(reset_active_seen)else $fatal(1,"FRONT_RESET_ACTIVE_PRECONDITION");
    initialize();repeat(160)tick();check_architecture=0;
    partial_authorization=1;fault_enable=1;fault_address=BASE+16;flush_to(BASE,1);
    for(int i=0;i<150&&!fault_seen;i++)tick();
    assert(fault_seen)else $fatal(1,"FRONT_DEMAND_PAGE_FAULT_NOT_DELIVERED");
    assert(prefix_seen=='1&&epoch_case_seen=='1&&retire_hold_seen&&committed_recovery_seen&&stale_overrides>0&&prefetches>0&&drops>0&&
      reset_active_seen&&degree_seen[0]&&degree_seen[1]&&degree_seen[4]&&pressure_seen=='1&&positive_checks>1000&&coalescing_checks>20)
      else $fatal(1,"FRONT_COVERAGE_OPEN prefix=%b epochs=%b hold=%b committed=%b stale=%0d/%0d pf=%0d drop=%0d degree=%b pressure=%b checks=%0d",prefix_seen,epoch_case_seen,retire_hold_seen,committed_recovery_seen,stale_refills,stale_overrides,prefetches,drops,degree_seen,pressure_seen,positive_checks);
    $display("CPU12_FRONTEND_PASS cycles=%0d retired=%0d four_wide_dispatch=%0d four_wide_retire=%0d ownership_checks=%0d prefix_mask=%0d epoch_mask=%0d degree_mask=%0d stale_refills=%0d stale_predictions=%0d prefetches=%0d",cycle,retired,quad_accept,quad_retire,positive_checks,prefix_seen,epoch_case_seen,degree_seen,stale_refills,stale_overrides,prefetches);
    $finish;
  end
  logic unused_observations;assign unused_observations=^{legacy_debug,fetches,quads,discards,flushes,debug_state,confidence_seen,occupancy_seen};
endmodule
