`timescale 1ns/1ps
`default_nettype none
// The production explorer executes returned instruction bytes. The independent
// interpreter owns its register/dependency graph and a byte-address history.
module cpu15_explorer_completion_tb;
  import cpu15_runahead_integration_pkg::*;
  import cpu15_wave3_ref_pkg::*;
  localparam logic [63:0] CODE=64'h8000_0000, DATA=64'h8000_4000;
  localparam int POISON_CELLS=3*2*7*2;
  localparam int MEMORY_CELLS=4*7*8*17*2*2;
  localparam int TOTAL_CELLS=POISON_CELLS+MEMORY_CELLS+8;
  logic clk_i=0,rst_ni=0,start_i=0,active_i=0,clear_i=0;
  logic [279:0] context_i;
  logic [63:0] snapshot_x_i[32],trigger_pc_i;
  logic [4:0] trigger_rd_i;
  logic initialized_o,busy_o,stop_o;
  logic [2:0] stop_reason_o;
  logic [63:0] pseudo_count_o;
  logic request_valid_o,request_ready_i,request_instruction_o;
  logic [279:0] request_context_o;
  logic [63:0] request_sequence_o,request_address_o,request_pc_o;
  logic response_valid_i,response_ready_o,response_instruction_i;
  logic [279:0] response_context_i;
  logic [63:0] response_sequence_i,response_data_i;
  logic response_error_i,fetch_response_accepted_o,fetch_response_rejected_o;
  logic pseudo_valid_o,pseudo_ready_i;
  pseudo_event_t pseudo_o;
  cpu15_runahead_engine #(.MAX_PSEUDO(64),.TEMP_WORDS(4)) dut(.*);

  typedef struct packed {
    bit instruction;
    bit [279:0] owner;
    bit [63:0] serial,data;
    int delay;
  } response_t;
  response_t pending[$];
  cpu15_runahead_shadow oracle;
  bit [31:0] instructions[128];
  bit [63:0] committed[32],fetched[longint unsigned];
  int reads_by_pc[longint unsigned];
  bit hit[TOTAL_CELLS];
  longint unsigned checks,cycles,pseudos,fetches,prefetches,responses;
  longint unsigned prior_sequence;
  int seed=1,cell_id,emitted,episode_pseudos,episode_reads,episode_fetches;
  int completed,known_loads,poison_loads,evictions,poison_branches;
  int request_stalls,pseudo_stalls,response_delays;
  bit target_seen,expected_target_poison;
  bit [63:0] target_pc;
  bit same_edge;

  covergroup product_cg with function sample(int id);
    completed_product: coverpoint id {
      bins cells[]={[0:TOTAL_CELLS-1]}; illegal_bins invalid=default;
    }
  endgroup
  product_cg product_coverage=new;

  function automatic void check(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s cell=%0d cycle=%0d %s",id,cell_id,cycles,detail);
  endfunction
  function automatic bit[31:0] alu(input int operation,source0,source1,destination);
    return (32'(source1)<<20)|(32'(source0)<<15)|(32'(operation)<<12)|(32'(destination)<<7)|32'h33;
  endfunction
  function automatic bit[31:0] addi(input int immediate,source,destination);
    return ((32'(immediate)&4095)<<20)|(32'(source)<<15)|(32'(destination)<<7)|32'h13;
  endfunction
  function automatic bit[31:0] load(input int offset,base,destination,size);
    return ((32'(offset)&4095)<<20)|(32'(base)<<15)|(32'(size)<<12)|(32'(destination)<<7)|32'h03;
  endfunction
  function automatic bit[31:0] store(input int offset,base,source,size);
    return ((32'(offset)&32'hfe0)<<20)|(32'(source)<<20)|(32'(base)<<15)|
      (32'(size)<<12)|((32'(offset)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] branch(input int source0,source1,ne);
    return (32'(source1)<<20)|(32'(source0)<<15)|(32'(ne)<<12)|32'h263;
  endfunction
  function automatic bit[63:0] fetch_word(input bit[63:0] address);
    int index;
    index=int'((address-CODE)/4);
    check(address>=CODE&&address<CODE+512&&address[2:0]==0,
      "CPU15_EC_FETCH_ADDRESS","instruction fetch escaped the supplied image");
    return {instructions[index+1],instructions[index]};
  endfunction
  task automatic emit(input bit[31:0] instruction);
    check(emitted<127,"CPU15_EC_PROGRAM","program too large");
    instructions[emitted]=instruction;emitted++;
  endtask

  task automatic observe_pseudo;
    shadow_event_t expected;
    bit[31:0] instruction;
    bit[63:0] word;
    instruction=instructions[int'((oracle.pc-CODE)/4)];
    check(fetched.exists(pseudo_o.fetch_sequence)!=0,"CPU15_EC_FETCH_OWNER","pseudo event has no accepted instruction response");
    word=fetched[pseudo_o.fetch_sequence];
    check(pseudo_o.context_owner==context_i&&pseudo_o.pc==oracle.pc&&pseudo_o.insn==instruction&&
      (pseudo_o.pc[2]?word[63:32]:word[31:0])==instruction,
      "CPU15_EC_FETCH_OWNER","instruction bytes, PC or full checkpoint owner mismatch");
    fetched.delete(pseudo_o.fetch_sequence);
    expected=oracle.step(instruction);
    check(expected.supported&&pseudo_o.kind==expected.kind&&pseudo_o.next_pc==expected.next_pc&&
      pseudo_o.rd_write==expected.rd_write&&(!expected.rd_write||pseudo_o.rd==expected.rd),
      "CPU15_EC_CONTROL","independent instruction decode or next PC mismatch");
    check(pseudo_o.poison==expected.poison&&pseudo_o.source0_poison==expected.source0_poison&&
      pseudo_o.source1_poison==expected.source1_poison,
      "CPU15_EC_POISON","independent operand ancestry disagrees with production poison propagation");
    check(pseudo_o.source0_used==expected.source0_used&&pseudo_o.source1_used==expected.source1_used,
      "CPU15_EC_SOURCE_USE","source usage differs from independently decoded instruction");
    if(expected.source0_used&&!expected.source0_poison)
      check(pseudo_o.source0_value==expected.a,"CPU15_EC_OPERAND","known source zero differs from independent register image");
    if(expected.source1_used&&!expected.source1_poison)
      check(pseudo_o.source1_value==expected.b,"CPU15_EC_OPERAND","known source one differs from independent register image");
    if(expected.rd_write)
      check(pseudo_o.value==expected.value,"CPU15_EC_RESULT","destination differs from independent instruction semantics");
    check(pseudo_o.branch_taken==expected.branch_taken&&pseudo_o.branch_suppressed==expected.branch_suppressed,
      "CPU15_EC_BRANCH","poisoned branch produced a decision or known branch differs");
    if(expected.kind==RA_LOAD||expected.kind==RA_STORE)begin
      check(pseudo_o.address==expected.address&&pseudo_o.address_poison==expected.address_poison&&pseudo_o.mask==expected.mask,
        "CPU15_EC_ADDRESS","address or access size differs from independent arithmetic");
      // A rejected region-crossing address still drives diagnostic temporary
      // lookup wires, whose masks have no accepted-load meaning. The engine
      // must poison the result and emit no request, both checked separately.
      if(expected.kind==RA_STORE||expected.address_poison||
         oracle.cacheable(expected.address,1<<instruction[13:12]))
        check(pseudo_o.forward_mask==expected.forward_mask&&pseudo_o.poison_mask==expected.poison_mask&&pseudo_o.miss_mask==expected.miss_mask,
          "CPU15_EC_BYTES","temporary forwarding differs from independent byte history");
    end
    if(expected.kind==RA_STORE)begin
      check(pseudo_o.store_data==expected.store_data&&pseudo_o.data_poison==expected.data_poison&&
        pseudo_o.temporary_store==expected.temporary_store&&pseudo_o.temporary_reject==expected.temporary_reject&&
        pseudo_o.temporary_eviction==expected.temporary_eviction,
        "CPU15_EC_BYTES","temporary update or eviction differs from independent byte history");
    end
    check(pseudo_o.prefetched==expected.prefetched,"CPU15_EC_PREFETCH","data read eligibility violates independent dependency or alias history");
    if(expected.prefetched)
      check(reads_by_pc.exists(expected.pc)!=0&&reads_by_pc[expected.pc]==1,
        "CPU15_EC_PREFETCH","eligible pseudo load has no unique accepted data read");
    else check(reads_by_pc.exists(expected.pc)==0,"CPU15_EC_PREFETCH","ineligible instruction generated a data read");
    if(expected.pc==target_pc)begin
      check(expected.poison==expected_target_poison,"CPU15_EC_TARGET","fixture did not produce declared target poison");
      target_seen=1;
    end
    if(expected.kind==RA_LOAD)begin if(expected.poison)poison_loads++;else known_loads++;end
    if(expected.temporary_eviction)evictions++;
    if(expected.branch_suppressed)poison_branches++;
    episode_pseudos++;pseudos++;
  endtask

  task automatic tick;
    response_t incoming,offered;
    bit has_response,request_fire,response_fire;
    request_ready_i=((cycles+64'(seed))%7)!=0;
    pseudo_ready_i=((cycles+64'(seed))%5)!=0;
    response_valid_i=0;response_error_i=0;
    response_instruction_i=0;response_context_i=0;response_sequence_i=0;response_data_i=0;
    #1;
    has_response=0;offered='0;
    if(pending.size()>0)begin
      if(pending[0].delay==0)begin offered=pending[0];has_response=1;end
      else begin pending[0].delay--;response_delays++;end
    end
    request_fire=request_valid_o&&request_ready_i;
    incoming='0;
    if(request_fire)begin
      incoming.instruction=request_instruction_o;incoming.owner=request_context_o;
      incoming.serial=request_sequence_o;
      incoming.data=request_instruction_o?fetch_word(request_address_o):64'h7654_3210_fedc_ba98;
      incoming.delay=int'((cycles+64'(seed))%4);
      if(same_edge&&!has_response&&pending.size()==0)begin offered=incoming;has_response=1;end
    end
    if(has_response)begin
      response_valid_i=1;response_instruction_i=offered.instruction;response_context_i=offered.owner;
      response_sequence_i=offered.serial;response_data_i=offered.data;
    end
    #1;
    response_fire=response_valid_i&&response_ready_o;
    if(rst_ni)begin
      if(request_valid_o&&!request_ready_i)request_stalls++;
      if(pseudo_valid_o&&!pseudo_ready_i)pseudo_stalls++;
      if(request_fire)begin
        check(request_context_o==context_i&&request_sequence_o==prior_sequence+1,
          "CPU15_EC_REQUEST_OWNER","request sequence or parent ownership mismatch");
        prior_sequence=request_sequence_o;
        if(request_instruction_o)begin episode_fetches++;fetches++;end
        else begin
          check(request_address_o>=DATA-16&&request_address_o<DATA+512&&request_address_o[2:0]==0,
            "CPU15_EC_PREFETCH","data read uses an unknown or inadmissible address");
          check(reads_by_pc.exists(request_pc_o)==0,"CPU15_EC_PREFETCH","duplicate data read for one pseudo instruction");
          reads_by_pc[request_pc_o]=1;episode_reads++;prefetches++;
        end
      end
      if(response_fire&&offered.instruction)begin
        check(fetch_response_accepted_o&&!fetch_response_rejected_o,"CPU15_EC_FETCH_OWNER","accepted fetch owner was rejected");
        fetched[offered.serial]=offered.data;
      end
      if(pseudo_valid_o&&pseudo_ready_i)observe_pseudo();
    end
    if(response_fire)begin
      responses++;
      if(pending.size()>0)void'(pending.pop_front());
    end
    if(request_fire&&!(same_edge&&response_fire&&offered.serial==incoming.serial))pending.push_back(incoming);
    clk_i=1;#2;clk_i=0;#1;cycles++;
  endtask

  task automatic begin_program;
    active_i=0;clear_i=1;tick();clear_i=0;
    check(pending.size()==0,"CPU15_EC_DRAIN","new epoch discarded an accepted transport obligation");
    fetched.delete();reads_by_pc.delete();prior_sequence=0;
    emitted=1;episode_pseudos=0;episode_reads=0;episode_fetches=0;target_seen=0;
    target_pc=0;expected_target_poison=0;
    for(int n=0;n<128;n++)instructions[n]=32'h00100073;
    for(int n=0;n<32;n++)begin committed[n]=64'(n)*17;snapshot_x_i[n]=committed[n];end
    committed[0]=0;committed[1]=DATA;committed[2]=64'hfedc_ba98_7654_3280;
    committed[3]=64'h0123_4567_89ab_cdef;committed[31]=0;
    for(int n=0;n<32;n++)snapshot_x_i[n]=committed[n];
    context_i={64'hb712_9fa5_089d_2013,64'hfa01_32cb_9348_7e1a,64'h2468_abcd_9988_3300,64'h5312_0049_af81_a5a5,24'(cell_id+1)};
    trigger_pc_i=CODE;trigger_rd_i=31;
    oracle=new();oracle.reset(committed,CODE+4,31);
  endtask

  task automatic run_program(input string family,input string coordinates);
    int timeout,expected_count;
    expected_count=emitted-1;
    start_i=1;tick();start_i=0;
    // Captured checkpoints must not follow subsequent changes on the input.
    for(int n=0;n<32;n++)snapshot_x_i[n]=~committed[n];
    timeout=0;
    while(!initialized_o&&timeout<40)begin tick();timeout++;end
    check(initialized_o,"CPU15_EC_INITIALIZE","checkpoint initialization did not finish");
    active_i=1;timeout=0;
    while(!stop_o&&timeout<1500)begin tick();timeout++;end
    check(stop_o&&stop_reason_o==2,"CPU15_EC_STOP","finite program did not reach its unsupported sentinel");
    check(episode_pseudos==expected_count&&pseudo_count_o==64'(expected_count),
      "CPU15_EC_PSEUDO_COUNT","missing or duplicate pseudo retirement");
    if(target_pc!=0)check(target_seen,"CPU15_EC_TARGET","declared target consumer was not observed");
    check(episode_fetches==expected_count+1,"CPU15_EC_FETCH_COUNT","pseudo instructions and sentinel lack exact fetch history");
    active_i=0;
    timeout=0;while(pending.size()>0&&timeout<40)begin tick();timeout++;end
    check(pending.size()==0,"CPU15_EC_DRAIN","accepted requests failed finite provider drainage");
    check(cell_id<TOTAL_CELLS&&!hit[cell_id],"CPU15_EC_PRODUCT","duplicate or invalid product identity");
    hit[cell_id]=1;product_coverage.sample(cell_id);completed++;
    $display("CPU15_EC_CELL id=%0d family=%s coordinates=%s pseudos=%0d reads=%0d fetches=%0d",cell_id,family,coordinates,episode_pseudos,episode_reads,episode_fetches);
    cell_id++;
  endtask

  initial begin : campaign
    int depth,previous,first,second,offset,before_reads;
    void'($value$plusargs("SEED=%d",seed));same_edge=(seed&1)==0;
    $display("CPU15_EC_BEGIN seed=%0d cells=%0d same_edge=%0d",seed,TOTAL_CELLS,same_edge);
    context_i=0;trigger_pc_i=CODE;trigger_rd_i=31;
    for(int n=0;n<32;n++)snapshot_x_i[n]=0;
    tick();rst_ni=1;tick();
    for(int d=0;d<3;d++)for(int side=0;side<2;side++)for(int kind=0;kind<7;kind++)for(int independent=0;independent<2;independent++)begin
      begin_program();depth=d==0?1:(d==1?2:5);previous=31;
      for(int link=1;link<depth;link++)begin
        first=side==0?previous:2;second=side==0?2:previous;
        emit(alu((link&1)==0?4:0,first,second,20));previous=20;
      end
      first=side==0?previous:2;second=side==0?2:previous;
      target_pc=CODE+64'(emitted)*4;expected_target_poison=1;
      case(kind)
        0:emit(alu(0,first,second,10));
        1:emit(alu(4,first,second,10));
        2:emit(branch(first,second,0));
        3:emit(branch(first,second,1));
        4:emit(load(0,previous,10,3));
        5:emit(store(0,previous,2,3));
        6:begin emit(store(0,1,previous,3));emit(load(0,1,10,3));end
        default:$fatal(1,"CPU15_EC_PROGRAM");
      endcase
      if(independent!=0)emit(load(256,1,11,3));
      run_program("poison",$sformatf("%0d,%0d,%0d,%0d",d,side,kind,independent));
      check(episode_reads==independent,"CPU15_EC_PREFETCH","poison ancestry or independent-load presence changed the physical read count");
    end
    for(int sw=0;sw<4;sw++)for(int lf=0;lf<7;lf++)for(int off=0;off<8;off++)
      for(int displacement=-8;displacement<=8;displacement++)for(int bad=0;bad<2;bad++)for(int evict=0;evict<2;evict++)begin
        begin_program();offset=off+displacement;
        emit(store(off,1,bad!=0?31:2,sw));
        if(evict!=0)emit(store(off+32,1,3,3));
        emit(load(offset,1,10,lf));emit(load(256,1,11,3));
        run_program("memory",$sformatf("%0d,%0d,%0d,%0d,%0d,%0d",sw,lf,off,displacement,bad,evict));
        if(evict!=0)check(episode_reads==0,"CPU15_EC_PREFETCH","evicted alias history permitted a fallback read");
      end
    // Focused dataflow controls not redundant with the Cartesian product.
    begin_program();emit(alu(4,31,31,10));target_pc=CODE+4;expected_target_poison=1;
    run_program("boundary","xor_self");
    begin_program();emit(alu(0,31,2,0));emit(addi(7,0,10));
    run_program("boundary","zero_destination");
    begin_program();emit(store(0,1,2,3));emit(store(0,1,31,0));emit(load(0,1,10,0));
    run_program("boundary","unknown_overwrites_known");
    begin_program();emit(store(0,1,31,3));emit(store(0,1,2,3));emit(load(0,1,10,3));
    run_program("boundary","known_overwrites_unknown");
    begin_program();emit(store(0,1,2,3));emit(store(32,1,3,3));emit(store(0,1,2,3));emit(load(0,1,10,3));
    run_program("boundary","known_after_eviction");
    begin_program();committed[1]=64'hffff_fffc;snapshot_x_i[1]=committed[1];oracle.reset(committed,CODE+4,31);
    emit(store(0,1,2,3));emit(load(0,1,10,3));run_program("boundary","region_end_crossing");
    begin_program();committed[1]=64'h7fff_ffff;snapshot_x_i[1]=committed[1];oracle.reset(committed,CODE+4,31);
    emit(store(0,1,2,0));emit(load(0,1,10,0));run_program("boundary","below_region");
    begin_program();emit(load(256,1,10,3));emit(alu(0,10,2,11));
    before_reads=episode_reads;run_program("boundary","prefetch_data_not_an_operand");
    check(episode_reads==before_reads+1,"CPU15_EC_PREFETCH","standalone complete miss did not emit exactly one read");
    check(completed==TOTAL_CELLS,"CPU15_EC_PRODUCT","declared finite product is incomplete");
    for(int n=0;n<TOTAL_CELLS;n++)check(hit[n],"CPU15_EC_PRODUCT","unobserved finite product cell");
    check(known_loads>0&&poison_loads>0&&evictions>0&&poison_branches>0&&request_stalls>0&&pseudo_stalls>0,
      "CPU15_EC_OBSERVABILITY","required mechanisms or backpressure were not observed");
    if(!same_edge)check(response_delays>0,"CPU15_EC_OBSERVABILITY","delayed-response profile supplied no latency");
    $display("CPU15_EC_PASS seed=%0d cells=%0d checks=%0d cycles=%0d pseudos=%0d fetches=%0d prefetches=%0d responses=%0d known_loads=%0d poison_loads=%0d evictions=%0d poison_branches=%0d request_stalls=%0d pseudo_stalls=%0d response_delays=%0d",seed,completed,checks,cycles,pseudos,fetches,prefetches,responses,known_loads,poison_loads,evictions,poison_branches,request_stalls,pseudo_stalls,response_delays);
    $finish;
  end
endmodule
`default_nettype wire
