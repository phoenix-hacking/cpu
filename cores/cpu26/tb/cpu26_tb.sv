`timescale 1ns/1ps
// Service and transport scoreboard. The full processor test instantiates
// this same controller through cpu26_core.
module cpu26_tb;
  import cpu26_pkg::*;
  bit clk,rst_n,warm,valid,take,clear;
  always #5 clk=~clk;
  logic ready,rv,boot,halted,allowed,locked,busy,done,fail,testing,pending;
  debug_req_t debug_port;
  injection_t plan;
  request_t req;
  response_t rsp;
  logic [63:0] log_word,debug_data;
  logic [3:0] irq;
  bit [1:0] reader,domain_id,retry_limit;
  bit [7:0] device,damage,period;
  logic [31:0] scans,repairs,drops,injected;
  int cycle,admitted,completed,cancelled,ticket;
  bit live;
  id_t outstanding;
  localparam logic [63:0] SECRET=64'h0123456789abcdef;
  cpu26_ras_ctrl dut(.clk,.rst_n,.warm_i(warm),.debug_i(debug_port),.injection_i(plan),
    .boot_o(boot),.halt_o(halted),.allowed_o(allowed),.locked_o(locked),.test_o(testing),
    .busy_o(busy),.done_o(done),.fail_o(fail),.debug_data_o(debug_data),
    .valid_i(valid),.ready_o(ready),.req_i(req),.principal_i(domain_id),.assigned_device_i(device),
    .link_xor_i(damage),.retry_limit_i(retry_limit),.valid_o(rv),.ready_i(take),.rsp_o(rsp),
    .reader_i(reader),.clear_i(clear),.log_o(log_word),.irq_o(irq),.period_i(period),
    .pending_o(pending),.scans_o(scans),.repairs_o(repairs),.drops_o(drops),.injection_cycle_o(injected));
  always @(posedge clk) begin
    cycle++;
    if(!rst_n || warm) begin
      if(live) cancelled++;
      live=0;
    end else begin
      if(valid && ready) begin
        if(live) $fatal(1,"DOUBLE_ADMISSION");
        admitted++;live=1;outstanding=req.id;
      end
      if(rv) begin
        if(!live || rsp.id!==outstanding) $fatal(1,"UNKNOWN_RESPONSE");
        if(take) begin completed++;live=0;end
      end
    end
    if(cycle>200000) $fatal(1,"WATCHDOG");
  end
  task automatic step;@(negedge clk);endtask
  task automatic cold;
    debug_port='0;req='0;plan='0;warm=0;rst_n=0;period=0;domain_id=0;device=8'hda;
    valid=0;clear=0;reader=0;take=0;retry_limit=3;damage=0;
    step();rst_n=1;
  endtask
  task automatic release_boot;
    debug_port.verified=1;step();debug_port.verified=0;
    if(!boot) $fatal(1,"BOOT");
  endtask
  task automatic command(debug_t op,bit expect_grant);
    debug_port.start=1;debug_port.op=op;#1;
    if(allowed!=expect_grant || (!expect_grant && debug_data!=0)) $fatal(1,"DEBUG_POLICY op=%d",op);
    step();debug_port.start=0;
  endtask
  task automatic inject(bit [3:0] addr,bit [71:0] bits,bit stuck);
    debug_port.auth=1;debug_port.test_enable=1;debug_port.principal=0;debug_port.target=0;
    plan='{1'b1,stuck,addr,bits,16'b0};command(INJECT,1);plan.arm=0;
    step();if(injected==0) $fatal(1,"NO_INJECTION");
  endtask
  task automatic send_req(op_t kind,bit [1:0] d,bit [63:0] data,bit [1:0] addr);
    ticket++;req.id='{d,7'(ticket),8'(ticket>>3),device,16'(ticket)};
    req.op=kind;req.addr=addr;req.mask='1;req.data=data;
    valid=1;#1;
    if(!ready) $fatal(1,"NOT_ADMITTED");
    step();valid=0;
  endtask
  task automatic complete(status_t expected,bit [63:0] data,int tries,int stalls);
    response_t held;
    while(!rv) step();
    if(rsp.status!=expected || rsp.data!==data || int'(rsp.retries)!=tries)
      $fatal(1,"SERVICE_RESULT expected=%d actual=%d retries=%d data=%h",expected,rsp.status,rsp.retries,rsp.data);
    held=rsp;
    repeat(stalls) begin
      step();if(!rv || rsp!==held || ready) $fatal(1,"NOT_HELD");
    end
    take=1;step();take=0;
  endtask
  task automatic debug_and_bist;
    bit [47:0] hits;
    int negatives;
    negatives=0;
    for(int state=0;state<6;state++) for(int op=0;op<8;op++) begin
      cold();
      if(state!=0) release_boot();
      debug_port.auth=state!=1;debug_port.test_enable=1;
      if(state==0) debug_port.auth=0;
      if(state==2) debug_port.target=1;
      if(state==3) begin debug_port.lock=1;step();debug_port.lock=0;end
      if(state==4) debug_port.lock=1;
      if(state==5) warm=1;
      debug_port.data=SECRET;
      command(debug_t'(op),0);
      if(halted || busy || dut.registers[0]!=0 || dut.storage.ram[0]!=0) $fatal(1,"DEBUG_EFFECT");
      hits[8*state+op]=1;
      negatives++;
    end
    cold();debug_port.auth=1;debug_port.test_enable=1;
    command(MBIST,1);
    repeat(64) step();
    if(fail || !done || busy) $fatal(1,"MBIST_CLEAN");
    release_boot();
    command(MBIST,0);command(REG_WRITE,0);
    command(HALT,1);if(!halted) $fatal(1,"HALT");
    debug_port.data=SECRET;command(REG_WRITE,1);
    debug_port.start=1;debug_port.op=REG_READ;#1;
    if(!allowed || debug_data!=SECRET) $fatal(1,"READ_REGISTER");
    debug_port.start=0;command(MEM_WRITE,1);
    debug_port.start=1;debug_port.op=MEM_READ;#1;
    if(!allowed || debug_data!=SECRET) $fatal(1,"READ_MEMORY");
    debug_port.start=0;command(RESUME,1);
    command(HALT,1);debug_port.auth=0;step();if(halted) $fatal(1,"REVOKE");
    cold();inject(9,1,1);command(MBIST,1);repeat(64) step();
    if(!done || !fail) $fatal(1,"MBIST_STUCK");
    debug_port.verified=1;step();if(boot) $fatal(1,"BAD_BOOT");
    $display("CROSS authorization %h",hits);
    $display("V009_PASS negatives=%0d clean_bist=64 stuck_detected=1",negatives);
  endtask
  task automatic dma;
    bit [479:0] hits;
    int n,recovered,contained,failed_link;
    n=0;recovered=0;contained=0;failed_link=0;
    for(int d=0;d<4;d++) for(int fault=0;fault<3;fault++)
      for(int limit=0;limit<4;limit++) for(int errors=0;errors<5;errors++)
        for(int stall=0;stall<2;stall++) begin
          int attempts;
          status_t expected;
          cold();release_boot();domain_id=2'(d);reader=domain_id;device=8'(d+20);
          send_req(STORE,domain_id,SECRET,1);complete(OK,0,0,0);
          if(fault!=0) inject({domain_id,2'd1},72'(fault==1 ? 1 : 3),0);
          retry_limit=2'(limit);send_req(DMA_READ,domain_id,0,1);
          damage=8'h01;repeat(errors) step();damage=0;
          attempts=errors>limit ? limit : errors;
          expected=errors>limit ? LINK : fault==2 ? POISON : fault==1 ? CORRECTED : OK;
          complete(expected,expected inside {LINK,POISON} ? 0 : SECRET,attempts,stall*7);
          if((expected!=OK)!=irq[d] || (expected!=OK &&
            (log_word[61:60]!=domain_id || log_word[59:44]!=16'(ticket) ||
             log_word[43:36]!=device || log_word[7:5]!=expected || log_word[15:8]!=1)))
            $fatal(1,"DMA_ATTRIBUTION");
          if(expected==LINK) failed_link++;
          else if(expected==POISON) contained++;
          else if(errors>0) recovered++;
          hits[(((d*3+fault)*4+limit)*5+errors)*2+stall]=1;
          n++;
        end
    cold();release_boot();
    send_req(DMA_WRITE,0,SECRET,2);damage=1;repeat(2) step();damage=0;complete(OK,0,2,2);
    send_req(DMA_READ,0,0,2);complete(OK,SECRET,0,0);
    device=1;req='0;req.id.device=2;req.op=DMA_READ;valid=1;step();valid=0;complete(REJECT,0,0,0);
    $display("CROSS delivery %h",hits);
    $display("V007_PASS cells=%0d retry_success=%0d poison=%0d link_fail=%0d dma_write=1 context_reject=1",
             n,recovered,contained,failed_link);
  endtask
  task automatic reports;
    bit [63:0] snapshot;
    cold();release_boot();reader=2;domain_id=2;
    inject(8,1,0);send_req(LOAD,2,0,0);complete(CORRECTED,0,0,0);
    snapshot=log_word;
    if(snapshot[3:0]!=1 || snapshot[7:5]!=CORRECTED) $fatal(1,"FIRST");
    inject(8,3,0);
    for(int i=2;i<=257;i++) begin
      send_req(LOAD,2,0,0);complete(POISON,0,0,i%3);
      if(log_word[63:16]!=snapshot[63:16] || log_word[7:5]!=CORRECTED ||
         log_word[15:8]!=8'(i>255 ? 255 : i) || log_word[2]!=(i>255) ||
         !log_word[1] || !log_word[3]) $fatal(1,"LOG_OVERFLOW");
    end
    $display("EDAC_SAMPLE %016h",log_word);
    reader=1;clear=1;step();if(log_word!=0 || irq!=4'b0100) $fatal(1,"OTHER_LOG");
    reader=2;clear=0;send_req(LOAD,2,0,0);step();clear=1;step();clear=0;
    complete(POISON,0,0,0);
    if(log_word[15:8]!=1 || log_word[7:5]!=POISON || log_word[3:0]!=9) $fatal(1,"CLEAR_WINS");
    $display("EDAC_SAMPLE %016h",log_word);
    clear=1;step();clear=0;if(irq!=0 || log_word!=0) $fatal(1,"W1C");
    $display("V008_PASS reports=258 saturation=255 overflow=256 simultaneous=1");
  endtask
  task automatic domains;
    bit [47:0] hits;
    logic [64:0] observations[2];
    int cells_seen;
    cells_seen=0;
    for(int writer=0;writer<4;writer++) for(int observer=0;observer<4;observer++)
      if(writer!=observer) for(int addr=0;addr<4;addr++) begin
        for(int run=0;run<2;run++) begin
          cold();release_boot();domain_id=2'(writer);reader=2'(observer);
          send_req(STORE,domain_id,run==0 ? SECRET : ~SECRET,2'(addr));complete(OK,0,0,0);
          inject({domain_id,2'(addr)},3,0);
          send_req(PROBE,domain_id,0,2'(addr));complete(POISON,0,0,0);
          domain_id=reader;send_req(LOAD,2'(writer),0,2'(addr));complete(REJECT,0,0,0);
          send_req(LOAD,domain_id,0,2'(addr));complete(OK,0,0,0);
          observations[run]={irq[reader],log_word};
        end
        if(observations[0]!=observations[1] || observations[1]!=0) $fatal(1,"DOMAIN");
        hits[(writer*3+observer-(observer>writer ? 1 : 0))*4+addr]=1;
        cells_seen++;
      end
    $display("CROSS observers %h",hits);
    $display("V010_PASS paired_cells=%0d",cells_seen);
  endtask
  // A domain ID can be reassigned to a different principal only after
  // zeroization. Exercise both an unconsumed response and an active retry.
  task automatic reuse;
    bit [31:0] hits;
    int count;
    count=0;
    for(int d=0;d<4;d++) for(int word=0;word<4;word++) for(int held=0;held<2;held++) begin
      for(int run=0;run<2;run++) begin
        cold();release_boot();domain_id=2'(d);reader=domain_id;
        send_req(STORE,domain_id,run!=0 ? SECRET : ~SECRET,2'(word));complete(OK,0,0,0);
        inject({domain_id,2'(word)},1,0);
        send_req(DMA_READ,domain_id,0,2'(word));
        if(held!=0) begin
          repeat(3) step();
          if(!rv || !irq[d] || rsp.data!=(run!=0 ? SECRET : ~SECRET)) $fatal(1,"REUSE_SETUP");
        end else begin
          damage=1;step();
          if(rv || irq[d]) $fatal(1,"REUSE_RETRY");
        end
        cold();release_boot();domain_id=2'(d);reader=domain_id;device=8'hfb;
        if(rv || |irq || |log_word || |rsp) $fatal(1,"REUSE_LEAK");
        send_req(DMA_READ,domain_id,0,2'(word));complete(OK,0,0,1);
      end
      hits[(d*4+word)*2+held]=1;
      count++;
    end
    $display("CROSS reuse %h",hits);
    $display("REUSE_PASS pairs=%0d",count);
  endtask

  task automatic full_log_reset;
    bit [13:0] hits;
    int count;
    count=0;
    for(int w=0;w<2;w++) for(int phase=0;phase<7;phase++) begin
      logic [63:0] snapshot;
      cold();release_boot();inject(3,3,0);
      repeat(256) begin send_req(LOAD,0,0,3);complete(POISON,0,0,0);end
      snapshot=log_word;
      if(snapshot[3:0]!=15 || snapshot[15:8]!=255) $fatal(1,"RESET_OVERFLOW_SETUP");
      if(phase<4) begin
        warm=1;step();warm=0;command(MBIST,1);repeat(16*phase+2) step();
        if(!busy) $fatal(1,"RESET_MARCH");
      end else if(phase==4) begin
        inject(0,1,0);period=1;step();
        if(!pending) $fatal(1,"RESET_FULL_SCRUB");
      end else if(phase==5) begin
        send_req(LOAD,0,0,3);repeat(2) step();
        if(!rv || rsp.status!=POISON) $fatal(1,"RESET_FULL_RSP");
      end else begin
        command(HALT,1);debug_port.lock=1;
      end
      warm=w[0];rst_n=w[0];step();rst_n=1;warm=0;period=0;debug_port.lock=0;
      if(rv || boot || busy || halted || pending || log_word!==(w!=0 ? snapshot : 0)
          || irq[0]!=w[0] || locked!=(phase==6 && w!=0)) $fatal(1,"RESET_FULL");
      release_boot();clear=1;step();clear=0;
      if(irq!=0 || log_word!=0) $fatal(1,"RESET_FULL_CLEAR");
      hits[7*w+phase]=1;
      count++;
    end
    $display("CROSS saturated %h",hits);
    $display("FULL_RESET_PASS cells=%0d",count);
  endtask
  task automatic resets;
    bit [19:0] hits;
    for(int w=0;w<2;w++) begin
      for(int phase=0;phase<4;phase++) begin
        cold();debug_port.auth=1;debug_port.test_enable=1;command(MBIST,1);
        repeat(16*phase+2) step();
        warm=w[0];rst_n=w[0];step();rst_n=1;warm=0;
        if(busy || done || boot || halted || rv) $fatal(1,"RESET_BIST");
        hits[10*w+phase]=1;
      end
      for(int delay=0;delay<4;delay++) begin
        cold();release_boot();inject(0,3,0);send_req(LOAD,0,0,0);repeat(delay) step();
        warm=w[0];rst_n=w[0];step();rst_n=1;warm=0;
        if(rv || boot || irq[0]!=(w!=0 && delay>=2)) $fatal(1,"RESET_REPORT");
        hits[10*w+4+delay]=1;
        release_boot();send_req(LOAD,0,0,0);complete(w==0 ? OK : POISON,0,0,0);
      end
      cold();release_boot();inject(0,1,0);period=1;step();
      if(!pending) $fatal(1,"RESET_SCRUB_SETUP");
      warm=w[0];rst_n=w[0];step();rst_n=1;warm=0;period=0;
      if(pending) $fatal(1,"RESET_SCRUB");
      hits[10*w+8]=1;
      release_boot();send_req(LOAD,0,0,0);complete(w==0 ? OK : CORRECTED,0,0,0);
      debug_port.lock=1;step();debug_port.lock=0;warm=w[0];rst_n=w[0];step();
      if(locked!=w[0]) $fatal(1,"RESET_LOCK");
      hits[10*w+9]=1;
    end
    $display("CROSS reset %h",hits);
    $display("V011_PASS reset_cells=%0d",$countones(hits));
  endtask
  initial begin
    debug_and_bist();dma();reports();domains();reuse();resets();full_log_reset();
    if(admitted!=completed+cancelled || live) $fatal(1,"CONSERVATION");
    $display("SERVICE_PASS admitted=%0d completed=%0d cancelled=%0d",admitted,completed,cancelled);
    $finish;
  end
endmodule
