`timescale 1ns/1ps
// Drive only the production frontend's public interfaces. Hierarchical reads
// observe FIFO occupancy/epoch; no internal state is forced or substituted.
module cpu08_backlog7_frontend_redirect;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  logic clk,rst_n=0;
  initial begin clk=0;forever #5 clk=~clk;end
  logic req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear,halted;
  mem_req_t request,pending_request;
  mem_rsp_t response;
  logic [1:0] dispatch_valid,dispatch_ready;
  uop_t dispatch[2];
  issue_t issued[FU_COUNT];
  logic [FU_COUNT-1:0] issue_ready,result_ready;
  result_t results[FU_COUNT];
  retire_t retired0,retired1;
  allocation_t allocations[2];
  csr_state_t csr;
  cpu07_pkg::predictor_debug_t predictor;
  logic redirect;
  logic [63:0] redirect_pc,target_a,target_b;
  logic [63:0] fetches,pairs,discards,services,contexts;
  bit pending=0,freeze_response=0,mutated=0;
  int response_delay=0,response_countdown=0;
  longint unsigned checks=0,cycles=0,cells=0,full_redirects=0,stale_discards=0,accepted_total=0;
  string mutation,current;

  cpu08_frontend dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'd0),.time_i(64'd0),
    .prediction_enable_i(1'b0),.gshare_i(1'b0),.req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),.reservation_clear_o(reservation_clear),
    .retire0_o(retired0),.retire1_o(retired1),.csr_state_o(csr),.halted_o(halted),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(dispatch_ready),.dispatch_o(dispatch),
    .issue_i(issued),.issue_ready_o(issue_ready),.result_o(results),.result_ready_i(result_ready),
    .retire0_i('0),.retire1_i('0),.redirect_valid_i(redirect),.redirect_pc_i(redirect_pc),.empty_i(1'b0),
    .backend_occupancy_i(16'd1),.allocation_i(allocations),.predictor_debug_o(predictor),
    .fetches_o(fetches),.dispatch_pairs_o(pairs),.fetch_discards_o(discards),.service_requests_o(services),.context_flushes_o(contexts));
  assign req_ready=!pending;
  assign rsp_valid=pending&&!freeze_response&&response_countdown==0;

  task automatic require(input bit condition,input string id,input string detail);
    checks++;
    if(!condition)$fatal(1,"%s cell=%s cycle=%0d %s",id,current,cycles,detail);
  endtask
  function automatic logic [31:0] instruction(input logic [63:0] address);
    // The old stream, discarded first target and surviving second target carry
    // different literal instructions. No production decoder supplies an oracle.
    if(address>=target_b&&address<target_b+256)return 32'h04900293; // addi x5,x0,73
    if(address>=target_a&&address<target_a+256)return 32'h02500293; // addi x5,x0,37
    return 32'h01100293; // addi x5,x0,17
  endfunction
  task automatic perform_tick;
    bit request_fire,response_fire;
    mem_req_t sampled;
    #1;
    request_fire=req_valid&&req_ready;response_fire=rsp_valid&&rsp_ready;sampled=request;
    @(posedge clk);cycles++;#1;
    if(!rst_n)begin pending=0;response='0;response_countdown=0;end
    else begin
      if(response_countdown>0)response_countdown--;
      if(response_fire)pending=0;
      if(request_fire)begin
        require(sampled.kind==MEM_READ&&sampled.instruction&&sampled.wstrb==0,
          "CPU08_FRONTEND_READ_ONLY","only an actual instruction read is accepted");
        pending_request=sampled;response='0;response.id=sampled.id;
        response.rdata={instruction(sampled.addr+4),instruction(sampled.addr)};
        response_countdown=response_delay;pending=1;
      end
      require(dut.fifo_count_q<=4,"CPU08_FRONTEND_CAPACITY","production FIFO never exceeds four entries");
      require(!retired0.valid&&!retired1.valid,"CPU08_FRONTEND_NO_RETIRE","frontend does not invent architectural retirement");
    end
    @(negedge clk);
  endtask
  event tick_request,tick_finished;
  initial begin forever begin @tick_request;perform_tick();->tick_finished;end end
  task automatic tick;
    ->tick_request;@tick_finished;
  endtask
  task automatic reset_case;
    rst_n=0;dispatch_ready=0;redirect=0;redirect_pc=0;freeze_response=0;
    pending=0;response='0;pending_request='0;response_countdown=0;
    for(int p=0;p<FU_COUNT;p++)issued[p]='0;
    allocations[0]='0;allocations[1]='0;result_ready='1;
    repeat(2)tick();rst_n=1;
  endtask
  task automatic fill;
    int wait_cycles;
    wait_cycles=0;
    while(dut.fifo_count_q<4&&wait_cycles<400)begin tick();wait_cycles++;end
    require(dut.fifo_count_q==4&&dispatch_valid==3,
      "CPU08_FRONTEND_FULL_WITNESS","four decoded owners reached naturally while backend dispatch is blocked");
    // Full capacity stops further fetch. Finish any already accepted read using
    // the same responder before isolating the full-FIFO redirect edge.
    wait_cycles=0;
    while((pending||req_valid)&&wait_cycles<100)begin
      tick();wait_cycles++;
      require(dut.fifo_count_q==4,"CPU08_FRONTEND_FULL_WITNESS","held FIFO remains full while an earlier read drains");
    end
    require(!pending&&!req_valid,"CPU08_FRONTEND_FULL_WITNESS","full FIFO backpressures fresh fetch traffic");
  endtask
  task automatic one_case(input int hold_cycles,input int delay_cycles,input int width,input int index);
    logic [63:0] old_epoch,discard_before;
    logic [15:0] old_id;
    int observed_count,wait_cycles,accepted;
    bit observed_word;
    uop_t sampled[2];
    logic [1:0] fires;
    current=$sformatf("hold=%0d:delay=%0d:width=%0d",hold_cycles,delay_cycles,width);
    target_a=BASE+64'h10000+64'(index)*4096;target_b=target_a+64'h800;
    response_delay=delay_cycles;reset_case();fill();
    require(dispatch[0].pc==BASE&&dispatch[1].pc==BASE+4&&
      dispatch[0].raw==32'h01100293&&dispatch[1].raw==32'h01100293,
      "CPU08_FRONTEND_OLD_STREAM","pre-redirect FIFO contains the distinguishable old stream");
    repeat(hold_cycles)begin
      tick();require(dut.fifo_count_q==4,"CPU08_FRONTEND_FULL_WITNESS","full condition persists before redirect");
    end
    old_epoch=dut.epoch_q;freeze_response=1;redirect_pc=target_a;redirect=1;
    #1;
    require(dut.fifo_count_q==4&&dut.recover&&!dut.enqueue&&dispatch_ready==0,
      "CPU08_FRONTEND_FULL_REDIRECT","redirect and full FIFO occur on the same edge with legal blocked dispatch");
    tick();redirect=0;observed_count=int'(dut.fifo_count_q);
    if(mutation=="fifo_clear"&&!mutated)begin observed_count^=1;mutated=1;end
    require(observed_count==0&&dut.fetch_pc_q==target_a&&dut.epoch_q==old_epoch+1&&
      !dut.word_valid_q&&!dut.special_valid_q&&!dut.half_pending_q,
      "CPU08_FRONTEND_FIFO_CLEAR","public redirect clears all buffered fetch ownership and selects its target");
    full_redirects++;

    // Accept a genuine first-target read, retain it while redirecting again,
    // and return it after the new epoch. Recovery must keep the transaction
    // alive while rejecting its instruction payload.
    wait_cycles=0;
    while(!pending&&wait_cycles<200)begin tick();wait_cycles++;end
    require(pending&&pending_request.addr==target_a&&dut.fifo_count_q==0,
      "CPU08_FRONTEND_PENDING","first target has an accepted, deliberately delayed instruction read");
    old_id=response.id;old_epoch=dut.epoch_q;discard_before=discards;
    redirect_pc=target_b;redirect=1;tick();redirect=0;
    require(pending&&response.id==old_id&&dut.fifo_count_q==0&&dut.fetch_pc_q==target_b&&dut.epoch_q==old_epoch+1,
      "CPU08_FRONTEND_KEEP_TRANSACTION","second redirect preserves the accepted old read and clears decoded ownership");
    repeat(hold_cycles)begin
      tick();require(pending&&response.id==old_id&&dut.fifo_count_q==0,
        "CPU08_FRONTEND_KEEP_TRANSACTION","old transaction remains identifiable during delayed response");
    end
    freeze_response=0;wait_cycles=0;
    while(pending&&wait_cycles<200)begin tick();wait_cycles++;end
    observed_word=dut.word_valid_q;
    if(mutation=="stale_response"&&!mutated)begin observed_word=1;mutated=1;end
    require(!pending&&!observed_word&&!dut.special_valid_q&&dut.fifo_count_q==0&&
      dut.fetch_pc_q==target_b&&discards==discard_before+1,
      "CPU08_FRONTEND_STALE_RESPONSE","late response drains exactly once without installing an old fetch word");
    stale_discards++;

    fill();accepted=0;wait_cycles=0;
    dispatch_ready=width==2?2'b11:2'b01;
    while(accepted<4&&wait_cycles<200)begin
      #1;fires=dispatch_valid&dispatch_ready;sampled[0]=dispatch[0];sampled[1]=dispatch[1];
      require(!fires[1]||fires[0],"CPU08_FRONTEND_PREFIX","accepted dispatch lanes form an ordered prefix");
      for(int lane=0;lane<2;lane++)if(fires[lane])begin
        require(sampled[lane].pc==target_b+64'(accepted)*4&&sampled[lane].raw==32'h04900293&&
          sampled[lane].insn==32'h04900293&&sampled[lane].length==4&&!sampled[lane].fault,
          "CPU08_FRONTEND_TARGET_STREAM","accepted instructions use only the surviving target PCs and literal payload");
        accepted++;accepted_total++;
      end
      tick();wait_cycles++;
    end
    dispatch_ready=0;
    require(accepted==4,"CPU08_FRONTEND_REFILL","four surviving instructions dispatch after recovery");
    cells++;
    $display("CPU08_FRONTEND_CELL key=%s full=4 discarded=1 accepted=%0d target=%h checks=%0d cycles=%0d",current,accepted,target_b,checks,cycles);
  endtask
  initial begin : campaign
    int index;
    dispatch_ready=0;redirect=0;redirect_pc=0;result_ready='1;
    void'($value$plusargs("MUTATE=%s",mutation));
    require(mutation==""||mutation=="fifo_clear"||mutation=="stale_response",
      "CPU08_FRONTEND_MUTATION","known observation control selected");
    index=0;
    for(int h=0;h<3;h++)for(int d=0;d<3;d++)for(int w=1;w<=2;w++)begin
      one_case(h==2?8:h,d==2?7:d,w,index);index++;
    end
    require(mutation=="","CPU08_FRONTEND_MUTATION","requested negative reached its intended checker");
    require(cells==18&&full_redirects==18&&stale_discards==18&&accepted_total==72,
      "CPU08_FRONTEND_INVENTORY","all full, stale-response and refill products executed");
    $display("CPU08_FRONTEND_PASS cells=%0d full_redirects=%0d stale_discards=%0d accepted=%0d checks=%0d cycles=%0d",
      cells,full_redirects,stale_discards,accepted_total,checks,cycles);
    $finish;
  end
endmodule
