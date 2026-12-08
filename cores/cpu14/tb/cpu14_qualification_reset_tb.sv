`timescale 1ns/1ps
// Cold-domain reset guard contract. Occupied inputs model obligations at the
// guard boundary; full-core occupancy integration is a separate qualification.
module cpu14_qualification_reset_tb;
  /* verilator lint_off BLKSEQ */ // Ordered verification ledgers, not clocked RTL.
  import cpu05_pkg::*;
  logic clk,cold_n=0;initial clk=0;always #5 clk=~clk;
  logic quiesce,warm,external_idle,stop,local_n,quiet,reset_done,recycle_request,recycle_ack;
  logic[7:0] occupied;
  logic cv,cr,rv,rr,ev,er,sv,sr,outstanding,exhausted;
  mem_req_t cq,eq;mem_rsp_t cp,sp;
  logic[63:0] accepted,completed,stale,resets,recycles;
  logic[16:0] allocated;
  int checks,cells,held_checks,stale_checks,reuse_checks,quiet_checks,reset_edges;
  int unsigned seed=1;
  int ledger_accept,ledger_complete,ledger_stale;bit owner;
  logic[15:0] owner_external,owner_local;
  bit seen_tags[65536];bit corrupt_reset;
  cpu14_reset_guard #(.MAX_TAGS(8)) dut(
    .clk_i(clk),.cold_rst_ni(cold_n),.quiesce_i(quiesce),.warm_reset_i(warm),.occupied_i(occupied),.external_coherent_idle_i(external_idle),.recycle_request_o(recycle_request),.recycle_ack_i(recycle_ack),
    .admission_stop_o(stop),.local_rst_no(local_n),.quiescent_o(quiet),.reset_done_o(reset_done),
    .core_req_valid_i(cv),.core_req_ready_o(cr),.core_req_i(cq),.core_rsp_valid_o(rv),.core_rsp_ready_i(rr),.core_rsp_o(cp),
    .req_valid_o(ev),.req_ready_i(er),.req_o(eq),.rsp_valid_i(sv),.rsp_ready_o(sr),.rsp_i(sp),
    .outstanding_o(outstanding),.tag_exhausted_o(exhausted),.accepted_o(accepted),.completed_o(completed),.stale_o(stale),.warm_resets_o(resets),.recycles_o(recycles),.allocated_tags_o(allocated));
  task automatic require(input bit ok,input string id);
    checks++;if(!ok)$fatal(1,"%s checks=%0d",id,checks);
  endtask
  always @(posedge clk)begin
    if(!cold_n)begin ledger_accept=0;ledger_complete=0;ledger_stale=0;owner=0;seen_tags='{default:0};end
    else begin
      if(recycle_request&&recycle_ack)begin require(!owner,"CPU14_QRESET_RECYCLE_OWNER");seen_tags='{default:0};end
      if(ev&&er)begin
        require(!owner&&!seen_tags[eq.id],"CPU14_QRESET_TAG_OWNER");
        require(eq.addr==cq.addr&&eq.wdata==cq.wdata&&eq.kind==cq.kind&&eq.wstrb==cq.wstrb,"CPU14_QRESET_REQUEST_VALUE");
        owner=1;owner_external=eq.id;owner_local=cq.id;seen_tags[eq.id]=1;ledger_accept++;
      end
      if(sv&&sr)begin
        if(owner&&sp.id==owner_external)begin
          require(rv&&rr&&cp.id==owner_local&&cp.rdata==sp.rdata&&cp.error==sp.error,"CPU14_QRESET_RESPONSE_VALUE");
          owner=0;ledger_complete++;
        end else begin require(!rv,"CPU14_QRESET_STALE_LEAK");ledger_stale++;stale_checks++;end
      end
      if(!local_n)begin
        require((corrupt_reset?1'b0:!owner)&&occupied==0&&external_idle,"CPU14_QRESET_EARLY_RESET");reset_edges++;
      end
      if(quiet)begin require(!owner&&occupied==0&&external_idle&&stop,"CPU14_QRESET_QUIET_OWNER");quiet_checks++;end
    end
  end
  task automatic tick();@(posedge clk);#1;
    if(cold_n)begin
      require(accepted==64'(ledger_accept)&&completed==64'(ledger_complete)&&stale==64'(ledger_stale)&&outstanding==owner,"CPU14_QRESET_COUNTERS");
    end
  endtask
  task automatic wait_cycles(input int n);repeat(n)tick();endtask
  task automatic initialize();
    @(negedge clk);cold_n=0;quiesce=0;warm=0;recycle_ack=0;occupied=0;external_idle=1;cv=0;cq='0;rr=1;er=1;sv=0;sp='0;
    wait_cycles(2);@(negedge clk);cold_n=1;tick();
  endtask
  task automatic offer(input int id,input bit writing);
    @(negedge clk);cv=1;cq='0;cq.id=16'(id);cq.addr=64'h8000_1000+64'(id*8);cq.kind=writing?MEM_WRITE:MEM_READ;
    cq.wdata=64'hbad5eed000000000|64'(id);cq.wstrb=8'hff;cq.size=3;
  endtask
  task automatic accept_offer(output logic[15:0] external_tag);
    int n;n=0;#1;
    while(!cr)begin tick();n++;require(n<40,"CPU14_QRESET_REQUEST_TIMEOUT");end
    external_tag=eq.id;tick();@(negedge clk);cv=0;
  endtask
  task automatic respond(input logic[15:0] external_tag,input bit hold_response);
    @(negedge clk);sv=1;sp='0;sp.id=external_tag;sp.rdata=64'hdec0de00|64'(external_tag);rr=!hold_response;
    if(hold_response)begin repeat(4)begin tick();require(rv&&!sr&&cp.id==owner_local,"CPU14_QRESET_RESPONSE_HOLD");held_checks++;end @(negedge clk);rr=1;end
    tick();@(negedge clk);sv=0;
  endtask
  task automatic inject_stale(input logic[15:0] old_tag);
    @(negedge clk);sv=1;sp='0;sp.id=old_tag;sp.rdata=64'hdeadbad0;rr=0;
    #1;require(sr&&!rv,"CPU14_QRESET_STALE_BACKPRESSURE");tick();@(negedge clk);sv=0;rr=1;
  endtask
  initial begin : campaign
    logic[15:0] old_tag,new_tag;int n;
    void'($value$plusargs("SEED=%d",seed));
    checks=0;cells=0;held_checks=0;stale_checks=0;reuse_checks=0;quiet_checks=0;reset_edges=0;
    corrupt_reset=$test$plusargs("MUTATE_EARLY_RESET");
    if($test$plusargs("MUTATE_RECYCLE_ACK"))begin initialize();recycle_ack=1;tick();$fatal(1,"CPU14_QRESET_MUTATION_NOT_REACHED");end
    for(int bit_index=0;bit_index<8;bit_index++)for(int reset_type=0;reset_type<2;reset_type++)
      for(int phase=0;phase<4;phase++)for(int writing=0;writing<2;writing++)begin
        initialize();@(negedge clk);occupied[bit_index]=1;external_idle=0;er=phase!=1;
        old_tag=16'hffff;
        if(phase!=0)begin
          offer(0,writing!=0);
          if(phase!=1)accept_offer(old_tag);
        end
        @(negedge clk);quiesce=reset_type==0;warm=reset_type==1;
        repeat(4)begin tick();require(stop&&local_n&&!quiet&&resets==0,"CPU14_QRESET_OCCUPIED_DRAIN");end
        if(phase==1)begin
          require(ev&&!er,"CPU14_QRESET_HELD_REQUEST");held_checks++;
          @(negedge clk);er=1;accept_offer(old_tag);
        end
        if(phase!=0)begin
          // Clear every local indication before the accepted response: the
          // guard's independent transport ledger still prevents reset.
          @(negedge clk);occupied=0;external_idle=1;
          repeat(3)begin tick();require(local_n&&!quiet&&resets==0,"CPU14_QRESET_ACCEPTED_DRAIN");end
          respond(old_tag,phase==3);
        end else begin @(negedge clk);occupied=0;external_idle=1;end
        n=0;
        if(reset_type==1)begin
          while(!reset_done)begin tick();n++;require(n<20,"CPU14_QRESET_RESET_TIMEOUT");end
          require(resets==1,"CPU14_QRESET_SINGLE_RESET");
          repeat(4)tick();require(resets==1,"CPU14_QRESET_HELD_REQUEST_DUPLICATE");
        end else begin
          while(!quiet)begin tick();n++;require(n<12,"CPU14_QRESET_QUIET_TIMEOUT");end
          repeat(3)tick();require(local_n&&resets==0,"CPU14_QRESET_QUIESCE_IS_NOT_RESET");
        end
        @(negedge clk);warm=0;quiesce=0;tick();tick();
        if(phase!=0)begin
          // The core-local owner restarts at ID zero after warm reset. The
          // external ID must differ, and an old response cannot satisfy it.
          offer(0,writing==0);accept_offer(new_tag);
          require(new_tag!=old_tag,"CPU14_QRESET_WARM_TAG_REUSE");reuse_checks++;
          inject_stale(old_tag);require(outstanding,"CPU14_QRESET_STALE_DROPPED_CURRENT");
          respond(new_tag,0);inject_stale(new_tag);
        end
        require(!outstanding&&accepted==completed,"CPU14_QRESET_CASE_DRAIN");
        $display("CPU14_W3_CELL id=CPU14-V014 group=reset_guard occupied=%0d reset=%0d phase=%0d write=%0d",bit_index,reset_type,phase,writing);cells++;
      end
    initialize();
    for(int t=0;t<8;t++)begin offer(0,t[0]);accept_offer(old_tag);respond(old_tag,0);end
    require(exhausted&&allocated==8,"CPU14_QRESET_EXHAUSTION");
    offer(0,0);repeat(4)begin tick();require(!ev&&!cr,"CPU14_QRESET_EXHAUSTION_ADMISSION");end
    @(negedge clk);cv=0;warm=1;n=0;
    while(!reset_done)begin tick();n++;require(n<15,"CPU14_QRESET_EXHAUSTED_RESET");end
    @(negedge clk);warm=0;tick();tick();require(exhausted&&allocated==8,"CPU14_QRESET_RESET_CANNOT_RECYCLE_TAGS");
    offer(0,0);tick();require(recycle_request&&stop&&local_n,"CPU14_QRESET_RECYCLE_REQUEST");
    inject_stale(old_tag);repeat(3)tick();require(recycle_request&&!ev&&allocated==8&&recycles==0,"CPU14_QRESET_RECYCLE_WAIT");
    @(negedge clk);recycle_ack=1;tick();
    repeat(3)begin tick();require(!recycle_request&&!ev&&!cr&&allocated==0&&recycles==1,"CPU14_QRESET_RECYCLE_ACK_HOLD");end
    @(negedge clk);recycle_ack=0;tick();accept_offer(new_tag);require(new_tag==0,"CPU14_QRESET_RECYCLE_NEW_EPOCH");respond(new_tag,0);
    require(accepted==9&&completed==9&&recycles==1,"CPU14_QRESET_RECYCLE_LEDGER");
    require(cells==128&&reuse_checks==96&&reset_edges>=128,"CPU14_QRESET_INVENTORY");
    $display("CPU14_QUALIFICATION_RESET_PASS seed=%0d cells=%0d checks=%0d held=%0d stale=%0d reuse=%0d quiet=%0d reset_edges=%0d exhaustion=1 recycle=1",seed,cells,checks,held_checks,stale_checks,reuse_checks,quiet_checks,reset_edges);$finish;
  end
  initial begin #2000000;$fatal(1,"CPU14_QRESET_WATCHDOG");end
endmodule
