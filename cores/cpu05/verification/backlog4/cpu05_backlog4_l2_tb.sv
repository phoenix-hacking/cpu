`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
module cpu05_backlog4_l2_fixture #(parameter bit BYPASS=0)(output bit done,output int elapsed,traffic,work_count);
  import cpu05_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam logic [63:0] RAM=64'h8000_0000,IO=64'h1000_0000;
  bit clk; initial begin clk=0; forever #5 clk=~clk; end
  logic rst_n=0,req_valid,req_ready,rsp_valid,rsp_ready,clear,flush,flush_done,flush_error;
  mem_req_t req,mem_req,pending_req; mem_rsp_t rsp,mem_rsp;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  logic [63:0] hits,misses,writebacks;
  byte unsigned memory[longint unsigned],model[longint unsigned];
  logic [63:0] device_word,expected_device;
  logic [63:0] fail_address,reserved_addr;
  logic [2:0] reserved_size;
  bit armed,fail_write,pending_error,pending,reserved;
  int unsigned delay_count,cycles,checks,transactions,external_requests,mmio_writes;
  int unsigned seed=1,max_delay=7,amo_count,sc_successes,sc_failures,error_count;
  bit amo_cross_seen[9][3][5][5][2];
  int unsigned amo_cross_cells=0;
  logic [15:0] sequence_id;
  int requester=0,pressure=0,cells=0;bit corrupt;bit experiment;
  cpu05_l2 #(.LINES(4),.CACHE_BASE(BYPASS?64'hf000000000000000:64'h80000000)) dut(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),.reservation_clear_i(clear),
    .flush_i(flush),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .hit_count_o(hits),.miss_count_o(misses),.writeback_count_o(writebacks));
  function automatic logic [63:0] mem_read(input logic [63:0] address);
    logic [63:0] v; v=0;
    for(int b=0;b<8;b++)if(memory.exists((address&~64'd7)+64'(b))!=0)
      v[b*8+:8]=memory[(address&~64'd7)+64'(b)];
    return v;
  endfunction
  function automatic logic [63:0] model_read(input logic [63:0] address);
    logic [63:0] v; v=0;
    for(int b=0;b<8;b++)if(model.exists((address&~64'd7)+64'(b))!=0)
      v[b*8+:8]=model[(address&~64'd7)+64'(b)];
    return v;
  endfunction
  function automatic logic [63:0] operation(input logic [4:0] code,
      input logic [63:0] x,y,input bit word_operation);
    logic [63:0] z;
    logic [31:0] a,b,c;
    a=x[31:0]; b=y[31:0]; c=0; z=0;
    case(code)
      0:begin z=x+y;c=a+b;end
      1:begin z=y;c=b;end
      4:begin z=x^y;c=a^b;end
      8:begin z=x|y;c=a|b;end
      12:begin z=x&y;c=a&b;end
      16:begin z=$signed(x)<$signed(y)?x:y;c=$signed(a)<$signed(b)?a:b;end
      20:begin z=$signed(x)>$signed(y)?x:y;c=$signed(a)>$signed(b)?a:b;end
      24:begin z=x<y?x:y;c=a<b?a:b;end
      28:begin z=x>y?x:y;c=a>b?a:b;end
      default:$fatal(1,"CPU05_L2_UNKNOWN_REFERENCE_OPERATION");
    endcase
    return word_operation?{32'b0,c}:z;
  endfunction
  // Operand categories are chosen independently of the operation decoder.
  // They distinguish unsigned ordering from signed ordering at both widths.
  function automatic logic [63:0] boundary_value(input int category,input bit word_operation);
    case(category)
      0:return 0;
      1:return 1;
      2:return word_operation ? 64'h000000007fffffff : 64'h7fffffffffffffff;
      3:return word_operation ? 64'h0000000080000000 : 64'h8000000000000000;
      4:return word_operation ? 64'h00000000ffffffff : 64'hffffffffffffffff;
      default:$fatal(1,"CPU05_AMO_CATEGORY");
    endcase
    return 0;
  endfunction
  task automatic check(input bit condition,input string why);
    checks++; if(!condition)$fatal(1,"CPU05_B4_L2_ORACLE %s",why);
  endtask
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (pressure!=1||cycles%7==0);
  always @(posedge clk) begin
    if(!rst_n)begin pending=0;mem_rsp_valid<=0;mem_rsp<='0;cycles=0;end
    else begin
      cycles++;if(cycles>500000)$fatal(1,"CPU05_B4_L2_TIMEOUT");
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_req=mem_req;pending=1;
        pending_error=armed&&mem_req.addr==fail_address&&(mem_req.kind==MEM_WRITE)==fail_write;
        if(pending_error)armed=0;
        delay_count=experiment?7:max_delay==0?0:(cycles*3+seed)%(max_delay+1);
        external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_req.id;mem_rsp.error<=pending_error;
          mem_rsp.rdata<=pending_req.addr==IO?device_word:mem_read(pending_req.addr);
          if(pending_req.kind==MEM_WRITE&&!pending_error)begin
            if(pending_req.addr==IO)begin
              for(int b=0;b<8;b++)if(pending_req.wstrb[b])device_word[b*8+:8]=pending_req.wdata[b*8+:8];
              mmio_writes++;
            end else for(int b=0;b<8;b++)if(pending_req.wstrb[b])
              memory[(pending_req.addr&~64'd7)+64'(b)]=pending_req.wdata[b*8+:8];
          end
          mem_rsp_valid<=1;pending=0;
        end
      end
    end
  end
  task automatic transact(input mem_kind_t kind,input logic [63:0] address,value,
      input int size,input logic [4:0] amo,input bit expect_error=0);
    mem_req_t r;mem_rsp_t actual;
    logic [63:0] old_value,new_value,arithmetic;
    mem_rsp_t held_response;
    bit succeeds,writes;
    int wait_cycles;
    old_value=address==IO?expected_device:model_read(address);new_value=old_value;
    succeeds=kind==MEM_SC&&reserved&&reserved_addr==address&&reserved_size==3'(size);
    writes=kind inside {MEM_WRITE,MEM_AMO} || succeeds;
    r='0;r.addr=address;r.kind=kind;r.size=3'(size);r.amo=amo;r.id=sequence_id++;
    r.instruction=requester==0;
    r.wdata=value<<(address[2:0]*8);
    r.wstrb=(kind inside {MEM_WRITE,MEM_SC,MEM_AMO})?8'(((64'd1<<(1<<size))-1)<<address[2:0]):0;
    if(kind==MEM_AMO)begin
      arithmetic=operation(amo,old_value>>(address[2:0]*8),value,size==2);
      if(size==2)begin
        if(address[2])new_value[63:32]=arithmetic[31:0];else new_value[31:0]=arithmetic[31:0];
      end else new_value=arithmetic;
    end else if(writes)for(int b=0;b<8;b++)if(r.wstrb[b])new_value[b*8+:8]=r.wdata[b*8+:8];
    @(negedge clk);req=r;req_valid=1;
    wait_cycles=0;
    do begin @(posedge clk);wait_cycles++;check(wait_cycles<10000,"request progress");end while(!req_ready);
    @(negedge clk);req_valid=0;
    do begin @(posedge clk);wait_cycles++;check(wait_cycles<10000,"response progress");end while(!rsp_valid);
    held_response=rsp;
    check(!req_ready,"single accepted cache operation fills the bounded resource");
    repeat(3)begin
      @(posedge clk);
      check(rsp_valid&&rsp==held_response,"response remains stable under backpressure");
    end
    @(negedge clk);rsp_ready=1;
    @(posedge clk);actual=rsp;
    @(negedge clk);rsp_ready=0;
    check(actual.id==r.id,"response identity");check(actual.error==expect_error,"expected memory error");
    transactions++;
    if(corrupt&&!BYPASS&&cells==0&&kind==MEM_READ)actual.rdata^=1;
    if(expect_error)begin reserved=0;error_count++;end
    else begin
      if(kind inside {MEM_READ,MEM_LR,MEM_AMO})check(actual.rdata==old_value,"old value returned exactly");
      if(kind==MEM_SC)begin
        check(actual.sc_success==succeeds,"SC result");reserved=0;
        if(succeeds)sc_successes++;else sc_failures++;
      end
      if(writes)begin
        if(address==IO)expected_device=new_value;
        else for(int b=0;b<8;b++)model[(address&~64'd7)+64'(b)]=new_value[b*8+:8];
        if(reserved_addr[63:4]==address[63:4])reserved=0;
      end
      if(kind==MEM_LR)begin reserved=1;reserved_addr=address;reserved_size=3'(size);end
      if(kind==MEM_AMO)amo_count++;
    end
  endtask
  task automatic flush_cache(input bit expect_error=0);
    int watchdog;
    @(negedge clk);flush=1;reserved=0;watchdog=0;
    do begin @(posedge clk);watchdog++;check(watchdog<10000,"flush progress");end while(!flush_done);
    check(flush_error==expect_error,"flush error status");
    @(negedge clk);flush=0;
    repeat(2)@(negedge clk);
  endtask
  task automatic cold_reset(input int duration=3);
    @(negedge clk);rst_n=0;req_valid=0;rsp_ready=0;flush=0;clear=0;armed=0;reserved=0;
    repeat(duration)@(negedge clk);rst_n=1;
  endtask
  task automatic residency_case(input int source,victim,resident,error_site,backpressure);
    logic[63:0] target,other,before_hits,before_misses;
    target=RAM+64'h4000;other=target+64;
    cold_reset();memory.delete();model.delete();requester=source;pressure=backpressure;
    max_delay=backpressure==2?31:3;
    if(resident!=0)begin
      transact(MEM_READ,target,0,3,0);
      if(victim==2)transact(MEM_WRITE,target,64'hf0e1d2c3b4a59687,3,0);
    end else if(victim!=0)begin
      transact(MEM_READ,other,0,3,0);
      if(victim==2)begin
        transact(MEM_WRITE,other,64'h0123456789abcdef,3,0);
        transact(MEM_WRITE,other+8,64'hfedcba9876543210,3,0);
      end
    end
    before_hits=hits;before_misses=misses;
    if(error_site!=0)begin
      armed=1;fail_write=error_site>=3;
      fail_address=fail_write?other+(64'(error_site)-3)*8:target+(64'(error_site)-1)*8;
    end
    transact(MEM_READ,target,0,3,0,error_site!=0);
    check(hits==before_hits+64'(resident!=0)&&misses==before_misses+64'(resident==0),"observed residency matches requested cache state");
    check(!armed,"requested external beat actually failed");
    if(error_site>=3)begin
      transact(MEM_READ,other,0,3,0);transact(MEM_READ,other+8,0,3,0);
    end
    if(error_site!=0)transact(MEM_READ,target,0,3,0);
    flush_cache();
    foreach(model[address])check(memory.exists(address)!=0&&memory[address]==model[address],"repair flush preserves all independently tracked bytes");
    cells++;
    $display("B4_CELL group=cache key=%0d/%0d/%0d/%0d/%0d",source,victim,resident,error_site,backpressure);
  endtask
  task automatic reset_case(input int phase,duration,reuse);
    int watchdog;
    cold_reset();memory.delete();model.delete();requester=1;max_delay=31;pressure=1;
    transact(MEM_WRITE,RAM,64'h0123456789abcdef,3,0);
    // Dirty eviction phases and downstream pending ownership are reached by
    // real requests, then both cache and memory endpoint receive cold reset.
    @(negedge clk);req='0;req.addr=RAM+64;req.kind=MEM_READ;req.size=3;req.id=reuse==0?16'h0000:16'hffff;req_valid=1;
    do @(posedge clk);while(!req_ready);
    @(negedge clk);req_valid=0;watchdog=0;
    while(int'(dut.state_q)!=phase&&watchdog<2000)begin @(negedge clk);watchdog++;end
    check(watchdog<2000,"requested cache reset phase reached");
    cold_reset(duration==0?1:4);
    // Cold reset cancels all dirty/accepted work. The authoritative backing
    // memory survives only writes already acknowledged before reset.
    model.delete();foreach(memory[address])model[address]=memory[address];
    sequence_id=reuse==0?0:16'hffff;pressure=0;max_delay=1;
    transact(MEM_READ,RAM,0,3,0);transact(MEM_READ,RAM+64,0,3,0);
    cells++;$display("B4_CELL group=cache_reset key=%0d/%0d/%0d",phase,duration,reuse);
  endtask
  initial begin
    int start_cycles,start_traffic;
    experiment=0;done=0;elapsed=0;traffic=0;work_count=0;req_valid=0;rsp_ready=0;req='0;clear=0;flush=0;
    device_word=0;expected_device=0;armed=0;fail_write=0;fail_address=0;
    reserved=0;reserved_addr=0;reserved_size=0;sequence_id=16'hfff0;
    checks=0;transactions=0;external_requests=0;mmio_writes=0;
    amo_count=0;sc_successes=0;sc_failures=0;error_count=0;corrupt=$test$plusargs("CORRUPT_L2");
    repeat(4)@(negedge clk);rst_n=1;
    if(!BYPASS)begin
      for(int source=0;source<3;source++)for(int victim=0;victim<3;victim++)for(int resident=0;resident<2;resident++)
        for(int error_site=0;error_site<5;error_site++)for(int backpressure=0;backpressure<3;backpressure++)
          if((resident!=0&&victim!=0&&error_site==0)||(resident==0&&(error_site<=2||victim==2)))
            residency_case(source,victim,resident,error_site,backpressure);
      for(int phase=2;phase<=5;phase++)for(int duration=0;duration<2;duration++)for(int reuse=0;reuse<2;reuse++)
        reset_case(phase,duration,reuse);
    end
    cold_reset();memory.delete();model.delete();requester=1;max_delay=7;pressure=0;experiment=1;
    for(int k=0;k<32;k++)begin memory[RAM+64'(k)]=8'(k*7+3);model[RAM+64'(k)]=8'(k*7+3);end
    // Identical 64 architectural loads, addresses, data and endpoint timing.
    // Only the cacheability parameter differs in the simultaneous baseline.
    start_cycles=cycles;start_traffic=external_requests;
    for(int k=0;k<64;k++)begin transact(MEM_READ,RAM+(64'(k)%4)*8,0,3,0);work_count++;end
    elapsed=cycles-start_cycles;traffic=external_requests-start_traffic;
    check(work_count==64,"identical architectural work completed");
    check(traffic==(BYPASS?64:4),"capacity-controlled endpoint demand");
    $display("B4_EXPERIMENT bypass=%0d work=%0d cycles=%0d external=%0d hits=%0d misses=%0d",BYPASS,work_count,elapsed,traffic,hits,misses);
    $display("CPU05_B4_L2_FIXTURE_PASS bypass=%0d cells=%0d checks=%0d",BYPASS,cells,checks);done=1;
  end
endmodule
module cpu05_backlog4_l2_tb;
  bit cached_done,bypass_done;
  int cached_cycles,bypass_cycles,cached_traffic,bypass_traffic,cached_work,bypass_work;
  cpu05_backlog4_l2_fixture #(.BYPASS(0)) cached(cached_done,cached_cycles,cached_traffic,cached_work);
  cpu05_backlog4_l2_fixture #(.BYPASS(1)) baseline(bypass_done,bypass_cycles,bypass_traffic,bypass_work);
  initial begin
    wait(cached_done&&bypass_done);
    if(cached_work!=bypass_work||cached_cycles>=bypass_cycles||cached_traffic>=bypass_traffic)
      $fatal(1,"CPU05_B4_RESOURCE_EXPERIMENT controlled cache mechanism failed");
    $display("B4_CELL group=resource key=0");
    $display("CPU05_B4_L2_PASS cached_cycles=%0d bypass_cycles=%0d",cached_cycles,bypass_cycles);$finish;
  end
endmodule
