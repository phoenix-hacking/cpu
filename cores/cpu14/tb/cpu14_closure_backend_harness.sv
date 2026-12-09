`timescale 1ns/1ps
// Closure supplement derived from the preserved wave-three independent oracle.
// Backend boundary test: independently evaluate synthetic FU transactions,
// dynamic versions, ordered architectural effects, and physical ownership.
// The synthetic FU oracle is independent of scheduling and operand delivery.
// Producer ingress is recorded separately from actual durable completion;
// only durable outputs may change PRF readiness or permit retirement.
module cpu14_closure_backend_harness #(
  parameter bit PREDICTIVE=0,
  parameter int ENTRIES=16,
  parameter int WIDTH=6,
  parameter int INTEGER_REGS=40,
  parameter int FP_REGS=40
)(cpu14_qualification_if qif);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  logic clk,rst_n=0;
  assign qif.clk=clk;
  assign qif.rst_n=rst_n;
  initial clk=0;
  always #5 clk=~clk;
  logic[WIDTH-1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[WIDTH];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  issue_t issued[FU_COUNT];
  result_t results[FU_COUNT];
  logic commit_ready,flush,redirect_valid,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t retired[WIDTH];
  logic[63:0] retired_token[WIDTH],redirect_token;logic redirect_inclusive;
  cpu11_pkg::live_t live[ENTRIES];
  logic replay_valid=0;logic[63:0] replay_token=0,replay_pc=0;
  allocation_t allocated[WIDTH];
  backend_debug_t debug_state;
  logic[1:0] delivery_mode,read_port_limit,write_port_limit,remote_port_limit;
  logic steering,writeback_enable;logic[7:0] local_latency,remote_latency;
  result_t durable_results[2];logic[1:0] durable_accept;
  cpu14_completion_pkg::completion_debug_t completion_state;
  cpu14_scalable_pkg::fabric_debug_t fabric_state;
  cpu14_scalable_pkg::route_event_t launch_events[ENTRIES][3],arrival_events[ENTRIES][3],cancel_events[ENTRIES][3];
  cpu14_scalable_pkg::fabric_wait_event_t wait_events[ENTRIES][3];
  cpu14_scalable_pkg::fabric_write_event_t write_events[2];
  logic[WIDTH-1:0] allocation_cluster;logic[FU_COUNT-1:0] issue_cluster;
  longint unsigned ingress_count,writeback_holds,writeback_reset_cases,writeback_cancel_cases,route_reset_cases,route_cancel_cases;
  longint unsigned placement_checks,locality_choices,balanced_choices;
  result_t prior_offers[2];logic[1:0] prior_held;
  longint unsigned held_offer_checks;
  logic[63:0] fabric_checks;
  logic[15:0] tracked_routes;logic[1:0] replica_reads;
  longint unsigned epoch_ingress,epoch_durable,epoch_discarded,epoch_backpressure,epoch_cycles;
  longint unsigned fabric_reads,fabric_routes,fabric_cancellations,fabric_writes,fabric_replicas;
  int mode_arg=2,steering_arg=0,read_ports_arg=1,write_ports_arg=1,local_latency_arg=2,remote_latency_arg=4,remote_ports_arg=1;
  cpu14_qualification_pkg::prediction_event_t predictions[ENTRIES][3],prediction_cancels[ENTRIES][3];
  cpu14_qualification_pkg::prediction_debug_t prediction_state;
  bit early_data[longint unsigned];
  bit early_mutated=0;
  longint unsigned issue_edge[longint unsigned];
  longint unsigned prediction_reservations,prediction_fulfilled,prediction_cancelled;
  cpu14_qualified_backend #(.ENTRIES(ENTRIES),.WIDTH(WIDTH),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(PREDICTIVE),.prediction_o(predictions),.prediction_cancel_o(prediction_cancels),.prediction_debug_o(prediction_state),.mode_i(delivery_mode),.steering_i(steering),.writeback_enable_i(writeback_enable),
    .read_port_limit_i(read_port_limit),.write_port_limit_i(write_port_limit),.remote_port_limit_i(remote_port_limit),
    .local_latency_i(local_latency),.remote_latency_i(remote_latency),
    .durable_result_o(durable_results),.durable_accept_o(durable_accept),.completion_debug_o(completion_state),
    .launch_event_o(launch_events),.arrival_event_o(arrival_events),.cancel_event_o(cancel_events),
    .wait_event_o(wait_events),.write_event_o(write_events),.fabric_debug_o(fabric_state),
    .allocation_cluster_o(allocation_cluster),.issue_cluster_o(issue_cluster),.fusion_enable_i(1'b0),.single_step_i(1'b0),.fusion_issue_o(),.fusion_issue_ready_i(1'b0),.fusion_result_i('{default:'0}),.fusion_result_ready_o(),.fusion_debug_o(),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issued),.result_i(results),.result_ready_o(result_ready),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire_o(retired),.retire_token_o(retired_token),
    .memory_issue_i(1'b0),.memory_token_i(64'b0),.memory_result_i('0),.memory_result_ready_o(),
    .replay_valid_i(replay_valid),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o(live),
    .redirect_token_o(redirect_token),.redirect_inclusive_o(redirect_inclusive),
    .redirect_valid_o(redirect_valid),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocated),.debug_o(debug_state));

  cpu14_qualification_fabric_monitor #(.ENTRIES(ENTRIES),.REGS(INTEGER_REGS),.BANKS(4)) fabric_monitor(
    .clk_i(clk),.rst_ni(rst_n),.producer_i(issued),.producer_ready_i(issue_ready),.producer_result_i(results),
    .prediction_i(predictions),.prediction_cancel_i(prediction_cancels),.prediction_debug_i(prediction_state),
    .mode_i(delivery_mode),.read_port_limit_i(read_port_limit),.remote_port_limit_i(remote_port_limit),
    .local_latency_i(local_latency),.remote_latency_i(remote_latency),.flush_i(flush),
    .recover_i(redirect_valid),.recover_inclusive_i(redirect_inclusive),.recover_token_i(redirect_token),.live_i(live),
    .launch_i(launch_events),.arrival_i(arrival_events),.cancel_i(cancel_events),.wait_i(wait_events),
    .write_i(write_events),.debug_i(fabric_state),.checks_o(fabric_checks),.pending_o(tracked_routes),.replica_reads_o(replica_reads));

  typedef struct packed {
    logic alive,issued,ingressed,completed,retired,cluster;
    logic[2:0] source_home;
    logic[63:0] token;
    uop_t uop;
    logic[2:0][63:0] operands,sources;
    logic[2:0][7:0] physical_sources;
    logic writes;
    logic[7:0] physical,stale;
    result_t expected;
  } record_t;
  typedef struct packed {logic valid;int unsigned remaining;result_t response;} job_t;
  record_t ledger[longint unsigned];
  longint unsigned active[$];
  job_t jobs[FU_COUNT];
  logic[63:0] committed_x[32],committed_f[32],speculative_x[32],speculative_f[32];
  int unsigned committed_px[32],committed_pf[32],speculative_px[32],speculative_pf[32];
  bit committed_hx[32],committed_hf[32],speculative_hx[32],speculative_hf[32];
  logic[63:0] last_token,expected_order,next_pc=64'h80000000;
  int unsigned random_state=1,seed=1;
  int unsigned serial_number=1;
  longint unsigned checks,cycles,allocations,issue_count,completion_count,retire_count,trap_count;
  longint unsigned branch_recoveries,killed,stale_responses,dual_dispatch,dual_retire;
  longint unsigned integer_allocations,fp_allocations,integer_exhaustion,fp_exhaustion;
  longint unsigned held_requests,result_conflicts,serial_issues,resets,old_source_uses;
  longint unsigned snapshot_reuse_cases,late_reuse_cases,nested_recoveries,queue_full_cases,last_recovery_token;
  logic[11:0] scenarios;
  logic[WIDTH-1:0] last_accept;
  logic[WIDTH:0] accepted_prefixes;logic[WIDTH-1:0] fault_lanes;
  longint unsigned wide_dispatch,wide_retire,inclusive_replays,replay_descendants,priority_cases;
  logic[FU_COUNT-1:0] eligible_mask;
  bit random_timing=1,force_commit_stall=0,force_issue_stall=0;
  bit mutate_lifetime,mutate_recovery,mutate_busy,mutation_fired;
  bit observed_redirect;

  function automatic int unsigned random_word();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return random_state;
  endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);
  endtask
  // The FU boundary is intentionally tested with distinguishable opaque data.
  // Its arithmetic formula is independent of all processor execution helpers.
  function automatic result_t evaluate(input uop_t u,input logic[2:0][63:0] operands,input logic[63:0] token);
    result_t r;
    logic[63:0] immediate;
    r='0;r.valid=1;r.token=token;r.next_pc=u.pc+64'(u.length);
    immediate={{52{u.insn[31]}},u.insn[31:20]};
    r.value=operands[0]*3+operands[1]*5+operands[2]*7+immediate;
    if(u.kind==OP_FP)r.flags=5'(u.insn[24:20]);
    if(u.kind==OP_CONTROL&&u.insn[31])r.next_pc=u.pc+64;
    if(u.kind==OP_SERIAL)begin
      r.serial_flush=u.serializing;
      if(!u.serializing)begin
        r.mem_valid=1;r.mem_write=u.insn[20];r.mem_addr=64'h1000+(operands[0]&64'hff8);
        r.mem_mask=8'hff;r.mem_wdata=operands[1];
        r.mem_rdata=r.mem_write?0:(64'hda7a_a55a_3456_7890^r.mem_addr);
        r.value=r.mem_rdata;
      end
    end
    if(u.kind==OP_FP&&u.insn[28])begin
      r.fault=1;r.cause=2;r.tval={32'b0,u.raw};r.next_pc=u.pc;r.value=0;r.flags=0;
    end
    if(u.fault)begin
      r.fault=1;r.interrupt_taken=u.interrupt_taken;r.cause=u.cause;r.tval=u.tval;r.next_pc=u.pc;
      r.value=0;r.flags=0;r.mem_valid=0;r.mem_write=0;r.mem_mask=0;
    end
    return r;
  endfunction
  function automatic uop_t operation(input op_kind_t kind,input int destination,input bit fp_destination,
      input int source0,input bit fp_source0,input int source1,input bit fp_source1,
      input int source2,input bit fp_source2,input int immediate=1);
    uop_t u;
    u='0;u.pc=next_pc;next_pc+=4;u.predicted_pc=u.pc+4;u.length=4;u.privilege=PRIV_M;
    u.kind=kind;u.raw=32'h13|((32'(immediate)&32'hfff)<<20)|(32'(destination&31)<<7);
    u.insn=u.raw;u.destination=5'(destination);u.destination_valid=destination>=0;u.destination_fp=fp_destination;
    u.source_used[0]=source0>=0;u.source_used[1]=source1>=0;u.source_used[2]=source2>=0;
    u.source_reg[0]=5'(source0);u.source_reg[1]=5'(source1);u.source_reg[2]=5'(source2);
    u.source_fp={fp_source2,fp_source1,fp_source0};u.fp_dirty=kind==OP_FP;
    serial_number++;
    return u;
  endfunction
  task automatic reconstruct_speculation();
    for(int a=0;a<32;a++)begin
      speculative_x[a]=committed_x[a];speculative_f[a]=committed_f[a];
      speculative_px[a]=committed_px[a];speculative_pf[a]=committed_pf[a];
      speculative_hx[a]=committed_hx[a];speculative_hf[a]=committed_hf[a];
    end
    foreach(active[i])if(ledger[active[i]].writes)begin
      if(ledger[active[i]].uop.destination_fp)begin
        speculative_f[ledger[active[i]].uop.destination]=ledger[active[i]].expected.value;
        speculative_pf[ledger[active[i]].uop.destination]=int'(ledger[active[i]].physical);
        speculative_hf[ledger[active[i]].uop.destination]=ledger[active[i]].cluster;
      end else begin
        speculative_x[ledger[active[i]].uop.destination]=ledger[active[i]].expected.value;
        speculative_px[ledger[active[i]].uop.destination]=int'(ledger[active[i]].physical);
        speculative_hx[ledger[active[i]].uop.destination]=ledger[active[i]].cluster;
      end
    end
    speculative_x[0]=0;speculative_px[0]=0;speculative_hx[0]=0;
  endtask
  task automatic discard_younger(input logic[63:0] surviving_token);
    longint unsigned discarded;
    while(active.size()!=0&&active[active.size()-1]>surviving_token)begin
      discarded=active.pop_back();
      if(ledger[discarded].ingressed&&!ledger[discarded].completed)begin epoch_discarded++;ledger[discarded].ingressed=0;end
      ledger[discarded].alive=0;killed++;
    end
    reconstruct_speculation();
  endtask
  task automatic check_architecture_and_ownership();
    bit expected_free_x[INTEGER_REGS],expected_free_f[FP_REGS];
    bit actual_free,actual_busy;
    int free_x,free_f;
    for(int p=0;p<INTEGER_REGS;p++)expected_free_x[p]=1;
    for(int p=0;p<FP_REGS;p++)expected_free_f[p]=1;
    for(int a=0;a<32;a++)begin
      require(x[a]===committed_x[a],"CPU14_W3_BACKEND_ARCH_VALUE",$sformatf("x%0d actual=%h expected=%h",a,x[a],committed_x[a]));
      require(f[a]===committed_f[a],"CPU14_W3_BACKEND_ARCH_VALUE",$sformatf("f%0d actual=%h expected=%h",a,f[a],committed_f[a]));
      require(int'(dut.integer_commit_q[a])==committed_px[a]&&int'(dut.fp_commit_q[a])==committed_pf[a],"CPU14_W3_BACKEND_COMMIT_MAP","committed identities");
      require(int'(dut.integer_map_q[a])==speculative_px[a]&&int'(dut.fp_map_q[a])==speculative_pf[a],"CPU14_W3_BACKEND_SPEC_MAP","newest surviving identities");
      expected_free_x[committed_px[a]]=0;expected_free_f[committed_pf[a]]=0;
    end
    foreach(active[i])if(ledger[active[i]].writes)begin
      if(ledger[active[i]].uop.destination_fp)begin
        require(expected_free_f[int'(ledger[active[i]].physical)],"CPU14_W3_BACKEND_DUPLICATE_PHYSICAL","FP allocation aliases another protected version");
        expected_free_f[int'(ledger[active[i]].physical)]=0;
        require(dut.fp_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU14_W3_BACKEND_OWNER","FP generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.fp_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU14_W3_BACKEND_PRF_VALUE","FP durable data");
      end else begin
        require(expected_free_x[int'(ledger[active[i]].physical)],"CPU14_W3_BACKEND_DUPLICATE_PHYSICAL","integer allocation aliases another protected version");
        expected_free_x[int'(ledger[active[i]].physical)]=0;
        require(dut.integer_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU14_W3_BACKEND_OWNER","integer generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.integer_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU14_W3_BACKEND_PRF_VALUE","integer durable data");
      end
    end
    foreach(active[i])if(ledger[active[i]].writes&&!ledger[active[i]].expected.fault)begin
      actual_busy=ledger[active[i]].uop.destination_fp?dut.fp_busy_q[int'(ledger[active[i]].physical)]:dut.integer_busy_q[int'(ledger[active[i]].physical)];
      if(mutate_busy&&!mutation_fired&&ledger[active[i]].ingressed&&!ledger[active[i]].completed)begin
        actual_busy=0;mutation_fired=1;$display("CPU14_W3_BUSY_MUTATION_APPLIED token=%0d",active[i]);
      end
      require(actual_busy==!ledger[active[i]].completed,"CPU14_W3_BACKEND_EARLY_BUSY_CLEAR","busy state differs from independently accepted durable completion");
    end
    free_x=0;free_f=0;
    for(int p=0;p<INTEGER_REGS;p++)begin
      actual_free=dut.integer_free_q[p];
      if(mutate_recovery&&!mutation_fired&&observed_redirect&&expected_free_x[p])begin
        actual_free=0;mutation_fired=1;
        require(actual_free==expected_free_x[p],"CPU14_W3_BACKEND_RECOVERY_LEAK","injected free-list snapshot leak");
      end
      require(actual_free==expected_free_x[p],"CPU14_W3_BACKEND_LIFETIME","integer free/owned partition");
      if(expected_free_x[p])free_x++;
    end
    for(int p=0;p<FP_REGS;p++)begin
      require(dut.fp_free_q[p]==expected_free_f[p],"CPU14_W3_BACKEND_LIFETIME","FP free/owned partition");
      if(expected_free_f[p])free_f++;
    end
    foreach(active[i])for(int s=0;s<3;s++)if(ledger[active[i]].uop.source_used[s])begin
      if(ledger[active[i]].uop.source_fp[s])actual_free=dut.fp_free_q[int'(ledger[active[i]].physical_sources[s])];
      else actual_free=dut.integer_free_q[int'(ledger[active[i]].physical_sources[s])];
      if(mutate_lifetime&&!mutation_fired&&ledger[active[i]].sources[s]!=0&&
         ledger[active[i]].physical_sources[s]!=(ledger[active[i]].uop.source_fp[s]?
         8'(speculative_pf[ledger[active[i]].uop.source_reg[s]]):8'(speculative_px[ledger[active[i]].uop.source_reg[s]])))begin
        actual_free=1;mutation_fired=1;
      end
      require(!actual_free,"CPU14_W3_BACKEND_LIFETIME","a noncurrent source remains protected for its consumer");
    end
    require(int'(debug_state.occupancy)==int'(active.size())&&empty==(active.size()==0),"CPU14_W3_BACKEND_OCCUPANCY","live instruction accounting");
    require(int'(debug_state.free_integer)==int'(free_x)&&int'(debug_state.free_fp)==int'(free_f),"CPU14_W3_BACKEND_CONSERVATION","free count");
    if(free_x==0)integer_exhaustion++;
    if(free_f==0)fp_exhaustion++;
  endtask

  task automatic commit_event(input retire_t event_record);
    longint unsigned token;
    record_t r;
    if(!event_record.valid)return;
    require(commit_ready&&!flush,"CPU14_W3_BACKEND_COMMIT_GATE","retirement under backpressure/flush");
    require(active.size()>0,"CPU14_W3_BACKEND_RETIRE_PREFIX","retirement without owner");
    token=active.pop_front();r=ledger[token];
    require(r.completed,"CPU14_W3_BACKEND_RETIRE_READY","oldest instruction is not complete");
    require(event_record.pc==r.uop.pc&&event_record.insn==r.uop.raw&&event_record.order==expected_order,"CPU14_W3_BACKEND_RETIRE_IDENTITY","age, PC and instruction");
    require(event_record.trap==r.expected.fault&&event_record.interrupt_taken==r.expected.interrupt_taken,"CPU14_W3_BACKEND_TRAP","trap classification");
    require(event_record.next_pc==r.expected.next_pc,"CPU14_W3_BACKEND_NEXT_PC","successor mismatch");
    if(r.expected.fault)begin
      require(!event_record.rd_write&&!event_record.fp_write&&!event_record.mem_valid&&event_record.fflags==0,"CPU14_W3_BACKEND_PRECISE_FAULT","faulting effects");
      require(event_record.cause==r.expected.cause&&event_record.tval==r.expected.tval,"CPU14_W3_BACKEND_PRECISE_FAULT","fault identity");
      trap_count++;
    end else begin
      require(event_record.rd_write==(r.writes&&!r.uop.destination_fp)&&event_record.fp_write==(r.writes&&r.uop.destination_fp),"CPU14_W3_BACKEND_DESTINATION","destination enable");
      if(r.writes)begin
        if(r.uop.destination_fp)begin
          require(event_record.fd_data==r.expected.value&&event_record.fd==r.uop.destination,"CPU14_W3_BACKEND_RETIRE_VALUE","FP value");
          committed_f[r.uop.destination]=r.expected.value;committed_pf[r.uop.destination]=int'(r.physical);
          committed_hf[r.uop.destination]=r.cluster;
        end else begin
          require(event_record.rd_data==r.expected.value&&event_record.rd==r.uop.destination,"CPU14_W3_BACKEND_RETIRE_VALUE","integer value");
          committed_x[r.uop.destination]=r.expected.value;committed_px[r.uop.destination]=int'(r.physical);
          committed_hx[r.uop.destination]=r.cluster;
        end
      end
      require(event_record.fflags==r.expected.flags,"CPU14_W3_BACKEND_FP_FLAGS","precise accrued flags");
      require(event_record.mem_valid==r.expected.mem_valid&&event_record.mem_write==r.expected.mem_write,"CPU14_W3_BACKEND_MEMORY","memory operation");
      if(r.expected.mem_valid)require(event_record.mem_addr==r.expected.mem_addr&&event_record.mem_rdata==r.expected.mem_rdata&&event_record.mem_wdata==r.expected.mem_wdata&&event_record.mem_mask==r.expected.mem_mask,"CPU14_W3_BACKEND_MEMORY","memory identity/value");
    end
    ledger[token].alive=0;ledger[token].retired=1;expected_order++;retire_count++;
  endtask

  task automatic perform_tick();
    retire_t observed[WIDTH];
    allocation_t observations[WIDTH];
    issue_t requests[FU_COUNT];
    result_t responses[FU_COUNT],durable_observed[2];
    logic[1:0] accepted_durable,staged_before;
    logic[FU_COUNT-1:0] accepted_issue,accepted_result;
    bit redirect_expected,flush_from_retirement;
    logic[63:0] expected_redirect,branch;
    record_t r;
    longint unsigned t;
    int response_count,durable_count,latency,cluster_load[2],queued_results;
    bit expected_cluster,producer_blocked;
    @(negedge clk);
    commit_ready=!force_commit_stall&&(!random_timing||random_word()%5!=0);
    producer_blocked=0;
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=eligible_mask[p]&&!jobs[p].valid&&!force_issue_stall&&(!random_timing||random_word()%4!=0);
      results[p]='0;
      if(jobs[p].valid&&jobs[p].remaining==0)results[p]=jobs[p].response;
    end
    #1;
    for(int lane=0;lane<WIDTH;lane++)observed[lane]=retired[lane];observed_redirect=redirect_valid;
    for(int lane=0;lane<WIDTH;lane++)observations[lane]=allocated[lane];
    for(int p=0;p<FU_COUNT;p++)begin
      requests[p]=issued[p];responses[p]=results[p];
      accepted_issue[p]=issued[p].valid&&issue_ready[p];accepted_result[p]=results[p].valid&&result_ready[p];
      if(issued[p].valid&&!issue_ready[p])held_requests++;
      if(results[p].valid&&!result_ready[p])producer_blocked=1;
    end
    for(int p=0;p<2;p++)begin
      durable_observed[p]=durable_results[p];accepted_durable[p]=durable_results[p].valid&&durable_accept[p];
      staged_before[p]=0;
      if(ledger.exists(durable_results[p].token))staged_before[p]=ledger[durable_results[p].token].ingressed;
    end
    for(int p=0;p<2;p++)begin
      if(prior_held[p]&&ledger.exists(prior_offers[p].token)&&ledger[prior_offers[p].token].alive&&!flush&&
          !(observed_redirect&&(prior_offers[p].token>redirect_token||(redirect_inclusive&&prior_offers[p].token==redirect_token))))begin
        require(durable_observed[p]===prior_offers[p],"CPU14_W3_BACKEND_HELD_RESULT","retained completion metadata changed under backpressure");
        held_offer_checks++;
      end
      prior_offers[p]=durable_observed[p];prior_held[p]=durable_observed[p].valid&&!accepted_durable[p];
    end
    qif.mode=int'(delivery_mode);qif.policy=int'(steering);qif.read_ports=int'(read_port_limit);qif.write_ports=int'(write_port_limit);
    qif.flush=flush;qif.recover=observed_redirect;qif.inclusive=redirect_inclusive;qif.cutoff=redirect_token;
    qif.writeback_enable=writeback_enable;qif.commit_ready=commit_ready;
    for(int p=0;p<FU_COUNT;p++)begin qif.issues[p]=requests[p];qif.results[p]=responses[p];end
    qif.issue_accept=accepted_issue;qif.result_accept=accepted_result;qif.durable_accept=accepted_durable;
    for(int p=0;p<2;p++)begin qif.durable[p]=durable_observed[p];qif.writes[p]=write_events[p];end
    for(int l=0;l<WIDTH;l++)begin qif.allocations[l]=observations[l];qif.retired[l]=observed[l];qif.retire_token[l]=retired_token[l];end
    for(int e=0;e<ENTRIES;e++)for(int src=0;src<3;src++)begin
      qif.launches[e][src]=launch_events[e][src];qif.arrivals[e][src]=arrival_events[e][src];qif.cancellations[e][src]=cancel_events[e][src];
      qif.waits[e][src]=wait_events[e][src];
    end
    last_accept=dispatch_valid&dispatch_ready;
    for(int lane=1;lane<WIDTH;lane++)require(!last_accept[lane]||last_accept[lane-1],"CPU14_W3_BACKEND_DISPATCH_PREFIX","later accepted lane without prefix");
    if(last_accept[1:0]==3)dual_dispatch++;
    accepted_prefixes[$countones(last_accept)]=1;
    if(WIDTH>2&&(&last_accept))wide_dispatch++;
    if(observed[1].valid)begin require(observed[0].valid,"CPU14_W3_BACKEND_RETIRE_PREFIX","lane 1 alone");dual_retire++;end
    redirect_expected=0;expected_redirect=0;flush_from_retirement=0;branch=0;
    if(replay_valid&&ledger.exists(replay_token)&&ledger[replay_token].alive&&!flush)begin
      require(!observed[0].valid,"CPU14_W3_BACKEND_REPLAY_RETIRE","replaying load cannot retire on recovery edge");
      redirect_expected=1;expected_redirect=replay_pc;inclusive_replays++;
      foreach(active[i])if(active[i]>=replay_token&&ledger[active[i]].completed)replay_descendants++;
      discard_younger(replay_token-1);
    end
    if(flush)begin
      require(!observed[0].valid&&!observed[1].valid&&last_accept==0,"CPU14_W3_BACKEND_EXTERNAL_FLUSH","architectural effect under explicit flush");
      discard_younger(0);
    end else begin
      if(observed[0].valid&&active.size()!=0)begin
        r=ledger[active[0]];
        if(r.expected.fault||r.expected.serial_flush)begin
          flush_from_retirement=1;redirect_expected=1;expected_redirect=r.expected.next_pc;
        end
      end
      for(int lane=0;lane<WIDTH;lane++)begin
        if(lane>0)require(!observed[lane].valid||observed[lane-1].valid,"CPU14_W3_BACKEND_RETIRE_PREFIX","wide prefix");
        if(observed[lane].valid)require(retired_token[lane]==active[0],"CPU14_W3_BACKEND_RETIRE_TOKEN","exact dynamic retirement identity");
        commit_event(observed[lane]);
      end
      if(WIDTH>2&&observed[WIDTH-1].valid)wide_retire++;
      if(flush_from_retirement)discard_younger(0);
    end
    // Actual on-time nonfaulting ALU data may be captured before the durable
    // edge. This independent ledger never treats a promise as a value.
    if(PREDICTIVE)for(int p=0;p<2;p++)if(responses[p].valid)begin
      t=responses[p].token;
      if(ledger.exists(t)&&ledger[t].alive&&ledger[t].issued&&issue_edge.exists(t)&&cycles==issue_edge[t]+1)begin
        if($test$plusargs("MUTATE_EARLY_DATA")&&!early_mutated)begin responses[p].value^=1;early_mutated=1;end
        require(responses[p]===ledger[t].expected,"CPU14_CLOSURE_EARLY_VALUE","early data differs from independent producer arithmetic");
        if(!responses[p].fault)early_data[t]=1;
      end
    end
    response_count=0;durable_count=0;
    // A producer handshake only enters staged completion. Its value remains
    // unavailable to consumers until the independently observed durable edge.
    for(int p=0;p<FU_COUNT;p++)if(accepted_result[p])begin
      response_count++;epoch_ingress++;t=responses[p].token;
      if(ledger.exists(t)&&ledger[t].alive&&ledger[t].issued&&!ledger[t].completed&&!ledger[t].ingressed)begin
        require(responses[p]===ledger[t].expected,"CPU14_W3_BACKEND_UNIT_RESPONSE","response generated from independently checked operands");
        ledger[t].ingressed=1;ingress_count++;
      end else begin
        stale_responses++;epoch_discarded++;
        if(ledger.exists(t)&&ledger[t].writes)begin
          if(ledger[t].uop.destination_fp)begin
            if(dut.fp_owner_q[int'(ledger[t].physical)]!=0&&dut.fp_owner_q[int'(ledger[t].physical)]!=t)late_reuse_cases++;
          end else if(dut.integer_owner_q[int'(ledger[t].physical)]!=0&&dut.integer_owner_q[int'(ledger[t].physical)]!=t)late_reuse_cases++;
        end
      end
      jobs[p].valid=0;
    end
    for(int p=0;p<2;p++)if(accepted_durable[p])begin
      durable_count++;t=durable_observed[p].token;
      require(ledger.exists(t)&&ledger[t].alive&&ledger[t].issued&&staged_before[p]&&!ledger[t].completed,
              "CPU14_W3_BACKEND_DURABLE_OWNER","durable output has no live independently staged producer");
      require(durable_observed[p]===ledger[t].expected,"CPU14_W3_BACKEND_DURABLE_VALUE","queued metadata/value changed before durable acceptance");
      ledger[t].completed=1;completion_count++;epoch_durable++;
      if(ledger[t].uop.kind==OP_CONTROL&&!durable_observed[p].fault&&durable_observed[p].next_pc!=ledger[t].uop.predicted_pc)begin
        require(!redirect_expected||(replay_valid&&t<replay_token),"CPU14_W3_BACKEND_REDIRECT_PRIORITY","younger result survived head recovery");
        redirect_expected=1;expected_redirect=durable_observed[p].next_pc;branch=t;branch_recoveries++;
        if(last_recovery_token!=0&&t<last_recovery_token&&ledger.exists(last_recovery_token)&&ledger[last_recovery_token].alive)nested_recoveries++;
        last_recovery_token=t;discard_younger(t);
      end
    end
    require(durable_count<=int'(write_port_limit),"CPU14_W3_BACKEND_RESULT_PORT","durable acceptance exceeded configured completion ports");
    if(!writeback_enable)begin
      require(durable_count==0,"CPU14_W3_BACKEND_WRITEBACK_GATE","completion while drain is held");
      if(completion_state.occupancy!=0)writeback_holds++;
    end
    if(producer_blocked)epoch_backpressure++;
    if($countones({results[0].valid,results[1].valid,results[2].valid,results[3].valid,results[4].valid})>1)result_conflicts++;
    require(observed_redirect==redirect_expected,"CPU14_W3_BACKEND_RECOVERY","redirect presence");
    if(redirect_expected)begin
      require(redirect_pc==expected_redirect&&last_accept==0,"CPU14_W3_BACKEND_RECOVERY","redirect destination/dispatch gate");
      next_pc=expected_redirect;
    end
    for(int p=0;p<FU_COUNT;p++)begin
      if(jobs[p].valid&&jobs[p].remaining!=0)jobs[p].remaining--;
      if(accepted_issue[p])begin
        t=requests[p].token;
        require(ledger.exists(t)&&ledger[t].alive&&!ledger[t].issued,"CPU14_W3_BACKEND_ISSUE_OWNER","unknown/killed/duplicate operation");
        r=ledger[t];require(requests[p].uop==r.uop,"CPU14_W3_BACKEND_ISSUE_IDENTITY","uop changed while waiting");
        require(requests[p].source_token==r.sources,"CPU14_W3_BACKEND_SOURCE_VERSION","wrong dynamic producer identity");
        require(requests[p].operand==r.operands,"CPU14_W3_BACKEND_SOURCE_VALUE","stale or overwritten captured version");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          if(r.sources[s]!=0)require(ledger[r.sources[s]].completed||(PREDICTIVE&&early_data.exists(r.sources[s])&&early_data[r.sources[s]]),"CPU14_W3_BACKEND_DATA_READY","consumer before durable writeback");
          if(r.physical_sources[s]!=(r.uop.source_fp[s]?8'(speculative_pf[r.uop.source_reg[s]]):8'(speculative_px[r.uop.source_reg[s]])))old_source_uses++;
        end
        if(p==FU_SERIAL)begin require(active.size()!=0&&active[0]==t,"CPU14_W3_BACKEND_SERIAL_ORDER","memory/device effect before oldest boundary");serial_issues++;end
        if(p==FU_ALU0||p==FU_ALU1)require(r.uop.kind==OP_ALU||r.uop.kind==OP_CONTROL,"CPU14_W3_BACKEND_FU_CLASS","ALU selection");
        if(p==FU_MDU)require(r.uop.kind==OP_MDU,"CPU14_W3_BACKEND_FU_CLASS","MDU selection");
        if(p==FU_FP)require(r.uop.kind==OP_FP,"CPU14_W3_BACKEND_FU_CLASS","FP selection");
        require(issue_cluster[p]==(delivery_mode==2&&(p==FU_ALU1||p==FU_FP)),"CPU14_W3_BACKEND_PORT_CLUSTER","static execution port cluster");
        require(issue_cluster[p]==r.cluster,"CPU14_W3_BACKEND_PORT_MATCH","operation issued through a different cluster");
        ledger[t].issued=1;issue_edge[t]=cycles;issue_count++;
        require(!jobs[p].valid,"CPU14_W3_BACKEND_UNIT_OWNERSHIP","unit overwritten");
        latency=p==FU_MDU?24:(p==FU_FP?7:(p==FU_SERIAL?13:1));
        if(random_timing)latency+=int'(random_word()%7);
        // Directed high-immediate operations retain their unit substantially
        // longer, including beyond an early branch squash and physical reuse.
        if(r.uop.insn[29]&&p!=FU_SERIAL)latency+=45;
        if(PREDICTIVE&&(p==FU_ALU0||p==FU_ALU1))latency=0;
        jobs[p].valid=1;jobs[p].remaining=32'(latency);
        jobs[p].response=evaluate(r.uop,requests[p].operand,t);
      end
    end
    reconstruct_speculation();
    for(int lane=0;lane<WIDTH;lane++)begin
      require(observations[lane].valid==last_accept[lane],"CPU14_W3_BACKEND_ALLOCATION_EVENT","accepted prefix observation");
      if(observations[lane].valid)begin
        r='0;r.alive=1;r.token=observations[lane].token;r.uop=dispatch[lane];
        require(r.token!=0&&r.token>last_token&&!ledger.exists(r.token),"CPU14_W3_BACKEND_TOKEN_IDENTITY","token reuse");last_token=r.token;
        require(observations[lane].uop==r.uop,"CPU14_W3_BACKEND_ALLOCATION_IDENTITY","decoded instruction changed");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          r.operands[s]=r.uop.source_fp[s]?speculative_f[r.uop.source_reg[s]]:speculative_x[r.uop.source_reg[s]];
          r.physical_sources[s]=8'(r.uop.source_fp[s]?speculative_pf[r.uop.source_reg[s]]:speculative_px[r.uop.source_reg[s]]);
          r.source_home[s]=r.uop.source_fp[s]?speculative_hf[r.uop.source_reg[s]]:speculative_hx[r.uop.source_reg[s]];
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.source_fp[s]&&
            ledger[active[i]].uop.destination==r.uop.source_reg[s])r.sources[s]=active[i];
        end
        require(observations[lane].source_token==r.sources,"CPU14_W3_BACKEND_RENAME_SOURCE","youngest older producer in accepted prefix");
        expected_cluster=0;
        if(delivery_mode==2)begin
          if(r.uop.kind inside {OP_ALU,OP_CONTROL}||cpu11_pkg::ordinary_memory(r.uop))begin
            cluster_load[0]=0;cluster_load[1]=0;
            foreach(active[i])if(!ledger[active[i]].issued&&!ledger[active[i]].completed)cluster_load[int'(ledger[active[i]].cluster)]++;
            expected_cluster=cluster_load[0]==cluster_load[1]?r.token[0]:(cluster_load[1]<cluster_load[0]);
            if(steering&&r.uop.source_used[0]&&(r.uop.source_fp[0]||r.uop.source_reg[0]!=0))begin
              expected_cluster=r.source_home[0];locality_choices++;
            end else balanced_choices++;
          end else if(r.uop.kind==OP_FP)expected_cluster=1;
        end
        require(allocation_cluster[lane]==expected_cluster,"CPU14_W3_BACKEND_STEERING","independent eligible-queue balance or source-producer locality");
        r.cluster=allocation_cluster[lane];placement_checks++;
        r.writes=r.uop.destination_valid&&(r.uop.destination_fp||r.uop.destination!=0);
        r.physical=observations[lane].physical_destination;r.stale=observations[lane].stale_destination;
        if(r.writes)begin
          require(int'(r.stale)==(r.uop.destination_fp?speculative_pf[r.uop.destination]:speculative_px[r.uop.destination]),"CPU14_W3_BACKEND_STALE_DESTINATION","wrong displaced version");
          require(r.uop.destination_fp?int'(r.physical)<FP_REGS:(r.physical!=0&&int'(r.physical)<INTEGER_REGS),"CPU14_W3_BACKEND_ALLOCATION_RANGE","physical destination");
          for(int a=0;a<32;a++)require(int'(r.physical)!=(r.uop.destination_fp?committed_pf[a]:committed_px[a]),"CPU14_W3_BACKEND_PREMATURE_RELEASE","allocated committed value");
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.destination_fp)
            require(r.physical!=ledger[active[i]].physical,"CPU14_W3_BACKEND_PREMATURE_RELEASE","allocated pending producer");
          if(r.uop.destination_fp)fp_allocations++;else integer_allocations++;
        end
        r.expected=evaluate(r.uop,r.operands,r.token);r.completed=r.uop.fault;
        ledger[r.token]=r;active.push_back(r.token);allocations++;reconstruct_speculation();
      end
    end
    @(posedge clk);cycles++;epoch_cycles++;
    #1;check_architecture_and_ownership();
    queued_results=0;
    foreach(active[i])if(ledger[active[i]].ingressed&&!ledger[active[i]].completed)queued_results++;
    require(completion_state.cycles==epoch_cycles&&completion_state.ingress==epoch_ingress&&completion_state.durable==epoch_durable&&
            completion_state.discarded==epoch_discarded&&completion_state.backpressure==epoch_backpressure&&completion_state.occupancy==16'(queued_results),
            "CPU14_W3_COMPLETION_COUNTER","staged completion counts and occupancy differ from independent producer/owner ledger");
    qif.sample_id++;
    require(cycles<2000000,"CPU14_W3_BACKEND_TIMEOUT","global simulation bound");
  endtask

  // One clock-step worker prevents elaboration from cloning the entire
  // independent checker at every directed driver callsite.
  mailbox #(bit) step_requests=new(1),step_responses=new(1);
  initial begin : step_worker
    bit command;
    forever begin
      step_requests.get(command);
      perform_tick();
      step_responses.put(command);
    end
  end
  task automatic tick();
    bit acknowledgment;
    step_requests.put(1'b1);
    step_responses.get(acknowledgment);
  endtask

  task automatic send_pair(input uop_t first,input uop_t second,input bit second_valid=1);
    int attempts;
    dispatch[0]=first;dispatch[1]=second;dispatch_valid=second_valid?WIDTH'(3):WIDTH'(1);attempts=0;
    while(dispatch_valid!=0)begin
      tick();attempts++;
      if(last_accept[1])dispatch_valid=0;
      else if(last_accept[0])begin
        if(dispatch_valid[1])begin dispatch[0]=dispatch[1];dispatch[1]='0;dispatch_valid=1;end
        else dispatch_valid=0;
      end
      require(attempts<2000,"CPU14_W3_BACKEND_DISPATCH_TIMEOUT","no eventual allocation");
    end
    dispatch[0]='0;dispatch[1]='0;
  endtask

  task automatic send_bundle(input uop_t bundle[WIDTH],input int count);
    int remaining,consumed,attempts;
    remaining=count;attempts=0;
    for(int lane=0;lane<WIDTH;lane++)begin dispatch[lane]=bundle[lane];dispatch_valid[lane]=lane<count;end
    while(remaining!=0)begin
      tick();consumed=$countones(last_accept);attempts++;
      require(attempts<2000,"CPU14_W3_BACKEND_WIDE_ACCEPT","accepted prefix eventually drains");
      for(int lane=0;lane<WIDTH;lane++)begin
        if(lane+consumed<remaining)dispatch[lane]=dispatch[lane+consumed];else dispatch[lane]='0;
        dispatch_valid[lane]=lane<remaining-consumed;
      end
      remaining-=consumed;
    end
  endtask

  task automatic send_one(input uop_t u);
    send_pair(u,'0,0);
  endtask
  task automatic drain();
    int attempts;
    bit pending;
    attempts=0;dispatch_valid=0;
    do begin
      tick();pending=active.size()!=0;
      for(int p=0;p<FU_COUNT;p++)pending|=jobs[p].valid;
      attempts++;
      require(attempts<3000,"CPU14_W3_BACKEND_DRAIN_TIMEOUT","oldest-ready/fair-service progress");
    end while(pending);
    require(int'(debug_state.free_integer)==INTEGER_REGS-32&&int'(debug_state.free_fp)==FP_REGS-32,"CPU14_W3_BACKEND_DRAIN_CONSERVATION","all speculative allocations returned");
  endtask
  task automatic wait_for_offer(input logic[63:0] token);
    bit offered;
    int attempts;
    require(!writeback_enable,"CPU14_W3_BACKEND_OFFER_FIXTURE","hold completion drain before waiting for a retained offer");
    attempts=0;offered=0;
    while(!offered)begin
      tick();attempts++;
      for(int p=0;p<2;p++)if(durable_results[p].valid&&durable_results[p].token==token)offered=1;
      require(attempts<2000,"CPU14_W3_BACKEND_OFFER_TIMEOUT","producer did not reach its retained completion boundary");
    end
    require(ledger[token].ingressed&&!ledger[token].completed,"CPU14_W3_BACKEND_OFFER_FIXTURE","retained offer is staged but not durable");
  endtask
  task automatic reset_machine();
    @(negedge clk);
    if(resets!=0)begin
      fabric_reads+=fabric_state.prf_reads;fabric_routes+=fabric_state.local_launches+fabric_state.remote_launches;
      fabric_cancellations+=fabric_state.cancellations;fabric_writes+=fabric_state.durable_writes;fabric_replicas+=fabric_state.replica_writes;
    end
    prediction_reservations+=prediction_state.reserved;
    prediction_fulfilled+=prediction_state.fulfilled;prediction_cancelled+=prediction_state.cancelled;
    early_data.delete();issue_edge.delete();
    rst_n=0;qif.reset_id++;dispatch_valid=0;issue_ready=0;commit_ready=0;flush=0;replay_valid=0;
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;results[p]='0;end
    for(int lane=0;lane<WIDTH;lane++)dispatch[lane]='0;
    repeat(2)@(posedge clk);
    #1;ledger.delete();active.delete();last_token=0;expected_order=0;last_recovery_token=0;
    prior_held=0;for(int p=0;p<2;p++)prior_offers[p]='0;
    epoch_ingress=0;epoch_durable=0;epoch_discarded=0;epoch_backpressure=0;epoch_cycles=0;
    for(int a=0;a<32;a++)begin committed_x[a]=0;committed_f[a]=0;committed_px[a]=32'(a);committed_pf[a]=32'(a);committed_hx[a]=0;committed_hf[a]=0;end
    reconstruct_speculation();observed_redirect=0;force_commit_stall=0;force_issue_stall=0;
    writeback_enable=1;rst_n=1;resets++;tick();
  endtask

  task automatic configure();
    void'($value$plusargs("SEED=%d",seed));random_state=seed==0?1:seed;
    mutate_lifetime=$test$plusargs("MUTATE_LIFETIME");mutate_recovery=$test$plusargs("MUTATE_RECOVERY");
    void'($value$plusargs("MODE=%d",mode_arg));void'($value$plusargs("STEERING=%d",steering_arg));
    void'($value$plusargs("READ_PORTS=%d",read_ports_arg));void'($value$plusargs("WRITE_PORTS=%d",write_ports_arg));
    void'($value$plusargs("LOCAL_LATENCY=%d",local_latency_arg));void'($value$plusargs("REMOTE_LATENCY=%d",remote_latency_arg));
    void'($value$plusargs("REMOTE_PORTS=%d",remote_ports_arg));
    require(mode_arg inside {[0:2]}&&steering_arg inside {[0:1]}&&read_ports_arg inside {[1:2]}&&write_ports_arg inside {[1:2]}&&
            remote_ports_arg inside {[1:2]}&&local_latency_arg inside {[1:32]}&&remote_latency_arg inside {[1:32]},
            "CPU14_W3_BACKEND_CONFIGURATION","bounded runtime topology and port settings");
    delivery_mode=2'(mode_arg);steering=1'(steering_arg);read_port_limit=2'(read_ports_arg);write_port_limit=2'(write_ports_arg);
    local_latency=8'(local_latency_arg);remote_latency=8'(remote_latency_arg);remote_port_limit=2'(remote_ports_arg);writeback_enable=1;
    mutate_busy=$test$plusargs("MUTATE_BUSY");
  endtask

  task automatic baseline_campaign();
    uop_t a,b,c,d,bundle[WIDTH];
    int destination,s0,s1,branch_port,attempts;
    bit pending_completion;
    bit fp_namespace;
    longint unsigned first_writer,waiting_branch;
    configure();
    reset_machine();
    // Repeated writers with an old consumer: false dependencies disappear but
    // B retains A's value even after C replaces the speculative x1 mapping.
    a=operation(OP_MDU,1,0,0,0,-1,0,-1,0,7);
    b=operation(OP_ALU,2,0,1,0,0,0,-1,0,11);
    c=operation(OP_ALU,1,0,0,0,-1,0,-1,0,99);
    d=operation(OP_ALU,3,0,1,0,2,0,-1,0,13);
    send_pair(a,b);send_pair(c,d);drain();scenarios[0]=1;scenarios[9]=1;
    // A delayed store captures an old architectural value while a younger
    // writer changes the speculative name. Its source remains protected.
    send_one(operation(OP_MDU,6,0,0,0,-1,0,-1,0,32'h201));
    send_pair(operation(OP_SERIAL,-1,0,1,0,2,0,-1,0,1),operation(OP_ALU,1,0,0,0,-1,0,-1,0,271));
    drain();
    // Intra-bundle RAW, WAW and WAR, x0 writes and independent FP f0.
    for(int n=0;n<16;n++)begin
      send_pair(operation(OP_ALU,4,0,3,0,2,0,-1,0,n+1),operation(OP_ALU,4,0,4,0,3,0,-1,0,n+2));
      send_pair(operation(OP_ALU,0,0,4,0,2,0,-1,0,n+3),operation(OP_FP,0,1,0,1,-1,0,-1,0,n+4));
    end
    drain();scenarios[1]=1;scenarios[10]=1;
    // Hold commitment to fill each tiny PRF independently of queue capacity.
    force_commit_stall=1;
    for(int n=0;n<INTEGER_REGS-32;n++)send_one(operation(n==0?OP_MDU:OP_ALU,5+n,0,0,0,-1,0,-1,0,n+17));
    repeat(12)tick();force_commit_stall=0;drain();
    force_commit_stall=1;
    for(int n=0;n<FP_REGS-32;n++)send_one(operation(OP_FP,5+n,1,0,1,-1,0,-1,0,n+27));
    repeat(12)tick();force_commit_stall=0;drain();scenarios[2]=1;
    // Result and issue congestion; held requests must retain captured values.
    force_issue_stall=1;
    send_pair(operation(OP_ALU,8,0,1,0,-1,0,-1,0,4),operation(OP_FP,9,1,0,1,-1,0,-1,0,5));
    repeat(8)tick();force_issue_stall=0;
    send_pair(operation(OP_MDU,10,0,8,0,-1,0,-1,0,6),operation(OP_FP,8,1,0,1,-1,0,-1,0,7));
    drain();scenarios[3]=1;
    force_commit_stall=1;
    for(int n=0;n<ENTRIES;n++)send_one(operation(n==0?OP_MDU:OP_ALU,0,0,0,0,-1,0,-1,0,n+1));
    require(int'(debug_state.occupancy)==ENTRIES,"CPU14_W3_BACKEND_QUEUE_PRESSURE","queue full without consuming PRF destinations");
    dispatch[0]=operation(OP_ALU,0,0,0,0,-1,0,-1,0,19);dispatch_valid=1;tick();
    require(last_accept==0,"CPU14_W3_BACKEND_QUEUE_PRESSURE","allocation into full queue");queue_full_cases++;
    force_commit_stall=0;
    do tick();while(last_accept==0);
    dispatch_valid=0;drain();
    // Older completion/commit continues while a branch waits; its recovery
    // discards younger reused physical destinations and preserves old sources.
    for(int n=0;n<12;n++)begin
      a=operation(OP_ALU,1,0,0,0,-1,0,-1,0,n+33);
      b=operation(OP_CONTROL,-1,0,1,0,-1,0,-1,0,32'h800);
      send_pair(a,b);
      c=operation(OP_MDU,1,0,0,0,-1,0,-1,0,32'h201+n);
      d=operation(OP_ALU,11,0,1,0,-1,0,-1,0,29);
      send_pair(c,d);
      send_pair(operation(OP_ALU,12,0,0,0,-1,0,-1,0,41),operation(OP_FP,1,1,0,1,-1,0,-1,0,43));
      drain();
    end
    scenarios[4]=1;scenarios[5]=1;scenarios[8]=1;
    // Exact snapshot-leak lineage in both namespaces: p1 is owned before
    // the branch, freed by an older commit, reused after the branch, and then
    // reclaimed by that branch's misprediction. It must not disappear.
    for(int ns=0;ns<2;ns++)begin
      reset_machine();random_timing=0;
      send_pair(operation(ns==0?OP_ALU:OP_FP,1,ns[0],0,ns[0],-1,0,-1,0,7),
        operation(OP_CONTROL,-1,0,0,0,-1,0,-1,0,32'ha00));
      first_writer=last_token-1;waiting_branch=last_token;
      while(!ledger[first_writer].retired)tick();
      require(ledger[waiting_branch].alive&&!ledger[waiting_branch].completed,"CPU14_W3_BACKEND_SNAPSHOT_LINEAGE","branch must still be unresolved");
      send_one(operation(ns==0?OP_ALU:OP_FP,2,ns[0],0,ns[0],-1,0,-1,0,23));
      require(ledger[last_token].physical==1,"CPU14_W3_BACKEND_SNAPSHOT_LINEAGE","reuse the prebranch-owned, older-commit-freed physical location");
      snapshot_reuse_cases++;drain();
      require(ns==0?committed_x[2]==0:committed_f[2]==0,"CPU14_W3_BACKEND_SNAPSHOT_LINEAGE","postbranch writer was squashed");
      require(ns==0?dut.integer_free_q[1]:dut.fp_free_q[1],"CPU14_W3_BACKEND_SNAPSHOT_LINEAGE","reclaimed register did not leak");
      random_timing=1;
    end
    // Resolve a younger independent branch before an older dependent branch.
    for(int n=0;n<8;n++)begin
      send_one(operation(OP_MDU,13,0,0,0,-1,0,-1,0,71+n));
      send_pair(operation(OP_CONTROL,-1,0,13,0,-1,0,-1,0,32'h800),operation(OP_CONTROL,-1,0,0,0,-1,0,-1,0,32'h800));
      send_one(operation(OP_FP,2,1,0,1,-1,0,-1,0,91));
      drain();
    end
    scenarios[6]=1;
    // Precise exception after an older long operation and completed younger
    // arithmetic; a younger serial store must never issue past the fault.
    for(int n=0;n<8;n++)begin
      send_pair(operation(OP_MDU,14,0,0,0,-1,0,-1,0,101+n),operation(OP_FP,3,1,0,1,-1,0,-1,0,109));
      a=operation(OP_ALU,15,0,0,0,-1,0,-1,0,117);a.fault=1;a.cause=13;a.tval=64'hbad000+64'(n);
      send_pair(a,operation(OP_SERIAL,-1,0,1,0,2,0,-1,0,1));drain();
    end
    // A delayed FU-discovered exception must also suppress physical data
    // writeback and flags, while younger completed work remains speculative.
    for(int n=0;n<4;n++)begin
      send_pair(operation(OP_MDU,0,0,0,0,-1,0,-1,0,31),operation(OP_FP,3,1,0,1,-1,0,-1,0,32'h100));
      send_pair(operation(OP_ALU,15,0,0,0,-1,0,-1,0,31),operation(OP_SERIAL,-1,0,1,0,2,0,-1,0,1));
      drain();
    end
    scenarios[7]=1;
    // Conservative serial service and context changes retain their own order.
    for(int n=0;n<12;n++)begin
      send_pair(operation(OP_SERIAL,16,0,1,0,-1,0,-1,0,0),operation(OP_ALU,17,0,2,0,-1,0,-1,0,121));
      send_one(operation(OP_SERIAL,-1,0,1,0,17,0,-1,0,1));
      a=operation(OP_SERIAL,18,0,1,0,-1,0,-1,0,2);a.serializing=1;send_one(a);
      drain();
    end
    // Long mixed campaign repeatedly wraps the queue and reuses physical
    // indices, with distinct values, FP/integer namespaces and all event phases.
    for(int n=0;n<240;n++)begin
      destination=1+int'(random_word()%20);s0=int'(random_word()%21);s1=int'(random_word()%21);
      fp_namespace=random_word()%3==0;
      a=operation(fp_namespace?OP_FP:(random_word()%5==0?OP_MDU:OP_ALU),destination,fp_namespace,s0,fp_namespace,s1,fp_namespace,-1,0,int'(random_word()%127)+1);
      b=operation(fp_namespace?OP_FP:OP_ALU,destination,fp_namespace,destination,fp_namespace,s0,fp_namespace,-1,0,int'(random_word()%127)+1);
      send_pair(a,b);
    end
    drain();
    // Explicit cancellation preserves committed values while old unit results
    // return. Physical indices can be allocated to new owners before that return.
    for(int n=0;n<5;n++)begin
      send_one(operation(OP_MDU,19,0,0,0,-1,0,-1,0,32'h201));repeat(4)tick();
      flush=1;tick();flush=0;
      send_pair(operation(OP_ALU,19,0,0,0,-1,0,-1,0,131),operation(OP_FP,19,1,0,1,-1,0,-1,0,133));drain();
    end
    // Joint reset during reserved issue, executing unit work, and exhausted PRF.
    for(int n=0;n<4;n++)begin
      force_commit_stall=n[0];force_issue_stall=n[1];
      send_pair(operation(OP_MDU,20,0,0,0,-1,0,-1,0,32'h201),operation(OP_FP,20,1,0,1,-1,0,-1,0,32'h201));
      repeat(5)tick();reset_machine();send_one(operation(OP_ALU,1,0,0,0,-1,0,-1,0,n+151));drain();
    end
    force_commit_stall=1;
    for(int n=0;n<INTEGER_REGS-32;n++)send_one(operation(OP_ALU,n+1,0,0,0,-1,0,-1,0,n+177));
    require(int'(debug_state.free_integer)==0,"CPU14_W3_BACKEND_RESET_PRESSURE","reset an exhausted free list");
    reset_machine();drain();scenarios[11]=1;
    // Every width position is a precise fault boundary. Earlier lanes commit;
    // the fault retires alone, and all descendants are reclaimed in both PRFs.
    random_timing=0;
    for(int fault_lane=0;fault_lane<WIDTH;fault_lane++)begin
      reset_machine();force_commit_stall=1;
      for(int lane=0;lane<WIDTH;lane++)begin
        bundle[lane]=operation(OP_ALU,1+lane,0,0,0,-1,0,-1,0,11+lane);
        if(lane==fault_lane)begin bundle[lane].fault=1;bundle[lane].cause=13;bundle[lane].tval=64'hbad000+64'(lane);end
      end
      send_bundle(bundle,WIDTH);repeat(12)tick();force_commit_stall=0;drain();
      for(int lane=0;lane<WIDTH;lane++)require(committed_x[1+lane]==(lane<fault_lane?64'(11+lane):0),"CPU14_W3_BACKEND_FAULT_LANE","only older prefix committed");
      fault_lanes[fault_lane]=1;
    end
    // Accept exactly each prefix length through zero-to-WIDTH available integer
    // destinations. No later lane may bypass an earlier resource shortage.
    for(int accepted_count=0;accepted_count<=WIDTH;accepted_count++)begin
      reset_machine();force_commit_stall=1;force_issue_stall=1;
      for(int n=0;n<INTEGER_REGS-32-accepted_count;n++)send_one(operation(OP_ALU,1+n,0,0,0,-1,0,-1,0,n+1));
      for(int lane=0;lane<WIDTH;lane++)begin dispatch[lane]=operation(OP_ALU,20+lane,0,0,0,-1,0,-1,0,21+lane);dispatch_valid[lane]=1;end
      tick();require($countones(last_accept)==accepted_count,"CPU14_W3_BACKEND_RESOURCE_PREFIX","precise free-register prefix");
      dispatch_valid=0;force_issue_stall=0;force_commit_stall=0;drain();
    end
    // WIDTH accepted writers and same-bundle consumers test youngest integer and
    // FP versions, WAW chains, x0 immunity, and wide retirement independently.
    for(int ns=0;ns<2;ns++)begin
      reset_machine();force_commit_stall=1;
      for(int lane=0;lane<WIDTH;lane++)bundle[lane]=operation(ns==0?OP_ALU:OP_FP,1,ns[0],lane==0?0:1,ns[0],-1,0,-1,0,lane+1);
      send_bundle(bundle,WIDTH);attempts=0;
      do begin
        tick();attempts++;pending_completion=0;
        foreach(active[i])pending_completion|=!ledger[active[i]].completed;
        require(attempts<2000,"CPU14_W3_BACKEND_WIDE_READY_TIMEOUT","all six dependent writers must durably complete before release");
      end while(pending_completion);
      force_commit_stall=0;drain();
    end
    // Block the real completion drain until per-producer queues and held FU
    // responses carry pressure. Ingress must not clear a destination busy bit.
    reset_machine();random_timing=0;force_commit_stall=1;writeback_enable=0;
    for(int n=0;n<INTEGER_REGS-32;n++)send_one(operation(OP_ALU,1+n,0,0,0,-1,0,-1,0,101+n));
    repeat(64)tick();
    require(completion_state.occupancy>0&&completion_state.durable==0&&completion_state.backpressure>0,
            "CPU14_W3_BACKEND_WRITEBACK_PRESSURE","held staged outputs and actual producer backpressure are required");
    foreach(active[i])require(!ledger[active[i]].completed,"CPU14_W3_BACKEND_EARLY_BUSY_CLEAR","an ingress-only result completed while drain was held");
    writeback_enable=1;force_commit_stall=0;drain();
    // Recovery cancels a retained output before a new owner reuses its index.
    reset_machine();force_commit_stall=1;writeback_enable=0;
    send_one(operation(OP_FP,19,1,0,1,-1,0,-1,0,211));waiting_branch=last_token;wait_for_offer(waiting_branch);
    repeat(8)tick();flush=1;tick();flush=0;writeback_enable=1;force_commit_stall=0;
    require(completion_state.occupancy==0&&completion_state.discarded>0,"CPU14_W3_BACKEND_HELD_CANCEL","killed staged result survived recovery");
    writeback_cancel_cases++;
    send_pair(operation(OP_ALU,19,0,0,0,-1,0,-1,0,321),operation(OP_FP,19,1,0,1,-1,0,-1,0,231));drain();
    // Joint reset clears a genuinely held completion, then reuses the reset
    // token/index space with a distinguishable new value.
    reset_machine();force_commit_stall=1;writeback_enable=0;
    send_one(operation(OP_ALU,20,0,0,0,-1,0,-1,0,341));wait_for_offer(last_token);
    require(completion_state.occupancy>0,"CPU14_W3_BACKEND_RESET_WRITEBACK","reset must begin with an actual staged result");
    reset_machine();writeback_reset_cases++;
    require(completion_state.occupancy==0&&completion_state.ingress==0&&completion_state.durable==0,
            "CPU14_W3_BACKEND_RESET_WRITEBACK","pre-reset staged completion leaked into the new epoch");
    send_one(operation(OP_ALU,20,0,0,0,-1,0,-1,0,351));drain();
    if(delivery_mode==2)begin
      for(int reset_route=0;reset_route<2;reset_route++)begin
        reset_machine();send_one(operation(OP_MDU,7,0,0,0,-1,0,-1,0,361));drain();
        force_issue_stall=1;
        send_one(operation(OP_FP,7,1,7,0,-1,0,-1,0,171));attempts=0;
        while(tracked_routes==0)begin tick();attempts++;require(attempts<2000,"CPU14_W3_BACKEND_ROUTE_FIXTURE","known cluster-zero value never reserved a remote route");end
        require(fabric_state.remote_launches>0,"CPU14_W3_BACKEND_ROUTE_FIXTURE","pending promise must be a real remote transfer");
        if(reset_route!=0)begin
          reset_machine();route_reset_cases++;
          require(tracked_routes==0&&fabric_state.remote_launches==0&&fabric_state.arrivals==0,
                  "CPU14_W3_BACKEND_RESET_ROUTE","pre-reset remote promise survived its reset epoch");
        end else begin
          flush=1;tick();flush=0;force_issue_stall=0;route_cancel_cases++;
          require(tracked_routes==0&&fabric_state.cancellations>0,"CPU14_W3_BACKEND_ROUTE_CANCEL","recovery did not cancel the actual remote promise");
        end
        send_one(operation(OP_FP,7,1,7,0,-1,0,-1,0,181));drain();
      end
    end
    // A replayed load identity and every contaminated completed descendant are
    // removed inclusively, despite ready retirement on the same edge.
    reset_machine();force_commit_stall=1;
    send_pair(operation(OP_ALU,1,0,0,0,-1,0,-1,0,17),operation(OP_ALU,2,0,1,0,-1,0,-1,0,19));
    first_writer=last_token-1;attempts=0;
    while(!ledger[first_writer].completed||!ledger[last_token].completed)begin
      tick();attempts++;
      require(attempts<2000,"CPU14_W3_BACKEND_REPLAY_FIXTURE","both contaminated descendants must durably complete before replay");
    end
    replay_valid=1;replay_token=first_writer;replay_pc=ledger[first_writer].uop.pc;
    force_commit_stall=0;tick();replay_valid=0;drain();
    require(committed_x[1]==0&&committed_x[2]==0,"CPU14_W3_BACKEND_REPLAY_EFFECTS","contaminated chain committed no effect");
    // Resolve an older branch on the exact edge of a younger memory replay,
    // then invert the ages. The recovery cutoff follows dynamic age.
    for(int older_branch=0;older_branch<2;older_branch++)begin
      reset_machine();force_commit_stall=1;force_issue_stall=1;
      a=operation(OP_CONTROL,-1,0,0,0,-1,0,-1,0,32'h800);
      b=operation(OP_ALU,1,0,0,0,-1,0,-1,0,31);
      if(older_branch!=0)send_pair(a,b);else send_pair(b,a);
      waiting_branch=older_branch!=0?last_token-1:last_token;
      first_writer=older_branch!=0?last_token:last_token-1;
      force_issue_stall=0;branch_port=-1;
      while(branch_port<0)begin
        tick();for(int p=0;p<FU_COUNT;p++)if(jobs[p].valid&&jobs[p].response.token==waiting_branch)branch_port=p;
      end
      jobs[branch_port].remaining=100;repeat(12)tick();writeback_enable=0;
      jobs[branch_port].remaining=0;wait_for_offer(waiting_branch);
      replay_valid=1;replay_token=first_writer;replay_pc=ledger[first_writer].uop.pc;
      writeback_enable=1;tick();replay_valid=0;force_commit_stall=0;drain();priority_cases++;
    end
    // A previously completed head fault wins over a younger returning branch.
    // Coincident replay first suppresses retirement, then the precise fault
    // retires alone on the next safe edge with no younger architectural effect.
    reset_machine();force_commit_stall=1;force_issue_stall=1;
    a=operation(OP_ALU,1,0,0,0,-1,0,-1,0,1);a.fault=1;a.cause=13;a.tval=64'hbad1;
    b=operation(OP_CONTROL,-1,0,0,0,-1,0,-1,0,32'h800);send_pair(a,b);waiting_branch=last_token;
    send_one(operation(OP_ALU,2,0,0,0,-1,0,-1,0,5));first_writer=last_token;
    force_issue_stall=0;branch_port=-1;
    while(branch_port<0)begin tick();for(int p=0;p<FU_COUNT;p++)if(jobs[p].valid&&jobs[p].response.token==waiting_branch)branch_port=p;end
    jobs[branch_port].remaining=100;repeat(8)tick();writeback_enable=0;
    jobs[branch_port].remaining=0;wait_for_offer(waiting_branch);
    replay_valid=1;replay_token=first_writer;replay_pc=ledger[first_writer].uop.pc;force_commit_stall=0;tick();replay_valid=0;
    writeback_enable=1;tick();drain();priority_cases++;
    require(priority_cases==3,"CPU14_W3_BACKEND_PRIORITY_NONVACUOUS","both branch/replay age orders and precise head fault race");
    require(fault_lanes=={WIDTH{1'b1}}&&accepted_prefixes=={(WIDTH+1){1'b1}}&&inclusive_replays>0&&replay_descendants>=2,"CPU14_W3_BACKEND_WIDE_NONVACUOUS","fault lanes, all accepted prefixes, inclusive descendant squash");
    if(WIDTH>2)require(wide_dispatch>0&&wide_retire>0,"CPU14_W3_BACKEND_WIDE_NONVACUOUS","all configured dispatch and commit lanes");
    require(scenarios==12'hfff,"CPU14_W3_BACKEND_SCENARIO_GATES","all baseline requirement groups exercised");
    require(allocations>500&&retire_count>400&&checks>10000,"CPU14_W3_BACKEND_NONVACUOUS","executed work");
    require(branch_recoveries>10&&killed>10&&stale_responses>0&&trap_count>=12,"CPU14_W3_BACKEND_NONVACUOUS","recovery/fault work");
    require(snapshot_reuse_cases==2&&late_reuse_cases>0&&nested_recoveries>0&&queue_full_cases>0,"CPU14_W3_BACKEND_NONVACUOUS","exact recovery lineages");
    require(integer_exhaustion>0&&fp_exhaustion>0&&old_source_uses>0,"CPU14_W3_BACKEND_NONVACUOUS","lifetime pressure");
    require(dual_dispatch>0&&dual_retire>0&&held_requests>0&&result_conflicts>0&&serial_issues>0,"CPU14_W3_BACKEND_NONVACUOUS","concurrent scheduling");
    require(writeback_holds>0&&held_offer_checks>0&&writeback_reset_cases==1&&writeback_cancel_cases==1,
            "CPU14_W3_BACKEND_WRITEBACK_NONVACUOUS","staged pressure, recovery and joint reset");
    if(delivery_mode==2)require(route_reset_cases==1&&route_cancel_cases==1,"CPU14_W3_BACKEND_ROUTE_NONVACUOUS","actual remote reset and qualified recovery cancellation");
    require(placement_checks==allocations&&fabric_checks>0,"CPU14_W3_BACKEND_STEERING_NONVACUOUS","every allocation placement and actual transport checked");
    if(delivery_mode==2)begin
      if(steering)require(locality_choices>0,"CPU14_W3_BACKEND_STEERING_NONVACUOUS","locality policy made no producer-home choice");
      else require(balanced_choices>0,"CPU14_W3_BACKEND_STEERING_NONVACUOUS","balanced policy made no queue-load choice");
    end
    if(mutate_lifetime||mutate_recovery||mutate_busy||$test$plusargs("MUTATE_ROUTE")||$test$plusargs("MUTATE_COUNTER")||$test$plusargs("MUTATE_REPLICA"))
      $fatal(1,"CPU14_W3_BACKEND_MUTATION_NOT_REACHED");
    fabric_reads+=fabric_state.prf_reads;fabric_routes+=fabric_state.local_launches+fabric_state.remote_launches;
    fabric_cancellations+=fabric_state.cancellations;fabric_writes+=fabric_state.durable_writes;fabric_replicas+=fabric_state.replica_writes;
    $display("CPU14_W3_BACKEND_DELIVERY mode=%0d steering=%0d ingress=%0d wb_holds=%0d wb_reset=%0d wb_cancel=%0d route_reset=%0d route_cancel=%0d placement_checks=%0d locality_choices=%0d balanced_choices=%0d fabric_checks=%0d reads=%0d routes=%0d cancellations=%0d writes=%0d replicas=%0d seed=%0d",delivery_mode,steering,ingress_count,writeback_holds,writeback_reset_cases,writeback_cancel_cases,route_reset_cases,route_cancel_cases,placement_checks,locality_choices,balanced_choices,fabric_checks,fabric_reads,fabric_routes,fabric_cancellations,fabric_writes,fabric_replicas,seed);
    $display("CPU14_W3_BACKEND_PASS width=%0d mode=%0d steering=%0d fault_lanes=%0d prefixes=%0d wide_dispatch=%0d wide_retire=%0d inclusive_replays=%0d replay_descendants=%0d priorities=%0d seed=%0d entries=%0d integer_regs=%0d fp_regs=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retired=%0d traps=%0d recoveries=%0d killed=%0d stale=%0d dual_dispatch=%0d dual_retire=%0d integer_allocations=%0d fp_allocations=%0d integer_exhaustion=%0d fp_exhaustion=%0d old_sources=%0d held=%0d result_conflicts=%0d serial=%0d resets=%0d snapshot_reuse=%0d late_reuse=%0d nested_recoveries=%0d full_queue=%0d scenarios=%0d fabric_checks=%0d ingress=%0d wb_holds=%0d held_offer_checks=%0d wb_reset=%0d wb_cancel=%0d route_reset=%0d route_cancel=%0d placement_checks=%0d locality_choices=%0d balanced_choices=%0d reads=%0d routes=%0d cancellations=%0d writes=%0d replica_writes=%0d",WIDTH,delivery_mode,steering,fault_lanes,accepted_prefixes,wide_dispatch,wide_retire,inclusive_replays,replay_descendants,priority_cases,seed,ENTRIES,INTEGER_REGS,FP_REGS,checks,cycles,allocations,issue_count,completion_count,retire_count,trap_count,branch_recoveries,killed,stale_responses,dual_dispatch,dual_retire,integer_allocations,fp_allocations,integer_exhaustion,fp_exhaustion,old_source_uses,held_requests,result_conflicts,serial_issues,resets,snapshot_reuse_cases,late_reuse_cases,nested_recoveries,queue_full_cases,scenarios,fabric_checks,ingress_count,writeback_holds,held_offer_checks,writeback_reset_cases,writeback_cancel_cases,route_reset_cases,route_cancel_cases,placement_checks,locality_choices,balanced_choices,fabric_reads,fabric_routes,fabric_cancellations,fabric_writes,fabric_replicas);
  endtask
  // Enumerated legal V001 domain. An alias requires at least two accepted
  // operations; a fault lane exists only within the accepted prefix. Those
  // exclusions are semantic, not coverage waivers. Every case is credited
  // after the independent ledger has checked allocation, recovery and drain.
  task automatic rename_case(input int width_value,alias_value,shortage_value,fault_value);
    uop_t bundle[WIDTH];
    longint unsigned targets[WIDTH];
    int fill_count,offered,ns;
    longint unsigned traps_before;
    require(width_value inside {[0:6]}&&alias_value inside {[0:3]}&&shortage_value inside {[0:3]}&&
            fault_value>=-1&&fault_value<width_value&&(width_value>=2||alias_value==0),
            "CPU14_W3_MATRIX_DOMAIN","requested rename point is outside the declared legal domain");
    reset_machine();random_timing=0;force_commit_stall=1;force_issue_stall=1;
    ns=shortage_value==2?1:0;
    fill_count=shortage_value==1?INTEGER_REGS-32-width_value:
               shortage_value==2?FP_REGS-32-width_value:
               shortage_value==3?ENTRIES-width_value:0;
    for(int n=0;n<fill_count;n++)begin
      if(shortage_value==3)send_one(operation(OP_ALU,0,0,0,0,-1,0,-1,0,n+1));
      else send_one(operation(ns!=0?OP_FP:OP_ALU,1,ns!=0,0,ns!=0,-1,0,-1,0,n+1));
    end
    if(shortage_value==1)require(int'(debug_state.free_integer)==width_value&&int'(debug_state.occupancy)<ENTRIES,
      "CPU14_W3_MATRIX_SHORTAGE","integer PRF capacity must independently bound this prefix");
    if(shortage_value==2)require(int'(debug_state.free_fp)==width_value&&int'(debug_state.occupancy)<ENTRIES,
      "CPU14_W3_MATRIX_SHORTAGE","FP PRF capacity must independently bound this prefix");
    if(shortage_value==3)require(int'(debug_state.occupancy)==ENTRIES-width_value&&int'(debug_state.free_integer)>=WIDTH,
      "CPU14_W3_MATRIX_SHORTAGE","ROB capacity must independently bound this prefix");
    for(int lane=0;lane<WIDTH;lane++)begin
      case(alias_value)
        0:bundle[lane]=operation(ns!=0?OP_FP:OP_ALU,10+lane,ns!=0,0,ns!=0,-1,0,-1,0,31+lane);
        1:bundle[lane]=operation(ns!=0?OP_FP:OP_ALU,10+lane,ns!=0,lane==0?0:9+lane,ns!=0,-1,0,-1,0,31+lane);
        2:bundle[lane]=operation(ns!=0?OP_FP:OP_ALU,10,ns!=0,lane==0?0:10,ns!=0,-1,0,-1,0,31+lane);
        default:bundle[lane]=operation(ns!=0?OP_FP:OP_ALU,10+lane,ns!=0,11+lane,ns!=0,-1,0,-1,0,31+lane);
      endcase
      if(lane==fault_value)begin bundle[lane].fault=1;bundle[lane].cause=13;bundle[lane].tval=64'hdead0000+64'(lane);end
      dispatch[lane]=bundle[lane];targets[lane]=0;
    end
    offered=shortage_value==0?width_value:WIDTH;
    dispatch_valid=WIDTH'((1<<offered)-1);traps_before=trap_count;
    tick();
    require($countones(last_accept)==width_value,"CPU14_W3_MATRIX_PREFIX","observed acceptance differs from finite-resource prefix");
    for(int lane=0;lane<width_value;lane++)targets[lane]=last_token-64'(int'(width_value-lane-1));
    dispatch_valid=0;force_issue_stall=0;force_commit_stall=0;drain();
    for(int lane=0;lane<width_value;lane++)begin
      require(ledger.exists(targets[lane]),"CPU14_W3_MATRIX_OWNER","accepted lane has no independent lifetime");
      require(ledger[targets[lane]].retired==(fault_value<0||lane<=fault_value),
              "CPU14_W3_MATRIX_FAULT","retired target crosses the oldest fault boundary");
      require(!ledger[targets[lane]].alive,"CPU14_W3_MATRIX_FAULT","matrix drain left a live target");
    end
    require(trap_count-traps_before==64'(fault_value>=0),"CPU14_W3_MATRIX_FAULT","exact fault occurrence differs");
    qif.completed_width=width_value;qif.completed_alias=alias_value;qif.completed_shortage=shortage_value;
    qif.completed_fault=fault_value;qif.rename_cases++;qif.case_id++;
  endtask

  // Selected capability masks temporarily remove each asymmetric port; the
  // fairness premise is explicit: all ports become available after HOLD clocks.
  // The native scoreboard independently checks every accepted port and value.
  task automatic schedule_case(input int set_value,capability_value,skew_value,chain_value);
    uop_t bundle[WIDTH];
    longint unsigned targets[WIDTH],before_issues;
    int hold_cycles,base_register;
    op_kind_t kind;
    require(set_value inside {[0:4]}&&capability_value inside {[0:5]}&&skew_value inside {[0:2]}&&chain_value inside {[0:1]},
      "CPU14_W3_SCHEDULE_DOMAIN","schedule point is outside declared domain");
    reset_machine();random_timing=0;
    // Distinguishable committed third-source values make wrong-namespace or
    // wrong-producer capture observable even in independent-ready streams.
    send_pair(operation(OP_MDU,3,0,0,0,-1,0,-1,0,91),operation(OP_FP,3,1,0,1,-1,0,-1,0,93));drain();
    force_commit_stall=1;force_issue_stall=1;
    // Pending operations create a real compatible-cluster load skew before
    // allocation. They have no destination and cannot consume the target PRFs.
    for(int n=0;n<(skew_value==0?0:5);n++)
      send_one(operation(skew_value==1?OP_MDU:OP_FP,-1,0,0,0,-1,0,-1,0,5+n));
    for(int lane=0;lane<WIDTH;lane++)begin
      case(set_value)
        0:kind=OP_ALU;
        1:kind=OP_MDU;
        2:kind=OP_FP;
        3:kind=OP_SERIAL;
        default:case(lane%4)0:kind=OP_ALU;1:kind=OP_MDU;2:kind=OP_FP;default:kind=OP_SERIAL;endcase
      endcase
      base_register=(chain_value!=0&&lane!=0)?9+lane:0;
      // Cross-namespace sources intentionally force traffic between fixed MDU
      // and FP homes in the mixed stream. FP f0 remains ordinary zero storage.
      bundle[lane]=operation(kind,10+lane,kind==OP_FP,base_register,
                             chain_value!=0&&lane!=0&&bundle[lane-1].destination_fp,
                             -1,0,(lane%2)!=0?3:-1,kind==OP_FP,20+lane);
      if(kind==OP_SERIAL)begin bundle[lane].serializing=0;bundle[lane].insn[20]=0;bundle[lane].raw=bundle[lane].insn;end
    end
    send_bundle(bundle,WIDTH);
    for(int lane=0;lane<WIDTH;lane++)targets[lane]=last_token-64'(int'(WIDTH-lane-1));
    force_issue_stall=0;eligible_mask=capability_value==0?'1:~(FU_COUNT'(1)<<(capability_value-1));
    hold_cycles=8+int'(remote_latency)+set_value;before_issues=issue_count;
    repeat(hold_cycles)tick();
    eligible_mask='1;force_commit_stall=0;drain();
    for(int lane=0;lane<WIDTH;lane++)require(ledger[targets[lane]].issued&&ledger[targets[lane]].retired,
      "CPU14_W3_SCHEDULE_PROGRESS","fairly serviced compatible operation did not issue and retire");
    require(issue_count-before_issues>=64'(WIDTH),"CPU14_W3_SCHEDULE_PROGRESS","empty directed scheduling case");
    qif.completed_ready_set=set_value;qif.completed_capability=capability_value;
    qif.completed_skew=skew_value;qif.completed_chain=chain_value;qif.schedule_cases++;qif.case_id++;
  endtask

  task automatic closure_schedule_case(input int set_value,capability_value,skew_value,chain_value,age_class);
    uop_t bundle[WIDTH];
    longint unsigned targets[WIDTH],before_issues;
    int hold_cycles,base_register;
    op_kind_t kind;
    require(set_value inside {[0:4]}&&capability_value inside {[0:31]}&&age_class inside {[0:2]}&&skew_value inside {[0:2]}&&chain_value inside {[0:1]},
      "CPU14_W3_SCHEDULE_DOMAIN","schedule point is outside declared domain");
    reset_machine();random_timing=0;
    // Distinguishable committed third-source values make wrong-namespace or
    // wrong-producer capture observable even in independent-ready streams.
    send_pair(operation(OP_MDU,3,0,0,0,-1,0,-1,0,91),operation(OP_FP,3,1,0,1,-1,0,-1,0,93));drain();
    force_commit_stall=1;force_issue_stall=1;
    // Pending operations create a real compatible-cluster load skew before
    // allocation. They have no destination and cannot consume the target PRFs.
    for(int n=0;n<(skew_value==0?0:5);n++)
      send_one(operation(skew_value==1?OP_MDU:OP_FP,-1,0,0,0,-1,0,-1,0,5+n));
    for(int lane=0;lane<WIDTH;lane++)begin
      case(set_value)
        0:kind=OP_ALU;
        1:kind=OP_MDU;
        2:kind=OP_FP;
        3:kind=OP_SERIAL;
        default:case(lane%4)0:kind=OP_ALU;1:kind=OP_MDU;2:kind=OP_FP;default:kind=OP_SERIAL;endcase
      endcase
      base_register=(chain_value!=0&&lane!=0)?9+lane:0;
      // Cross-namespace sources intentionally force traffic between fixed MDU
      // and FP homes in the mixed stream. FP f0 remains ordinary zero storage.
      bundle[lane]=operation(kind,10+lane,kind==OP_FP,base_register,
                             chain_value!=0&&lane!=0&&bundle[lane-1].destination_fp,
                             -1,0,(lane%2)!=0?3:-1,kind==OP_FP,20+lane);
      if(kind==OP_SERIAL)begin bundle[lane].serializing=0;bundle[lane].insn[20]=0;bundle[lane].raw=bundle[lane].insn;end
    end
    send_bundle(bundle,WIDTH);
    for(int lane=0;lane<WIDTH;lane++)targets[lane]=last_token-64'(int'(WIDTH-lane-1));
    force_issue_stall=0;eligible_mask=FU_COUNT'(capability_value);
    hold_cycles=age_class==0?1:age_class==1?8:32;before_issues=issue_count;
    repeat(hold_cycles)begin
      tick();
      for(int port=0;port<FU_COUNT;port++)require(!qif.issue_accept[port]||capability_value[port],
        "CPU14_CLOSURE_CAPABILITY","accepted issue used an unavailable unit");
    end
    eligible_mask='1;force_commit_stall=0;drain();
    for(int lane=0;lane<WIDTH;lane++)require(ledger[targets[lane]].issued&&ledger[targets[lane]].retired,
      "CPU14_W3_SCHEDULE_PROGRESS","fairly serviced compatible operation did not issue and retire");
    require(issue_count-before_issues>=64'(WIDTH),"CPU14_W3_SCHEDULE_PROGRESS","empty directed scheduling case");
    $display("CPU14_CLOSURE_CELL kind=schedule set=%0d mask=%0d skew=%0d chain=%0d age=%0d checks=%0d",set_value,capability_value,skew_value,chain_value,age_class,checks);
    qif.completed_ready_set=set_value;qif.completed_capability=capability_value;
    qif.completed_skew=skew_value;qif.completed_chain=chain_value;qif.schedule_cases++;qif.case_id++;
  endtask

  initial begin : command_worker
    qif.command_ready=0;qif.command_done=0;qif.sample_id=0;qif.reset_id=0;qif.case_id=0;
    qif.rename_cases=0;qif.schedule_cases=0;eligible_mask='1;
    configure();qif.command_ready=1;
    forever begin
      wait(qif.command_valid);qif.command_ready=0;
      case(qif.command_kind)
        0:baseline_campaign();
        1:rename_case(qif.accepted_width,qif.alias_kind,qif.shortage_kind,qif.fault_lane);
        2:schedule_case(qif.ready_set,qif.capability_case,qif.skew,qif.chain);
        default:$fatal(1,"CPU14_W3_UNKNOWN_COMMAND");
      endcase
      qif.command_done=1;wait(!qif.command_valid);qif.command_done=0;qif.command_ready=1;
    end
  end

endmodule
