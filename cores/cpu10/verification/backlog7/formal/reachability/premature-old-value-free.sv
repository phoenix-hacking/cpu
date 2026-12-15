`timescale 1ns/1ps
// Explicit renaming: speculative result values reside only in the two PRFs.
// Recovery replays the surviving ROB prefix over the committed maps and rebuilds
// ownership. No historical free-list snapshot can lose a later-freed register.
module cpu10_backend #(
  parameter int ENTRIES=8,
  parameter int INTEGER_REGS=48,
  parameter int FP_REGS=48
)(
  input logic clk_i,rst_ni,
  input logic[1:0] dispatch_valid_i,
  input cpu08_pkg::uop_t dispatch_i[2],
  output logic[1:0] dispatch_ready_o,
  input logic[cpu08_pkg::FU_COUNT-1:0] issue_ready_i,
  output cpu08_pkg::issue_t issue_o[cpu08_pkg::FU_COUNT],
  input cpu08_pkg::result_t result_i[cpu08_pkg::FU_COUNT],
  output logic[cpu08_pkg::FU_COUNT-1:0] result_ready_o,
  input logic commit_ready_i,flush_i,
  output cpu05_pkg::retire_t retire0_o,retire1_o,
  output logic redirect_valid_o,
  output logic[63:0] redirect_pc_o,
  output logic empty_o,
  output logic[63:0] x_o[32],f_o[32],
  output cpu08_pkg::allocation_t allocation_o[2],
  output cpu08_pkg::backend_debug_t debug_o
);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  typedef struct packed {
    logic valid,reserved,issued,done;
    logic[63:0] token;
    uop_t uop;
    logic[2:0][7:0] source_physical;
    logic[2:0][63:0] source_token;
    logic destination_valid;
    logic[7:0] destination_physical,stale_physical;
    result_t metadata;
  } entry_t;
  entry_t queue_q[ENTRIES],queue_d[ENTRIES];
  logic[63:0] integer_data_q[INTEGER_REGS],integer_data_d[INTEGER_REGS];
  logic[63:0] fp_data_q[FP_REGS],fp_data_d[FP_REGS];
  logic[63:0] integer_owner_q[INTEGER_REGS],integer_owner_d[INTEGER_REGS];
  logic[63:0] fp_owner_q[FP_REGS],fp_owner_d[FP_REGS];
  logic[INTEGER_REGS-1:0] integer_busy_q,integer_busy_d,integer_free_q,integer_free_d;
  logic[FP_REGS-1:0] fp_busy_q,fp_busy_d,fp_free_q,fp_free_d;
  logic[7:0] integer_map_q[32],integer_map_d[32],integer_commit_q[32],integer_commit_d[32];
  logic[7:0] fp_map_q[32],fp_map_d[32],fp_commit_q[32],fp_commit_d[32];
  issue_t request_q[FU_COUNT],request_d[FU_COUNT];
  int unsigned head_q,head_d,tail_q,tail_d,count_q,count_d,result_turn_q,result_turn_d;
  logic[63:0] token_q,token_d,order_q,order_d;
  backend_debug_t counters_q,counters_d;

  function automatic int next_slot(input int slot);
    return slot==ENTRIES-1?0:slot+1;
  endfunction
  function automatic int age_slot(input int head,input int distance);
    // Both the distance and the head are bounded by the queue depth.
    // At most one wrap is possible, including a full-queue advance.
    int sum;
    sum = head + distance;
    return (sum >= ENTRIES) ? sum - ENTRIES : sum;
  endfunction
  function automatic logic compatible(input op_kind_t kind,input int port_id);
    case(port_id)
      FU_ALU0,FU_ALU1:return kind==OP_ALU||kind==OP_CONTROL;
      FU_MDU:return kind==OP_MDU;
      FU_FP:return kind==OP_FP;
      default:return kind==OP_SERIAL;
    endcase
  endfunction

  always_comb begin : transition
    int result_port,result_slot,valid_results,retire_number,removed,selected,physical;
    int idx,free_x,free_f,first_alu,port_id;
    logic recover,retire_flush,ready_sources,destination_needed,can_accept;
    logic[63:0] branch_token;
    result_t retire_result;
    entry_t fresh;
    head_d=head_q;tail_d=tail_q;count_d=count_q;result_turn_d=result_turn_q;
    token_d=token_q;order_d=order_q;counters_d=counters_q;
    integer_busy_d=integer_busy_q;fp_busy_d=fp_busy_q;
    integer_free_d=integer_free_q;fp_free_d=fp_free_q;
    for(int i=0;i<ENTRIES;i++)queue_d[i]=queue_q[i];
    for(int i=0;i<INTEGER_REGS;i++)begin integer_data_d[i]=integer_data_q[i];integer_owner_d[i]=integer_owner_q[i];end
    for(int i=0;i<FP_REGS;i++)begin fp_data_d[i]=fp_data_q[i];fp_owner_d[i]=fp_owner_q[i];end
    for(int i=0;i<32;i++)begin
      integer_map_d[i]=integer_map_q[i];integer_commit_d[i]=integer_commit_q[i];
      fp_map_d[i]=fp_map_q[i];fp_commit_d[i]=fp_commit_q[i];
      x_o[i]=integer_data_q[int'(integer_commit_q[i])];f_o[i]=fp_data_q[int'(fp_commit_q[i])];
    end
    x_o[0]=0;
    for(int p=0;p<FU_COUNT;p++)begin request_d[p]=request_q[p];issue_o[p]=request_q[p];end
    for(int lane=0;lane<2;lane++)allocation_o[lane]='0;
    dispatch_ready_o=0;result_ready_o=0;retire0_o='0;retire1_o='0;
    redirect_valid_o=0;redirect_pc_o=0;empty_o=count_q==0;
    recover=flush_i;retire_flush=0;branch_token=0;removed=0;retire_number=0;
    result_port=-1;result_slot=-1;valid_results=0;selected=-1;physical=-1;
    idx=0;free_x=0;free_f=0;first_alu=FU_ALU0;port_id=0;
    ready_sources=0;destination_needed=0;can_accept=0;
    retire_result='0;fresh='0;
    counters_d.cycles=counters_q.cycles+1;
    if(count_q!=0&&!queue_q[head_q].done)counters_d.head_waits=counters_q.head_waits+1;

    // Retirement reads only previously completed state. A result accepted on
    // this edge becomes a candidate on the following edge.
    if(!flush_i&&commit_ready_i&&count_q!=0&&queue_q[head_q].done)begin
      retire_number=1;
      idx=next_slot(head_q);
      if(count_q>1&&queue_q[idx].done&&
         queue_q[head_q].uop.kind!=OP_SERIAL&&queue_q[idx].uop.kind!=OP_SERIAL&&
         !queue_q[head_q].metadata.fault&&!queue_q[idx].metadata.fault&&
         !queue_q[head_q].metadata.serial_flush&&!queue_q[idx].metadata.serial_flush)
        retire_number=2;
      for(int lane=0;lane<2;lane++)if(lane<retire_number)begin
        idx=age_slot(head_q,lane);
        retire_result=queue_q[idx].metadata;
        retire_result.value=0;
        if(queue_q[idx].destination_valid)
          retire_result.value=queue_q[idx].uop.destination_fp?
            fp_data_q[int'(queue_q[idx].destination_physical)]:integer_data_q[int'(queue_q[idx].destination_physical)];
        if(lane==0)retire0_o=retirement(queue_q[idx].uop,retire_result,order_q);
        else retire1_o=retirement(queue_q[idx].uop,retire_result,order_q+1);
        if(!retire_result.fault&&queue_q[idx].destination_valid)begin
          if(queue_q[idx].uop.destination_fp)fp_commit_d[queue_q[idx].uop.destination]=queue_q[idx].destination_physical;
          else integer_commit_d[queue_q[idx].uop.destination]=queue_q[idx].destination_physical;
        end
        if(retire_result.fault||retire_result.serial_flush)begin
          retire_flush=1;recover=1;redirect_valid_o=1;redirect_pc_o=retire_result.next_pc;
        end
        queue_d[idx].valid=0;
      end
      head_d = age_slot(head_q, retire_number);
      count_d=count_q-retire_number;order_d=order_q+64'(retire_number);
      counters_d.retired=counters_q.retired+64'(retire_number);
    end

    // A single common result port. Arbitration also consumes stale responses;
    // otherwise a killed unit could retain its result forever and starve reuse.
    if(!flush_i&&!retire_flush)begin
      for(int p=0;p<FU_COUNT;p++)if(result_i[p].valid)valid_results++;
      for(int offset=0;offset<FU_COUNT;offset++)begin
        idx=(result_turn_q+offset)%FU_COUNT;
        if(result_port<0&&result_i[idx].valid)result_port=idx;
      end
      if(valid_results>1)counters_d.result_conflicts=counters_q.result_conflicts+1;
      if(result_port>=0)begin
        result_ready_o[result_port]=1;
        result_turn_d=(result_port+1)%FU_COUNT;
        for(int i=0;i<ENTRIES;i++)
          if(queue_d[i].valid&&queue_d[i].issued&&!queue_d[i].done&&queue_d[i].token==result_i[result_port].token)
            result_slot=i;
        if(result_slot<0)counters_d.stale_results=counters_q.stale_results+1;
        else begin
          queue_d[result_slot].done=1;
          queue_d[result_slot].metadata=result_i[result_port];
          // The PRF is the only speculative value store.
          queue_d[result_slot].metadata.value=0;
          if(queue_d[result_slot].destination_valid&&!result_i[result_port].fault)begin
            physical=int'(queue_d[result_slot].destination_physical);
            if(queue_d[result_slot].uop.destination_fp)begin
              fp_data_d[physical]=result_i[result_port].value;fp_busy_d[physical]=0;
            end else begin
              integer_data_d[physical]=result_i[result_port].value;integer_busy_d[physical]=0;
            end
          end
          counters_d.completed=counters_q.completed+1;
          if(result_slot!=int'(head_d))counters_d.out_of_order_completions=counters_q.out_of_order_completions+1;
          if(queue_d[result_slot].uop.kind==OP_CONTROL&&!result_i[result_port].fault&&
             result_i[result_port].next_pc!=queue_d[result_slot].uop.predicted_pc)begin
            recover=1;branch_token=queue_d[result_slot].token;
            redirect_valid_o=1;redirect_pc_o=result_i[result_port].next_pc;
            for(int i=0;i<ENTRIES;i++)if(queue_d[i].valid&&queue_d[i].token>branch_token)begin
              queue_d[i].valid=0;removed++;
            end
            count_d=count_d-removed;tail_d=next_slot(result_slot);
          end
        end
      end
    end
    if(flush_i||retire_flush)begin
      for(int i=0;i<ENTRIES;i++)queue_d[i].valid=0;
      count_d=0;tail_d=head_d;
    end
    if(recover)counters_d.recoveries=counters_q.recoveries+1;

    // Existing stalled requests keep their payload. A squashed owner is the
    // sole reason (apart from joint reset) for withdrawing a blocked request.
    for(int p=0;p<FU_COUNT;p++)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)
        if(queue_d[i].valid&&queue_d[i].token==request_q[p].token)selected=i;
      if(request_q[p].valid)begin
        if(selected<0)begin issue_o[p].valid=0;request_d[p].valid=0;end
        else if(issue_ready_i[p])begin
          queue_d[selected].issued=1;request_d[p].valid=0;
          counters_d.issued=counters_d.issued+1;
        end
      end
    end

    // Reconstruct current names from committed names and surviving age order.
    // An old physical value remains owned even after a newer speculative map
    // supersedes it: its writer or a committed mapping still protects it.
    integer_free_d='1;fp_free_d='1;
    for(int a=0;a<32;a++)begin
      integer_map_d[a]=integer_commit_d[a];fp_map_d[a]=fp_commit_d[a];
      integer_free_d[int'(integer_commit_d[a])]=0;fp_free_d[int'(fp_commit_d[a])]=0;
    end
    integer_free_d[0]=0;
    for(int age=0;age<ENTRIES;age++)if(age<int'(count_d))begin
      idx=age_slot(head_d,age);
      if(queue_d[idx].valid&&queue_d[idx].destination_valid)begin
        if(queue_d[idx].uop.destination_fp)begin
          fp_map_d[queue_d[idx].uop.destination]=queue_d[idx].destination_physical;
          fp_free_d[int'(queue_d[idx].destination_physical)]=0;
        end else begin
          integer_map_d[queue_d[idx].uop.destination]=queue_d[idx].destination_physical;
          integer_free_d[int'(queue_d[idx].destination_physical)]=(integer_map_q[queue_d[idx].uop.destination]!=queue_d[idx].destination_physical);
        end
      end
    end
    for(int p=0;p<INTEGER_REGS;p++)if(integer_free_d[p])begin
      integer_busy_d[p]=0;integer_owner_d[p]=0;
      if(!integer_free_q[p])counters_d.reclaimed=counters_d.reclaimed+1;
    end
    for(int p=0;p<FP_REGS;p++)if(fp_free_d[p])begin
      fp_busy_d[p]=0;fp_owner_d[p]=0;
      if(!fp_free_q[p])counters_d.reclaimed=counters_d.reclaimed+1;
    end

    // Capture ready operands into registered unit requests. Readiness is based
    // on durable PRF writeback, including the result accepted on this edge.
    if(!recover)begin
      // Prefer an idle accepting ALU over one whose old offer fires now. The
      // latter may become busy after this edge; parking a lone ready branch
      // behind it would waste an idle compatible ALU. Existing held requests
      // are never moved or changed by this placement preference.
      if(issue_ready_i[FU_ALU1]&&!issue_o[FU_ALU1].valid&&
         !(issue_ready_i[FU_ALU0]&&!issue_o[FU_ALU0].valid))first_alu=FU_ALU1;
      for(int visit=0;visit<FU_COUNT;visit++)begin
        port_id=visit<2?(first_alu^visit):visit;
        if(!request_d[port_id].valid)begin
        selected=-1;
        for(int age=0;age<ENTRIES;age++)if(age<int'(count_d))begin
          idx=age_slot(head_d,age);ready_sources=1;
          for(int s=0;s<3;s++)if(queue_d[idx].uop.source_used[s])begin
            physical=int'(queue_d[idx].source_physical[s]);
            if(queue_d[idx].uop.source_fp[s])ready_sources&=!fp_busy_d[physical];
            else ready_sources&=!integer_busy_d[physical];
          end
          if(queue_d[idx].valid&&!queue_d[idx].reserved&&!queue_d[idx].done&&
             compatible(queue_d[idx].uop.kind,port_id)&&ready_sources&&
             (port_id!=FU_SERIAL||age==0)&&selected<0)selected=idx;
        end
        if(selected>=0)begin
          request_d[port_id]='0;request_d[port_id].valid=1;request_d[port_id].token=queue_d[selected].token;
          request_d[port_id].uop=queue_d[selected].uop;request_d[port_id].source_token=queue_d[selected].source_token;
          for(int s=0;s<3;s++)if(queue_d[selected].uop.source_used[s])begin
            physical=int'(queue_d[selected].source_physical[s]);
            request_d[port_id].operand[s]=queue_d[selected].uop.source_fp[s]?fp_data_d[physical]:integer_data_d[physical];
          end
          queue_d[selected].reserved=1;
        end
        end
      end
      // Allocate a prefix; lane 1 observes lane 0's newly installed map.
      for(int lane=0;lane<2;lane++)if(lane==0||allocation_o[0].valid)begin
        destination_needed=dispatch_i[lane].destination_valid&&
          (dispatch_i[lane].destination_fp||dispatch_i[lane].destination!=0);
        physical=-1;
        if(destination_needed)begin
          if(dispatch_i[lane].destination_fp)begin
            for(int p=0;p<FP_REGS;p++)if(fp_free_d[p]&&physical<0)physical=p;
          end else begin
            for(int p=1;p<INTEGER_REGS;p++)if(integer_free_d[p]&&physical<0)physical=p;
          end
        end
        can_accept=count_d<ENTRIES&&(!destination_needed||physical>=0);
        dispatch_ready_o[lane]=can_accept;
        if(dispatch_valid_i[lane]&&can_accept)begin
          fresh='0;fresh.valid=1;fresh.token=token_d;fresh.uop=dispatch_i[lane];
          fresh.destination_valid=destination_needed;
          for(int s=0;s<3;s++)if(fresh.uop.source_used[s])begin
            fresh.source_physical[s]=fresh.uop.source_fp[s]?fp_map_d[fresh.uop.source_reg[s]]:integer_map_d[fresh.uop.source_reg[s]];
            for(int older=0;older<ENTRIES;older++)
              if(queue_d[older].valid&&queue_d[older].destination_valid&&
                 queue_d[older].uop.destination_fp==fresh.uop.source_fp[s]&&
                 queue_d[older].destination_physical==fresh.source_physical[s])fresh.source_token[s]=queue_d[older].token;
          end
          if(destination_needed)begin
            fresh.destination_physical=8'(physical);
            if(fresh.uop.destination_fp)begin
              fresh.stale_physical=fp_map_d[fresh.uop.destination];fp_map_d[fresh.uop.destination]=8'(physical);
              fp_free_d[physical]=0;fp_busy_d[physical]=1;fp_owner_d[physical]=token_d;
              counters_d.fp_allocations=counters_d.fp_allocations+1;
            end else begin
              fresh.stale_physical=integer_map_d[fresh.uop.destination];integer_map_d[fresh.uop.destination]=8'(physical);
              integer_free_d[physical]=0;integer_busy_d[physical]=1;integer_owner_d[physical]=token_d;
              counters_d.integer_allocations=counters_d.integer_allocations+1;
            end
          end
          if(fresh.uop.fault)begin fresh.done=1;fresh.metadata=fault_result(fresh.uop,token_d);fresh.metadata.value=0;end
          queue_d[tail_d]=fresh;tail_d=next_slot(tail_d);count_d++;
          allocation_o[lane].valid=1;allocation_o[lane].token=token_d;allocation_o[lane].uop=fresh.uop;
          allocation_o[lane].source_token=fresh.source_token;
          allocation_o[lane].physical_destination=fresh.destination_physical;
          allocation_o[lane].stale_destination=fresh.stale_physical;
          token_d=token_d+1;counters_d.dispatched=counters_d.dispatched+1;
        end
      end
    end
    if(dispatch_valid_i[0]&&!dispatch_ready_o[0]&&!recover)counters_d.queue_full_stalls=counters_q.queue_full_stalls+1;
    ready_sources=1;
    for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&!queue_q[i].reserved&&!queue_q[i].done)
      for(int s=0;s<3;s++)if(queue_q[i].uop.source_used[s])begin
        physical=int'(queue_q[i].source_physical[s]);
        if(queue_q[i].uop.source_fp[s])ready_sources&=!fp_busy_q[physical];
        else ready_sources&=!integer_busy_q[physical];
      end
    if(!ready_sources)counters_d.raw_waits=counters_q.raw_waits+1;
    integer_data_d[0]=0;integer_owner_d[0]=0;integer_busy_d[0]=0;integer_free_d[0]=0;
    integer_map_d[0]=0;integer_commit_d[0]=0;
    counters_d.occupancy=16'(count_d);
    if(count_d>int'(counters_q.max_occupancy))counters_d.max_occupancy=16'(count_d);
    debug_o=counters_q;debug_o.occupancy=16'(count_q);debug_o.integer_busy=0;debug_o.fp_busy=0;
    for(int p=0;p<INTEGER_REGS;p++)if(integer_free_q[p])free_x++;
    for(int p=0;p<FP_REGS;p++)if(fp_free_q[p])free_f++;
    debug_o.free_integer=16'(free_x);debug_o.free_fp=16'(free_f);
    for(int a=0;a<32;a++)begin
      debug_o.integer_busy[a]=integer_busy_q[int'(integer_map_q[a])];
      debug_o.fp_busy[a]=fp_busy_q[int'(fp_map_q[a])];
    end
  end

  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      head_q<=0;tail_q<=0;count_q<=0;result_turn_q<=0;token_q<=1;order_q<=0;counters_q<='0;
      integer_busy_q<='0;fp_busy_q<='0;
      for(int i=0;i<ENTRIES;i++)queue_q[i]<='0;
      for(int p=0;p<FU_COUNT;p++)request_q[p]<='0;
      for(int p=0;p<INTEGER_REGS;p++)begin integer_data_q[p]<=0;integer_owner_q[p]<=0;integer_free_q[p]<=p>=32;end
      for(int p=0;p<FP_REGS;p++)begin fp_data_q[p]<=0;fp_owner_q[p]<=0;fp_free_q[p]<=p>=32;end
      for(int a=0;a<32;a++)begin integer_map_q[a]<=8'(a);integer_commit_q[a]<=8'(a);fp_map_q[a]<=8'(a);fp_commit_q[a]<=8'(a);end
    end else begin
      head_q<=head_d;tail_q<=tail_d;count_q<=count_d;result_turn_q<=result_turn_d;
      token_q<=token_d;order_q<=order_d;counters_q<=counters_d;
      integer_busy_q<=integer_busy_d;fp_busy_q<=fp_busy_d;integer_free_q<=integer_free_d;fp_free_q<=fp_free_d;
      for(int i=0;i<ENTRIES;i++)queue_q[i]<=queue_d[i];
      for(int p=0;p<FU_COUNT;p++)request_q[p]<=request_d[p];
      for(int p=0;p<INTEGER_REGS;p++)begin integer_data_q[p]<=integer_data_d[p];integer_owner_q[p]<=integer_owner_d[p];end
      for(int p=0;p<FP_REGS;p++)begin fp_data_q[p]<=fp_data_d[p];fp_owner_q[p]<=fp_owner_d[p];end
      for(int a=0;a<32;a++)begin integer_map_q[a]<=integer_map_d[a];integer_commit_q[a]<=integer_commit_d[a];fp_map_q[a]<=fp_map_d[a];fp_commit_q[a]<=fp_commit_d[a];end
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert(ENTRIES>=2&&ENTRIES<=32)else $fatal(1,"CPU10_ENTRIES_CONFIGURATION");
    assert(INTEGER_REGS>=33&&INTEGER_REGS<=256&&FP_REGS>=33&&FP_REGS<=256)else $fatal(1,"CPU10_PRF_CONFIGURATION");
  end
  always_ff @(posedge clk_i)if(rst_ni)begin : invariants
    int live;
    logic[INTEGER_REGS-1:0] used_x;
    logic[FP_REGS-1:0] used_f;
    live=0;used_x='0;used_f='0;
    assert(count_q<=ENTRIES&&head_q<ENTRIES&&tail_q<ENTRIES)else $fatal(1,"CPU10_QUEUE_BOUNDS");
    assert(token_d>=token_q&&token_d!=0)else $fatal(1,"CPU10_TOKEN_EXHAUSTED");
    assert(integer_map_q[0]==0&&integer_commit_q[0]==0&&integer_data_q[0]==0&&!integer_free_q[0]&&!integer_busy_q[0])else $fatal(1,"CPU10_ZERO_REGISTER");
    for(int a=0;a<32;a++)begin
      assert(int'(integer_commit_q[a])<INTEGER_REGS&&int'(fp_commit_q[a])<FP_REGS)else $fatal(1,"CPU10_COMMITTED_MAP_RANGE");
      assert(!used_x[int'(integer_commit_q[a])]&&!used_f[int'(fp_commit_q[a])])else $fatal(1,"CPU10_COMMITTED_ALIAS");
      used_x[int'(integer_commit_q[a])]=1;used_f[int'(fp_commit_q[a])]=1;
    end
    for(int age=0;age<ENTRIES;age++)begin
      assert(queue_q[age_slot(head_q,age)].valid==(age<int'(count_q)))else $fatal(1,"CPU10_QUEUE_PREFIX");
      if(queue_q[age].valid)begin
        live++;
        assert(queue_q[age].metadata.value==0)else $fatal(1,"CPU10_DATA_IN_ROB");
        if(queue_q[age].destination_valid)begin
          if(queue_q[age].uop.destination_fp)begin
            assert(!used_f[int'(queue_q[age].destination_physical)])else $fatal(1,"CPU10_DUPLICATE_FP_OWNER");
            used_f[int'(queue_q[age].destination_physical)]=1;
            assert(fp_owner_q[int'(queue_q[age].destination_physical)]==queue_q[age].token)else $fatal(1,"CPU10_FP_OWNER");
          end else begin
            assert(!used_x[int'(queue_q[age].destination_physical)])else $fatal(1,"CPU10_DUPLICATE_INTEGER_OWNER");
            used_x[int'(queue_q[age].destination_physical)]=1;
            assert(integer_owner_q[int'(queue_q[age].destination_physical)]==queue_q[age].token)else $fatal(1,"CPU10_INTEGER_OWNER");
          end
        end
        for(int s=0;s<3;s++)if(queue_q[age].uop.source_used[s])begin
          if(queue_q[age].uop.source_fp[s])begin
            assert(!fp_free_q[int'(queue_q[age].source_physical[s])])else $fatal(1,"CPU10_FREED_FP_SOURCE");
            if(queue_q[age].source_token[s]!=0)assert(fp_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_token[s])else $fatal(1,"CPU10_FP_SOURCE_GENERATION");
          end else begin
            assert(!integer_free_q[int'(queue_q[age].source_physical[s])])else $fatal(1,"CPU10_FREED_INTEGER_SOURCE");
            if(queue_q[age].source_token[s]!=0)assert(integer_owner_q[int'(queue_q[age].source_physical[s])]==queue_q[age].source_token[s])else $fatal(1,"CPU10_INTEGER_SOURCE_GENERATION");
          end
        end
      end
    end
    assert(live==int'(count_q)&&integer_free_q==~used_x&&fp_free_q==~used_f)else $fatal(1,"CPU10_PHYSICAL_CONSERVATION");
    for(int p=0;p<FU_COUNT;p++)if(result_i[p].valid&&result_ready_o[p])begin
      for(int i=0;i<ENTRIES;i++)if(queue_q[i].valid&&queue_q[i].issued&&!queue_q[i].done&&queue_q[i].token==result_i[p].token&&queue_q[i].destination_valid)begin
        if(queue_q[i].uop.destination_fp)assert(fp_owner_q[int'(queue_q[i].destination_physical)]==result_i[p].token)else $fatal(1,"CPU10_FP_WRITEBACK_GENERATION");
        else assert(integer_owner_q[int'(queue_q[i].destination_physical)]==result_i[p].token)else $fatal(1,"CPU10_INTEGER_WRITEBACK_GENERATION");
      end
    end
  end
  for(genvar p=0;p<FU_COUNT;p++)begin : held_request_assertions
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      issue_o[p].valid&&!issue_ready_i[p]&&!redirect_valid_o&&!flush_i |=>
      redirect_valid_o||flush_i||(issue_o[p].valid&&$stable(issue_o[p])))
      else $fatal(1,"CPU10_HELD_ISSUE");
  end
`endif
endmodule
