`timescale 1ns/1ps
module cpu06_backlog3_core_tb;
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam int CACHE_LINES=16;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0;
  logic [1:0][11:0] irq;
  logic [63:0] time_value;
  logic [1:0] hart_reset,quiesce,quiesce_done,quiesce_error,halted,msip;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_req,pending_request;
  mem_rsp_t mem_rsp;
  retire_t retire[2];csr_state_t csr_state[2];
  coherence_event_t ev;
  cache_entry_t cache_state[2][CACHE_LINES];
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  logic unused_dma_req_ready,unused_dma_rsp_valid;
  mem_rsp_t unused_dma_rsp;
  rv64_memory physical,architecture,coherent_bytes;
  rv64_model reference_model[2];coherent_model ledger;
  typedef struct packed {logic valid;logic [63:0] serial,address,value;logic sc_success;} memory_ticket_t;
  memory_ticket_t ticket[2];
  logic [63:0] last_memory_retirement;
  bit have_memory_retirement;
  bit pending;
  int unsigned delay_count,seed=1,max_delay=7,iterations=16;
  int unsigned cycles,checks,events,hart_events[2],memory_events,interrupts,user_ecalls;
  int unsigned sfences,ifences,ptw_requests,external_requests;
  logic [3:0] modes[2];
  bit finished,restart_phase;
  int unsigned warm_resets,dirty_quiesces,peer_progress;
  int reset_duration=1;
  cpu06_core #(.RESET_PC(BASE),.L1_LINES(CACHE_LINES),.L2_LINES(64)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(time_value),.hart_reset_i(hart_reset),
    .quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
    .dma_req_valid_i(1'b0),.dma_req_ready_o(unused_dma_req_ready),.dma_req_i('0),
    .dma_rsp_valid_o(unused_dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .retire_o(retire),.csr_state_o(csr_state),.halted_o(halted),.msip_o(msip),
    .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks));
  assign time_value=64'(cycles);
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  task automatic require(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU06_CORE_CHECK %s",why);
  endtask
  task automatic load_reset_image(input rv64_memory memory);
    load_image(memory,int'(iterations));
    // After an interrupt, repeat the real finish-marker store before WFI.
    // The handler's SFENCE makes the return fetch walk again; that walk can
    // evict its acknowledgment line. Storing after the return translation
    // leaves a genuine dirty owner at the supported quiesce boundary.
    memory.write(FINISH0+12,{32'b0,ref_jump(4,0)},4);
    memory.write(FINISH0+16,{32'b0,i_type(1,5,0,5)},4);
    memory.write(FINISH0+20,{32'b0,ref_jump(-16,0)},4);
    memory.write(FINISH1+12,{32'b0,ref_jump(4,0)},4);
    memory.write(FINISH1+16,{32'b0,i_type(1,5,0,5)},4);
    memory.write(FINISH1+20,{32'b0,ref_jump(-16,0)},4);
    // The surviving hart reads both finish markers through the real coherent
    // fabric before returning. Those retirements prove dirty data survived
    // quiescence and that ordinary peer execution continued during reset.
    memory.write(M_VECTOR+36,{32'b0,i_type(24,21,3,30,7'h03)},4);
    memory.write(M_VECTOR+40,{32'b0,i_type(32,21,3,31,7'h03)},4);
    memory.write(M_VECTOR+44,64'h30200073,4);
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;end
    else begin
      cycles++;
      if(cycles>500000)$fatal(1,"CPU06_CORE_WATCHDOG events=%0d pc0=%h pc1=%h",events,reference_model[0].pc,reference_model[1].pc);
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_request=mem_req;pending=1;
        delay_count=max_delay==0?0:(cycles*7+seed)%(max_delay+1);
        external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_request.id;
          mem_rsp.error<=pending_request.addr<BASE||pending_request.addr>=BASE+64'h10000;
          mem_rsp.rdata<=physical.read(pending_request.addr&~64'd7);
          if(pending_request.kind==MEM_WRITE&&pending_request.addr>=BASE&&pending_request.addr<BASE+64'h10000)
            physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
          mem_rsp_valid<=1;pending=0;
        end
      end
      for(int h=0;h<2;h++)begin
        bit [11:0] pins;
        pins=irq[h];pins[3]|=msip[h];
        if(!hart_reset[h])reference_model[h].tick(time_value,pins);
      end
      #1;
      if(ev.valid)begin
        string problem;
        bit [63:0] expected_old;
        bit success;
        int h;
        h=int'(ev.master);expected_old=coherent_bytes.read(ev.request.addr&~64'd7);
        success=0;
        if(h<2)success=ledger.reserved[h]&&ledger.address[h]==ev.request.addr&&ledger.size[h]==ev.request.size;
        problem=ledger.observe(ev);
        require(problem=="",problem);
        if(h<2&&!ev.request.instruction)begin
          if(ev.request.kind==MEM_READ&&ev.request.addr>=ROOT_TABLE&&ev.request.addr<RECORD)ptw_requests++;
          else begin
            require(!ticket[h].valid,"memory operation retires before next same-hart operation");
            ticket[h].valid=1;ticket[h].serial=ev.serial;ticket[h].address=ev.request.addr;
            ticket[h].value=expected_old;ticket[h].sc_success=success;
          end
        end
      end
      for(int h=0;h<2;h++)begin
        if(dut.reservation_clear[h]||hart_reset[h])ledger.reserved[h]=0;
        if(retire[h].valid)begin
          string mismatch;
          if(retire[h].mem_valid)begin
            require(ticket[h].valid&&ticket[h].address==retire[h].mem_addr,"retired memory owns serialized transaction");
            require(!have_memory_retirement||ticket[h].serial>last_memory_retirement,"SC fabric memory-retirement order");
            last_memory_retirement=ticket[h].serial;have_memory_retirement=1;
            reference_model[h].bus_result_valid=1;reference_model[h].bus_result=ticket[h].value;
            reference_model[h].bus_sc_success=ticket[h].sc_success;
            ticket[h].valid=0;memory_events++;
          end
          mismatch=reference_model[h].check(retire[h]);
          require(mismatch=="",$sformatf("hart=%0d %s",h,mismatch));
          events++;hart_events[h]++;modes[h][retire[h].privilege]=1;
          if(retire[h].trap)begin
            if(retire[h].interrupt_taken)begin
              interrupts++;require((restart_phase||h==1)&&retire[h].cause==64'h8000000000000003,"expected machine software IPI");
            end else begin
              user_ecalls++;require(retire[h].privilege==PRIV_U&&retire[h].cause==8,"expected delegated user ECALL");
            end
          end
          if(retire[h].insn==32'h12000073)sfences++;
          if(retire[h].insn==32'h0000100f)ifences++;
        end
        for(int n=0;n<CACHE_LINES;n++)begin
          string problem;
          problem=ledger.check_entry(cache_state[h][n]);require(problem=="",problem);
          for(int m=0;m<CACHE_LINES;m++)begin
            problem=ledger.check_pair(cache_state[h][n],cache_state[1-h][m]);require(problem=="",problem);
          end
        end
      end
      if(!finished&&halted==2'b11&&coherent_bytes.read(RECORD+24)==1&&coherent_bytes.read(RECORD+32)==1)finished=1;
    end
  end
  // Reset only an explicitly quiesced hart. The peer, fabric, L2 and backing
  // memory remain live; their independent ledgers are deliberately retained.
  task automatic restart_one_hart(input int h);
    int peer,watchdog,dirty_before,retired_before,peer_before,interrupts_before;
    logic [63:0] preserved_counter,prior_l2_accesses,marker_address,marker_before,preserved_marker;
    bit peer_read_marker;
    peer=1-h;dirty_before=0;
    marker_address=RECORD+24+64'(8*h);marker_before=coherent_bytes.read(marker_address);
    require(halted[h]&&!ticket[h].valid,"restart begins at a drained WFI boundary");
    // The actual interrupt return resumes a store/WFI loop. Its marker store
    // follows the post-SFENCE fetch walk and leaves a dirty reset target.
    interrupts_before=int'(interrupts);watchdog=0;
    @(negedge clk);irq[h][3]=1;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<100000,"target prepares dirty state before quiesce");
    end while(int'(interrupts)==interrupts_before);
    @(negedge clk);irq[h][3]=0;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<100000,"target finishes its dirty-state preparation handler");
    end while(!(halted[h]&&!ticket[h].valid));
    for(int n=0;n<CACHE_LINES;n++)if(cache_state[h][n].state==MSI_M)dirty_before++;
    require(dirty_before>0,$sformatf("directed hart %0d reset begins with a real dirty owner",h));
    preserved_marker=coherent_bytes.read(marker_address);
    require(preserved_marker==marker_before+1,"dirty reset target has a newly changed marker value");
    preserved_counter=coherent_bytes.read(RECORD);prior_l2_accesses=l2_hits+l2_misses;
    retired_before=int'(hart_events[h]);peer_before=int'(hart_events[peer]);
    @(negedge clk);quiesce[h]=1;watchdog=0;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<100000,"hart quiesce makes progress");
    end while(!quiesce_done[h]&&!quiesce_error[h]);
    require(quiesce_done[h]&&!quiesce_error[h],"dirty quiesce completes successfully");
    for(int n=0;n<CACHE_LINES;n++)require(cache_state[h][n].state==MSI_I,"quiesce releases every private owner");
    dirty_quiesces++;
    @(negedge clk);hart_reset[h]=1;reference_model[h].reset(BASE,64'(h));ledger.reserved[h]=0;
    repeat(reset_duration)begin @(negedge clk);require(hart_reset[h]&&quiesce[h],"reset held behind quiesce barrier");end
    // Wake the peer with a legal machine software interrupt while the selected
    // hart remains reset. Its real trap handler runs on the still-live fabric.
    interrupts_before=int'(interrupts);irq[peer][3]=1;watchdog=0;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<100000,"peer progresses while the other hart remains reset");
    end while(int'(interrupts)==interrupts_before);
    @(negedge clk);irq[peer][3]=0;
    peer_read_marker=0;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<100000,"peer reads preserved dirty bytes while the target remains reset");
      if(retire[peer].valid&&!retire[peer].trap&&retire[peer].mem_valid&&
         !retire[peer].mem_write&&retire[peer].mem_addr==marker_address)begin
        require(retire[peer].rd_data==preserved_marker,"peer observes the target's newest dirty value after quiesce/reset");
        peer_read_marker=1;
      end
    end while(!peer_read_marker);
    require(hart_events[peer]>32'(peer_before),"peer retired a checked load during single-hart reset");peer_progress++;
    require(coherent_bytes.read(RECORD)==preserved_counter,"hart reset preserves coherent shared bytes");
    require(l2_hits+l2_misses>=prior_l2_accesses,"hart reset does not reset shared L2 state");
    require(csr_state[h].privilege==PRIV_M&&csr_state[h].minstret==0,"reset clears only the selected hart architectural epoch");
    // Keep readmission blocked until the hart reset has actually ended.
    @(negedge clk);hart_reset[h]=0;
    @(negedge clk);quiesce[h]=0;watchdog=0;
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<150000,"restarted hart completes its real boot and shared program");
    end while(!(halted[h]&&hart_events[h]>32'(retired_before+50)&&!ticket[h].valid));
    require(coherent_bytes.read(RECORD)==preserved_counter+64'(iterations),"restarted hart contributes exactly its atomic iterations");
    warm_resets++;
    // Let the surviving peer return to its quiescent software boundary before
    // choosing it as the next reset target.
    do begin @(posedge clk);#2;watchdog++;
      require(watchdog<150000,"peer completes its interrupt handler");
    end while(!(halted[peer]&&!ticket[peer].valid));
  endtask

  initial begin
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    void'($value$plusargs("ITERATIONS=%d",iterations));
    irq=0;hart_reset=0;quiesce=0;checks=0;events=0;memory_events=0;interrupts=0;user_ecalls=0;
    sfences=0;ifences=0;ptw_requests=0;external_requests=0;have_memory_retirement=0;last_memory_retirement=0;finished=0;
    physical=new();architecture=new();coherent_bytes=new();
    load_reset_image(physical);load_reset_image(architecture);load_reset_image(coherent_bytes);
    ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin
      reference_model[h]=new(architecture);reference_model[h].reset(BASE,64'(h));
      hart_events[h]=0;modes[h]=0;ticket[h]='0;
    end
    repeat(4)@(negedge clk);rst_n=1;
    wait(finished);@(negedge clk);
    require(coherent_bytes.read(RECORD)==64'(2*iterations),"both harts atomically updated shared counter");
    require(coherent_bytes.read(OLD_DATA+64'h110)==7&&coherent_bytes.read(OLD_DATA+64'h118)==11,"hart1 observed old code and mapping");
    require(coherent_bytes.read(NEW_DATA+64'h100)==9&&coherent_bytes.read(NEW_DATA+64'h108)==99,"hart0 observed updated code and mapping");
    require(coherent_bytes.read(NEW_DATA+64'h110)==9&&coherent_bytes.read(NEW_DATA+64'h118)==99,"hart1 observed acknowledged remote updates");
    require(modes[0]==4'b1011&&modes[1]==4'b1011,"both harts executed M/S/U instructions");
    require(interrupts==1&&user_ecalls==3&&sfences>=2&&ifences>=2,"IPI and synchronization milestones");
    require(ptw_requests>0&&ledger.atomics==2*iterations&&ledger.interventions>0,"translation and coherent atomics exercised");
    require(!ticket[0].valid&&!ticket[1].valid,"all memory retirements accounted for");
    restart_phase=1;
    for(int duration=0;duration<2;duration++)for(int owner=0;owner<2;owner++)begin
      reset_duration=duration==0?1:7;restart_one_hart(owner);
      $display("B3_CELL group=warm key=%0d/%0d",owner,duration);
    end
    require(warm_resets==4&&dirty_quiesces==4&&peer_progress==4,"both dirty-owner reset/restart directions executed");
    require(coherent_bytes.read(RECORD)==64'(6*iterations),"cold boot and both warm restarts preserve cumulative atomic work");
    $display("CPU06_CORE_PASS programs=3 events=%0d hart0=%0d hart1=%0d checks=%0d memory_events=%0d coherence_events=%0d atomics=%0d interventions=%0d invalidations=%0d interrupts=%0d user_ecalls=%0d sfences=%0d ifences=%0d ptw_requests=%0d external_requests=%0d cycles=%0d warm_resets=%0d dirty_quiesces=%0d peer_progress=%0d",events,hart_events[0],hart_events[1],checks,memory_events,ledger.checked,ledger.atomics,ledger.interventions,ledger.invalidations,interrupts,user_ecalls,sfences,ifences,ptw_requests,external_requests,cycles,warm_resets,dirty_quiesces,peer_progress);
    $display("B3_PASS cells=4 checks=%0d",checks);$finish;
  end
endmodule
