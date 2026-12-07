`timescale 1ns/1ps
// Backend boundary test: independently evaluate synthetic FU transactions,
// dynamic versions, ordered architectural effects, and physical ownership.
// Actual RISC-V decoding/arithmetic are checked by the processor-level suite.
module cpu13_backend_matrix_tb #(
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
  bit store_translation_block,offer_block,return_block,physical_pending;
  int physical_delay;data_rsp_t physical_response;
  logic[63:0] physical_word=17,expected_load_value=17;
  translate_req_t translation_jobs[$];
  bit offered[longint unsigned];
  assign replay_valid=lsq_replay||manual_replay_valid;
  assign replay_token=lsq_replay?lsq_replay_token:manual_replay_token;
  assign replay_pc=lsq_replay?lsq_replay_pc:manual_replay_pc;
  cpu11_lsq #(.ENTRIES(ENTRIES)) lsq(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_BLIND),.live_i(live),.snoop_valid_i(1'b0),.snoop_addr_i(64'b0),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(memory_result),.result_ready_i(memory_ready),.issue_o(memory_issue),.issue_token_o(memory_token),
    .replay_valid_o(lsq_replay),.replay_token_o(lsq_replay_token),.replay_pc_o(lsq_replay_pc),
    .event_o(memory_event),.completion_o(memory_completion),.replay_o(memory_replay),.translation_o(memory_translation),.debug_o(memory_debug));
  allocation_t allocated[WIDTH];
  backend_debug_t debug_state;
  cpu13_backend #(.ENTRIES(ENTRIES),.WIDTH(WIDTH),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.fusion_enable_i(1'b0),.single_step_i(1'b0),.fusion_issue_o(),.fusion_issue_ready_i(1'b0),.fusion_result_i('{default:'0}),.fusion_result_ready_o(),.fusion_debug_o(),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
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
    if(u.insn[6:0]==7'h03||u.insn[6:0]==7'h23)begin
      r.mem_valid=1;r.mem_write=u.insn[6:0]==7'h23;r.mem_addr=64'h80000100;r.mem_mask=8'hff;
      r.mem_wdata=r.mem_write?operands[1]:0;r.mem_rdata=r.mem_write?0:expected_load_value;
      r.value=r.mem_write?0:expected_load_value;r.serial_flush=0;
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
    tx_ready=1;translation_index=-1;
    foreach(translation_jobs[i])if(!translation_jobs[i].store||!store_translation_block)translation_index=i;
    tx_rsp_valid=translation_index>=0;tx_rsp='0;
    if(tx_rsp_valid)begin tx_rsp.token=translation_jobs[translation_index].token;tx_rsp.pa=64'h80000100;end
    data_ready=!physical_pending&&!offer_block;
    data_rsp_valid=physical_pending&&physical_delay==0&&!return_block;data_rsp=physical_response;
    commit_ready=!force_commit_stall&&(!random_timing||random_word()%5!=0);
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!jobs[p].valid&&!force_issue_stall&&(!random_timing||random_word()%4!=0);
      results[p]='0;
      if(jobs[p].valid&&jobs[p].remaining==0)results[p]=jobs[p].response;
    end
    #1;
    if(data_valid)offered[data.token]=1;
    exact_cutoff=0;
    if(tx_rsp_valid&&translation_jobs[translation_index].store)foreach(active[i])begin
      if(ledger[active[i]].uop.insn[6:0]==7'h03&&active[i]>tx_rsp.token&&offered.exists(active[i]))
        if(exact_cutoff==0||active[i]<exact_cutoff)exact_cutoff=active[i];
    end
    require(lsq_replay==(exact_cutoff!=0)&&(!lsq_replay||lsq_replay_token==exact_cutoff),"CPU11_BACKEND_MATRIX_EXACT_REPLAY","actual late-store detector selects independently enumerated observed reader");
    if(tx_rsp_valid)translation_jobs.delete(translation_index);
    if(tx_valid&&tx_ready)translation_jobs.push_back(tx);
    if(data_rsp_valid&&data_rsp_ready)physical_pending=0;
    if(physical_pending&&physical_delay>0)physical_delay--;
    if(data_valid&&data_ready)begin
      physical_pending=1;physical_delay=3;physical_response='0;physical_response.token=data.token;
      if(data.request.kind==MEM_READ)physical_response.response.rdata=physical_word;
      else begin require(data.request.kind==MEM_WRITE,"CPU11_BACKEND_MATRIX_MEMORY_KIND","ordinary physical write");physical_word=data.request.wdata;end
    end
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
        jobs[p].valid=1;jobs[p].remaining=32'(latency);
        jobs[p].response=evaluate(r.uop,requests[p].operand,t);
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
      tick();pending=active.size()!=0||physical_pending||translation_jobs.size()!=0||data_valid||memory_result.valid;
      for(int p=0;p<FU_COUNT;p++)pending|=jobs[p].valid;
      attempts++;
      require(attempts<3000,"CPU11_BACKEND_DRAIN_TIMEOUT","oldest-ready/fair-service progress");
    end while(pending);
    require(int'(debug_state.free_integer)==INTEGER_REGS-32&&int'(debug_state.free_fp)==FP_REGS-32,"CPU11_BACKEND_DRAIN_CONSERVATION","all speculative allocations returned");
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;dispatch_valid=0;issue_ready=0;commit_ready=0;flush=0;manual_replay_valid=0;store_translation_block=0;offer_block=0;return_block=0;physical_pending=0;tx_ready=0;tx_rsp_valid=0;data_ready=0;data_rsp_valid=0;tx_rsp='0;data_rsp='0;translation_jobs.delete();offered.delete();physical_word=17;expected_load_value=17;
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;results[p]='0;end
    for(int lane=0;lane<WIDTH;lane++)dispatch[lane]='0;
    repeat(2)@(posedge clk);
    #1;ledger.delete();active.delete();last_token=0;expected_order=0;last_recovery_token=0;
    for(int a=0;a<32;a++)begin committed_x[a]=0;committed_f[a]=0;committed_px[a]=32'(a);committed_pf[a]=32'(a);end
    reconstruct_speculation();observed_redirect=0;force_commit_stall=0;force_issue_stall=0;
    rst_n=1;resets++;tick();
  endtask

  int matrix_cells;
  function automatic uop_t memory_operation(input bit writing,input int destination=1);
    uop_t u;u=operation(OP_SERIAL,writing?-1:destination,0,0,0,writing?0:-1,0,-1,0,0);
    u.insn=writing?32'h10003023:32'h10003003;u.raw=u.insn;return u;
  endfunction
  task automatic memory_product();
    logic[63:0] load_token,store_token,descendant[3],before_checks,before_replays;
    int attempts;bit complete_chain;
    for(int latency_class=0;latency_class<3;latency_class++)for(int depth=0;depth<4;depth++)
    for(int state=0;state<3;state++)for(int boundary=0;boundary<2;boundary++)begin
      reset_machine();random_timing=0;force_commit_stall=1;store_translation_block=1;offer_block=state==0;return_block=state==1;
      before_checks=checks;before_replays=inclusive_replays;
      send_one(memory_operation(1));store_token=last_token;
      send_one(memory_operation(0));load_token=last_token;
      for(int d=0;d<depth;d++)begin send_one(operation(OP_ALU,d+2,0,d+1,0,-1,0,-1,0,d+3));descendant[d]=last_token;end
      attempts=0;complete_chain=0;
      while(!complete_chain)begin
        tick();attempts++;require(attempts<150,"CPU11_BACKEND_MATRIX_REACH","requested memory completion phase reached");
        case(state)
          0:complete_chain=offered.exists(load_token)&&!ledger[load_token].issued;
          1:complete_chain=ledger[load_token].issued&&!ledger[load_token].completed;
          default:begin complete_chain=ledger[load_token].completed;for(int d=0;d<depth;d++)complete_chain&=ledger[descendant[d]].completed;end
        endcase
      end
      repeat(latency_class==0?0:(latency_class==1?3:9))tick();
      require(state==0?!ledger[load_token].issued:(state==1?!ledger[load_token].completed:ledger[load_token].completed),"CPU11_BACKEND_MATRIX_PHASE","load phase remains held until detection");
      force_commit_stall=boundary==0;store_translation_block=0;tick();
      require(inclusive_replays==before_replays+1&&!ledger[load_token].alive&&ledger[store_token].alive,"CPU11_BACKEND_MATRIX_CUTOFF","real late-store recovery removes load and preserves older store");
      for(int d=0;d<depth;d++)require(!ledger[descendant[d]].alive&&!ledger[descendant[d]].retired,"CPU11_BACKEND_MATRIX_DESCENDANTS","every contaminated pending/completed descendant is reclaimed");
      offer_block=0;return_block=0;force_commit_stall=0;drain();
      for(int d=0;d<=depth;d++)require(committed_x[d+1]==0,"CPU11_BACKEND_MATRIX_NO_EFFECT","stale value and descendants never became architectural");
      require(physical_word==0,"CPU11_BACKEND_MATRIX_STORE_PRESERVED","older authorised store survives recovery");
      expected_load_value=0;send_one(memory_operation(0));
      for(int d=0;d<depth;d++)send_one(operation(OP_ALU,d+2,0,d+1,0,-1,0,-1,0,d+3));
      drain();require(committed_x[1]==0,"CPU11_BACKEND_MATRIX_CORRECTED_LOAD","new dynamic load reads actual store bytes");
      $display("CPU11_MATRIX id=CPU11-V002 group=late-store-chain cell=latency=%0d,depth=%0d,state=%0d,boundary=%0d checks=%0d",latency_class,depth,state,boundary,checks-before_checks);matrix_cells++;
    end
  endtask

  // All recovery decisions are evaluated against the independent dynamic-age
  // ledger. Faults are oldest-only; branch/replay ages are permuted. Returning
  // and already-completed reader states are checked with retire readiness.
  task automatic priority_product();
    uop_t a,b,fault;
    logic[63:0] reader,branch_token,before_checks,before_traps;
    int branch_port,reader_port,attempts;
    for(int causes=0;causes<5;causes++)for(int ages=0;ages<2;ages++)
    for(int completion=0;completion<2;completion++)for(int retire_ready_kind=0;retire_ready_kind<2;retire_ready_kind++)begin
      reset_machine();random_timing=0;force_commit_stall=1;force_issue_stall=1;before_checks=checks;before_traps=trap_count;
      if(causes>=3)begin fault=operation(OP_ALU,7,0,0,0,-1,0,-1,0,1);fault.fault=1;fault.cause=13;fault.tval=64'hbad0;send_one(fault);end
      a=operation(OP_CONTROL,-1,0,0,0,-1,0,-1,0,32'h800);
      b=operation(OP_ALU,1,0,0,0,-1,0,-1,0,31);
      if(ages==0)begin send_pair(a,b);branch_token=last_token-1;reader=last_token;end
      else begin send_pair(b,a);reader=last_token-1;branch_token=last_token;end
      force_issue_stall=0;branch_port=-1;reader_port=-1;attempts=0;
      while(branch_port<0||reader_port<0)begin
        tick();attempts++;require(attempts<30,"CPU11_BACKEND_MATRIX_PRIORITY_ISSUE","two independent FUs became active");
        for(int p=0;p<FU_COUNT;p++)if(jobs[p].valid)begin
          if(jobs[p].response.token==branch_token)begin branch_port=p;jobs[p].remaining=100;end
          if(jobs[p].response.token==reader)begin reader_port=p;jobs[p].remaining=100;end
        end
      end
      if(completion==0)begin jobs[reader_port].remaining=0;tick();require(ledger[reader].completed,"CPU11_BACKEND_MATRIX_PRIORITY_COMPLETED","reader complete before event");end
      else jobs[reader_port].remaining=0;
      if(causes==0)begin // Replay alone: branch is a correctly predicted control.
        ledger[branch_token].expected.next_pc=ledger[branch_token].uop.predicted_pc;
        jobs[branch_port].response.next_pc=ledger[branch_token].expected.next_pc;
      end
      jobs[branch_port].remaining=0;
      manual_replay_valid=causes==0||causes==2||causes==4;manual_replay_token=reader;manual_replay_pc=ledger[reader].uop.pc;
      force_commit_stall=retire_ready_kind==0;tick();manual_replay_valid=0;force_commit_stall=0;drain();
      if(causes>=3)require(trap_count==before_traps+1&&committed_x[1]==0,"CPU11_BACKEND_MATRIX_PRECISE_HEAD","head fault retains precise retirement after competing recovery");
      if(causes==0||causes==2||causes==4)require(!ledger[reader].retired,"CPU11_BACKEND_MATRIX_REPLAY_RETIRE","detected reader did not retire on recovery edge");
      $display("CPU11_MATRIX id=CPU11-V012 group=recovery-priority cell=causes=%0d,ages=%0d,completion=%0d,retirement=%0d checks=%0d",causes,ages,completion,retire_ready_kind,checks-before_checks);matrix_cells++;
    end
  endtask
  task automatic wide_product();
    uop_t bundle[WIDTH],u;
    bit ns,matching,shortage;int prefill,presented,actual_prefix;
    logic[63:0] before_checks,token_before,before_traps;
    for(int distinguished=0;distinguished<WIDTH;distinguished++)for(int prefix=0;prefix<=WIDTH;prefix++)
    for(int graph=0;graph<8;graph++)for(int condition=0;condition<6;condition++)begin
      ns=graph>=5;matching=(condition==1&&!ns)||(condition==2&&ns);
      if((condition==1||condition==2)&&!matching&&prefix<WIDTH)continue;
      reset_machine();random_timing=0;force_commit_stall=1;force_issue_stall=1;before_checks=checks;before_traps=trap_count;
      shortage=condition>=1&&condition<=4;presented=shortage?WIDTH:prefix;prefill=0;
      if(condition==1||condition==2)prefill=(condition==1?INTEGER_REGS:FP_REGS)-32-(matching?prefix:0);
      if(condition==3||condition==4)prefill=ENTRIES-prefix;
      for(int n=0;n<prefill;n++)begin
        u=operation(condition==2?OP_FP:OP_ALU,(condition<=2)?10+n%10:-1,condition==2,0,condition==2,-1,0,-1,0,n+1);
        send_one(u);
      end
      if(condition==3)begin
        force_issue_stall=0;
        repeat(ENTRIES*5+20)tick();
        foreach(active[i])require(ledger[active[i]].completed,"CPU12_MATRIX_ROB_RESIDENTS","ROB pressure consists of completed entries retained by retirement blockage");
        force_issue_stall=1;
      end
      if(condition==4)foreach(active[i])require(!ledger[active[i]].issued,"CPU12_MATRIX_IQ_RESIDENTS","shared reservation queue pressure consists of unissued entries");
      for(int lane=0;lane<WIDTH;lane++)begin
        case(graph)
          0:bundle[lane]=operation(OP_ALU,1+lane,0,0,0,-1,0,-1,0,lane+11);
          1:bundle[lane]=operation(OP_ALU,1+lane,0,lane==0?0:lane,0,-1,0,-1,0,lane+11);
          2:bundle[lane]=operation(OP_ALU,1,0,0,0,-1,0,-1,0,lane+11);
          3:bundle[lane]=operation(OP_ALU,lane==0?2:1,0,lane==0?1:0,0,-1,0,-1,0,lane+11);
          4:bundle[lane]=operation(OP_ALU,1,0,lane==0?0:1,0,-1,0,-1,0,lane+11);
          5:bundle[lane]=operation(OP_FP,1+lane,1,lane==0?0:lane,1,-1,0,-1,0,lane+11);
          6:bundle[lane]=operation(OP_FP,1,1,0,1,-1,0,-1,0,lane+11);
          default:bundle[lane]=operation(OP_FP,1,1,lane==0?0:1,1,-1,0,-1,0,lane+11);
        endcase
        if(condition==5&&lane==distinguished)begin bundle[lane].fault=1;bundle[lane].cause=13;bundle[lane].tval=64'hbad000+64'(lane);end
        dispatch[lane]=bundle[lane];dispatch_valid[lane]=lane<presented;
      end
      token_before=last_token;tick();actual_prefix=$countones(last_accept);
      require(actual_prefix==prefix,"CPU12_MATRIX_PREFIX",$sformatf("distinguished=%0d graph=%0d condition=%0d prefix actual=%0d expected=%0d",distinguished,graph,condition,actual_prefix,prefix));
      require(last_accept[distinguished]==(distinguished<prefix),"CPU12_MATRIX_LANE","selected accepted/rejected lane agrees with prefix");
      for(int lane=0;lane<WIDTH;lane++)if(lane<prefix)begin
        require(ledger.exists(token_before+64'(lane+1))&&ledger[token_before+64'(lane+1)].uop==bundle[lane],"CPU12_MATRIX_ALLOCATED_LANE","exact dynamic allocation belongs to supplied lane");
      end
      dispatch_valid=0;force_issue_stall=0;force_commit_stall=0;drain();
      if(condition==5)begin
        require(trap_count==before_traps+64'(distinguished<prefix),"CPU12_MATRIX_FAULT_LANE","only an accepted fault lane traps");
        for(int lane=0;lane<prefix;lane++)require(ledger[token_before+64'(lane+1)].retired==(lane<=distinguished),"CPU12_MATRIX_PRECISE_PREFIX","fault prevents every younger accepted lane from retiring");
      end else for(int lane=0;lane<prefix;lane++)require(ledger[token_before+64'(lane+1)].retired,"CPU12_MATRIX_RETIRE_LANE","all accepted nonfaulting lanes retire with checked youngest-older values");
      $display("CPU12_MATRIX id=CPU12-V012 group=wide-prefix cell=lane=%0d,prefix=%0d,graph=%0d,condition=%0d checks=%0d",distinguished,prefix,graph,condition,checks-before_checks);matrix_cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));random_state=seed==0?1:seed;random_timing=0;
    mutate_lifetime=0;mutate_recovery=$test$plusargs("MUTATE_RECOVERY");
    if(CPU_ID==11)begin memory_product();priority_product();require(matrix_cells==112,"CPU11_BACKEND_MATRIX_COUNT","late-store and recovery products complete");end
    else begin wide_product();require(WIDTH==4&&matrix_cells==832,"CPU12_BACKEND_MATRIX_COUNT","all legal wide-prefix interaction cells");end
    if(mutate_recovery)$fatal(1,"CPU11_BACKEND_MATRIX_MUTATION_NOT_REACHED");
    $display("CPU11_BACKEND_MATRIX_PASS cpu=%0d width=%0d cells=%0d checks=%0d cycles=%0d",CPU_ID,WIDTH,matrix_cells,checks,cycles);$finish;
  end
endmodule
