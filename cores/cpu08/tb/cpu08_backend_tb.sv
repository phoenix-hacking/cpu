`timescale 1ns/1ps
// This boundary suite supplies deterministic FU payloads. Numerical ISA
// semantics are checked separately by the real-core retirement reference.
module cpu08_backend_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  localparam int ENTRIES=4;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic[1:0] dv,dr;
  uop_t di[2];
  logic[FU_COUNT-1:0] ir,rr;
  issue_t iq[FU_COUNT];
  result_t rq[FU_COUNT];
  logic commit_ready,flush,redirect,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t r0,r1;
  allocation_t allocation[2];
  backend_debug_t debug;
  cpu08_backend #(.ENTRIES(ENTRIES)) dut(.clk_i(clk),.rst_ni(rst_n),
    .dispatch_valid_i(dv),.dispatch_i(di),.dispatch_ready_o(dr),
    .issue_ready_i(ir),.issue_o(iq),.result_i(rq),.result_ready_o(rr),
    .commit_ready_i(commit_ready),.flush_i(flush),.retire0_o(r0),.retire1_o(r1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));

  typedef struct packed {
    logic[63:0] token;
    uop_t u;
    logic[2:0][63:0] operand,producer;
    result_t expected;
    logic issued,done;
    logic [$clog2(ENTRIES)-1:0] slot;
  } record_t;
  record_t ledger[$];
  record_t history[logic[63:0]];
  int model_head,stale_reuse;
  bit mutate_stale,mutate_early,mutation_used;
  logic [63:0] stale_target,stale_value;
  uop_t feed[$];
  logic[63:0] architectural_x[32],architectural_f[32],shadow_x[32],shadow_f[32];
  result_t jobs[FU_COUNT];
  bit job_active[FU_COUNT];
  int job_left[FU_COUNT],result_wait[FU_COUNT];
  logic[63:0] order_expected,last_token,pc_allocator;
  int unsigned random_state;
  int seed,cycles,checks,allocations,issues,completions,retirements;
  int out_of_order,dependencies,waw_waits,full_waits,conflicts,stales,redirects,traps;
  int serial_issues,reset_overlaps,phases,held_issue_checks;
  bit saw_redirect,saw_trap,slow_alu;
  int commit_pause;
  bit held_valid[FU_COUNT];
  issue_t held[FU_COUNT];

  function automatic int random_value();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return int'(random_state&32'h7fffffff);
  endfunction
  function automatic int locate(input logic[63:0] token);
    for(int j=0;j<ledger.size();j++)if(ledger[j].token==token)return j;
    return -1;
  endfunction
  function automatic uop_t operation(input op_kind_t kind,input int rd,ra,rb,immediate,input bit fp=0);
    uop_t u;
    u='0;u.pc=pc_allocator;pc_allocator+=4;u.predicted_pc=u.pc+4;
    u.insn={12'(immediate),5'(ra),3'b000,5'(rd),7'h13};u.raw=u.insn;u.length=4;u.privilege=PRIV_M;
    u.kind=kind;u.destination_valid=fp||rd!=0;u.destination_fp=fp;u.destination=5'(rd);
    u.source_used=3'b001;u.source_fp=fp?3'b011:3'b000;u.source_reg[0]=5'(ra);u.source_reg[1]=5'(rb);
    if(kind==OP_MDU||kind==OP_FP||kind==OP_CONTROL||rb!=0)u.source_used=3'b011;
    if(kind==OP_CONTROL)begin
      u.insn={7'b0000000,5'(rb),5'(ra),3'b000,5'b10000,7'h63};u.raw=u.insn;u.destination_valid=0;
    end
    return u;
  endfunction
  function automatic result_t value_for(input uop_t u,input logic[2:0][63:0] operands);
    result_t v;
    logic[63:0] immediate;
    v='0;v.valid=1;v.next_pc=u.pc+64'(u.length);
    immediate={{52{u.insn[31]}},u.insn[31:20]};
    case(u.kind)
      OP_MDU:v.value=operands[0]*operands[1];
      OP_FP:begin v.value=operands[0]+operands[1]+immediate;v.flags=5'(u.insn[24:20]);end
      OP_CONTROL:if(operands[0]==operands[1])v.next_pc=u.pc+16;
      OP_SERIAL:begin
        v.value=64'h7000+operands[0]+immediate;
        v.mem_valid=1;v.mem_addr=operands[0]+immediate;v.mem_rdata=v.value;v.mem_mask=8'hff;
      end
      default:v.value=operands[0]+operands[1]+immediate;
    endcase
    if(u.fault)begin v.fault=1;v.cause=u.cause;v.tval=u.tval;v.next_pc=u.pc;end
    return v;
  endfunction
  task automatic rebuild_shadow;
    for(int r=0;r<32;r++)begin shadow_x[r]=architectural_x[r];shadow_f[r]=architectural_f[r];end
    for(int j=0;j<ledger.size();j++)begin
      if(ledger[j].u.destination_valid&&!ledger[j].expected.fault)begin
        if(ledger[j].u.destination_fp)shadow_f[ledger[j].u.destination]=ledger[j].expected.value;
        else if(ledger[j].u.destination!=0)shadow_x[ledger[j].u.destination]=ledger[j].expected.value;
      end
    end
  endtask
  task automatic check_retirement(input retire_t event_value);
    record_t e;
    if(!event_value.valid)return;
    if(ledger.size()==0)$fatal(1,"CPU08_UNIT_EMPTY_RETIRE");
    e=ledger.pop_front();model_head=(model_head+1)%ENTRIES;
    if(mutate_stale&&!mutation_used&&stale_target!=0&&e.token==stale_target)begin
      // Substitute a genuine killed producer's late value only in the observed
      // new owner's retirement, after exact circular-slot reuse was observed.
      if(event_value.rd_write)event_value.rd_data=stale_value;
      else if(event_value.fp_write)event_value.fd_data=stale_value;
      else $fatal(1,"CPU08_STALE_MUTATION_TARGET_HAS_NO_DESTINATION");
      mutation_used=1;
    end
    if(!e.done||event_value.order!=order_expected||event_value.pc!=e.u.pc||event_value.insn!=e.u.raw||
       event_value.trap!=e.expected.fault||event_value.next_pc!=e.expected.next_pc)
      $fatal(1,"CPU08_UNIT_RETIRE_ORDER pc=%h expected=%h done=%b order=%0d",event_value.pc,e.u.pc,e.done,event_value.order);
    if(event_value.trap)begin
      if(event_value.cause!=e.expected.cause||event_value.tval!=e.expected.tval||event_value.rd_write||event_value.fp_write||event_value.mem_valid)
        $fatal(1,"CPU08_UNIT_TRAP_PRECISION");
      ledger.delete();feed.delete();traps++;saw_trap=1;
    end else begin
      if(event_value.rd_write!=(e.u.destination_valid&&!e.u.destination_fp&&e.u.destination!=0)||
         event_value.fp_write!=(e.u.destination_valid&&e.u.destination_fp)||event_value.fflags!=e.expected.flags)
        $fatal(1,"CPU08_UNIT_RETIRE_EFFECT");
      if(event_value.rd_write)begin
        if(event_value.rd!=e.u.destination||event_value.rd_data!=e.expected.value)$fatal(1,"CPU08_UNIT_ORDERED_VALUE");
        architectural_x[event_value.rd]=e.expected.value;
      end
      if(event_value.fp_write)begin
        if(event_value.fd!=e.u.destination||event_value.fd_data!=e.expected.value)$fatal(1,"CPU08_UNIT_FP_VALUE");
        architectural_f[event_value.fd]=e.expected.value;
      end
      if(event_value.mem_valid!=e.expected.mem_valid||event_value.mem_mask!=e.expected.mem_mask||
         event_value.mem_addr!=e.expected.mem_addr||event_value.mem_rdata!=e.expected.mem_rdata)
        $fatal(1,"CPU08_UNIT_SERIAL_EFFECT");
    end
    order_expected++;retirements++;checks++;
  endtask

  task automatic step;
    int accepted,index,branch_index,valid_count;
    record_t e;
    uop_t ignored;
    bit early_write,early_fp;
    logic [4:0] early_destination;
    logic [63:0] early_value;
    early_write=0;early_fp=0;early_destination=0;early_value=0;
    @(negedge clk);
    dv=0;di[0]='0;di[1]='0;
    if(feed.size()>0)begin dv[0]=1;di[0]=feed[0];end
    if(feed.size()>1)begin dv[1]=1;di[1]=feed[1];end
    commit_ready=commit_pause==0;if(commit_pause>0)commit_pause--;
    for(int p=0;p<FU_COUNT;p++)begin
      if(job_active[p]&&job_left[p]>0)job_left[p]--;
      ir[p]=!job_active[p]&&(random_value()%5!=0);
      rq[p]=jobs[p];rq[p].valid=job_active[p]&&job_left[p]==0;
    end
    #1;
    @(posedge clk);
    cycles++;if(cycles>100000)$fatal(1,"CPU08_UNIT_TIMEOUT");
    if(dv[0]&&!dr[0])begin
      if(ledger.size()==ENTRIES)full_waits++;
      else if(di[0].destination_valid)waw_waits++;
    end
    check_retirement(r0);check_retirement(r1);
    if(flush)begin ledger.delete();feed.delete();end
    valid_count=0;branch_index=-1;
    for(int p=0;p<FU_COUNT;p++)begin
      if(rq[p].valid)valid_count++;
      if(rq[p].valid&&!rr[p])begin result_wait[p]++;if(result_wait[p]>FU_COUNT+1)$fatal(1,"CPU08_UNIT_RESULT_FAIRNESS");end
      if(rq[p].valid&&rr[p])begin
        index=locate(rq[p].token);
        if(index<0)begin
          stales++;
          if(!history.exists(rq[p].token))$fatal(1,"CPU08_UNIT_UNKNOWN_STALE_OWNER");
          for(int j=0;j<ledger.size();j++)if(ledger[j].slot==history[rq[p].token].slot)begin
            stale_reuse++;
            if(mutate_stale&&!mutation_used&&stale_target==0&&ledger[j].u.destination_valid&&
               ledger[j].expected.value!=rq[p].value)begin
              stale_target=ledger[j].token;stale_value=rq[p].value;
              $display("CPU08_STALE_REUSE old_token=%0d new_token=%0d slot=%0d",rq[p].token,stale_target,ledger[j].slot);
            end
          end
        end else begin
          if(!ledger[index].issued||ledger[index].done)$fatal(1,"CPU08_UNIT_COMPLETION_IDENTITY");
          ledger[index].done=1;completions++;
          if(index!=0)begin
            out_of_order++;
            if(mutate_early&&!mutation_used&&ledger[index].u.destination_valid&&
               ledger[index].expected.value!=(ledger[index].u.destination_fp?
                 architectural_f[ledger[index].u.destination]:architectural_x[ledger[index].u.destination]))begin
              early_write=1;early_fp=ledger[index].u.destination_fp;
              early_destination=ledger[index].u.destination;early_value=ledger[index].expected.value;
            end
          end
          if(ledger[index].u.kind==OP_CONTROL&&ledger[index].expected.next_pc!=ledger[index].u.predicted_pc)
            branch_index=index;
        end
        job_active[p]=0;result_wait[p]=0;
      end
    end
    if(valid_count>1)conflicts++;
    if(branch_index>=0)begin
      if(!redirect||redirect_pc!=ledger[branch_index].expected.next_pc)$fatal(1,"CPU08_UNIT_BRANCH_REDIRECT");
      while(ledger.size()>branch_index+1)ledger.delete(ledger.size()-1);
      feed.delete();saw_redirect=1;redirects++;
    end
    for(int p=0;p<FU_COUNT;p++)begin
      index=locate(iq[p].token);
      if(held_valid[p]&&index>=0&&iq[p].valid&&iq[p]!==held[p])$fatal(1,"CPU08_UNIT_HELD_REQUEST");
      if(held_valid[p]&&index>=0&&!iq[p].valid&&!redirect&&!flush)$fatal(1,"CPU08_UNIT_DROPPED_REQUEST");
      if(held_valid[p]&&iq[p].valid)held_issue_checks++;
      held_valid[p]=iq[p].valid&&!ir[p];held[p]=iq[p];
      if(iq[p].valid&&ir[p])begin
        if(index<0||ledger[index].issued||job_active[p])$fatal(1,"CPU08_UNIT_ISSUE_OWNER");
        if(p==FU_SERIAL&&index!=0)$fatal(1,"CPU08_UNIT_EARLY_SERIAL");
        for(int s=0;s<3;s++)begin
          if(iq[p].operand[s]!=ledger[index].operand[s]||iq[p].source_token[s]!=ledger[index].producer[s])
            $fatal(1,"CPU08_UNIT_SOURCE_OWNER token=%0d source=%0d got=%h expected=%h",iq[p].token,s,iq[p].operand[s],ledger[index].operand[s]);
          if(iq[p].source_token[s]!=0)begin
            int producer_index;
            producer_index=locate(iq[p].source_token[s]);
            if(producer_index>=0&&!ledger[producer_index].done)$fatal(1,"CPU08_UNIT_EARLY_WAKEUP");
            dependencies++;
          end
        end
        ledger[index].issued=1;jobs[p]=ledger[index].expected;jobs[p].token=iq[p].token;job_active[p]=1;
        case(p)
          FU_MDU:job_left[p]=80;
          FU_FP:job_left[p]=60;
          FU_SERIAL:begin job_left[p]=25;serial_issues++;end
          default:job_left[p]=(slow_alu&&iq[p].uop.destination==2)?12:2;
        endcase
        issues++;checks++;
      end
    end
    rebuild_shadow();
    accepted=0;
    for(int lane=0;lane<2;lane++)begin
      if(dv[lane]&&dr[lane])begin
        if(lane==1&&accepted!=1)$fatal(1,"CPU08_UNIT_NONPREFIX");
        if(!allocation[lane].valid||allocation[lane].uop!==di[lane]||allocation[lane].token<=last_token)
          $fatal(1,"CPU08_UNIT_ALLOCATION_IDENTITY");
        e='0;e.token=allocation[lane].token;e.u=di[lane];last_token=e.token;
        e.slot=$clog2(ENTRIES)'((model_head+ledger.size())%ENTRIES);
        for(int s=0;s<3;s++)begin
          if(e.u.source_used[s])begin
            e.operand[s]=e.u.source_fp[s]?shadow_f[e.u.source_reg[s]]:shadow_x[e.u.source_reg[s]];
            if(e.u.source_fp[s]||e.u.source_reg[s]!=0)begin
              for(int j=0;j<ledger.size();j++)begin
                if(ledger[j].u.destination_valid&&ledger[j].u.destination_fp==e.u.source_fp[s]&&ledger[j].u.destination==e.u.source_reg[s])
                  e.producer[s]=ledger[j].token;
              end
            end
          end
        end
        if(e.producer!=allocation[lane].source_token)$fatal(1,"CPU08_UNIT_RENAME_SOURCE");
        e.expected=value_for(e.u,e.operand);e.expected.token=e.token;e.done=e.u.fault;
        if(e.u.destination_valid&&!e.expected.fault)begin
          if(e.u.destination_fp)shadow_f[e.u.destination]=e.expected.value;
          else if(e.u.destination!=0)shadow_x[e.u.destination]=e.expected.value;
        end
        ledger.push_back(e);history[e.token]=e;allocations++;accepted++;
      end else if(allocation[lane].valid)$fatal(1,"CPU08_UNIT_GHOST_ALLOCATION");
    end
    repeat(accepted)ignored=feed.pop_front();
    #1;
    if(int'(debug.occupancy)!=ledger.size())$fatal(1,"CPU08_UNIT_QUEUE_COUNT got=%0d expected=%0d",debug.occupancy,ledger.size());
    for(int r=0;r<32;r++)begin
      logic [63:0] observed_x,observed_f;
      observed_x=x[r];observed_f=f[r];
      if(early_write&&r==int'(early_destination))begin
        // Simulate an out-of-order architectural write at the observation
        // boundary; the independent committed register image stays unchanged.
        if(early_fp)observed_f=early_value;else observed_x=early_value;
        mutation_used=1;
      end
      if(observed_x!=architectural_x[r]||observed_f!=architectural_f[r])
        $fatal(1,"CPU08_UNIT_PRECISE_STATE reg=%0d",r);
      checks++;
    end
  endtask
  task automatic drain;
    bit busy;
    do begin
      step();busy=feed.size()!=0||ledger.size()!=0;
      for(int p=0;p<FU_COUNT;p++)busy|=job_active[p];
    end while(busy);
  endtask
  task automatic reset_machine;
    bit live;
    live=ledger.size()!=0;for(int p=0;p<FU_COUNT;p++)live|=job_active[p];
    if(live)reset_overlaps++;
    @(negedge clk);rst_n=0;dv=0;ir=0;flush=0;commit_ready=0;
    ledger.delete();history.delete();feed.delete();model_head=0;order_expected=0;last_token=0;pc_allocator=64'h80000000;
    for(int r=0;r<32;r++)begin architectural_x[r]=0;architectural_f[r]=0;shadow_x[r]=0;shadow_f[r]=0;end
    for(int p=0;p<FU_COUNT;p++)begin jobs[p]='0;rq[p]='0;job_active[p]=0;job_left[p]=0;result_wait[p]=0;held_valid[p]=0;held[p]='0;end
    repeat(4)@(negedge clk);
    rst_n=1;commit_pause=0;saw_redirect=0;saw_trap=0;slow_alu=0;
  endtask

  initial begin : campaign
    uop_t u;
    logic[63:0] protected_value;
    int old_ooo,old_stales;
    mutate_stale=$test$plusargs("MUTATE_STALE_COMPLETION");mutate_early=$test$plusargs("MUTATE_EARLY_WRITE");
    if(mutate_stale&&mutate_early)$fatal(1,"CPU08_MUTATION_SELECT_ONE");
    seed=1;void'($value$plusargs("SEED=%d",seed));random_state=32'(seed==0?1:seed);
    rst_n=0;dv=0;di[0]='0;di[1]='0;ir=0;flush=0;commit_ready=0;
    cycles=0;checks=0;allocations=0;issues=0;completions=0;retirements=0;out_of_order=0;dependencies=0;
    waw_waits=0;full_waits=0;conflicts=0;stales=0;redirects=0;traps=0;serial_issues=0;reset_overlaps=0;phases=0;held_issue_checks=0;
    reset_machine();
    feed.push_back(operation(OP_ALU,5,0,0,11));feed.push_back(operation(OP_ALU,3,0,0,3));drain();
    feed.push_back(operation(OP_MDU,1,3,5,0));feed.push_back(operation(OP_ALU,1,0,0,7));drain();
    old_ooo=out_of_order;
    feed.push_back(operation(OP_MDU,1,3,5,0));
    feed.push_back(operation(OP_ALU,6,1,5,0)); // Captures old x5 while x1 is pending.
    feed.push_back(operation(OP_ALU,5,0,0,99));
    feed.push_back(operation(OP_ALU,7,5,0,1));
    feed.push_back(operation(OP_ALU,1,0,0,7)); // WAW must wait for first x1 retirement.
    drain();
    if(out_of_order<=old_ooo||x[6]!=44||x[7]!=100||waw_waits==0||dependencies==0)
      $fatal(1,"CPU08_UNIT_DEPENDENCY_NONVACUITY ooo=%0d old=%0d x6=%0d x7=%0d waw=%0d raw=%0d",out_of_order,old_ooo,x[6],x[7],waw_waits,dependencies);
    phases+=4;

    commit_pause=25;
    for(int n=0;n<96;n++)feed.push_back(operation(n%7==0?OP_MDU:OP_ALU,1+n%30,n%31,(n%3==0)?(n+3)%31:0,n%17));
    drain();if(full_waits==0||conflicts==0)$fatal(1,"CPU08_UNIT_CAPACITY_NONVACUITY");phases+=3;

    old_ooo=out_of_order;
    feed.push_back(operation(OP_SERIAL,10,0,0,128));
    feed.push_back(operation(OP_ALU,11,0,0,19));feed.push_back(operation(OP_ALU,12,0,0,23));drain();
    if(serial_issues==0||out_of_order<=old_ooo)$fatal(1,"CPU08_UNIT_MEMORY_NONVACUITY");phases++;

    // An older MDU remains live while an independent branch resolves. A younger
    // FP result arrives after its queue slot has been reused on the correct path.
    slow_alu=1;old_stales=stales;saw_redirect=0;
    feed.push_back(operation(OP_MDU,20,3,5,0));feed.push_back(operation(OP_ALU,2,0,0,1));
    feed.push_back(operation(OP_CONTROL,0,2,2,0));feed.push_back(operation(OP_FP,1,0,0,7,1));
    while(!saw_redirect)step();
    feed.push_back(operation(OP_ALU,21,0,0,77));feed.push_back(operation(OP_ALU,22,21,0,1));drain();
    if(stales<=old_stales||f[1]!=0||x[22]!=78)$fatal(1,"CPU08_UNIT_RECOVERY_NONVACUITY");phases+=2;slow_alu=0;

    saw_trap=0;protected_value=x[25];
    feed.push_back(operation(OP_MDU,23,3,5,0));feed.push_back(operation(OP_ALU,24,0,0,41));
    u=operation(OP_ALU,0,0,0,0);u.fault=1;u.cause=2;u.tval=64'hffffffff;u.raw=32'hffffffff;feed.push_back(u);
    feed.push_back(operation(OP_SERIAL,25,0,0,512));drain();
    if(!saw_trap||x[25]!=protected_value||x[24]!=41)$fatal(1,"CPU08_UNIT_FAULT_NONVACUITY");phases++;

    feed.push_back(operation(OP_MDU,26,3,5,0));feed.push_back(operation(OP_ALU,27,26,0,1));
    repeat(8)step();reset_machine();
    feed.push_back(operation(OP_ALU,0,0,0,7));feed.push_back(operation(OP_FP,0,0,0,5,1));drain();
    if(reset_overlaps==0||x[0]!=0||f[0]!=5)$fatal(1,"CPU08_UNIT_RESET_NAMESPACE_NONVACUITY");phases++;
    if(phases!=12||held_issue_checks==0||stale_reuse==0)$fatal(1,"CPU08_UNIT_MISSING_PHASE");
    if((mutate_stale||mutate_early)&&!mutation_used)$fatal(1,"CPU08_UNIT_MUTATION_MISSED");
    $display("CPU08_UNIT_PASS checks=%0d phases=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d out_of_order=%0d dependencies=%0d waw_waits=%0d full_waits=%0d conflicts=%0d stale=%0d redirects=%0d traps=%0d serial=%0d resets=%0d held=%0d stale_reuse=%0d seed=%0d",checks,phases,allocations,issues,completions,retirements,out_of_order,dependencies,waw_waits,full_waits,conflicts,stales,redirects,traps,serial_issues,reset_overlaps,held_issue_checks,stale_reuse,seed);
    $finish;
  end
endmodule
