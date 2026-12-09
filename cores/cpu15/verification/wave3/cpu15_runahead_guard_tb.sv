`timescale 1ns/1ps
module cpu15_runahead_guard_tb #(parameter int SLOTS=2,MAX_TAGS=8);
  import cpu05_pkg::*;import cpu15_guard_cov_pkg::*;
  logic clk,cold_rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic quiesce,warm_reset,coherent_idle,recycle_request,recycle_ack;
  logic[7:0] occupied;
  logic admission_stop,local_rst_n,quiescent,reset_done;
  logic core_req_valid,core_req_ready,core_rsp_valid,core_rsp_ready;
  logic req_valid,req_ready,rsp_valid,rsp_ready,outstanding,exhausted;
  mem_req_t core_req,request;mem_rsp_t core_rsp,response;
  logic[63:0] accepted,completed,stale,warm_resets,recycles;
  logic[16:0] allocated_tags;
  cpu15_runahead_guard #(.SLOTS(SLOTS),.MAX_TAGS(MAX_TAGS)) dut(
    .clk_i(clk),.cold_rst_ni(cold_rst_n),.quiesce_i(quiesce),.warm_reset_i(warm_reset),
    .occupied_i(occupied),.external_coherent_idle_i(coherent_idle),
    .recycle_request_o(recycle_request),.recycle_ack_i(recycle_ack),
    .admission_stop_o(admission_stop),.local_rst_no(local_rst_n),.quiescent_o(quiescent),.reset_done_o(reset_done),
    .core_req_valid_i(core_req_valid),.core_req_ready_o(core_req_ready),.core_req_i(core_req),
    .core_rsp_valid_o(core_rsp_valid),.core_rsp_ready_i(core_rsp_ready),.core_rsp_o(core_rsp),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),
    .outstanding_o(outstanding),.tag_exhausted_o(exhausted),
    .accepted_o(accepted),.completed_o(completed),.stale_o(stale),
    .warm_resets_o(warm_resets),.recycles_o(recycles),.allocated_tags_o(allocated_tags));

  // Independent transport ledger indexed by monotonically allocated external
  // identity, not by the DUT's implementation slots. The provider below is a
  // finite component fixture; these events are not architectural memory reads.
  bit model_live[MAX_TAGS];int model_local[MAX_TAGS];
  int model_next,model_accepted,model_completed,model_stale;
  bit model_recycle_hold;
  int seed,random_state,cycles,checks,cases,total_requests,total_responses,total_stale;
  int immediate_returns,total_resets,total_recycles,max_live;
  cpu15_guard_coverage coverage=new();

  task automatic require(input bit condition,input string id);
    checks++;if(!condition)$fatal(1,"%s cycle=%0d seed=%0d",id,cycles,seed);
  endtask
  function automatic int live_count();int n=0;foreach(model_live[i])n+=int'(model_live[i]);return n;endfunction
  function automatic int random_choice(input int limit);
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return int'(32'(random_state)&32'h7fffffff)%limit;
  endfunction
  task automatic request_fields(input int id);
    core_req='0;core_req.kind=MEM_READ;core_req.id=16'(id);
    core_req.addr=64'h8000_0000+64'(id)*8;core_req.wstrb=8'hff;core_req.size=3;
    core_req.wdata=64'h1234_0000+64'(id);
  endtask
  task automatic response_fields(input int tag);
    response='0;response.id=16'(tag);response.rdata=64'hfeed_0000_0000+64'(tag);
    response.error=1'(tag>>1);
  endtask
  task automatic step();
    bit expected_offer,accept_now,old_match,new_match,match_now,return_now,stale_now;
    int returned_local,count_before;mem_req_t expected_request;mem_rsp_t expected_response;
    #1;
    if(cold_rst_n)begin
      count_before=live_count();
      require(accepted==64'(model_accepted)&&completed==64'(model_completed)&&stale==64'(model_stale),"CPU15_W3_GUARD_LEDGER");
      require(outstanding==(count_before!=0)&&allocated_tags==17'(model_next)&&exhausted==(model_next>=MAX_TAGS),"CPU15_W3_GUARD_LIFETIME");
      if(count_before>0||(|occupied)||!coherent_idle)require(local_rst_n,"CPU15_W3_GUARD_RESET_OWNER");
      if(core_req_valid)require(local_rst_n&&!quiescent,"CPU15_W3_GUARD_UNEXPECTED_QUIET");
      expected_offer=core_req_valid&&count_before<SLOTS&&model_next<MAX_TAGS&&!model_recycle_hold;
      require(req_valid==expected_offer,"CPU15_W3_GUARD_ADMISSION");
      if(core_req_valid)require(core_req_ready==(expected_offer&&req_ready),"CPU15_W3_GUARD_ADMISSION");
      expected_request=core_req;expected_request.id=16'(model_next);
      if(expected_offer)require(request===expected_request,"CPU15_W3_GUARD_REQUEST_OWNER");
      accept_now=expected_offer&&req_ready;
      old_match=int'(response.id)<MAX_TAGS&&model_live[int'(response.id)];
      new_match=!old_match&&accept_now&&int'(response.id)==model_next;
      match_now=old_match||new_match;
      returned_local=old_match?model_local[int'(response.id)]:int'(core_req.id);
      require(core_rsp_valid==(rsp_valid&&match_now),"CPU15_W3_GUARD_RESPONSE_OWNER");
      require(rsp_ready==(!match_now||core_rsp_ready),"CPU15_W3_GUARD_RESPONSE_READY");
      if(rsp_valid&&match_now)begin
        expected_response=response;expected_response.id=16'(returned_local);
        require(core_rsp===expected_response,"CPU15_W3_GUARD_RESPONSE_OWNER");
      end
      return_now=rsp_valid&&match_now&&core_rsp_ready;
      stale_now=rsp_valid&&!match_now;
      if(accept_now)begin
        foreach(model_live[i])if(model_live[i])require(model_local[i]!=int'(core_req.id),"CPU15_W3_GUARD_FIXTURE_REUSE");
        model_live[model_next]=1;model_local[model_next]=int'(core_req.id);
        model_next++;model_accepted++;total_requests++;
      end
      if(return_now)begin
        model_live[int'(response.id)]=0;model_completed++;total_responses++;
        if(new_match)immediate_returns++;
      end
      if(stale_now)begin model_stale++;total_stale++;end
      if(live_count()>max_live)max_live=live_count();
      if(recycle_ack&&!model_recycle_hold)begin
        require(recycle_request&&live_count()==0&&model_next==MAX_TAGS,"CPU15_W3_GUARD_RECYCLE_BOUNDARY");
        model_next=0;model_recycle_hold=1;total_recycles++;
      end else if(model_recycle_hold&&!recycle_ack)model_recycle_hold=0;
    end else begin
      require(!req_valid&&!core_rsp_valid&&!rsp_ready&&!local_rst_n,"CPU15_W3_GUARD_COLD_RESET");
      foreach(model_live[i])begin model_live[i]=0;model_local[i]=0;end
      model_next=0;model_accepted=0;model_completed=0;model_stale=0;model_recycle_hold=0;
    end
    @(posedge clk);#1;cycles++;@(negedge clk);
  endtask
  task automatic defaults();
    quiesce=0;warm_reset=0;occupied=0;coherent_idle=1;recycle_ack=0;
    core_req_valid=0;req_ready=1;core_rsp_ready=1;rsp_valid=0;
    core_req='0;response='0;
  endtask
  task automatic cold_domain();
    require(live_count()==0,"CPU15_W3_GUARD_FIXTURE_COLD_OWNER");
    defaults();cold_rst_n=0;step();step();cold_rst_n=1;step();
  endtask
  task automatic send_delayed(input int local_id,output int external_id);
    request_fields(local_id);core_req_valid=1;external_id=model_next;
    step();core_req_valid=0;
  endtask
  task automatic reply(input int external_id);
    response_fields(external_id);rsp_valid=1;step();rsp_valid=0;
  endtask
  task automatic note(input int point);coverage.note(point);cases++;endtask

  initial begin : campaign
    int tag,other,ids[16],before_count,reset_wait,warm_before;
    checks=0;cycles=0;cases=0;total_requests=0;total_responses=0;total_stale=0;
    immediate_returns=0;total_resets=0;total_recycles=0;max_live=0;
    seed=1;void'($value$plusargs("SEED=%d",seed));random_state=seed;
    cold_rst_n=0;
    $display("CPU15_W3_GUARD_BEGIN seed=%0d slots=%0d",seed,SLOTS);
    require(seed>0&&SLOTS>=2&&SLOTS<=6&&MAX_TAGS==8,"CPU15_W3_GUARD_PARAMETERS");
    defaults();cold_domain();
    send_delayed(11,tag);reply(tag);step();note(0);
    request_fields(12);core_req_valid=1;response_fields(model_next);rsp_valid=1;
    step();core_req_valid=0;rsp_valid=0;step();require(live_count()==0,"CPU15_W3_GUARD_IMMEDIATE_LEAK");note(1);
    request_fields(13);core_req_valid=1;response_fields(model_next);rsp_valid=1;core_rsp_ready=0;
    step();core_req_valid=0;repeat(3)step();core_rsp_ready=1;step();rsp_valid=0;step();note(2);note(9);
    cold_domain();
    for(int i=0;i<SLOTS;i++)send_delayed(30+i,ids[i]);
    require(live_count()==SLOTS,"CPU15_W3_GUARD_CAPACITY");note(17);
    request_fields(50);core_req_valid=1;other=model_next;
    repeat(3)step();require(live_count()==SLOTS,"CPU15_W3_GUARD_CAPACITY");note(3);
    response_fields(ids[SLOTS-1]);rsp_valid=1;step();rsp_valid=0;
    require(live_count()==SLOTS-1,"CPU15_W3_GUARD_FULL_RETURN_BUBBLE");note(22);
    step();core_req_valid=0;reply(other);
    for(int i=SLOTS-2;i>=0;i--)reply(ids[i]);step();note(4);
    cold_domain();send_delayed(71,tag);
    request_fields(72);core_req_valid=1;other=model_next;response_fields(tag);rsp_valid=1;
    step();core_req_valid=0;rsp_valid=0;reply(other);step();note(5);
    // Reuse the old local identity under a new external owner. A duplicate of
    // its earlier external identity cannot complete the replacement.
    send_delayed(71,ids[0]);
    core_rsp_ready=0;response_fields(tag);rsp_valid=1;step();rsp_valid=0;step();note(6);note(7);
    require(live_count()==1,"CPU15_W3_GUARD_REUSED_LOCAL_OWNER");core_rsp_ready=1;reply(ids[0]);
    response_fields(model_next);rsp_valid=1;step();rsp_valid=0;step();note(23);
    cold_domain();request_fields(81);core_req_valid=1;req_ready=0;
    repeat(4)step();tag=model_next;req_ready=1;step();core_req_valid=0;reply(tag);step();note(8);

    cold_domain();send_delayed(91,tag);send_delayed(92,other);
    warm_before=int'(warm_resets);warm_reset=1;step();repeat(4)begin
      require(local_rst_n&&!reset_done,"CPU15_W3_GUARD_RESET_OWNER");step();end
    note(10);note(11);reply(other);reply(tag);
    reset_wait=0;while(!reset_done&&reset_wait<12)begin step();reset_wait++;end
    require(reset_done&&int'(warm_resets)==warm_before+1,"CPU15_W3_GUARD_RESET_COMPLETE");
    total_resets++;repeat(3)step();require(int'(warm_resets)==warm_before+1,"CPU15_W3_GUARD_RESET_REPEAT");
    warm_reset=0;repeat(3)step();note(12);
    before_count=model_stale;reply(tag);step();require(model_stale==before_count+1,"CPU15_W3_GUARD_WARM_STALE");note(16);

    quiesce=1;reset_wait=0;while(!quiescent&&reset_wait<10)begin step();reset_wait++;end
    require(quiescent&&admission_stop&&local_rst_n,"CPU15_W3_GUARD_QUIESCENCE");
    quiesce=0;repeat(3)step();require(!quiescent&&!admission_stop,"CPU15_W3_GUARD_QUIESCENCE");note(13);
    cold_domain();occupied=8'h08;warm_reset=1;repeat(6)step();
    require(local_rst_n&&!reset_done,"CPU15_W3_GUARD_OCCUPIED_BARRIER");note(19);
    occupied=0;coherent_idle=0;repeat(6)step();require(local_rst_n&&!reset_done,"CPU15_W3_GUARD_COHERENT_BARRIER");note(20);
    coherent_idle=1;reset_wait=0;while(!reset_done&&reset_wait<12)begin step();reset_wait++;end
    require(reset_done,"CPU15_W3_GUARD_RESET_COMPLETE");total_resets++;
    warm_reset=0;repeat(3)step();

    cold_domain();
    for(int i=0;i<MAX_TAGS;i++)begin send_delayed(120+i,tag);reply(tag);end
    step();require(exhausted&&recycle_request&&admission_stop,"CPU15_W3_GUARD_EXHAUSTION");
    request_fields(150);core_req_valid=1;repeat(3)step();note(14);
    recycle_ack=1;step();repeat(3)step();
    require(recycles==1&&model_next==0&&live_count()==0,"CPU15_W3_GUARD_RECYCLE_HOLD");note(21);
    recycle_ack=0;step();tag=model_next;step();core_req_valid=0;reply(tag);step();note(15);

    for(int round=0;round<24;round++)begin
      cold_domain();
      before_count=1+random_choice(SLOTS);
      for(int i=0;i<before_count;i++)begin
        send_delayed(300+round*16+i,ids[i]);
        repeat(random_choice(3))step();
      end
      while(live_count()!=0)begin
        tag=random_choice(MAX_TAGS);while(!model_live[tag])tag=(tag+1)%MAX_TAGS;
        response_fields(tag);rsp_valid=1;core_rsp_ready=0;
        repeat(random_choice(4))step();core_rsp_ready=1;step();rsp_valid=0;
      end
      step();
    end
    note(18);
    require(cases==GUARD_POINTS&&coverage.hits()==GUARD_POINTS&&max_live==SLOTS,"CPU15_W3_GUARD_COVERAGE");
    require(total_requests==total_responses&&live_count()==0&&immediate_returns>0,"CPU15_W3_GUARD_FINAL_LEDGER");
    $display("CPU15_W3_GUARD_PASS seed=%0d slots=%0d cases=%0d checks=%0d cycles=%0d requests=%0d responses=%0d stale=%0d immediate=%0d resets=%0d recycles=%0d max_live=%0d coverage_hit=%0d coverage_defined=%0d",seed,SLOTS,cases,checks,cycles,total_requests,total_responses,total_stale,immediate_returns,total_resets,total_recycles,max_live,coverage.hits(),GUARD_POINTS);
    $finish;
  end
  initial begin #1000000;$fatal(1,"CPU15_W3_GUARD_TIMEOUT");end
endmodule
