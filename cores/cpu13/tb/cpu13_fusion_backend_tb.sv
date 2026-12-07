`timescale 1ns/1ps
// Actual CPU13 backend + fused executor. The scoreboard derives values and
// dependencies independently from raw RV64 LUI/ADDI fields, and keeps one owner
// for every architectural instruction even when two use one execution request.
module cpu13_fusion_backend_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu13_fusion_pkg::*;
  localparam int WIDTH=4,ENTRIES=8,REGS=36;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic[WIDTH-1:0] dispatch_valid=0,dispatch_ready,last_accept;
  logic[31:0] raw[WIDTH];logic[63:0] pc[WIDTH];
  csr_state_t csr;
  uop_t dispatch[WIDTH];
  issue_t issues[FU_COUNT];result_t results[FU_COUNT];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  result_t ordinary_q[FU_COUNT];
  bit ordinary_block=0,commit_ready=0,flush=0,fusion_enable=1,single_step=0;
  bit fused_issue_block=0;
  logic[1:0] fused_result_block=0;
  fusion_request_t offer,request,owner;
  result_t fused_results[2],backend_fused_results[2];
  logic fused_ready,backend_fused_ready;
  logic[1:0] fused_result_ready,backend_result_ready;
  logic[63:0] operations;
  fusion_debug_t fusion_debug;
  logic replay=0;logic[63:0] replay_token=0,replay_pc=0;
  live_t live[ENTRIES];retire_t retired[WIDTH];logic[63:0] retired_token[WIDTH];
  allocation_t allocated[WIDTH];backend_debug_t debug_state;
  logic redirect,inclusive,empty,memory_ready;
  logic[63:0] redirect_pc,redirect_token,x[32],f[32];
  for(genvar lane=0;lane<WIDTH;lane++)begin: decoders
    cpu08_decode decode(.raw_i(raw[lane]),.pc_i(pc[lane]),.csr_i(csr),.uop_o(dispatch[lane]));
  end
  always_comb begin
    request=offer;request.valid=offer.valid&&!fused_issue_block;
    backend_fused_ready=fused_ready&&!fused_issue_block;
    for(int k=0;k<2;k++)begin
      backend_fused_results[k]=fused_results[k];
      backend_fused_results[k].valid=fused_results[k].valid&&!fused_result_block[k];
      fused_result_ready[k]=backend_result_ready[k]&&!fused_result_block[k];
    end
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!ordinary_q[p].valid&&!ordinary_block;
      results[p]=ordinary_q[p];
    end
  end
  cpu13_fused_execute execute_fused(.clk_i(clk),.rst_ni(rst_n),.request_i(request),.ready_o(fused_ready),
    .result_o(fused_results),.result_ready_i(fused_result_ready),.accepted_operations_o(operations),.owner_o(owner));
  cpu13_backend #(.ENTRIES(ENTRIES),.WIDTH(WIDTH),.INTEGER_REGS(REGS),.FP_REGS(REGS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issues),.result_i(results),.result_ready_o(result_ready),
    .commit_ready_i(commit_ready),.flush_i(flush),.fusion_enable_i(fusion_enable),.single_step_i(single_step),
    .fusion_issue_o(offer),.fusion_issue_ready_i(backend_fused_ready),.fusion_result_i(backend_fused_results),
    .fusion_result_ready_o(backend_result_ready),.fusion_debug_o(fusion_debug),
    .memory_issue_i(1'b0),.memory_token_i(64'b0),.memory_result_i(result_t'('0)),.memory_result_ready_o(memory_ready),
    .replay_valid_i(replay),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o(live),
    .retire_o(retired),.retire_token_o(retired_token),.redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),
    .redirect_token_o(redirect_token),.redirect_inclusive_o(inclusive),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocated),.debug_o(debug_state));

  typedef struct packed {
    bit alive,issued,done,writes,fused_first,fused_second,matrix_valid;
    logic[4:0] matrix_cell;
    uop_t uop;
    logic[63:0] expected,source_value,source_token;
    logic[7:0] physical;
  } record_t;
  record_t records[longint unsigned];
  longint unsigned active[$];
  logic[63:0] committed[32],speculative[32],source_version[32];
  logic[63:0] last_tokens[WIDTH];logic[7:0] last_physical[WIDTH];
  longint unsigned cycles=0,checks=0,allocated_count=0,issued_count=0,completed_count=0,retired_count=0;
  longint unsigned ordinary_count=0,pair_count=0,stale_count=0,fused_stale_count=0,fused_completed_count=0;
  int unsigned seed=1,random_state=1;
  logic[15:0] covered=0;
  bit matrix_active=0;int matrix_base=0;
  logic[31:0] boundary_cells=0;longint unsigned boundary_checks[32];
  function automatic int unsigned random_word();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return random_state;
  endfunction
  task automatic require(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);
  endtask
  function automatic logic[31:0] lui(input int rd,input logic[19:0] immediate);
    return {immediate,5'(rd),7'h37};
  endfunction
  function automatic logic[31:0] addi(input int rd,input int rs,input int immediate);
    return {12'(immediate),5'(rs),3'b000,5'(rd),7'h13};
  endfunction
  // Independent architectural evaluation. This fixture uses original 32-bit
  // instructions; compressed canonicalization is exercised by fusion_tb.
  function automatic logic[63:0] evaluate(input logic[31:0] instruction,input logic[63:0] operand);
    logic signed[63:0] immediate;
    if(instruction[6:0]==7'h37)begin
      immediate=64'($signed(instruction&32'hfffff000));
      return 64'(immediate);
    end
    immediate=64'($signed(instruction[31:20]));
    return operand+64'(immediate);
  endfunction
  function automatic result_t ordinary_response(input issue_t issue);
    result_t r;
    r='0;r.valid=1;r.token=issue.token;r.next_pc=issue.uop.pc+4;
    r.value=evaluate(issue.uop.raw,issue.operand[0]);
    return r;
  endfunction
  always_ff @(posedge clk)begin
    for(int p=0;p<FU_COUNT;p++)begin
      if(!rst_n)ordinary_q[p]<='0;
      else begin
        if(ordinary_q[p].valid&&result_ready[p])ordinary_q[p].valid<=0;
        if(issues[p].valid&&issue_ready[p])ordinary_q[p]<=ordinary_response(issues[p]);
      end
    end
  end
  task automatic reconstruct();
    for(int a=0;a<32;a++)begin speculative[a]=committed[a];source_version[a]=0;end
    foreach(active[n])if(records[active[n]].writes)begin
      speculative[records[active[n]].uop.raw[11:7]]=records[active[n]].expected;
      source_version[records[active[n]].uop.raw[11:7]]=active[n];
    end
    speculative[0]=0;source_version[0]=0;
  endtask
  task automatic complete(input result_t result,input bit is_fused);
    longint unsigned token;
    token=result.token;
    if(records.exists(token)&&records[token].alive&&records[token].issued&&!records[token].done)begin
      require(result.value==records[token].expected&&result.next_pc==records[token].uop.pc+4,
        "CPU13_FUSION_RESULT_VALUE","independent arithmetic and original successor");
      require(!result.fault&&result.flags==0&&!result.mem_valid&&!result.serial_flush,
        "CPU13_FUSION_RESULT_EFFECTS","pure ALU has no unrelated effect");
      records[token].done=1;completed_count++;
      if(is_fused)fused_completed_count++;
    end else begin stale_count++;if(is_fused)fused_stale_count++;end
  endtask
  task automatic tick();
    record_t r;
    longint unsigned token,discarded;
    logic[63:0] before_retired;
    bit writes;
    @(negedge clk);#1;
    cycles++;before_retired=retired_count;last_accept=dispatch_valid&dispatch_ready;
    for(int lane=0;lane<WIDTH;lane++)begin
      last_tokens[lane]=allocated[lane].token;last_physical[lane]=allocated[lane].physical_destination;
      if(lane>0)require(!last_accept[lane]||last_accept[lane-1],"CPU13_FUSION_ACCEPT_PREFIX","accepted lane prefix");
      if(retired[lane].valid)begin
        require(commit_ready&&!flush&&!replay,"CPU13_FUSION_COMMIT_GATE","commit/recovery gating");
        require(active.size()!=0,"CPU13_FUSION_RETIRE_OWNER","retirement requires an original owner");
        token=active.pop_front();r=records[token];
        require(r.done&&retired_token[lane]==token,"CPU13_FUSION_RETIRE_ORDER","oldest completed original owner");
        require(retired[lane].order==retired_count&&retired[lane].pc==r.uop.pc&&
          retired[lane].insn==r.uop.raw&&retired[lane].length==4&&retired[lane].privilege==PRIV_M,
          "CPU13_FUSION_RETIRE_BOUNDARY","both original PCs, raw encodings, lengths and orders");
        require(retired[lane].next_pc==r.uop.pc+4&&!retired[lane].trap&&retired[lane].rd_write==r.writes,
          "CPU13_FUSION_RETIRE_EFFECT","original next PC/destination effect");
        if(r.writes)begin
          require(retired[lane].rd==r.uop.raw[11:7]&&retired[lane].rd_data==r.expected,
            "CPU13_FUSION_RETIRE_VALUE","independent intermediate or final architectural result");
          committed[r.uop.raw[11:7]]=r.expected;
        end
        if(r.matrix_valid)begin boundary_cells[r.matrix_cell]=1;boundary_checks[r.matrix_cell]++;end
        records[token].alive=0;retired_count++;
      end
    end
    require(!single_step||retired_count-before_retired<=1,"CPU13_FUSION_LATE_SINGLE_STEP","one original boundary per step");
    for(int p=0;p<FU_COUNT;p++)if(results[p].valid&&result_ready[p])complete(results[p],0);
    for(int k=0;k<2;k++)if(backend_fused_results[k].valid&&backend_result_ready[k])complete(backend_fused_results[k],1);
    if(flush||replay)begin
      require(!replay||(redirect&&inclusive&&redirect_token==replay_token&&redirect_pc==replay_pc),
        "CPU13_FUSION_REPLAY_IDENTITY","inclusive replay cutoff");
      while(active.size()!=0&&(flush||active[active.size()-1]>=replay_token))begin
        discarded=active.pop_back();records[discarded].alive=0;
      end
    end
    for(int p=0;p<FU_COUNT;p++)if(issues[p].valid&&issue_ready[p])begin
      token=issues[p].token;
      require(records.exists(token)&&records[token].alive&&!records[token].issued,
        "CPU13_FUSION_ORDINARY_OWNER","one issue for a live original owner");
      require(issues[p].uop===records[token].uop&&issues[p].operand[0]==records[token].source_value&&
        issues[p].source_token[0]==records[token].source_token,
        "CPU13_FUSION_ORDINARY_SOURCE","alternate entry and renamed source version");
      records[token].issued=1;issued_count++;ordinary_count++;
    end
    if(offer.valid&&backend_fused_ready)begin
      token=offer.first_token;
      require(records.exists(token)&&records.exists(offer.second_token)&&records[token].alive&&records[offer.second_token].alive&&
        !records[token].issued&&!records[offer.second_token].issued&&offer.second_token==token+1,
        "CPU13_FUSION_PAIR_OWNER","two distinct live consecutive dynamic owners");
      require(offer.first_uop===records[token].uop&&offer.second_uop===records[offer.second_token].uop&&
        records[offer.second_token].source_token==token,
        "CPU13_FUSION_PAIR_METADATA","both original instructions and intra-pair dependence");
      records[token].issued=1;records[token].fused_first=1;
      records[offer.second_token].issued=1;records[offer.second_token].fused_second=1;
      issued_count+=2;pair_count++;
    end
    reconstruct();
    for(int lane=0;lane<WIDTH;lane++)if(allocated[lane].valid)begin
      token=allocated[lane].token;
      require(last_accept[lane]&&allocated[lane].uop===dispatch[lane]&&!records.exists(token),
        "CPU13_FUSION_ALLOCATION_OWNER","fresh dynamic token and original metadata");
      require(raw[lane][1:0]==3&&(raw[lane][6:0]==7'h37||
        (raw[lane][6:0]==7'h13&&raw[lane][14:12]==0)),"CPU13_FUSION_FIXTURE_OPCODE","independent fixture instruction subset");
      r='0;r.alive=1;r.uop=dispatch[lane];r.physical=allocated[lane].physical_destination;
      r.matrix_valid=matrix_active;r.matrix_cell=5'(matrix_base+lane);
      writes=raw[lane][11:7]!=0;r.writes=writes;
      if(raw[lane][6:0]==7'h13)begin
        r.source_value=speculative[raw[lane][19:15]];r.source_token=source_version[raw[lane][19:15]];
      end
      r.expected=evaluate(raw[lane],r.source_value);
      require(allocated[lane].source_token[0]==r.source_token,"CPU13_FUSION_RENAME_SOURCE","independent source map reconstruction");
      records[token]=r;active.push_back(token);allocated_count++;
      if(writes)begin speculative[raw[lane][11:7]]=r.expected;source_version[raw[lane][11:7]]=token;end
    end
    @(posedge clk);#1;
    for(int a=0;a<32;a++)require(x[a]==committed[a]&&f[a]==0,"CPU13_FUSION_ARCHITECTURE","committed architectural state at every edge");
    require(debug_state.dispatched==allocated_count&&debug_state.issued==issued_count&&
      debug_state.completed==completed_count&&debug_state.retired==retired_count&&debug_state.stale_results==stale_count,
      "CPU13_FUSION_ARCH_COUNTS","counters count original instructions and actual completion handshakes");
    require(operations==pair_count&&fusion_debug.issued_pairs==pair_count&&
      fusion_debug.completed_members==fused_completed_count&&fusion_debug.stale_members==fused_stale_count,
      "CPU13_FUSION_EXECUTION_COUNTS","one real fused request, two independently accepted original completions");
    require(debug_state.occupancy==16'(active.size())&&empty==(active.size()==0),
      "CPU13_FUSION_LIVE_PREFIX","live original instruction conservation");
  endtask
  task automatic clear_dispatch();
    dispatch_valid=0;
    for(int lane=0;lane<WIDTH;lane++)begin raw[lane]=32'h00000013;pc[lane]=64'h1000+64'(lane*4);end
  endtask
  task automatic group(input int count,input logic[31:0] a,input logic[31:0] b=32'h13,
      input logic[31:0] c=32'h13,input logic[31:0] d=32'h13,input logic[63:0] base_pc=64'h1000);
    raw[0]=a;raw[1]=b;raw[2]=c;raw[3]=d;
    for(int lane=0;lane<WIDTH;lane++)pc[lane]=base_pc+64'(lane*4);
    dispatch_valid=WIDTH'((1<<count)-1);
    tick();dispatch_valid=0;
  endtask
  task automatic drain();
    bit finished;
    dispatch_valid=0;ordinary_block=0;fused_issue_block=0;fused_result_block=0;commit_ready=1;replay=0;flush=0;
    finished=0;
    for(int n=0;n<150;n++)begin
      tick();
      if(empty&&fused_ready&&!(|{ordinary_q[0].valid,ordinary_q[1].valid,ordinary_q[2].valid,ordinary_q[3].valid,ordinary_q[4].valid}))begin finished=1;break;end
    end
    require(finished,"CPU13_FUSION_DRAIN","all original records and stale responses drained");
    commit_ready=0;
  endtask
  task automatic await_pair();
    bit found;
    found=0;
    for(int n=0;n<30;n++)begin
      if(offer.valid)begin found=1;break;end
      tick();
    end
    require(found,"CPU13_FUSION_PAIR_PROGRESS","pair request materialized");
  endtask
  task automatic cut(input logic[63:0] token);
    replay=1;replay_token=token;replay_pc=64'h9000;tick();replay=0;
  endtask
  initial begin: campaign
    longint unsigned before_pairs,before_ordinary,before_retired,t0,t1,tail_token;
    logic[7:0] killed_physical;
    logic[63:0] head_value;
    int position;
    if($value$plusargs("SEED=%d",seed))begin end
    else if($value$plusargs("seed=%d",seed))begin end
    for(int cell_id=0;cell_id<32;cell_id++)boundary_checks[cell_id]=0;
    random_state=seed==0?1:seed;csr='0;csr.privilege=PRIV_M;
    clear_dispatch();for(int a=0;a<32;a++)committed[a]=0;
    repeat(2)@(posedge clk);#1;rst_n=1;

    // Fusion-off is the same two instructions and uses two ordinary requests.
    fusion_enable=0;before_ordinary=ordinary_count;
    group(2,lui(5,20'h81234),addi(5,5,-2048));drain();
    require(pair_count==0&&ordinary_count==before_ordinary+2,"CPU13_FUSION_OFF","two original ordinary operations");covered[0]=1;

    // Stalled fused offer remains stable; assert step mode only AFTER accept.
    fusion_enable=1;fused_issue_block=1;fused_result_block=3;
    before_pairs=pair_count;before_retired=retired_count;
    group(2,lui(5,20'hfffff),addi(5,5,-7));await_pair();repeat(3)tick();
    fused_issue_block=0;tick();single_step=1;repeat(3)tick();
    require(pair_count==before_pairs+1&&retired_count==before_retired,"CPU13_FUSION_ACCEPT_BEFORE_STEP","accepted before step with both results stalled");covered[1]=1;
    fused_result_block=1;tick();tick();
    require(retired_count==before_retired,"CPU13_FUSION_SECOND_FIRST","second completion cannot retire before first");covered[2]=1;
    fused_result_block=0;tick();tick();commit_ready=1;tick();commit_ready=0;
    head_value=64'hfffffffffffff000;
    require(retired_count==before_retired+1&&x[5]==head_value,"CPU13_FUSION_FIRST_BOUNDARY","first member visible under late step");repeat(2)tick();
    commit_ready=1;tick();commit_ready=0;
    require(retired_count==before_retired+2&&x[5]==head_value-7,"CPU13_FUSION_SECOND_BOUNDARY","second member remains a separate precise boundary");covered[3]=1;
    single_step=0;drain();

    // Every adjacent pair position and two independent pairs in one group.
    for(int pos=0;pos<3;pos++)begin
      before_pairs=pair_count;
      case(pos)
        0:group(4,lui(6,20'h12345),addi(6,6,9),32'h13,32'h13);
        1:group(4,32'h13,lui(6,20'h80000),addi(6,6,-1),32'h13);
        default:group(4,32'h13,32'h13,lui(6,20'h7ffff),addi(6,6,2047));
      endcase
      drain();require(pair_count==before_pairs+1,"CPU13_FUSION_LANE_PAIR","exact adjacent accepted lanes");
    end
    before_pairs=pair_count;group(4,lui(7,20'h00001),addi(7,7,-1),lui(8,20'hfffff),addi(8,8,1));drain();
    require(pair_count==before_pairs+2,"CPU13_FUSION_TWO_PAIRS","one request per pair");covered[4]=1;

    // Physical exhaustion splits the offered pair into an accepted lone LUI.
    ordinary_block=1;before_pairs=pair_count;
    group(3,addi(10,0,1),addi(11,0,2),addi(12,0,3));
    group(2,lui(6,20'h01234),addi(6,6,17));
    require(last_accept==1&&fusion_debug.allocated_pairs==before_pairs,"CPU13_FUSION_PARTIAL_PREFIX","no pair is formed without both allocated owners");
    drain();group(1,addi(6,6,17),32'h13,32'h13,32'h13,64'h1004);drain();
    require(pair_count==before_pairs,"CPU13_FUSION_NO_RETROACTIVE_PAIR","separate retry uses current renamed source");covered[5]=1;

    // Inclusive recovery at an unaccepted second member dissolves only that
    // pair. The surviving LUI executes independently, and the suffix is killed.
    fused_issue_block=1;ordinary_block=1;before_pairs=pair_count;
    group(4,lui(9,20'h32100),addi(9,9,23),addi(10,0,44),32'h13);
    t0=last_tokens[0];t1=last_tokens[1];await_pair();cut(t1);
    require(active.size()==1&&active[0]==t0&&fusion_debug.dissolved_pairs==1,
      "CPU13_FUSION_DISSOLVE_SECOND","unaccepted surviving first has ordinary ownership");
    drain();require(pair_count==before_pairs,"CPU13_FUSION_WITHDRAW_KILLED_PAIR","killed held pair never executes");covered[6]=1;

    // Recovery at a first member removes it and its second before acceptance.
    fused_issue_block=1;before_pairs=pair_count;
    group(2,lui(9,20'h76543),addi(9,9,-13));t0=last_tokens[0];await_pair();cut(t0);drain();
    require(pair_count==before_pairs,"CPU13_FUSION_CUT_FIRST_UNACCEPTED","both members killed without execution");covered[7]=1;

    // Accepted pair, replay tail, reuse its physical destination before its
    // stale result returns. The new owner's busy state must not be cleared.
    fused_result_block=3;before_pairs=pair_count;ordinary_block=1;
    group(2,lui(5,20'habcde),addi(5,5,31));t0=last_tokens[0];t1=last_tokens[1];killed_physical=last_physical[1];
    await_pair();tick();cut(t1);
    group(1,addi(9,0,99));tail_token=last_tokens[0];
    require(last_physical[0]==killed_physical&&tail_token>t1,"CPU13_FUSION_PHYSICAL_REUSE","new token reuses killed second destination");
    fused_result_block=1;tick();tick();
    require(dut.integer_busy_q[int'(killed_physical)]&&dut.integer_owner_q[int'(killed_physical)]==tail_token,
      "CPU13_FUSION_STALE_TAIL","old second result cannot clear or write new owner");
    drain();require(pair_count==before_pairs+1&&x[5]==64'hffffffffabcde000&&x[9]==99,
      "CPU13_FUSION_SURVIVING_FIRST","surviving first and new destination commit independently");covered[8]=1;

    // Kill both accepted owners, reuse both physical names, then accept both
    // old completions as stale. Dynamic tokens protect both replacements.
    fused_result_block=3;ordinary_block=1;before_pairs=pair_count;
    group(2,lui(5,20'h54321),addi(5,5,-31));t0=last_tokens[0];t1=last_tokens[1];await_pair();tick();cut(t0);
    group(2,addi(13,0,71),addi(14,0,72));
    fused_result_block=0;repeat(3)tick();drain();
    require(pair_count==before_pairs+1&&x[13]==71&&x[14]==72&&fused_stale_count>=3,
      "CPU13_FUSION_STALE_BOTH","both stale completions rejected across version reuse");covered[9]=1;

    // Alternate entry into the second PC observes a genuinely different value.
    before_pairs=pair_count;group(1,addi(5,0,100));drain();
    group(1,addi(5,5,-31),32'h13,32'h13,32'h13,64'h1004);drain();
    require(x[5]==69&&pair_count==before_pairs,"CPU13_FUSION_ALTERNATE_ENTRY","second PC uses current architectural/renamed source");covered[10]=1;

    // Mode at allocation is explicit: step disables new pairs; later mode
    // changes do not invalidate an already owned execution request.
    single_step=1;before_pairs=pair_count;
    group(2,lui(15,20'h11111),addi(15,15,1));single_step=0;drain();
    require(pair_count==before_pairs,"CPU13_FUSION_STEP_ALLOCATION","step mode prevents new fusion");covered[11]=1;
    fused_issue_block=1;group(2,lui(15,20'h22222),addi(15,15,2));await_pair();fusion_enable=0;drain();
    require(pair_count==before_pairs+1,"CPU13_FUSION_MODE_DRAIN","accepted ownership survives a later mode toggle");fusion_enable=1;covered[12]=1;

    // Exact V002 cross. Each bit is credited only by an observed and checked
    // original retirement record, including x0 and fusion-disabled execution.
    for(int mode=0;mode<2;mode++)for(int zero=0;zero<2;zero++)
      for(int lui_sign=0;lui_sign<2;lui_sign++)for(int addi_sign=0;addi_sign<2;addi_sign++)begin
        fusion_enable=1'(mode);single_step=0;matrix_active=1;
        matrix_base=mode*16+zero*8+lui_sign*4+addi_sign*2;
        group(2,lui(zero!=0?0:5,lui_sign!=0?20'h80001:20'h12345),
          addi(zero!=0?0:5,zero!=0?0:5,addi_sign!=0?-37:37));
        matrix_active=0;
        if(mode!=0&&zero==0)begin await_pair();tick();end
        single_step=1;drain();single_step=0;
      end
    fusion_enable=1;
    require(&boundary_cells,"CPU13_FUSION_BOUNDARY_CROSS","both boundaries x mode x zero destination x both immediate signs");

    // Repeated values, signs, destinations, positions and independent result
    // stalls exercise wrap/reuse without duplicating the DUT pair predicate.
    for(int trial=0;trial<36;trial++)begin
      position=int'(random_word()%3);before_pairs=pair_count;
      clear_dispatch();
      raw[position]=lui(5+trial%10,20'(random_word()));
      raw[position+1]=addi(5+trial%10,5+trial%10,int'(random_word()));
      dispatch_valid='1;fused_issue_block=1;fused_result_block=2'(random_word());
      tick();dispatch_valid=0;repeat(2)tick();drain();
      require(pair_count==before_pairs+1,"CPU13_FUSION_RANDOM_PAIR","each raw pair issues exactly once");
    end
    covered[13]=1;

    // Joint reset while both results are held eliminates all prior ownership.
    fused_result_block=3;group(2,lui(20,20'h33333),addi(20,20,3));await_pair();tick();
    rst_n=0;clear_dispatch();repeat(2)@(posedge clk);#1;
    require(!offer.valid&&!fused_results[0].valid&&!fused_results[1].valid&&operations==0&&empty,
      "CPU13_FUSION_RESET_OWNER","joint reset erases every in-flight fused owner");covered[14]=1;
    for(int a=0;a<32;a++)require(x[a]==0,"CPU13_FUSION_RESET_ARCHITECTURE","reset committed state");covered[15]=1;
    require(&covered,"CPU13_FUSION_BACKEND_COVERAGE","all directed boundary/recovery scenarios reached");
    for(int mode=0;mode<2;mode++)for(int zero=0;zero<2;zero++)
      for(int lui_sign=0;lui_sign<2;lui_sign++)for(int addi_sign=0;addi_sign<2;addi_sign++)
        for(int boundary=0;boundary<2;boundary++)
          $display("CPU13_MATRIX id=CPU13-V002 group=retirement_boundary cell=boundary=%0d,enabled=%0d,zero=%0d,lui_sign=%0d,addi_sign=%0d checks=%0d",
            boundary,mode,zero,lui_sign,addi_sign,boundary_checks[mode*16+zero*8+lui_sign*4+addi_sign*2+boundary]);
    $display("CPU13_FUSION_BACKEND_PASS seed=%0d checks=%0d cycles=%0d pairs=%0d ordinary=%0d retired=%0d stale=%0d coverage=%h",
      seed,checks,cycles,pair_count,ordinary_count,retired_count,fused_stale_count,covered);
    $finish;
  end
endmodule
