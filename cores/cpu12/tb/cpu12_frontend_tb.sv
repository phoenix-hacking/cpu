`timescale 1ns/1ps
// The transport and backend are adversarial protocol BFMs. FTQ references are
// reconstructed from public events, while architectural PC/bytes come from an
// independent byte array. No internal DUT queue is read by a checker.
module cpu12_frontend_tb #(parameter int FTQ=8,BACKING=4);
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
  int fetch_ready_override=-1,pf_region_limit=-1,pf_region_count,response_order_checks;
  logic[63:0] pf_limit_origin,indirect_target=BASE+128;
  bit pf_region_seen[64];
  int matrix_cells;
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
    for(int k=0;k<FRONT_EVENTS;k++)if(sampled_events[k].valid)begin
      e=sampled_events[k];id_value=int'(e.id);token_value=int'(e.token);
      assert(id_value>=0&&id_value<8192&&token_value>=0&&token_value<8192)else $fatal(1,"FRONT_TEST_LEDGER_RANGE");
      case(e.kind)
        FRONT_ALLOC:begin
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
  task automatic tick;
    int response_slot,transport_slot,commit_count,prefix_limit,popped,pushed;logic sample_fetch;
    fetch_req_t sample_request;uop_t sample_dispatch[4];logic[3:0] sample_accept;allocation_t sample_allocation[4];
    backend_item_t item;retire_t newly_retired[4];logic[63:0] newly_token[4];
    @(negedge clk);rst_n=1;cycle++;rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
    for(int k=0;k<4;k++)begin
      retire_view[k]=pending_retire[k];retire_token[k]=pending_token[k];pending_retire[k]='0;pending_token[k]=0;
      commit_token[k]=0;newly_retired[k]='0;newly_token[k]=0;allocation[k]='0;
    end
    commit_valid=0;commit_count=0;redirect=manual_flush;redirect_pc=manual_target;recover_token=0;inclusive=1;invalidate=fence_flush;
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
    for(int k=0;k<backend.size();k++)if(!backend[k].issued&&backend[k].uop.kind==OP_CONTROL)begin
      issue[0].valid=1;issue[0].token=backend[k].token;issue[0].uop=backend[k].uop;issue[0].operand[0]=backend[k].uop.insn[6:0]==7'h67?indirect_target:(backend[k].direction?0:1);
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
    if(pf_region_limit>=0&&fetch_req.prefetch&&fetch_req.address>=pf_limit_origin+64'((pf_region_limit+1)*16))fetch_ready=0;
    for(int k=0;k<4;k++)begin allocation[k].valid=dispatch_valid[k]&&dispatch_ready[k];allocation[k].token=64'(sequence_id+k);allocation[k].uop=dispatch[k];end
    rsp_valid=0;fetch_rsp='0;response_slot=-1;
    if(!hold_responses)begin
      if(response_order_mode==0)begin
        for(int k=0;k<32;k++)if(transit[k].valid&&transit[k].due<=cycle)begin response_slot=k;if(rng[3])break;end
      end else begin
        // Choose an owner across ALL accepted requests, then wait for that
        // exact owner's original due time. Selecting only mature owners can
        // silently turn a requested descending order back into oldest-first.
        for(int k=0;k<32;k++)if(transit[k].valid&&(response_slot<0||
          (response_order_mode==1?transit[k].request.token<transit[response_slot].request.token:
                                  transit[k].request.token>transit[response_slot].request.token)))response_slot=k;
        if(response_slot>=0&&transit[response_slot].due>cycle)response_slot=-1;
      end
    end
    if(response_slot>=0)begin
      if(response_order_mode!=0)begin
        for(int k=0;k<32;k++)if(transit[k].valid)begin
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
    #1;sample_fetch=fetch_valid&&fetch_ready;sample_request=fetch_req;sample_accept=dispatch_valid&dispatch_ready;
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
      for(int b=0;b<8;b++)transit[transport_slot].payload[b*8+:8]=memory_bytes[int'(((sample_request.address&~64'd7)-BASE+64'(b))%8192)];transit[transport_slot].due=cycle+response_delay+int'(rng[6:4]);coalescing_checks++;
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
    rst_n=0;irq_pending=0;wake=0;sleeping=0;prediction=1;prefetch=1;pressure=0;irq_cause=0;redirect=0;invalidate=0;inclusive=1;recover_token=0;redirect_pc=BASE;
    fetch_ready=0;rsp_valid=0;fetch_rsp='0;dispatch_ready=0;commit_valid=0;csr='0;csr.privilege=PRIV_M;csr.mstatus[14:13]=2'b11;issue_ready='1;result_ready='1;
    empty=1;occupancy=0;pending_result='0;sequence_id=1;expected_retire_pc=BASE;manual_target=BASE;rng=32'h1234_5678;
    hold_retirement=0;hold_responses=0;drop_prefetch=0;partial_authorization=0;manual_flush=0;fence_flush=0;block_dispatch=0;
    fetch_ready_override=-1;pf_region_limit=-1;pf_region_count=0;pf_limit_origin=BASE+8192;for(int n=0;n<64;n++)pf_region_seen[n]=0;
    fault_enable=0;fault_address=0;fault_seen=0;check_architecture=1;response_delay=3;retire_delay=12;ready_limit=4;retire_limit=4;
    for(int k=0;k<32;k++)transit[k]='0;
    for(int k=0;k<4;k++)begin retire_view[k]='0;retire_token[k]=0;commit_token[k]=0;allocation[k]='0;pending_retire[k]='0;pending_token[k]=0;end
    for(int p=0;p<FU_COUNT;p++)begin issue[p]='0;result_value[p]='0;end
    for(int j=0;j<8192;j++)begin ftq_live[j]=0;ftq_queued[j]=0;ftq_owned[j]=0;token_live[j]=0;token_committed[j]=0;token_region[j]=0;ftq_epoch[j]=0;override_owned[j]=0;override_old[j]=0;override_new[j]=0;end
    backend.delete();ledger_live=0;last_alloc=0;transport_epoch=0;make_program();repeat(3)@(posedge clk);
  endtask
  // All 16 length patterns, 16 branch-position masks, eight starting
  // halfword offsets and both resolved directions. Each cell executes the
  // real frontend; PC and bytes are checked by the ordinary independent BFMs.
  task automatic layout_matrix;
    int start,position,total_end,required_retire,before_retired,before_checks,cell_checks;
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
              start=offset_value*2;position=start;matrix_taken_pc=~64'b0;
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
              start_pc=BASE+64'(start);manual_target=start_pc;flush_to(start_pc,1);
              expected_retire_pc=start_pc;before_retired=retired;before_checks=positive_checks;
              // Include the first target instruction: a result at the selected
              // control alone would not check repaired target byte delivery.
              required_retire=outcome!=0?outcome+1:4;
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
    $display("CPU12_LAYOUT_MATRIX_PASS cells=%0d checks=%0d",matrix_cells,positive_checks);
  endtask
  task automatic omitted_branch_matrix;
    int before_checks,before_correction,before_order,before_retired,required_retire,budget;
    logic[31:0] branch_encoding;
    for(int kind=0;kind<5;kind++)for(int order_value=1;order_value<=2;order_value++)for(int regions=0;regions<4;regions++)begin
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
    assert(matrix_cells==40)else $fatal(1,"CPU12_OMITTED_INVENTORY");
    $display("CPU12_OMITTED_MATRIX_PASS cells=%0d checks=%0d order_checks=%0d",matrix_cells,positive_checks,response_order_checks);
  endtask
  initial begin : campaign
    int before_retire,held_retired;
    if(!$value$plusargs("NEGATIVE=%s",negative_mode))negative_mode="";
    initialize();
    if($test$plusargs("MATRIX_LAYOUT"))begin layout_matrix();$finish;end
    if($test$plusargs("MATRIX_OMITTED"))begin omitted_branch_matrix();$finish;end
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
