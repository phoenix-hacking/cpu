`timescale 1ns/1ps
// Independent ownership/latency matrix; BFM copied from the canonical frontend bench.
// The transport and backend are adversarial protocol BFMs. FTQ references are
// reconstructed from public events, while architectural PC/bytes come from an
// independent byte array. No internal DUT queue is read by a checker.
module cpu12_frontend_owner_matrix_tb #(parameter int FTQ=8,BACKING=4);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;import cpu12_pkg::*;
  localparam logic[63:0] BASE=64'h8000_0000;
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
  cpu12_frontend #(.FTQ_ENTRIES(FTQ),.BACKING_LATENCY(BACKING)) dut(
    .clk_i(clk),.rst_ni(rst_n),.csr_state_i(csr),.irq_pending_i(irq_pending),.wake_i(wake),.sleep_i(sleeping),.irq_cause_i(irq_cause),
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
          assert(sampled_lookup_accept&&sampled_fast_prediction.valid&&sampled_fast_prediction.token==e.id&&sampled_fast_prediction.epoch==e.epoch&&sampled_fast_prediction.pc==e.pc)
            else $fatal(1,"CPU12_FAST_ACCEPTED_LOOKUP_OWNER");
          lookup_live[id_value]=1;lookup_epoch[id_value]=e.epoch;lookup_pc[id_value]=e.pc;lookup_due[id_value]=cycle+BACKING;
          last_lookup_id=e.id;last_lookup_cycle=cycle;lookup_checks++;
          assert(!ftq_live[id_value]&&e.id>last_alloc)else $fatal(1,"FRONT_FTQ_EARLY_REUSE");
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
  task automatic tick(input bit already_at_negedge=0);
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
    empty=1;occupancy=0;pending_result='0;sequence_id=1;expected_retire_pc=BASE;manual_target=BASE;rng=32'h1234_5678;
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
