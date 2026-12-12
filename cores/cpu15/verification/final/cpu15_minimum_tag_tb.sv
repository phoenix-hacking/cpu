`timescale 1ns/1ps
module cpu15_minimum_tag_tb #(parameter int LIMIT=1);
  import cpu05_pkg::*;
  int seed=1;
  logic clk; initial begin clk=0;forever #5 clk=~clk;end
  logic rst=0,quiesce=0,warm=0,external_idle=0;
  logic[7:0] occupied=0;
  logic recycle,ack=0,stop,local_up,quiescent,done;
  logic cvalid=0,cready,crvalid,crready=1,pvalid,pready=1,prvalid=0,prready;
  mem_req_t cr='0,pr; mem_rsp_t cs,ps='0;
  logic outstanding,exhausted;
  logic[63:0] ac,co,st,wr,recycles; logic[16:0] tags;
  int checked=0,zero_latency=0,delayed=0,reset_edges=0;
  bit used[LIMIT];
  cpu15_policy_warm_epoch_guard #(.SLOTS(4),.MAX_TAGS(LIMIT),.OCCUPIED(8)) dut(
   .clk_i(clk),.cold_rst_ni(rst),.quiesce_i(quiesce),.warm_reset_i(warm),.occupied_i(occupied),
   .external_coherent_idle_i(external_idle),.recycle_request_o(recycle),.recycle_ack_i(ack),
   .admission_stop_o(stop),.local_rst_no(local_up),.quiescent_o(quiescent),.reset_done_o(done),
   .core_req_valid_i(cvalid),.core_req_ready_o(cready),.core_req_i(cr),
   .core_rsp_valid_o(crvalid),.core_rsp_ready_i(crready),.core_rsp_o(cs),
   .req_valid_o(pvalid),.req_ready_i(pready),.req_o(pr),.rsp_valid_i(prvalid),.rsp_ready_o(prready),.rsp_i(ps),
   .outstanding_o(outstanding),.tag_exhausted_o(exhausted),.accepted_o(ac),.completed_o(co),
   .stale_o(st),.warm_resets_o(wr),.recycles_o(recycles),.allocated_tags_o(tags));
  task automatic ck(input bit ok,input string id);
    if(!ok)$fatal(1,"%s check=%0d",id,checked);
    checked++;
  endtask
  function automatic logic[15:0] local_id(input int i);
    return 16'(i%113+100);
  endfunction
  function automatic logic[63:0] payload(input int i);
    return 64'hfeed_0123_0000_0000 | 64'(i);
  endfunction
  task automatic set_request(input logic[15:0] id);
    cvalid=1;cr='0;cr.id=id;cr.kind=MEM_READ;cr.addr=64'h8000_0020;cr.size=3;
  endtask
  task automatic set_return(input int i);
    prvalid=1;ps='0;ps.id=16'(i);ps.rdata=payload(i);
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    $display("CPU15_MINIMUM_TAG_BEGIN seed=%0d slots=%0d",seed,LIMIT);
    repeat(2)@(negedge clk);
    rst=1;
    for(int i=0;i<LIMIT;i++)begin
      set_request(local_id(i));
      if(i<LIMIT-1)set_return(i);else prvalid=0;
      #1;
      ck(pvalid&&cready&&pr.id==16'(i)&&!used[int'(pr.id)]&&!exhausted&&!recycle,"CPU15_FULL_TAG_UNIQUE");
      used[int'(pr.id)]=1;
      if(i<LIMIT-1)begin
        ck(crvalid&&prready&&cs.id==local_id(i)&&cs.rdata==payload(i),"CPU15_FULL_TAG_FRESH_OWNER");
        zero_latency++;
      end else begin
        ck(!crvalid,"CPU15_FULL_TAG_EARLY_RETURN");
      end
      @(posedge clk);#1;
      ck(ac==64'(i)+1&&tags==17'(i+1),"CPU15_FULL_TAG_EDGE_ACCOUNTING");
      @(negedge clk);
    end
    foreach(used[i])ck(used[i],"CPU15_FULL_TAG_GAP");
    set_request(16'h2222);occupied=1;
    // Hold an old owner while the entire physical namespace is exhausted.
    repeat(1+seed%7)begin
      #1;ck(exhausted&&outstanding&&!pvalid&&!cready&&!recycle,"CPU15_MIN_TAG_OLD_LIVE");
      @(negedge clk);
    end
    for(int j=0;j<1;j++)begin
      int i;
      i=LIMIT-1;
      set_return(i);#1;
      ck(exhausted&&outstanding&&!pvalid&&!cready&&!recycle,"CPU15_FULL_TAG_PREMATURE_RECYCLE");
      ck(crvalid&&prready&&cs.id==local_id(i)&&cs.rdata==payload(i),"CPU15_FULL_TAG_DELAYED_OWNER");
      delayed++;@(posedge clk);#1;
      @(negedge clk);
    end
    set_return(LIMIT-1);crready=0;#1;
    ck(!pvalid&&!cready&&!crvalid&&prready&&!recycle,"CPU15_FULL_TAG_STALE_ROUTING");
    @(posedge clk);#1;
    ck(!outstanding&&ac==64'(LIMIT)&&co==64'(LIMIT)&&st==1,"CPU15_FULL_TAG_DRAIN_ACCOUNTING");
    @(negedge clk);prvalid=0;warm=1;
    // The waiting new local offer has never owned an external tag.
    #1;ck(!recycle&&!pvalid&&!cready&&!done,"CPU15_FULL_TAG_PROVIDER_NOT_IDLE");
    @(posedge clk);#1;
    @(negedge clk);external_idle=1;#1;
    ck(recycle&&!pvalid&&!cready&&ac==64'(LIMIT)&&!done,"CPU15_FULL_TAG_PROVIDER_CERTIFICATE");
    ack=1;@(posedge clk);#1;
    ck(!pvalid&&!cready&&!recycle&&tags==0&&recycles==1&&!done,"CPU15_FULL_TAG_ACK_HOLD");
    repeat(3)begin
      @(negedge clk);#1;
      ck(!pvalid&&!cready&&!recycle&&ac==64'(LIMIT)&&!done,"CPU15_FULL_TAG_ACK_HOLD");
      @(posedge clk);#1;
    end
    @(negedge clk);ack=0;#1;
    ck(!pvalid&&!cready&&ac==64'(LIMIT),"CPU15_FULL_TAG_RELEASE_EDGE");
    @(posedge clk);#1;
    @(negedge clk);
    // This is a fresh provider response in the certified new epoch.
    set_return(0);ps.rdata=64'hbead_ffee_1234_5678;#1;
    ck(pvalid&&cready&&pr.id==0&&crvalid&&!prready&&cs.id==16'h2222&&cs.rdata==64'hbead_ffee_1234_5678,"CPU15_FULL_TAG_RECYCLED_OWNER");
    @(posedge clk);#1;ck(ac==64'(LIMIT)+1&&co==64'(LIMIT)&&outstanding,"CPU15_FULL_TAG_HELD_OWNER");
    @(negedge clk);cvalid=0;crready=1;#1;
    ck(crvalid&&prready&&cs.id==16'h2222&&cs.rdata==64'hbead_ffee_1234_5678,"CPU15_FULL_TAG_BACKPRESSURE_OWNER");
    @(posedge clk);#1;
    @(negedge clk);prvalid=0;occupied=0;
    begin
      bit finished;
      repeat(12)begin
        #1;if(!local_up)reset_edges++;
        if(done)begin finished=1;break;end
        @(posedge clk);#1;@(negedge clk);
      end
      ck(finished,"CPU15_FULL_TAG_NO_WARM_COMPLETION");
      ck(reset_edges==2&&wr==1&&!outstanding&&co==64'(LIMIT)+1&&st==1&&recycles==1,"CPU15_FULL_TAG_WARM_ORDER");
      $display("CPU15_MINIMUM_TAG_PASS unique=%0d zero_latency=%0d delayed=%0d stale=%0d recycled=%0d warm=%0d reset_edges=%0d checks=%0d",LIMIT,zero_latency,delayed,st,recycles,wr,reset_edges,checked);
    end
    $finish;
  end
  initial begin #2000000;$fatal(1,"CPU15_FULL_TAG_TIMEOUT");end
endmodule
