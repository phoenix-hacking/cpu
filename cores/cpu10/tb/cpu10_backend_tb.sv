`timescale 1ns/1ps
// Backend boundary test: independently evaluate synthetic FU transactions,
// dynamic versions, ordered architectural effects, and physical ownership.
// Actual RISC-V decoding/arithmetic are checked by the processor-level suite.
module cpu10_backend_tb #(
  parameter int ENTRIES=8,
  parameter int INTEGER_REGS=36,
  parameter int FP_REGS=36
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic[1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[2];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  issue_t issued[FU_COUNT];
  result_t results[FU_COUNT];
  logic commit_ready,flush,redirect_valid,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t retire0,retire1;
  allocation_t allocated[2];
  backend_debug_t debug_state;
  cpu10_backend #(.ENTRIES(ENTRIES),.INTEGER_REGS(INTEGER_REGS),.FP_REGS(FP_REGS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issued),.result_i(results),.result_ready_o(result_ready),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire0_o(retire0),.retire1_o(retire1),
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
  logic[1:0] last_accept;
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
      require(x[a]===committed_x[a],"CPU10_ARCH_VALUE",$sformatf("x%0d actual=%h expected=%h",a,x[a],committed_x[a]));
      require(f[a]===committed_f[a],"CPU10_ARCH_VALUE",$sformatf("f%0d actual=%h expected=%h",a,f[a],committed_f[a]));
      require(int'(dut.integer_commit_q[a])==committed_px[a]&&int'(dut.fp_commit_q[a])==committed_pf[a],"CPU10_COMMIT_MAP","committed identities");
      require(int'(dut.integer_map_q[a])==speculative_px[a]&&int'(dut.fp_map_q[a])==speculative_pf[a],"CPU10_SPEC_MAP","newest surviving identities");
      expected_free_x[committed_px[a]]=0;expected_free_f[committed_pf[a]]=0;
    end
    foreach(active[i])if(ledger[active[i]].writes)begin
      if(ledger[active[i]].uop.destination_fp)begin
        require(expected_free_f[int'(ledger[active[i]].physical)],"CPU10_DUPLICATE_PHYSICAL","FP allocation aliases another protected version");
        expected_free_f[int'(ledger[active[i]].physical)]=0;
        require(dut.fp_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU10_OWNER","FP generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.fp_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU10_PRF_VALUE","FP durable data");
      end else begin
        require(expected_free_x[int'(ledger[active[i]].physical)],"CPU10_DUPLICATE_PHYSICAL","integer allocation aliases another protected version");
        expected_free_x[int'(ledger[active[i]].physical)]=0;
        require(dut.integer_owner_q[int'(ledger[active[i]].physical)]==active[i],"CPU10_OWNER","integer generation");
        if(ledger[active[i]].completed&&!ledger[active[i]].expected.fault)
          require(dut.integer_data_q[int'(ledger[active[i]].physical)]==ledger[active[i]].expected.value,"CPU10_PRF_VALUE","integer durable data");
      end
    end
    free_x=0;free_f=0;
    for(int p=0;p<INTEGER_REGS;p++)begin
      actual_free=dut.integer_free_q[p];
      if(mutate_recovery&&!mutation_fired&&observed_redirect&&expected_free_x[p])begin
        actual_free=0;mutation_fired=1;
        require(actual_free==expected_free_x[p],"CPU10_RECOVERY_LEAK","injected free-list snapshot leak");
      end
      require(actual_free==expected_free_x[p],"CPU10_LIFETIME","integer free/owned partition");
      if(expected_free_x[p])free_x++;
    end
    for(int p=0;p<FP_REGS;p++)begin
      require(dut.fp_free_q[p]==expected_free_f[p],"CPU10_LIFETIME","FP free/owned partition");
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
      require(!actual_free,"CPU10_LIFETIME","a noncurrent source remains protected for its consumer");
    end
    require(debug_state.occupancy==16'(active.size())&&empty==(active.size()==0),"CPU10_OCCUPANCY","live instruction accounting");
    require(debug_state.free_integer==16'(free_x)&&debug_state.free_fp==16'(free_f),"CPU10_CONSERVATION","free count");
    if(free_x==0)integer_exhaustion++;
    if(free_f==0)fp_exhaustion++;
  endtask

  task automatic commit_event(input retire_t event_record);
    longint unsigned token;
    record_t r;
    if(!event_record.valid)return;
    require(commit_ready&&!flush,"CPU10_COMMIT_GATE","retirement under backpressure/flush");
    require(active.size()>0,"CPU10_RETIRE_PREFIX","retirement without owner");
    token=active.pop_front();r=ledger[token];
    require(r.completed,"CPU10_RETIRE_READY","oldest instruction is not complete");
    require(event_record.pc==r.uop.pc&&event_record.insn==r.uop.raw&&event_record.order==expected_order,"CPU10_RETIRE_IDENTITY","age, PC and instruction");
    require(event_record.trap==r.expected.fault&&event_record.interrupt_taken==r.expected.interrupt_taken,"CPU10_TRAP","trap classification");
    require(event_record.next_pc==r.expected.next_pc,"CPU10_NEXT_PC","successor mismatch");
    if(r.expected.fault)begin
      require(!event_record.rd_write&&!event_record.fp_write&&!event_record.mem_valid&&event_record.fflags==0,"CPU10_PRECISE_FAULT","faulting effects");
      require(event_record.cause==r.expected.cause&&event_record.tval==r.expected.tval,"CPU10_PRECISE_FAULT","fault identity");
      trap_count++;
    end else begin
      require(event_record.rd_write==(r.writes&&!r.uop.destination_fp)&&event_record.fp_write==(r.writes&&r.uop.destination_fp),"CPU10_DESTINATION","destination enable");
      if(r.writes)begin
        if(r.uop.destination_fp)begin
          require(event_record.fd_data==r.expected.value&&event_record.fd==r.uop.destination,"CPU10_RETIRE_VALUE","FP value");
          committed_f[r.uop.destination]=r.expected.value;committed_pf[r.uop.destination]=int'(r.physical);
        end else begin
          require(event_record.rd_data==r.expected.value&&event_record.rd==r.uop.destination,"CPU10_RETIRE_VALUE","integer value");
          committed_x[r.uop.destination]=r.expected.value;committed_px[r.uop.destination]=int'(r.physical);
        end
      end
      require(event_record.fflags==r.expected.flags,"CPU10_FP_FLAGS","precise accrued flags");
      require(event_record.mem_valid==r.expected.mem_valid&&event_record.mem_write==r.expected.mem_write,"CPU10_MEMORY","memory operation");
      if(r.expected.mem_valid)require(event_record.mem_addr==r.expected.mem_addr&&event_record.mem_rdata==r.expected.mem_rdata&&event_record.mem_wdata==r.expected.mem_wdata&&event_record.mem_mask==r.expected.mem_mask,"CPU10_MEMORY","memory identity/value");
    end
    ledger[token].alive=0;ledger[token].retired=1;expected_order++;retire_count++;
  endtask

  task automatic perform_tick();
    retire_t observed0,observed1;
    allocation_t observations[2];
    issue_t requests[FU_COUNT];
    result_t responses[FU_COUNT];
    logic[FU_COUNT-1:0] accepted_issue,accepted_result;
    bit redirect_expected,flush_from_retirement;
    logic[63:0] expected_redirect,branch;
    record_t r;
    longint unsigned t;
    int response_count,latency;
    @(negedge clk);
    commit_ready=!force_commit_stall&&(!random_timing||random_word()%5!=0);
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!jobs[p].valid&&!force_issue_stall&&(!random_timing||random_word()%4!=0);
      results[p]='0;
      if(jobs[p].valid&&jobs[p].remaining==0)results[p]=jobs[p].response;
    end
    #1;
    observed0=retire0;observed1=retire1;observed_redirect=redirect_valid;
    for(int lane=0;lane<2;lane++)observations[lane]=allocated[lane];
    for(int p=0;p<FU_COUNT;p++)begin
      requests[p]=issued[p];responses[p]=results[p];
      accepted_issue[p]=issued[p].valid&&issue_ready[p];accepted_result[p]=results[p].valid&&result_ready[p];
      if(issued[p].valid&&!issue_ready[p])held_requests++;
    end
    last_accept=dispatch_valid&dispatch_ready;
    require(!last_accept[1]||last_accept[0],"CPU10_DISPATCH_PREFIX","lane 1 alone");
    if(last_accept==3)dual_dispatch++;
    if(observed1.valid)begin require(observed0.valid,"CPU10_RETIRE_PREFIX","lane 1 alone");dual_retire++;end
    redirect_expected=0;expected_redirect=0;flush_from_retirement=0;branch=0;
    if(flush)begin
      require(!observed0.valid&&!observed1.valid&&last_accept==0,"CPU10_EXTERNAL_FLUSH","architectural effect under explicit flush");
      discard_younger(0);
    end else begin
      if(observed0.valid&&active.size()!=0)begin
        r=ledger[active[0]];
        if(r.expected.fault||r.expected.serial_flush)begin
          flush_from_retirement=1;redirect_expected=1;expected_redirect=r.expected.next_pc;
        end
      end
      commit_event(observed0);commit_event(observed1);
      if(flush_from_retirement)discard_younger(0);
    end
    response_count=0;
    for(int p=0;p<FU_COUNT;p++)if(accepted_result[p])begin
      response_count++;t=responses[p].token;
      if(ledger.exists(t)&&ledger[t].alive&&ledger[t].issued&&!ledger[t].completed)begin
        require(responses[p]===ledger[t].expected,"CPU10_UNIT_RESPONSE","response data generated from checked operands");
        ledger[t].completed=1;completion_count++;
        if(ledger[t].uop.kind==OP_CONTROL&&!responses[p].fault&&responses[p].next_pc!=ledger[t].uop.predicted_pc)begin
          require(!redirect_expected,"CPU10_REDIRECT_PRIORITY","younger result survived head recovery");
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
    require(response_count<=1,"CPU10_RESULT_PORT","more than one broadcast");
    if($countones({results[0].valid,results[1].valid,results[2].valid,results[3].valid,results[4].valid})>1)result_conflicts++;
    require(observed_redirect==redirect_expected,"CPU10_RECOVERY","redirect presence");
    if(redirect_expected)begin
      require(redirect_pc==expected_redirect&&last_accept==0,"CPU10_RECOVERY","redirect destination/dispatch gate");
      next_pc=expected_redirect;
    end
    for(int p=0;p<FU_COUNT;p++)begin
      if(jobs[p].valid&&jobs[p].remaining!=0)jobs[p].remaining--;
      if(accepted_issue[p])begin
        t=requests[p].token;
        require(ledger.exists(t)&&ledger[t].alive&&!ledger[t].issued,"CPU10_ISSUE_OWNER","unknown/killed/duplicate operation");
        r=ledger[t];require(requests[p].uop==r.uop,"CPU10_ISSUE_IDENTITY","uop changed while waiting");
        require(requests[p].source_token==r.sources,"CPU10_SOURCE_VERSION","wrong dynamic producer identity");
        require(requests[p].operand==r.operands,"CPU10_SOURCE_VALUE","stale or overwritten captured version");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          if(r.sources[s]!=0)require(ledger[r.sources[s]].completed,"CPU10_DATA_READY","consumer before durable writeback");
          if(r.physical_sources[s]!=(r.uop.source_fp[s]?8'(speculative_pf[r.uop.source_reg[s]]):8'(speculative_px[r.uop.source_reg[s]])))old_source_uses++;
        end
        if(p==FU_SERIAL)begin require(active.size()!=0&&active[0]==t,"CPU10_SERIAL_ORDER","memory/device effect before oldest boundary");serial_issues++;end
        if(p==FU_ALU0||p==FU_ALU1)require(r.uop.kind==OP_ALU||r.uop.kind==OP_CONTROL,"CPU10_FU_CLASS","ALU selection");
        if(p==FU_MDU)require(r.uop.kind==OP_MDU,"CPU10_FU_CLASS","MDU selection");
        if(p==FU_FP)require(r.uop.kind==OP_FP,"CPU10_FU_CLASS","FP selection");
        ledger[t].issued=1;issue_count++;
        require(!jobs[p].valid,"CPU10_UNIT_OWNERSHIP","unit overwritten");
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
    for(int lane=0;lane<2;lane++)begin
      require(observations[lane].valid==last_accept[lane],"CPU10_ALLOCATION_EVENT","accepted prefix observation");
      if(observations[lane].valid)begin
        r='0;r.alive=1;r.token=observations[lane].token;r.uop=dispatch[lane];
        require(r.token!=0&&r.token>last_token&&!ledger.exists(r.token),"CPU10_TOKEN_IDENTITY","token reuse");last_token=r.token;
        require(observations[lane].uop==r.uop,"CPU10_ALLOCATION_IDENTITY","decoded instruction changed");
        for(int s=0;s<3;s++)if(r.uop.source_used[s])begin
          r.operands[s]=r.uop.source_fp[s]?speculative_f[r.uop.source_reg[s]]:speculative_x[r.uop.source_reg[s]];
          r.physical_sources[s]=8'(r.uop.source_fp[s]?speculative_pf[r.uop.source_reg[s]]:speculative_px[r.uop.source_reg[s]]);
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.source_fp[s]&&
            ledger[active[i]].uop.destination==r.uop.source_reg[s])r.sources[s]=active[i];
        end
        require(observations[lane].source_token==r.sources,"CPU10_RENAME_SOURCE","youngest older producer in accepted prefix");
        r.writes=r.uop.destination_valid&&(r.uop.destination_fp||r.uop.destination!=0);
        r.physical=observations[lane].physical_destination;r.stale=observations[lane].stale_destination;
        if(r.writes)begin
          require(int'(r.stale)==(r.uop.destination_fp?speculative_pf[r.uop.destination]:speculative_px[r.uop.destination]),"CPU10_STALE_DESTINATION","wrong displaced version");
          require(r.uop.destination_fp?int'(r.physical)<FP_REGS:(r.physical!=0&&int'(r.physical)<INTEGER_REGS),"CPU10_ALLOCATION_RANGE","physical destination");
          for(int a=0;a<32;a++)require(int'(r.physical)!=(r.uop.destination_fp?committed_pf[a]:committed_px[a]),"CPU10_PREMATURE_RELEASE","allocated committed value");
          foreach(active[i])if(ledger[active[i]].writes&&ledger[active[i]].uop.destination_fp==r.uop.destination_fp)
            require(r.physical!=ledger[active[i]].physical,"CPU10_PREMATURE_RELEASE","allocated pending producer");
          if(r.uop.destination_fp)fp_allocations++;else integer_allocations++;
        end
        r.expected=evaluate(r.uop,r.operands,r.token);r.completed=r.uop.fault;
        ledger[r.token]=r;active.push_back(r.token);allocations++;reconstruct_speculation();
      end
    end
    @(posedge clk);cycles++;
    #1;check_architecture_and_ownership();
    require(cycles<50000,"CPU10_TIMEOUT","global simulation bound");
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
    dispatch[0]=first;dispatch[1]=second;dispatch_valid=second_valid?2'b11:2'b01;attempts=0;
    while(dispatch_valid!=0)begin
      tick();attempts++;
      if(last_accept[1])dispatch_valid=0;
      else if(last_accept[0])begin
        if(dispatch_valid[1])begin dispatch[0]=dispatch[1];dispatch[1]='0;dispatch_valid=1;end
        else dispatch_valid=0;
      end
      require(attempts<2000,"CPU10_DISPATCH_TIMEOUT","no eventual allocation");
    end
    dispatch[0]='0;dispatch[1]='0;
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
      require(attempts<3000,"CPU10_DRAIN_TIMEOUT","oldest-ready/fair-service progress");
    end while(pending);
    require(int'(debug_state.free_integer)==INTEGER_REGS-32&&int'(debug_state.free_fp)==FP_REGS-32,"CPU10_DRAIN_CONSERVATION","all speculative allocations returned");
  endtask
  task automatic reset_machine();
    @(negedge clk);rst_n=0;dispatch_valid=0;issue_ready=0;commit_ready=0;flush=0;
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;results[p]='0;end
    for(int lane=0;lane<2;lane++)dispatch[lane]='0;
    repeat(2)@(posedge clk);
    #1;ledger.delete();active.delete();last_token=0;expected_order=0;last_recovery_token=0;
    for(int a=0;a<32;a++)begin committed_x[a]=0;committed_f[a]=0;committed_px[a]=32'(a);committed_pf[a]=32'(a);end
    reconstruct_speculation();observed_redirect=0;force_commit_stall=0;force_issue_stall=0;
    rst_n=1;resets++;tick();
  endtask

  initial begin : campaign
    uop_t a,b,c,d;
    int destination,s0,s1;
    bit fp_namespace;
    longint unsigned first_writer,waiting_branch;
    void'($value$plusargs("SEED=%d",seed));random_state=seed==0?1:seed;
    mutate_lifetime=$test$plusargs("MUTATE_LIFETIME");mutate_recovery=$test$plusargs("MUTATE_RECOVERY");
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
    require(int'(debug_state.occupancy)==ENTRIES,"CPU10_QUEUE_PRESSURE","queue full without consuming PRF destinations");
    dispatch[0]=operation(OP_ALU,0,0,0,0,-1,0,-1,0,19);dispatch_valid=1;tick();
    require(last_accept==0,"CPU10_QUEUE_PRESSURE","allocation into full queue");queue_full_cases++;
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
      require(ledger[waiting_branch].alive&&!ledger[waiting_branch].completed,"CPU10_SNAPSHOT_LINEAGE","branch must still be unresolved");
      send_one(operation(ns==0?OP_ALU:OP_FP,2,ns[0],0,ns[0],-1,0,-1,0,23));
      require(ledger[last_token].physical==1,"CPU10_SNAPSHOT_LINEAGE","reuse the prebranch-owned, older-commit-freed physical location");
      snapshot_reuse_cases++;drain();
      require(ns==0?committed_x[2]==0:committed_f[2]==0,"CPU10_SNAPSHOT_LINEAGE","postbranch writer was squashed");
      require(ns==0?dut.integer_free_q[1]:dut.fp_free_q[1],"CPU10_SNAPSHOT_LINEAGE","reclaimed register did not leak");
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
    require(debug_state.free_integer==0,"CPU10_RESET_PRESSURE","reset an exhausted free list");
    reset_machine();drain();scenarios[11]=1;
    require(scenarios==12'hfff,"CPU10_SCENARIO_GATES","all baseline requirement groups exercised");
    require(allocations>500&&retire_count>400&&checks>10000,"CPU10_NONVACUOUS","executed work");
    require(branch_recoveries>10&&killed>10&&stale_responses>0&&trap_count>=12,"CPU10_NONVACUOUS","recovery/fault work");
    require(snapshot_reuse_cases==2&&late_reuse_cases>0&&nested_recoveries>0&&queue_full_cases>0,"CPU10_NONVACUOUS","exact recovery lineages");
    require(integer_exhaustion>0&&fp_exhaustion>0&&old_source_uses>0,"CPU10_NONVACUOUS","lifetime pressure");
    require(dual_dispatch>0&&dual_retire>0&&held_requests>0&&result_conflicts>0&&serial_issues>0,"CPU10_NONVACUOUS","concurrent scheduling");
    if(mutate_lifetime||mutate_recovery)$fatal(1,"CPU10_MUTATION_NOT_REACHED");
    $display("CPU10_BACKEND_PASS seed=%0d entries=%0d integer_regs=%0d fp_regs=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retired=%0d traps=%0d recoveries=%0d killed=%0d stale=%0d dual_dispatch=%0d dual_retire=%0d integer_allocations=%0d fp_allocations=%0d integer_exhaustion=%0d fp_exhaustion=%0d old_sources=%0d held=%0d result_conflicts=%0d serial=%0d resets=%0d snapshot_reuse=%0d late_reuse=%0d nested_recoveries=%0d full_queue=%0d scenarios=%0d",seed,ENTRIES,INTEGER_REGS,FP_REGS,checks,cycles,allocations,issue_count,completion_count,retire_count,trap_count,branch_recoveries,killed,stale_responses,dual_dispatch,dual_retire,integer_allocations,fp_allocations,integer_exhaustion,fp_exhaustion,old_source_uses,held_requests,result_conflicts,serial_issues,resets,snapshot_reuse_cases,late_reuse_cases,nested_recoveries,queue_full_cases,scenarios);
    $finish;
  end
endmodule
