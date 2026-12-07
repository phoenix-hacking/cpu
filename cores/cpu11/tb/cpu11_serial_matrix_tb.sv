`timescale 1ns/1ps
// Backend boundary test: independently evaluate synthetic FU transactions,
// dynamic versions, ordered architectural effects, and physical ownership.
// Actual RISC-V decoding/arithmetic are checked by the processor-level suite.
module cpu11_serial_matrix_tb #(
  parameter int CPU_ID=11,
  parameter int ENTRIES=8,
  parameter int WIDTH=2,
  parameter int INTEGER_REGS=40,
  parameter int FP_REGS=40
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  logic clk,rst_n=0;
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
  logic manual_replay_valid=0;logic[63:0] manual_replay_token=0,manual_replay_pc=0;
  logic replay_valid;logic[63:0] replay_token,replay_pc;
  logic memory_issue,memory_ready,lsq_replay;logic[63:0] memory_token,lsq_replay_token,lsq_replay_pc;
  result_t memory_result;
  logic tx_valid,tx_ready,tx_rsp_valid,tx_rsp_ready,data_valid,data_ready,data_rsp_valid,data_rsp_ready;
  translate_req_t tx;translate_rsp_t tx_rsp;data_req_t data;data_rsp_t data_rsp;
  memory_event_t memory_event,memory_completion,memory_replay,memory_translation;memory_debug_t memory_debug;
  logic ordinary_gate,service_data_ready;
  logic serial_ready,serial_gate,service_valid,service_ready,service_rsp_valid,service_rsp_ready,service_reservation_clear;
  issue_t service_issue;result_t service_result;
  mem_req_t service_request,peer_request;mem_rsp_t service_response,peer_response;
  logic peer_valid,peer_ready,peer_rsp_valid;logic[63:0] literal_value;bit test_invalidation;
  csr_state_t service_csr;
  assign replay_valid=lsq_replay;assign replay_token=lsq_replay_token;assign replay_pc=lsq_replay_pc;
  always_comb begin service_issue=issued[FU_SERIAL];service_issue.valid=issued[FU_SERIAL].valid&&serial_gate;end
  assign data_ready=ordinary_gate&&service_data_ready;
  cpu11_service #(.WIDTH(WIDTH)) service(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(cycles),
    .fetch_valid_i(1'b0),.fetch_ready_o(),.fetch_req_i('0),.fetch_rsp_valid_o(),.fetch_rsp_ready_i(1'b1),.fetch_rsp_o(),
    .translate_valid_i(tx_valid),.translate_ready_o(tx_ready),.translate_req_i(tx),.translate_rsp_valid_o(tx_rsp_valid),.translate_rsp_ready_i(tx_rsp_ready),.translate_rsp_o(tx_rsp),
    .data_valid_i(data_valid&&ordinary_gate),.data_ready_o(service_data_ready),.data_req_i(data),.data_rsp_valid_o(data_rsp_valid),.data_rsp_ready_i(data_rsp_ready),.data_rsp_o(data_rsp),
    .serial_issue_i(service_issue),.serial_ready_o(serial_ready),.serial_result_o(service_result),.serial_result_ready_i(result_ready[FU_SERIAL]),
    .retire_i(retired),.retire_token_i(retired_token),.retire_o(),.retire_token_o(),.csr_state_o(service_csr),
    .irq_pending_o(),.wake_o(),.sleep_o(),.irq_cause_o(),.redirect_valid_o(),.redirect_pc_o(),.invalidate_o(),.cache_invalidate_o(),.reservation_clear_o(service_reservation_clear),
    .req_valid_o(service_valid),.req_ready_i(service_ready),.req_o(service_request),.rsp_valid_i(service_rsp_valid),.rsp_ready_o(service_rsp_ready),.rsp_i(service_response),
    .service_requests_o(),.translations_o(),.prefetch_drops_o());
  cpu11_serial_fabric_model fabric(.clk(clk),.rst_n(rst_n),
    .core_valid(service_valid),.core_ready(service_ready),.core_req(service_request),.core_rsp_valid(service_rsp_valid),.core_rsp_ready(service_rsp_ready),.core_rsp(service_response),
    .peer_valid(peer_valid),.peer_ready(peer_ready),.peer_req(peer_request),.peer_rsp_valid(peer_rsp_valid),.peer_rsp_ready(1'b1),.peer_rsp(peer_response),.core_reservation_clear(service_reservation_clear));
  cpu11_lsq #(.ENTRIES(ENTRIES)) lsq(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_BLIND),.live_i(live),.snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(memory_result),.result_ready_i(memory_ready),.issue_o(memory_issue),.issue_token_o(memory_token),
    .replay_valid_o(lsq_replay),.replay_token_o(lsq_replay_token),.replay_pc_o(lsq_replay_pc),
    .event_o(memory_event),.completion_o(memory_completion),.replay_o(memory_replay),.translation_o(memory_translation),.debug_o(memory_debug));
  allocation_t allocated[WIDTH];
  backend_debug_t debug_state;
  cpu11_backend #(.ENTRIES(ENTRIES),.WIDTH(WIDTH),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issued),.result_i(results),.result_ready_o(result_ready),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire_o(retired),.retire_token_o(retired_token),
    .memory_issue_i(memory_issue),.memory_token_i(memory_token),.memory_result_i(memory_result),.memory_result_ready_o(memory_ready),
    .replay_valid_i(replay_valid),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o(live),
    .redirect_token_o(redirect_token),.redirect_inclusive_o(redirect_inclusive),
    .redirect_valid_o(redirect_valid),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocated),.debug_o(debug_state));

  typedef struct packed {
    logic alive,issued,completed,retired;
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
  bit random_timing=1,force_commit_stall=0,force_issue_stall=0;
  bit mutate_lifetime,mutate_recovery,mutation_fired;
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
    if(u.kind==OP_ALU&&u.insn[30])r.value=literal_value;
    if(u.insn[6:0]==7'h03||u.insn[6:0]==7'h23)begin
      r.mem_valid=1;r.mem_write=u.insn[6:0]==7'h23;r.mem_addr=operands[0];r.mem_mask=8'hff;
      r.mem_wdata=r.mem_write?operands[1]:0;r.mem_rdata=r.mem_write?0:(operands[0]==64'h80000100 ?17:0);
      r.value=r.mem_rdata;r.serial_flush=0;
    end
    if(u.insn[6:0]==7'h2f)begin
      r.mem_valid=1;r.mem_addr=operands[0];r.mem_mask=8'hff;r.mem_rdata=17;r.mem_wdata=operands[1];r.value=17;r.serial_flush=0;
      r.mem_write=u.insn[31:27]!=2;
      if(u.insn[31:27]==0)r.mem_wdata=17+operands[1];
      if(u.insn[31:27]==3)begin r.mem_rdata=0;r.mem_write=!test_invalidation;r.value=test_invalidation?1:0;if(test_invalidation)r.mem_mask=0;end
    end
    if(u.insn[6:0]==7'h0f)begin r.value=0;r.mem_valid=0;r.mem_write=0;r.mem_mask=0;r.serial_flush=1;end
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
    end
    foreach(active[i])if(ledger[active[i]].writes)begin
      if(ledger[active[i]].uop.destination_fp)begin
        speculative_f[ledger[active[i]].uop.destination]=ledger[active[i]].expected.value;
        speculative_pf[ledger[active[i]].uop.destination]=int'(ledger[active[i]].physical);
      end else begin
        speculative_x[ledger[active[i]].uop.destination]=ledger[active[i]].expected.value;
        speculative_px[ledger[active[i]].uop.destination]=int'(ledger[active[i]].physical);
      end
    end
    speculative_x[0]=0;speculative_px[0]=0;
  endtask
  task automatic discard_younger(input logic[63:0] surviving_token);
    longint unsigned discarded;
    while(active.size()!=0&&active[active.size()-1]>surviving_token)begin
      discarded=active.pop_back();ledger[discarded].alive=0;killed++;
    end
    reconstruct_speculation();
  endtask
  task automatic check_architecture_and_ownership();
    bit expected_free_x[INTEGER_REGS],expected_free_f[FP_REGS];
    bit actual_free;
    int free_x,free_f;
    for(int p=0;p<INTEGER_REGS;p++)expected_free_x[p]=1;
    for(int p=0;p<FP_REGS;p++)expected_free_f[p]=1;
    for(int a=0;a<32;a++)begin
      require(x[a]===committed_x[a],"CPU11_BACKEND_ARCH_VALUE",$sformatf("x%0d actual=%h expected=%h",a,x[a],committed_x[a]));
      require(f[a]===committed_f[a],"CPU11_BACKEND_ARCH_VALUE",$sformatf("f%0d actual=%h expected=%h",a,f[a],committed_f[a]));
      require(int'(dut.integer_commit_q[a])==committed_px[a]&&int'(dut.fp_commit_q[a])==committed_pf[a],"CPU11_BACKEND_COMMIT_MAP","committed identities");
      require(int'(dut.integer_map_q[a])==speculative_px[a]&&int'(dut.fp_map_q[a])==speculative_pf[a],"CPU11_BACKEND_SPEC_MAP","newest surviving identities");
      expected_free_x[committed_px[a]]=0;expected_free_f[committed_pf[a]]=0;
    end
    foreach(active[i])if(ledger[active[i]].writes)begin
      if(ledger[active[i]].uop.destination_fp)begin
        require(expected_free_f[int'(ledger[active[i]].physical)],"CPU11_BACKEND_DUPLICATE_PHYSICAL","FP allocation aliases another protected version");
        expected_free_f[int'(ledger[active[i]].physical)]=0;
        require(dut.fp_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU11_BACKEND_OWNER","FP generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.fp_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU11_BACKEND_PRF_VALUE","FP durable data");
      end else begin
        require(expected_free_x[int'(ledger[active[i]].physical)],"CPU11_BACKEND_DUPLICATE_PHYSICAL","integer allocation aliases another protected version");
        expected_free_x[int'(ledger[active[i]].physical)]=0;
        require(dut.integer_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU11_BACKEND_OWNER","integer generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.integer_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU11_BACKEND_PRF_VALUE","integer durable data");
      end
    end
    free_x=0;free_f=0;
    for(int p=0;p<INTEGER_REGS;p++)begin
      actual_free=dut.integer_free_q[p];
      if(mutate_recovery&&!mutation_fired&&observed_redirect&&expected_free_x[p])begin
        actual_free=0;mutation_fired=1;
        require(actual_free==expected_free_x[p],"CPU11_BACKEND_RECOVERY_LEAK","injected free-list snapshot leak");
      end
      require(actual_free==expected_free_x[p],"CPU11_BACKEND_LIFETIME","integer free/owned partition");
      if(expected_free_x[p])free_x++;
    end
    for(int p=0;p<FP_REGS;p++)begin
      require(dut.fp_free_q[p]==expected_free_f[p],"CPU11_BACKEND_LIFETIME","FP free/owned partition");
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
      require(!actual_free,"CPU11_BACKEND_LIFETIME","a noncurrent source remains protected for its consumer");
    end
    require(debug_state.occupancy==16'(active.size())&&empty==(active.size()==0),"CPU11_BACKEND_OCCUPANCY","live instruction accounting");
    require(debug_state.free_integer==16'(free_x)&&debug_state.free_fp==16'(free_f),"CPU11_BACKEND_CONSERVATION","free count");
    if(free_x==0)integer_exhaustion++;
    if(free_f==0)fp_exhaustion++;
  endtask

  task automatic commit_event(input retire_t event_record);
    longint unsigned token;
    record_t r;
    if(!event_record.valid)return;
    require(commit_ready&&!flush,"CPU11_BACKEND_COMMIT_GATE","retirement under backpressure/flush");
    require(active.size()>0,"CPU11_BACKEND_RETIRE_PREFIX","retirement without owner");
    token=active.pop_front();r=ledger[token];
    require(r.completed,"CPU11_BACKEND_RETIRE_READY","oldest instruction is not complete");
    require(event_record.pc==r.uop.pc&&event_record.insn==r.uop.raw&&event_record.order==expected_order,"CPU11_BACKEND_RETIRE_IDENTITY","age, PC and instruction");
    require(event_record.trap==r.expected.fault&&event_record.interrupt_taken==r.expected.interrupt_taken,"CPU11_BACKEND_TRAP","trap classification");
    require(event_record.next_pc==r.expected.next_pc,"CPU11_BACKEND_NEXT_PC","successor mismatch");
    if(r.expected.fault)begin
      require(!event_record.rd_write&&!event_record.fp_write&&!event_record.mem_valid&&event_record.fflags==0,"CPU11_BACKEND_PRECISE_FAULT","faulting effects");
      require(event_record.cause==r.expected.cause&&event_record.tval==r.expected.tval,"CPU11_BACKEND_PRECISE_FAULT","fault identity");
      trap_count++;
    end else begin
      require(event_record.rd_write==(r.writes&&!r.uop.destination_fp)&&event_record.fp_write==(r.writes&&r.uop.destination_fp),"CPU11_BACKEND_DESTINATION","destination enable");
      if(r.writes)begin
        if(r.uop.destination_fp)begin
          require(event_record.fd_data==r.expected.value&&event_record.fd==r.uop.destination,"CPU11_BACKEND_RETIRE_VALUE","FP value");
          committed_f[r.uop.destination]=r.expected.value;committed_pf[r.uop.destination]=int'(r.physical);
        end else begin
          require(event_record.rd_data==r.expected.value&&event_record.rd==r.uop.destination,"CPU11_BACKEND_RETIRE_VALUE","integer value");
          committed_x[r.uop.destination]=r.expected.value;committed_px[r.uop.destination]=int'(r.physical);
        end
      end
      require(event_record.fflags==r.expected.flags,"CPU11_BACKEND_FP_FLAGS","precise accrued flags");
      require(event_record.mem_valid==r.expected.mem_valid&&event_record.mem_write==r.expected.mem_write,"CPU11_BACKEND_MEMORY","memory operation");
      if(r.expected.mem_valid)require(event_record.mem_addr==r.expected.mem_addr&&event_record.mem_rdata==r.expected.mem_rdata&&event_record.mem_wdata==r.expected.mem_wdata&&event_record.mem_mask==r.expected.mem_mask,"CPU11_BACKEND_MEMORY","memory identity/value");
    end
    ledger[token].alive=0;ledger[token].retired=1;expected_order++;retire_count++;
  endtask

  task automatic perform_tick();
    retire_t observed[WIDTH];
    allocation_t observations[WIDTH];
    issue_t requests[FU_COUNT];
    result_t responses[FU_COUNT];
    logic[FU_COUNT-1:0] accepted_issue,accepted_result;
    bit redirect_expected,flush_from_retirement;
    logic[63:0] expected_redirect,branch;
    record_t r;
    longint unsigned t;
    int response_count,latency,translation_index;logic[63:0] exact_cutoff;
    @(negedge clk);
    commit_ready=!force_commit_stall&&(!random_timing||random_word()%5!=0);
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!jobs[p].valid&&!force_issue_stall&&(!random_timing||random_word()%4!=0);
      results[p]='0;
      if(jobs[p].valid&&jobs[p].remaining==0)results[p]=jobs[p].response;
      if(p==FU_SERIAL)begin issue_ready[p]=serial_gate&&serial_ready;results[p]=service_result;end
    end
    #1;
    for(int lane=0;lane<WIDTH;lane++)observed[lane]=retired[lane];observed_redirect=redirect_valid;
    for(int lane=0;lane<WIDTH;lane++)observations[lane]=allocated[lane];
    for(int p=0;p<FU_COUNT;p++)begin
      requests[p]=issued[p];responses[p]=results[p];
      accepted_issue[p]=issued[p].valid&&issue_ready[p];accepted_result[p]=results[p].valid&&result_ready[p];
      if(issued[p].valid&&!issue_ready[p])held_requests++;
    end
    last_accept=dispatch_valid&dispatch_ready;
    for(int lane=1;lane<WIDTH;lane++)require(!last_accept[lane]||last_accept[lane-1],"CPU11_BACKEND_DISPATCH_PREFIX","later accepted lane without prefix");
    if(last_accept[1:0]==3)dual_dispatch++;
    accepted_prefixes[$countones(last_accept)]=1;
    if(WIDTH==4&&(&last_accept))wide_dispatch++;
    if(observed[1].valid)begin require(observed[0].valid,"CPU11_BACKEND_RETIRE_PREFIX","lane 1 alone");dual_retire++;end
    redirect_expected=0;expected_redirect=0;flush_from_retirement=0;branch=0;
    if(replay_valid&&ledger.exists(replay_token)&&ledger[replay_token].alive&&!flush)begin
      require(!observed[0].valid,"CPU11_BACKEND_REPLAY_RETIRE","replaying load cannot retire on recovery edge");
      redirect_expected=1;expected_redirect=replay_pc;inclusive_replays++;
      foreach(active[i])if(active[i]>=replay_token&&ledger[active[i]].completed)replay_descendants++;
      discard_younger(replay_token-1);
    end
    if(flush)begin
      require(!observed[0].valid&&!observed[1].valid&&last_accept==0,"CPU11_BACKEND_EXTERNAL_FLUSH","architectural effect under explicit flush");
      discard_younger(0);
    end else begin
      if(observed[0].valid&&active.size()!=0)begin
        r=ledger[active[0]];
        if(r.expected.fault||r.expected.serial_flush)begin
          flush_from_retirement=1;redirect_expected=1;expected_redirect=r.expected.next_pc;
        end
      end
      for(int lane=0;lane<WIDTH;lane++)begin
        if(lane>0)require(!observed[lane].valid||observed[lane-1].valid,"CPU11_BACKEND_RETIRE_PREFIX","wide prefix");
        if(observed[lane].valid)require(retired_token[lane]==active[0],"CPU11_BACKEND_RETIRE_TOKEN","exact dynamic retirement identity");
        commit_event(observed[lane]);
      end
      if(WIDTH==4&&observed[WIDTH-1].valid)wide_retire++;
      if(flush_from_retirement)discard_younger(0);
    end
    response_count=0;
    if(memory_issue&&ledger.exists(memory_token)&&ledger[memory_token].alive)begin
      require(!ledger[memory_token].issued,"CPU11_BACKEND_MATRIX_MEMORY_ISSUE","one memory issue per dynamic token");
      ledger[memory_token].issued=1;issue_count++;
    end
    if(memory_result.valid&&memory_ready)begin
      response_count++;t=memory_result.token;
      if(ledger.exists(t)&&ledger[t].alive)begin
        require(ledger[t].issued&&!ledger[t].completed&&memory_result===ledger[t].expected,"CPU11_BACKEND_MATRIX_MEMORY_RESULT","independent memory bytes/metadata and dynamic ownership");
        ledger[t].completed=1;completion_count++;
      end else stale_responses++;
    end
    for(int p=0;p<FU_COUNT;p++)if(accepted_result[p])begin
      response_count++;t=responses[p].token;
      if(ledger.exists(t)&&ledger[t].alive&&ledger[t].issued&&!ledger[t].completed)begin
        require(responses[p]===ledger[t].expected,"CPU11_BACKEND_UNIT_RESPONSE","response data generated from checked operands");
        ledger[t].completed=1;completion_count++;
        if(ledger[t].uop.kind==OP_CONTROL&&!responses[p].fault&&responses[p].next_pc!=ledger[t].uop.predicted_pc)begin
          require(!redirect_expected||(replay_valid&&t<replay_token),"CPU11_BACKEND_REDIRECT_PRIORITY","younger result survived head recovery");
          redirect_expected=1;expected_redirect=responses[p].next_pc;branch=t;branch_recoveries++;
          if(last_recovery_token!=0&&t<last_recovery_token&&ledger.exists(last_recovery_token)&&ledger[last_recovery_token].alive)nested_recoveries++;
          last_recovery_token=t;
          discard_younger(t);
        end
      end else begin
        stale_responses++;
        if(ledger.exists(t)&&ledger[t].writes)begin
          if(ledger[t].uop.destination_fp)begin
            if(dut.fp_owner_q[int'(ledger[t].physical)]!=0&&dut.fp_owner_q[int'(ledger[t].physical)]!=t)late_reuse_cases++;
          end else if(dut.integer_owner_q[int'(ledger[t].physical)]!=0&&dut.integer_owner_q[int'(ledger[t].physical)]!=t)late_reuse_cases++;
        end
      end
      jobs[p].valid=0;
    end
    require(response_count<=1,"CPU11_BACKEND_RESULT_PORT","more than one broadcast");
    if($countones({results[0].valid,results[1].valid,results[2].valid,results[3].valid,results[4].valid})>1)result_conflicts++;
    require(observed_redirect==redirect_expected,"CPU11_BACKEND_RECOVERY","redirect presence");
    if(redirect_expected)begin
      require(redirect_pc==expected_redirect&&last_accept==0,"CPU11_BACKEND_RECOVERY","redirect destination/dispatch gate");
      next_pc=expected_redirect;
    end
    for(int p=0;p<FU_COUNT;p++)begin
      if(jobs[p].valid&&jobs[p].remaining!=0)jobs[p].remaining--;
      if(accepted_issue[p])begin
        t=requests[p].token;
        require(ledger.exists(t)&&ledger[t].alive&&!ledger[t].issued,"CPU11_BACKEND_ISSUE_OWNER","unknown/killed/duplicate operation");
        r=ledger[t];require(requests[p].uop==r.uop,"CPU11_BACKEND_ISSUE_IDENTITY","uop changed while waiting");
        require(requests[p].source_token==r.sources,"CPU11_BACKEND_SOURCE_VERSION","wrong dynamic producer identity");
        require(requests[p].operand==r.operands,"CPU11_BACKEND_SOURCE_VALUE","stale or overwritten captured version");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          if(r.sources[s]!=0)require(ledger[r.sources[s]].completed,"CPU11_BACKEND_DATA_READY","consumer before durable writeback");
          if(r.physical_sources[s]!=(r.uop.source_fp[s]?8'(speculative_pf[r.uop.source_reg[s]]):8'(speculative_px[r.uop.source_reg[s]])))old_source_uses++;
        end
        if(p==FU_SERIAL)begin require(active.size()!=0&&active[0]==t,"CPU11_BACKEND_SERIAL_ORDER","memory/device effect before oldest boundary");serial_issues++;end
        if(p==FU_ALU0||p==FU_ALU1)require(r.uop.kind==OP_ALU||r.uop.kind==OP_CONTROL,"CPU11_BACKEND_FU_CLASS","ALU selection");
        if(p==FU_MDU)require(r.uop.kind==OP_MDU,"CPU11_BACKEND_FU_CLASS","MDU selection");
        if(p==FU_FP)require(r.uop.kind==OP_FP,"CPU11_BACKEND_FU_CLASS","FP selection");
        ledger[t].issued=1;issue_count++;
        require(!jobs[p].valid,"CPU11_BACKEND_UNIT_OWNERSHIP","unit overwritten");
        latency=p==FU_MDU?24:(p==FU_FP?7:(p==FU_SERIAL?13:1));
        if(random_timing)latency+=int'(random_word()%7);
        // Directed high-immediate operations retain their unit substantially
        // longer, including beyond an early branch squash and physical reuse.
        if(r.uop.insn[29]&&p!=FU_SERIAL)latency+=45;
        if(p!=FU_SERIAL)begin jobs[p].valid=1;jobs[p].remaining=32'(latency);jobs[p].response=evaluate(r.uop,requests[p].operand,t);end
      end
    end
    reconstruct_speculation();
    for(int lane=0;lane<WIDTH;lane++)begin
      require(observations[lane].valid==last_accept[lane],"CPU11_BACKEND_ALLOCATION_EVENT","accepted prefix observation");
      if(observations[lane].valid)begin
        r='0;r.alive=1;r.token=observations[lane].token;r.uop=dispatch[lane];
        require(r.token!=0&&r.token>last_token&&!ledger.exists(r.token),"CPU11_BACKEND_TOKEN_IDENTITY","token reuse");last_token=r.token;
        require(observations[lane].uop==r.uop,"CPU11_BACKEND_ALLOCATION_IDENTITY","decoded instruction changed");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          r.operands[s]=r.uop.source_fp[s]?speculative_f[r.uop.source_reg[s]]:speculative_x[r.uop.source_reg[s]];
          r.physical_sources[s]=8'(r.uop.source_fp[s]?speculative_pf[r.uop.source_reg[s]]:speculative_px[r.uop.source_reg[s]]);
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.source_fp[s]&&
            ledger[active[i]].uop.destination==r.uop.source_reg[s])r.sources[s]=active[i];
        end
        require(observations[lane].source_token==r.sources,"CPU11_BACKEND_RENAME_SOURCE","youngest older producer in accepted prefix");
        r.writes=r.uop.destination_valid&&(r.uop.destination_fp||r.uop.destination!=0);
        r.physical=observations[lane].physical_destination;r.stale=observations[lane].stale_destination;
        if(r.writes)begin
          require(int'(r.stale)==(r.uop.destination_fp?speculative_pf[r.uop.destination]:speculative_px[r.uop.destination]),"CPU11_BACKEND_STALE_DESTINATION","wrong displaced version");
          require(r.uop.destination_fp?int'(r.physical)<FP_REGS:(r.physical!=0&&int'(r.physical)<INTEGER_REGS),"CPU11_BACKEND_ALLOCATION_RANGE","physical destination");
          for(int a=0;a<32;a++)require(int'(r.physical)!=(r.uop.destination_fp?committed_pf[a]:committed_px[a]),"CPU11_BACKEND_PREMATURE_RELEASE","allocated committed value");
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.destination_fp)
            require(r.physical!=ledger[active[i]].physical,"CPU11_BACKEND_PREMATURE_RELEASE","allocated pending producer");
          if(r.uop.destination_fp)fp_allocations++;else integer_allocations++;
        end
        r.expected=evaluate(r.uop,r.operands,r.token);r.completed=r.uop.fault;
        ledger[r.token]=r;active.push_back(r.token);allocations++;reconstruct_speculation();
      end
    end
    @(posedge clk);cycles++;
    #1;check_architecture_and_ownership();
    require(cycles<2000000,"CPU11_BACKEND_TIMEOUT","global simulation bound");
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
      require(attempts<2000,"CPU11_BACKEND_DISPATCH_TIMEOUT","no eventual allocation");
    end
    dispatch[0]='0;dispatch[1]='0;
  endtask

  task automatic send_bundle(input uop_t bundle[WIDTH],input int count);
    int remaining,consumed,attempts;
    remaining=count;attempts=0;
    for(int lane=0;lane<WIDTH;lane++)begin dispatch[lane]=bundle[lane];dispatch_valid[lane]=lane<count;end
    while(remaining!=0)begin
      tick();consumed=$countones(last_accept);attempts++;
      require(attempts<2000,"CPU11_BACKEND_WIDE_ACCEPT","accepted prefix eventually drains");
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
      tick();pending=active.size()!=0||data_valid||memory_result.valid||service_result.valid||fabric.pending[0]||fabric.pending[1];
      for(int p=0;p<FU_COUNT;p++)pending|=jobs[p].valid;
      attempts++;
      require(attempts<3000,"CPU11_BACKEND_DRAIN_TIMEOUT","oldest-ready/fair-service progress");
    end while(pending);
    require(int'(debug_state.free_integer)==INTEGER_REGS-32&&int'(debug_state.free_fp)==FP_REGS-32,"CPU11_BACKEND_DRAIN_CONSERVATION","all speculative allocations returned");
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;dispatch_valid=0;issue_ready=0;commit_ready=0;flush=0;manual_replay_valid=0;serial_gate=1;ordinary_gate=1;peer_valid=0;peer_request='0;test_invalidation=0;literal_value=0;
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;results[p]='0;end
    for(int lane=0;lane<WIDTH;lane++)dispatch[lane]='0;
    repeat(2)@(posedge clk);
    #1;ledger.delete();active.delete();last_token=0;expected_order=0;last_recovery_token=0;
    for(int a=0;a<32;a++)begin committed_x[a]=0;committed_f[a]=0;committed_px[a]=32'(a);committed_pf[a]=32'(a);end
    reconstruct_speculation();observed_redirect=0;force_commit_stall=0;force_issue_stall=0;
    rst_n=1;resets++;tick();
  endtask

  int matrix_cells;
  bit mutate_head;
  task automatic set_literal(input int destination,input logic[63:0] value);
    uop_t u;literal_value=value;u=operation(OP_ALU,destination,0,0,0,-1,0,-1,0,0);u.insn[30]=1;u.raw=u.insn;send_one(u);drain();
  endtask
  function automatic uop_t real_operation(input int kind);
    uop_t u;bit writing;writing=kind==4||kind==5;
    u=operation(OP_SERIAL,writing||kind==0?-1:4,0,1,0,(writing||kind==1||kind==2)?2:-1,0,-1,0,0);
    case(kind)
      0:begin u.insn=32'h0000000f;u.serializing=1;u.source_used=0;end
      1:u.insn=32'h0020b22f; // AMOADD.D x4,x2,(x1)
      2:u.insn=32'h1820b22f; // SC.D x4,x2,(x1)
      3:u.insn=32'h0000b203; // LD x4,0(x1), MMIO
      4,5:u.insn=32'h0020b023; // SD x2,0(x1)
      6:begin u.insn=32'h1000b22f;u.source_used[1]=0;end // LR.D precondition
      default:u.insn=32'h0000b203;
    endcase
    u.raw=u.insn;return u;
  endfunction
  task automatic peer_invalidate();
    int old_transactions,budget;old_transactions=int'(fabric.transactions);
    peer_request='0;peer_request.kind=MEM_WRITE;peer_request.addr=64'h80000108;peer_request.wdata=99;peer_request.wstrb=8'hff;peer_request.size=3;peer_request.id=16'hf00d;peer_valid=1;
    budget=0;do begin tick();budget++;require(budget<100,"CPU11_SERIAL_PEER_ACCEPT","peer store arbitration progresses");end while(!fabric.pending[1]);
    peer_valid=0;budget=0;
    while(fabric.pending[1]||fabric.transactions==old_transactions)begin tick();budget++;require(budget<300,"CPU11_SERIAL_PEER_RESPONSE","peer invalidation completes");end
    require(fabric.invalidations>0&&fabric.model_word(64'h80000100)==17,"CPU11_SERIAL_REMOTE_PROBE","actual peer invalidates cached line without changing target word");
  endtask
  task automatic serial_product();
    uop_t target,filler;
    logic[63:0] target_token,older_token,before_checks,before_transactions,before_writes;
    int occupancy,older_port,budget;
    for(int operation_kind=0;operation_kind<6;operation_kind++)for(int occupancy_kind=0;occupancy_kind<3;occupancy_kind++)
    for(int speculation=0;speculation<2;speculation++)for(int invalidation=0;invalidation<2;invalidation++)begin
      reset_machine();random_timing=0;before_checks=checks;occupancy=occupancy_kind==0?2:(occupancy_kind==1?4:8);
      set_literal(1,64'h80000100);set_literal(2,7);set_literal(3,64'h80000310);
      send_one(real_operation(7));drain(); // A real cache read creates a peer-invalidatable copy.
      if(operation_kind==2)begin send_one(real_operation(6));drain();require(fabric.reservation_valid[0],"CPU11_SERIAL_LR_SETUP","real LR creates exact reservation before queued SC");end
      if(operation_kind==3||operation_kind==4)set_literal(1,64'h02000000);
      test_invalidation=invalidation!=0;force_commit_stall=1;force_issue_stall=1;serial_gate=0;ordinary_gate=0;older_token=0;
      if(speculation!=0)begin send_one(operation(OP_MDU,-1,0,0,0,-1,0,-1,0,1));older_token=last_token;end
      target=real_operation(operation_kind);send_one(target);target_token=last_token;
      for(int n=1+(speculation!=0?1:0);n<occupancy;n++)begin
        filler=real_operation(7);filler.destination_valid=0;filler.destination=0;filler.source_reg[0]=3;
        filler.insn=32'h0001b003;filler.raw=filler.insn;send_one(filler);
      end
      require(active.size()==occupancy,"CPU11_SERIAL_QUEUE_OCCUPANCY","actual backend/LSQ speculative queue reaches requested occupancy");
      before_transactions=64'(fabric.transactions);before_writes=64'(fabric.writes);older_port=-1;
      force_issue_stall=0;
      if(speculation!=0)begin
        budget=0;while(older_port<0)begin tick();budget++;require(budget<30,"CPU11_SERIAL_OLDER_ISSUE","older long latency producer became active");for(int p=0;p<FU_COUNT;p++)if(jobs[p].valid&&jobs[p].response.token==older_token)older_port=p;end
        jobs[older_port].remaining=1000;serial_gate=1;ordinary_gate=1;
      end
      repeat(12)tick();
      if(mutate_head&&speculation!=0)ledger[target_token].issued=1;
      require(!ledger[target_token].issued&&64'(fabric.writes)==before_writes,"CPU11_SERIAL_HEAD_AUTHORIZATION","queued nonhead or externally held serial/device operation produces no irreversible effect");
      require(memory_debug.occupancy==16'(occupancy-speculation-(operation_kind<=2?1:0)),"CPU11_SERIAL_LSQ_OCCUPANCY","all remaining live slots contain actual ordinary loads, not empty pressure proxies");
      if(invalidation!=0)peer_invalidate();
      require(active.size()==occupancy,"CPU11_SERIAL_QUEUE_RETAINED","remote coherence does not retire blocked speculative queue");
      if(older_port>=0)jobs[older_port].remaining=0;
      serial_gate=1;ordinary_gate=1;force_commit_stall=0;drain();
      require(ledger[target_token].retired,"CPU11_SERIAL_TARGET_RETIRED","target became oldest and completed exactly once");
      if(operation_kind==2)require(committed_x[4]==64'(invalidation!=0)&&fabric.sc_pass==32'(invalidation==0)&&fabric.sc_fail==32'(invalidation!=0),"CPU11_SERIAL_SC_OUTCOME","actual peer invalidation decides exact LR/SC result");
      if(operation_kind==1)require(fabric.model_word(64'h80000100)==24&&committed_x[4]==17,"CPU11_SERIAL_AMO_VALUE","old result and new authoritative bytes agree with independent AMO arithmetic");
      if(operation_kind==4)require(fabric.msip[0],"CPU11_SERIAL_MMIO_EFFECT","exactly authorised device write becomes visible");
      if(operation_kind==5)require(fabric.model_word(64'h80000100)==7,"CPU11_SERIAL_STORE_EFFECT","ordinary store becomes visible only after head authorization");
      $display("CPU11_MATRIX id=CPU11-V011 group=serial-coherent cell=operation=%0d,occupancy=%0d,speculation=%0d,invalidation=%0d checks=%0d",operation_kind,occupancy,speculation,invalidation,checks-before_checks);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));random_state=seed==0?1:seed;random_timing=0;mutate_lifetime=0;mutate_recovery=0;mutate_head=$test$plusargs("MUTATE_HEAD");
    serial_product();if(mutate_head)$fatal(1,"CPU11_SERIAL_MATRIX_MUTATION_NOT_REACHED");
    require(matrix_cells==72,"CPU11_SERIAL_MATRIX_COUNT","full actual memory operation/queue/speculation/remote invalidation product");
    $display("CPU11_SERIAL_MATRIX_PASS cells=%0d checks=%0d cycles=%0d",matrix_cells,checks,cycles);$finish;
  end
endmodule
