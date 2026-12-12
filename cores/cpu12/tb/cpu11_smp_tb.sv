`timescale 1ns/1ps
module cpu11_smp_tb #(parameter int STAGE=11,WIDTH=2,ENTRIES=8,parameter bit EXTERNAL_FINISH=0);
  import cpu05_pkg::*;
  import cpu05_ref_pkg::*;
  import cpu06_pkg::*;
  import cpu06_ref_pkg::*;
  import cpu06_program_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu11_smp_ref_pkg::*;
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
  retire_t retired_values[2][WIDTH];logic[63:0] retired_tokens[2][WIDTH];csr_state_t csr_state[2];
  logic[1:0] reservation_clear;
  coherence_event_t ev;
  cache_entry_t cache_state[2][CACHE_LINES];
  logic [63:0] l2_hits,l2_misses,l2_writebacks;
  logic unused_dma_req_ready,unused_dma_rsp_valid;
  mem_rsp_t unused_dma_rsp;
  rv64_memory physical,architecture,coherent_bytes;
  rv64_model reference_model[2];coherent_model ledger;
  smp_owners owners[2];
  allocation_t allocated[2][WIDTH],allocation_snapshot[2][WIDTH];
  issue_t issued[2][FU_COUNT];result_t completed[2][FU_COUNT],memory_result[2];
  logic[FU_COUNT-1:0] issue_ready[2],result_ready[2];
  logic[1:0] memory_ready,memory_issued,recover_valid,recover_inclusive;
  logic[63:0] memory_token[2],recover_token[2],recover_pc[2];
  logic[1:0] recover_snapshot,inclusive_snapshot;logic[63:0] cutoff_snapshot[2];
  memory_event_t memory_launch[2],memory_completion[2],memory_replay[2],memory_translation[2];
  memory_policy_t memory_policy[2];
  logic[1:0] cache_offer_valid;data_req_t cache_offer[2];
  bit pending;
  int unsigned delay_count,seed=1,max_delay=7,iterations=16,policy_number=2;
  int unsigned cycles,checks,events,hart_events[2],memory_events,interrupts,user_ecalls;
  int unsigned sfences,ifences,ptw_requests,external_requests;
  logic[3:0] modes[2];
  bit finished;
  if(STAGE==11)begin: stage_11
    cpu11_smp #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.L1_LINES(CACHE_LINES),.L2_LINES(64)) dut(
      .clk_i(clk),.rst_ni(rst_n),.prediction_enable_i(2'b11),.gshare_i(2'b11),.commit_ready_i(2'b11),.memory_policy_i(memory_policy),
      .irq_i(irq),.time_i(time_value),.hart_reset_i(hart_reset),
      .quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
      .dma_req_valid_i(1'b0),.dma_req_ready_o(unused_dma_req_ready),.dma_req_i('0),
      .dma_rsp_valid_o(unused_dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
      .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
      .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
      .retire_o(retired_values),.retire_token_o(retired_tokens),.csr_state_o(csr_state),.halted_o(halted),.msip_o(msip),.reservation_clear_o(reservation_clear),
      .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks),
      .debug_o(),.allocation_o(allocated),.issue_o(issued),.issue_ready_o(issue_ready),.result_o(completed),.result_ready_o(result_ready),.live_o(),
      .memory_result_o(memory_result),.memory_result_ready_o(memory_ready),.memory_issue_o(memory_issued),.memory_token_o(memory_token),
      .memory_event_o(memory_launch),.memory_completion_o(memory_completion),.memory_replay_o(memory_replay),.memory_translation_o(memory_translation),.memory_debug_o(),
      .recover_valid_o(recover_valid),.recover_pc_o(recover_pc),.recover_token_o(recover_token),.recover_inclusive_o(recover_inclusive),
      .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o()    );
`ifndef CPU12_SMP_BENCH
    for(genvar h=0;h<2;h++)begin: cache_offer_taps
      assign cache_offer_valid[h]=dut.harts[h].cpu.data_valid;
      assign cache_offer[h]=dut.harts[h].cpu.data_req;
    end
`endif
  end
  if(STAGE==12)begin: stage_12
    cpu12_smp #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(ENTRIES),.L1_LINES(CACHE_LINES),.L2_LINES(64)) dut(
      .clk_i(clk),.rst_ni(rst_n),.prediction_enable_i(2'b11),.gshare_i(2'b11),.commit_ready_i(2'b11),.memory_policy_i(memory_policy),
      .irq_i(irq),.time_i(time_value),.hart_reset_i(hart_reset),
      .quiesce_i(quiesce),.quiesce_done_o(quiesce_done),.quiesce_error_o(quiesce_error),
      .dma_req_valid_i(1'b0),.dma_req_ready_o(unused_dma_req_ready),.dma_req_i('0),
      .dma_rsp_valid_o(unused_dma_rsp_valid),.dma_rsp_ready_i(1'b1),.dma_rsp_o(unused_dma_rsp),
      .mem_req_valid_o(mem_req_valid),.mem_req_ready_i(mem_req_ready),.mem_req_o(mem_req),
      .mem_rsp_valid_i(mem_rsp_valid),.mem_rsp_ready_o(mem_rsp_ready),.mem_rsp_i(mem_rsp),
      .retire_o(retired_values),.retire_token_o(retired_tokens),.csr_state_o(csr_state),.halted_o(halted),.msip_o(msip),.reservation_clear_o(reservation_clear),
      .event_o(ev),.cache_o(cache_state),.l2_hits_o(l2_hits),.l2_misses_o(l2_misses),.l2_writebacks_o(l2_writebacks),
      .debug_o(),.allocation_o(allocated),.issue_o(issued),.issue_ready_o(issue_ready),.result_o(completed),.result_ready_o(result_ready),.live_o(),
      .memory_result_o(memory_result),.memory_result_ready_o(memory_ready),.memory_issue_o(memory_issued),.memory_token_o(memory_token),
      .memory_event_o(memory_launch),.memory_completion_o(memory_completion),.memory_replay_o(memory_replay),.memory_translation_o(memory_translation),.memory_debug_o(),
      .recover_valid_o(recover_valid),.recover_pc_o(recover_pc),.recover_token_o(recover_token),.recover_inclusive_o(recover_inclusive),
      .predictor_debug_o(),.fetches_o(),.dispatch_pairs_o(),.fetch_discards_o(),.service_requests_o(),.context_flushes_o(),.frontend_debug_o(),.front_event_o()    );
`ifdef CPU12_SMP_BENCH
    for(genvar h=0;h<2;h++)begin: cache_offer_taps
      assign cache_offer_valid[h]=dut.harts[h].cpu.data_valid;
      assign cache_offer[h]=dut.harts[h].cpu.data_req;
    end
`endif
  end
  assign time_value=64'(cycles);
  always @(negedge clk)mem_req_ready=rst_n&&!pending&&!mem_rsp_valid&&(max_delay==0||cycles%7!=2);
  task automatic require(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU11_SMP_CHECK %s",why);
  endtask
  task automatic authorize(input int h,input coherence_event_t e,input bit[63:0] old_value,input bit success);
    rv64_model preview;retire_t expected;bit[31:0] i;bit legal;mem_kind_t kind;bit[7:0] mask;bit[63:0] operand_value;
    preview=new reference_model[h];preview.memory=new();foreach(coherent_bytes.bytes[a])preview.memory.bytes[a]=coherent_bytes.bytes[a];
    preview.bus_result_valid=1;preview.bus_result=old_value;preview.bus_sc_success=success;
    expected=preview.step('0);require(!expected.trap&&expected.mem_valid&&expected.mem_addr==e.request.addr,"serialized side effect is the independent next instruction");
    i=expected.length==2?expand64(expected.insn[15:0],legal):expected.insn;
    kind=MEM_WRITE;operand_value=expected.mem_wdata;mask=expected.mem_mask;
    if(i[6:0]==7'h2f)begin
      kind=i[31:27]==2?MEM_LR:(i[31:27]==3?MEM_SC:MEM_AMO);
      operand_value=reference_model[h].x[i[24:20]]<<(int'(e.request.addr[2:0])*8);
      mask=8'(((1<<(1<<int'(i[13:12])))-1)<<int'(e.request.addr[2:0]));if(kind==MEM_LR)mask=0;
      require(e.request.amo==i[31:27],"serialized atomic opcode");
    end
    require(e.request.kind==kind&&e.request.size=={1'b0,i[13:12]}&&e.request.wstrb==mask,"serialized memory command width and byte mask");
    require(kind==MEM_LR||((e.request.wdata^operand_value)&preview.mask64(mask))==0,"serialized store operand bytes");
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin cycles=0;pending=0;mem_rsp_valid<=0;mem_rsp<='0;end
    else begin
      cycles++;
      if(cycles>700000)$fatal(1,"CPU11_SMP_WATCHDOG events=%0d pc0=%h pc1=%h",events,reference_model[0].pc,reference_model[1].pc);
      if(mem_rsp_valid&&mem_rsp_ready)mem_rsp_valid<=0;
      if(mem_req_valid&&mem_req_ready)begin
        pending_request=mem_req;pending=1;delay_count=max_delay==0?0:(cycles*7+seed)%(max_delay+1);external_requests++;
      end else if(pending&&!mem_rsp_valid)begin
        if(delay_count!=0)delay_count--;
        else begin
          mem_rsp<='0;mem_rsp.id<=pending_request.id;mem_rsp.error<=pending_request.addr<BASE||pending_request.addr>=BASE+64'h10000;
          mem_rsp.rdata<=physical.read(pending_request.addr&~64'd7);
          if(pending_request.kind==MEM_WRITE&&pending_request.addr>=BASE&&pending_request.addr<BASE+64'h10000)
            physical.masked_write(pending_request.addr,pending_request.wdata,pending_request.wstrb);
          mem_rsp_valid<=1;pending=0;
        end
      end
      for(int h=0;h<2;h++)begin
        bit[11:0] pins;int results;
        pins=irq[h];pins[3]|=msip[h];reference_model[h].tick(time_value,pins);
        for(int l=0;l<WIDTH;l++)allocation_snapshot[h][l]=allocated[h][l];
        recover_snapshot[h]=recover_valid[h];inclusive_snapshot[h]=recover_inclusive[h];cutoff_snapshot[h]=recover_token[h];
        results=0;
        for(int p=0;p<FU_COUNT;p++)if(completed[h][p].valid&&result_ready[h][p])begin owners[h].result(completed[h][p]);results++;end
        if(memory_result[h].valid&&memory_ready[h])begin owners[h].result(memory_result[h]);results++;end
        require(results<=1,"one common completion acceptance");
        for(int p=0;p<FU_COUNT;p++)if(issued[h][p].valid&&issue_ready[h][p])owners[h].issue(issued[h][p]);
        if(memory_issued[h])owners[h].memory_issue(memory_token[h]);
        owners[h].translation(memory_translation[h],coherent_bytes);
        owners[h].launch(memory_launch[h],coherent_bytes,ledger.next_serial);
        owners[h].replay(memory_replay[h]);
      end
      #1;
      // Capture a newly registered cache offer before retiring this edge's
      // older stores. Its providers were selected from that still-live prefix.
      // A held offer keeps this snapshot even after an older store retires.
      for(int h=0;h<2;h++)owners[h].offer(cache_offer_valid[h],cache_offer[h]);
      // A retirement on the serialization edge precedes that newly observed
      // remote write. Future retirements must see its invalidation/replay.
      for(int h=0;h<2;h++)begin
        for(int lane=0;lane<WIDTH;lane++)if(retired_values[h][lane].valid)begin
          retire_t retired;string mismatch;
          retired=retired_values[h][lane];mismatch=owners[h].retire(retired,retired_tokens[h][lane]);
          require(mismatch=="",$sformatf("hart=%0d %s",h,mismatch));
          if(retired.mem_valid)memory_events++;
          events++;hart_events[h]++;modes[h][retired.privilege]=1;
          if(retired.trap)begin
            if(retired.interrupt_taken)begin interrupts++;require(h==1&&retired.cause==64'h8000000000000003,"expected machine software IPI");end
            else begin user_ecalls++;require(retired.privilege==PRIV_U&&retired.cause==8,"expected delegated user ECALL");end
          end
          if(retired.insn==32'h12000073)sfences++;if(retired.insn==32'h0000100f)ifences++;
        end
        if(recover_snapshot[h])owners[h].recover(cutoff_snapshot[h],inclusive_snapshot[h]);
        for(int lane=0;lane<WIDTH;lane++)owners[h].allocate(allocation_snapshot[h][lane]);
      end
      if(ev.valid)begin
        string problem;bit[63:0] expected_old;bit success,writing;int h;
        h=int'(ev.master);expected_old=coherent_bytes.read(ev.request.addr&~64'd7);success=0;
        if(h<2)success=ledger.reserved[h]&&ledger.address[h]==ev.request.addr&&ledger.size[h]==ev.request.size;
        if(h<2&&ev.request.kind!=MEM_READ)authorize(h,ev,expected_old,success);
        if(h<2&&(ev.request.kind inside {MEM_LR,MEM_SC,MEM_AMO}))owners[h].atomic(expected_old,success,ev.serial);
        problem=ledger.observe(ev);require(problem=="",problem);
        writing=!ev.response.error&&(ev.request.kind inside {MEM_WRITE,MEM_AMO}||(ev.request.kind==MEM_SC&&success));
        if(writing)for(int other=0;other<2;other++)if(other!=h)owners[other].remote_write(ev.request.addr);
        if(h<2&&!ev.request.instruction&&ev.request.kind==MEM_READ&&ev.request.addr>=ROOT_TABLE&&ev.request.addr<RECORD)ptw_requests++;
      end
      for(int h=0;h<2;h++)begin
        if(reservation_clear[h])ledger.reserved[h]=0;
        for(int n=0;n<CACHE_LINES;n++)begin
          string problem;problem=ledger.check_entry(cache_state[h][n]);require(problem=="",problem);
          for(int m=0;m<CACHE_LINES;m++)begin problem=ledger.check_pair(cache_state[h][n],cache_state[1-h][m]);require(problem=="",problem);end
        end
      end
      if(!finished&&halted==2'b11&&coherent_bytes.read(RECORD+24)==1&&coherent_bytes.read(RECORD+32)==1)finished=1;
    end
  end
  initial begin
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    if($test$plusargs("NO_STALLS"))max_delay=0;
    void'($value$plusargs("ITERATIONS=%d",iterations));
    void'($value$plusargs("POLICY=%d",policy_number));
    require(policy_number<3,"supported memory policy");
    memory_policy[0]=memory_policy_t'(policy_number);memory_policy[1]=memory_policy_t'(policy_number);
    irq=0;hart_reset=0;quiesce=0;checks=0;events=0;memory_events=0;interrupts=0;user_ecalls=0;
    sfences=0;ifences=0;ptw_requests=0;external_requests=0;finished=0;
    physical=new();architecture=new();coherent_bytes=new();
    load_image(physical,int'(iterations));load_image(architecture,int'(iterations));load_image(coherent_bytes,int'(iterations));
    ledger=new(coherent_bytes);
    for(int h=0;h<2;h++)begin
      reference_model[h]=new(architecture);reference_model[h].reset(BASE,64'(h));
      owners[h]=new(reference_model[h]);hart_events[h]=0;modes[h]=0;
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
    require(owners[0].first()==0&&owners[1].first()==0,"all architectural owners retired or were recovered");
    $display("CPU11_SMP_PASS stage=%0d programs=1 events=%0d hart0=%0d hart1=%0d checks=%0d memory_events=%0d coherence_events=%0d atomics=%0d interventions=%0d invalidations=%0d interrupts=%0d user_ecalls=%0d sfences=%0d ifences=%0d ptw_requests=%0d external_requests=%0d cycles=%0d owner_checks=%0d load_checks=%0d forwarded_bytes=%0d replays=%0d offers=%0d held_replays=%0d policy=%0d",STAGE,events,hart_events[0],hart_events[1],checks,memory_events,ledger.checked,ledger.atomics,ledger.interventions,ledger.invalidations,interrupts,user_ecalls,sfences,ifences,ptw_requests,external_requests,cycles,owners[0].checks+owners[1].checks,owners[0].loads+owners[1].loads,owners[0].forwards+owners[1].forwards,owners[0].replays+owners[1].replays,owners[0].offers+owners[1].offers,owners[0].held_replays+owners[1].held_replays,policy_number);
    if(!EXTERNAL_FINISH)$finish;
  end
endmodule
