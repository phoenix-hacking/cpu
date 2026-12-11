`timescale 1ns/1ps
module cpu15_lifetime_tb #(parameter int EPOCH_BITS=2,parameter bit UNSAFE_WRAP=0);
  import cpu05_pkg::*;
  localparam logic[63:0] LAST=64'(2**EPOCH_BITS-1);
  bit clk=0;
  always #5 clk=~clk;
  bit cold, warm, busy, external_idle=1, offer, response, response_ready=1;
  logic req_valid, core_req_ready, core_rsp_valid, provider_rsp_ready;
  logic stop, local_reset_n, done, out_live, recycle;
  logic[63:0] accepted,completed,stale,epoch;
  mem_req_t core_req, physical_req;
  mem_rsp_t core_rsp, physical_rsp;
  cpu15_lifetime_guard #(.OCCUPIED(1),.MAX_TAGS(4),.SLOTS(2),.EPOCH_BITS(EPOCH_BITS),.UNSAFE_WRAP(UNSAFE_WRAP)) dut(
    .clk_i(clk),.cold_rst_ni(cold),.quiesce_i(1'b0),.warm_reset_i(warm),.occupied_i(busy),
    .external_coherent_idle_i(external_idle),.recycle_request_o(recycle),.recycle_ack_i(1'b0),
    .admission_stop_o(stop),.local_rst_no(local_reset_n),.quiescent_o(),.reset_done_o(done),
    .core_req_valid_i(offer),.core_req_ready_o(core_req_ready),.core_req_i(core_req),
    .core_rsp_valid_o(core_rsp_valid),.core_rsp_ready_i(response_ready),.core_rsp_o(core_rsp),
    .req_valid_o(req_valid),.req_ready_i(1'b1),.req_o(physical_req),.rsp_valid_i(response),
    .rsp_ready_o(provider_rsp_ready),.rsp_i(physical_rsp),.outstanding_o(out_live),
    .tag_exhausted_o(),.accepted_o(accepted),.completed_o(completed),.stale_o(stale),
    .warm_resets_o(epoch),.recycles_o(),.allocated_tags_o());
  task automatic tick();
    @(posedge clk);@(negedge clk);#1;
  endtask
  task automatic require(bit ok,input string label);
    if(!ok)$fatal(1,"CPU15_LIFETIME_%s epoch=%0d accepted=%0d completed=%0d stale=%0d",
      label,epoch,accepted,completed,stale);
  endtask
  task automatic power_on();
    cold=0;warm=0;offer=0;response=0;busy=0;external_idle=1;response_ready=1;
    repeat(3)tick();
    cold=1;tick();
    require(epoch==0&&!stop&&local_reset_n&&!out_live,"COLD_NAMESPACE");
  endtask
  task automatic normal_reset(input logic [63:0] expected);
    warm=1;tick();warm=0;
    for(int i=0;i<12&&!done;i++)tick();
    require(done&&epoch==expected&&local_reset_n,"ORDINARY_RESET");
    tick();
    require(!done&&epoch==expected&&!stop&&local_reset_n,"ORDINARY_RESUME");
  endtask
  initial begin
    logic[15:0] owner_tag;
    core_req='0;physical_rsp='0;
    power_on();
    for(logic[63:0] e=1;e<=LAST;e++)normal_reset(e);
    $display("CPU15_LIFETIME_LAST epoch=%0d bits=%0d",epoch,EPOCH_BITS);
    // The next reset saturates only after a real accepted owner and held
    // response complete. The provider's idle evidence is independently gated.
    offer=1;core_req.id=16'h32cd;core_req.addr=64'h80000100;busy=1;external_idle=0;#1;
    require(req_valid&&core_req_ready,"OFFER");
    owner_tag=physical_req.id;
    tick();offer=0;
    require(out_live&&accepted==1&&completed==0,"LIVE_OWNER");
    warm=1;tick();warm=0;
    repeat(5)begin tick();require(stop&&local_reset_n&&!done&&out_live&&epoch==LAST,"WAIT_FOR_OWNER");end
    response_ready=0;response=1;physical_rsp.id=owner_tag;physical_rsp.rdata=64'h13579abc;#1;
    repeat(3)begin
      require(core_rsp_valid&&!provider_rsp_ready&&core_rsp.id==16'h32cd&&core_rsp.rdata==64'h13579abc&&
        !done&&out_live&&epoch==LAST,"HELD_RESPONSE");
      tick();
    end
    response_ready=1;tick();response=0;busy=0;
    require(!out_live&&accepted==1&&completed==1&&stop&&local_reset_n,"DRAINED_OWNER");
    // The duplicate arrives before namespace closure, so transport must drop
    // it while carrying no outstanding request and must not resurrect the core.
    response=1;#1;
    require(provider_rsp_ready&&!core_rsp_valid,"STALE_REJECT");
    tick();response=0;
    require(stale==1&&epoch==LAST&&!done,"STALE_ACCOUNT");
    repeat(4)begin tick();require(stop&&local_reset_n&&!done&&epoch==LAST,"WAIT_FOR_PROVIDER");end
    external_idle=1;
    for(int i=0;i<12&&local_reset_n;i++)tick();
    require(!local_reset_n&&stop&&!done&&epoch==LAST,"SATURATION_ENTRY");
    repeat(10)begin
      tick();
      require(!local_reset_n&&stop&&!done&&epoch==LAST&&!recycle,"NO_WRAP_OR_ACK");
    end
    offer=1;warm=1;#1;
    repeat(3)begin
      require(!req_valid&&!core_req_ready&&!core_rsp_valid&&!local_reset_n&&!done&&epoch==LAST,"LOCKED_NO_REUSE");
      tick();
    end
    $display("CPU15_LIFETIME_LOCKED last=%0d returned=%0d stale=%0d",epoch,completed,stale);
    power_on();
    normal_reset(1);
    $display("CPU15_LIFETIME_PASS bits=%0d cold_reopened=1",EPOCH_BITS);
    $finish;
  end
  initial begin #100000;$fatal(1,"CPU15_LIFETIME_TIMEOUT");end
endmodule
