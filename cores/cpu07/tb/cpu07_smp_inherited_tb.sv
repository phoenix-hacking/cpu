`timescale 1ns/1ps
module cpu07_smp_inherited_tb;
  localparam int STAGE=7;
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
  logic [1:0] quiesce,quiesce_done,quiesce_error,halted,msip;
  logic mem_req_valid,mem_req_ready,mem_rsp_valid,mem_rsp_ready;
  mem_req_t mem_req,pending_request;
  mem_rsp_t mem_rsp;
  retire_t retire0[2],retire1[2];csr_state_t csr_state[2];
  logic[1:0] reservation_clear;
  coherence_event_t ev;
  cache_entry_t cache_state[2][CACHE_LINES];
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  logic unused_dma_req_ready,unused_dma_rsp_valid;
  mem_rsp_t unused_dma_rsp;
  rv64_memory physical,architecture,coherent_bytes;
  rv64_model reference_model[2];coherent_model ledger;
  typedef struct packed {logic valid;logic [63:0] serial,address,value;logic sc_success;} memory_ticket_t;
  memory_ticket_t ticket[2];
  // The fabric ledger checks global memory order at acceptance. Different harts
  // may retire their already serialized operation on different later cycles.
  // Each hart must still retire its own memory owners in that accepted order.
  logic [63:0] last_memory_retirement[2];
  bit have_memory_retirement[2];
  bit pending;
  int unsigned delay_count,seed=1,max_delay=7,iterations=16;
  int unsigned cycles,checks,events,hart_events[2],memory_events,interrupts,user_ecalls;
  int unsigned sfences,ifences,ptw_requests,external_requests;
  logic [3:0] modes[2];
  bit finished;
  logic [1:0] dual_cfg=2'b11,predict_cfg=2'b11,gshare_cfg=2'b11;
  cpu07_soc #(.RESET_PC0(BASE),.RESET_PC1(BASE),.L1_LINES(CACHE_LINES),.L2_LINES(64)) dut(
    .clk_i(clk),.rst_ni(rst_n),.dual_issue_enable_i(dual_cfg),.prediction_enable_i(predict_cfg),.gshare_i(gshare_cfg),
    .irq_i(irq),.time_i(time_value),.quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
    .dma_req_valid_i(1'b0),.dma_req_ready_o(unused_dma_req_ready),.dma_req_i('0),
    .dma_rsp_valid_o(unused_dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
    .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
    .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
    .retire0_o(retire0),.retire1_o(retire1),.csr_state_o(csr_state),.halted_o(halted),
    .coherence_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks),
    .debug_o());
  // Monitor delivered interrupt/reservation pins; expected coherent data and
  // architectural values still come exclusively from independent models.
  assign msip=dut.msip;
  assign reservation_clear=dut.reservation_clear;
  assign time_value=64'(cycles);
  always @(negedge clk) mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&
    (max_delay==0||cycles%7!=2);
  task automatic require(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU07_SMP_INHERITED_CHECK %s",why);
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;end
    else begin
      cycles++;
      if(cycles>500000)$fatal(1,"CPU07_SMP_INHERITED_WATCHDOG events=%0d pc0=%h pc1=%h",events,reference_model[0].pc,reference_model[1].pc);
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
        pins=irq[h];pins[3]|=msip[h];reference_model[h].tick(time_value,pins);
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
        if(reservation_clear[h])ledger.reserved[h]=0;
        for(int lane=0;lane<2;lane++)begin
          retire_t retired;
          retired=lane==0?retire0[h]:retire1[h];
        if(retired.valid)begin
          string mismatch;
          if(retired.mem_valid)begin
            require(ticket[h].valid&&ticket[h].address==retired.mem_addr,"retired memory owns serialized transaction");
            require(!have_memory_retirement[h]||ticket[h].serial>last_memory_retirement[h],"per-hart serialized memory-retirement order");
            last_memory_retirement[h]=ticket[h].serial;have_memory_retirement[h]=1;
            reference_model[h].bus_result_valid=1;reference_model[h].bus_result=ticket[h].value;
            reference_model[h].bus_sc_success=ticket[h].sc_success;
            ticket[h].valid=0;memory_events++;
          end
          mismatch=reference_model[h].check(retired);
          require(mismatch=="",$sformatf("hart=%0d %s",h,mismatch));
          events++;hart_events[h]++;modes[h][retired.privilege]=1;
          if(retired.trap)begin
            if(retired.interrupt_taken)begin
              interrupts++;require(h==1&&retired.cause==64'h8000000000000003,"expected machine software IPI");
            end else begin
              user_ecalls++;require(retired.privilege==PRIV_U&&retired.cause==8,"expected delegated user ECALL");
            end
          end
          if(retired.insn==32'h12000073)sfences++;
          if(retired.insn==32'h0000100f)ifences++;
        end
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
  initial begin
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    void'($value$plusargs("ITERATIONS=%d",iterations));
    void'($value$plusargs("DUAL=%d",dual_cfg));void'($value$plusargs("PREDICT=%d",predict_cfg));
    void'($value$plusargs("GSHARE=%d",gshare_cfg));
    irq=0;quiesce=0;checks=0;events=0;memory_events=0;interrupts=0;user_ecalls=0;
    sfences=0;ifences=0;ptw_requests=0;external_requests=0;finished=0;
    physical=new();architecture=new();coherent_bytes=new();
    load_image(physical,int'(iterations));load_image(architecture,int'(iterations));load_image(coherent_bytes,int'(iterations));
    ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin
      reference_model[h]=new(architecture);reference_model[h].reset(BASE,64'(h));
      hart_events[h]=0;modes[h]=0;ticket[h]='0;have_memory_retirement[h]=0;last_memory_retirement[h]=0;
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
    $display("CPU07_SMP_INHERITED_PASS stage=%0d programs=1 events=%0d hart0=%0d hart1=%0d checks=%0d memory_events=%0d coherence_events=%0d atomics=%0d interventions=%0d invalidations=%0d interrupts=%0d user_ecalls=%0d sfences=%0d ifences=%0d ptw_requests=%0d external_requests=%0d cycles=%0d dual=%0d prediction=%0d gshare=%0d",STAGE,events,hart_events[0],hart_events[1],checks,memory_events,ledger.checked,ledger.atomics,ledger.interventions,ledger.invalidations,interrupts,user_ecalls,sfences,ifences,ptw_requests,external_requests,cycles,dual_cfg,predict_cfg,gshare_cfg);
    $finish;
  end
endmodule
