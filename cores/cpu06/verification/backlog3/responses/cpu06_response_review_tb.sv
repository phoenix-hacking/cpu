`timescale 1ns/1ps
// Independent accepted-owner records at every fabric response boundary.
// Negative passive observations replay an actual earlier reply; expected
// ownership/data are never changed to manufacture a rejection.
module cpu06_response_review_tb;
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  bit clk; initial clk=0; always #5 clk=~clk;
  logic rst_n=0;
  logic [1:0] req_valid=0,req_ready,rsp_valid,rsp_ready=0;
  mem_req_t requests[2]; mem_rsp_t responses[2];
  logic dma_valid=0,dma_ready,dma_rsp_valid,dma_rsp_ready=0;
  mem_req_t dma_request;mem_rsp_t dma_response;
  logic memory_valid,memory_ready,memory_rsp_valid,memory_rsp_ready;
  mem_req_t memory_request,memory_saved;mem_rsp_t memory_response;
  logic [1:0] quiesce_done,quiesce_error,msip;
  coherence_event_t event_record;cache_entry_t entries[2][2];
  logic [63:0] hits,misses,writebacks;
  bit memory_pending;int memory_delay,cycles,max_delay=0,seed=1;
  int negative_channel=-1,negative_kind=0;bit injected;
  bit pending[4],captured[4];mem_req_t accepted[4];mem_rsp_t saved[4];
  bit l1_pending[2],l1_captured[2];l1_cmd_t l1_commands[2];
  l1_rsp_t l1_expected[2],l1_saved[2];cache_entry_t model_entries[2][2];
  int accepted_count[6],response_count[6],checks=0,cells=0;
  mem_rsp_t forced_l2;

  cpu06_fabric #(.L1_LINES(2),.L2_LINES(2)) dut(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(requests),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(responses),
    .reservation_clear_i(2'b00),.quiesce_i(2'b00),.quiesce_done_o(quiesce_done),
    .quiesce_error_o(quiesce_error),.snoop_pause_i(2'b00),
    .dma_req_valid_i(dma_valid),.dma_req_ready_o(dma_ready),.dma_req_i(dma_request),
    .dma_rsp_valid_o(dma_rsp_valid),.dma_rsp_ready_i(dma_rsp_ready),.dma_rsp_o(dma_response),
    .msip_o(msip),.mem_req_valid_o(memory_valid),.mem_req_ready_i(memory_ready),
    .mem_req_o(memory_request),.mem_rsp_valid_i(memory_rsp_valid),.mem_rsp_ready_o(memory_rsp_ready),
    .mem_rsp_i(memory_response),.event_o(event_record),.cache_o(entries),
    .l2_hits_o(hits),.l2_misses_o(misses),.l2_writebacks_o(writebacks));

  function automatic logic [63:0] value_at(input logic [63:0] address);
    return 64'h89abcdef01234567 ^ (address & ~64'd7);
  endfunction
  task automatic need(input bit ok,input string why);
    checks++;if(!ok)$fatal(1,"CPU06_RESPONSE_REVIEW %s",why);
  endtask
  task automatic start_owner(input int channel,input mem_req_t request);
    need(!pending[channel],$sformatf("second owner channel=%0d",channel));
    need(request.kind==MEM_READ&&request.size==3,$sformatf("read stimulus channel=%0d",channel));
    pending[channel]=1;accepted[channel]=request;accepted_count[channel]++;
  endtask
  task automatic finish_owner(input int channel,input mem_rsp_t reply);
    checks++;
    if(!pending[channel])$fatal(1,"CPU06_RESPONSE_REVIEW_NO_OWNER channel=%0d",channel);
    if(reply.id!=accepted[channel].id)$fatal(1,"CPU06_RESPONSE_REVIEW_ID channel=%0d",channel);
    need(!reply.error&&!reply.sc_success&&reply.rdata==value_at(accepted[channel].addr),
         $sformatf("read data/type channel=%0d",channel));
    pending[channel]=0;response_count[channel]++;
  endtask
  task automatic observe_reply(input int channel,input mem_rsp_t actual);
    mem_rsp_t observation;
    observation=actual;
    if(negative_channel==channel&&negative_kind==1&&captured[channel]&&!injected&&
       saved[channel].id!=accepted[channel].id)begin
      observation=saved[channel];injected=1;
      $display("CHANNEL_REPLAY channel=%0d kind=1 old_id=%0d active_id=%0d",channel,saved[channel].id,accepted[channel].id);
    end
    finish_owner(channel,observation);
    if(!captured[channel])begin saved[channel]=actual;captured[channel]=1;end
    if(negative_channel==channel&&negative_kind==0&&!injected)begin
      injected=1;
      $display("CHANNEL_REPLAY channel=%0d kind=0 old_id=%0d active=0",channel,saved[channel].id);
      finish_owner(channel,saved[channel]);
    end
  endtask
  task automatic l1_finish(input int hart,input l1_rsp_t observation);
    int index;bit hit;
    checks++;
    if(!l1_pending[hart])$fatal(1,"CPU06_RESPONSE_REVIEW_NO_OWNER channel=%0d",hart+4);
    if(observation!==l1_expected[hart])$fatal(1,"CPU06_RESPONSE_REVIEW_L1_PAYLOAD channel=%0d",hart+4);
    index=int'(l1_commands[hart].addr[4]);hit=l1_expected[hart].hit;
    case(l1_commands[hart].op)
      L1_SHARE:if(hit)model_entries[hart][index].state=MSI_S;
      L1_INVALIDATE:if(hit)model_entries[hart][index].state=MSI_I;
      L1_INSTALL_S,L1_INSTALL_M:begin
        model_entries[hart][index].state=l1_commands[hart].op==L1_INSTALL_M?MSI_M:MSI_S;
        model_entries[hart][index].base={l1_commands[hart].addr[63:4],4'b0};
        model_entries[hart][index].data=l1_commands[hart].data;
      end
      default:;
    endcase
    l1_pending[hart]=0;response_count[hart+4]++;
  endtask

  always @(negedge clk) begin
    memory_ready=rst_n&&!memory_pending&&!memory_rsp_valid&&
      (max_delay==0||cycles%5!=1);
    // These two controls modify the actual internal response wire, so the
    // unchanged production fabric assertion, not the passive monitor, rejects.
    if(rst_n&&negative_channel==3&&negative_kind>=2&&!injected&&dut.l2_rsp_valid&&dut.l2_rsp_ready)begin
      if(negative_kind==3||(captured[3]&&saved[3].id!=accepted[3].id))begin
        forced_l2=negative_kind==2?saved[3]:dut.l2_rsp;
        if(negative_kind==3)forced_l2.sc_success=1;
        $display("CHANNEL_WIRE_INJECT channel=3 kind=%0d old_id=%0d active_id=%0d",negative_kind,forced_l2.id,accepted[3].id);
        force dut.l2_rsp=forced_l2;
        injected=1;
      end
    end
  end
  always @(posedge clk) begin
    if(!rst_n)begin
      memory_pending=0;memory_rsp_valid<=0;memory_response<='0;memory_saved='0;memory_delay=0;
      for(int n=0;n<4;n++)begin pending[n]=0;captured[n]=0;accepted[n]='0;saved[n]='0;end
      for(int h=0;h<2;h++)begin
        l1_pending[h]=0;l1_captured[h]=0;l1_commands[h]='0;l1_expected[h]='0;l1_saved[h]='0;
        for(int index=0;index<2;index++)model_entries[h][index]='0;
      end
      for(int n=0;n<6;n++)begin accepted_count[n]=0;response_count[n]=0;end
    end else begin
      cycles++;
      for(int h=0;h<2;h++)if(req_valid[h]&&req_ready[h])start_owner(h,requests[h]);
      if(dma_valid&&dma_ready)start_owner(2,dma_request);
      if(dut.l2_req_valid&&dut.l2_req_ready)start_owner(3,dut.l2_req);
      for(int h=0;h<2;h++)begin
        if(dut.l1_cmd_valid[h]&&dut.l1_cmd_ready[h])begin
          int index;
          need(!l1_pending[h],$sformatf("second L1 owner channel=%0d",h+4));
          l1_pending[h]=1;l1_commands[h]=dut.l1_cmd[h];index=int'(dut.l1_cmd[h].addr[4]);
          l1_expected[h]='0;l1_expected[h].entry=model_entries[h][index];
          l1_expected[h].hit=model_entries[h][index].state!=MSI_I&&
            model_entries[h][index].base=={dut.l1_cmd[h].addr[63:4],4'b0};
          accepted_count[h+4]++;
        end
        if(dut.l1_rsp_valid[h]&&dut.l1_rsp_ready[h])begin
          l1_rsp_t actual,observation;
          actual=dut.l1_rsp[h];observation=actual;
          if(negative_channel==h+4&&negative_kind==1&&l1_captured[h]&&!injected&&
             l1_saved[h]!==l1_expected[h])begin
            observation=l1_saved[h];injected=1;
            $display("CHANNEL_REPLAY channel=%0d kind=1 old_state=%0d active_state=%0d",h+4,l1_saved[h].entry.state,l1_expected[h].entry.state);
          end
          l1_finish(h,observation);
          if(!l1_captured[h])begin l1_saved[h]=actual;l1_captured[h]=1;end
          if(negative_channel==h+4&&negative_kind==0&&!injected)begin
            injected=1;$display("CHANNEL_REPLAY channel=%0d kind=0 active=0",h+4);
            l1_finish(h,l1_saved[h]);
          end
        end
      end
      for(int h=0;h<2;h++)if(rsp_valid[h]&&rsp_ready[h])observe_reply(h,responses[h]);
      if(dma_rsp_valid&&dma_rsp_ready)observe_reply(2,dma_response);
      if(dut.l2_rsp_valid&&dut.l2_rsp_ready)begin
        if(negative_channel!=3||negative_kind<2||!injected)observe_reply(3,dut.l2_rsp);
      end
      if(memory_rsp_valid&&memory_rsp_ready)memory_rsp_valid<=0;
      if(memory_valid&&memory_ready)begin
        need(!memory_pending&&!memory_rsp_valid,"one external owner");
        need(memory_request.kind==MEM_READ,"external read kind");
        memory_pending=1;memory_saved=memory_request;
        memory_delay=max_delay==0?0:(cycles*7+seed)%(max_delay+1);
      end else if(memory_pending&&!memory_rsp_valid)begin
        if(memory_delay!=0)memory_delay--;
        else begin
          memory_response<='0;memory_response.id<=memory_saved.id;
          memory_response.rdata<=value_at(memory_saved.addr);memory_rsp_valid<=1;memory_pending=0;
        end
      end
    end
  end

  task automatic access(input int master,input logic[15:0] id,input logic[63:0] address,input int hold);
    mem_req_t request;int watchdog;
    request='0;request.kind=MEM_READ;request.size=3;request.id=id;request.addr=address;
    @(negedge clk);
    if(master==2)begin dma_request=request;dma_valid=1;end
    else begin requests[master]=request;req_valid[master]=1;end
    watchdog=0;
    do begin @(posedge clk);watchdog++;need(watchdog<10000,"accepted request makes progress");end
    while(!(master==2?dma_ready:req_ready[master]));
    @(negedge clk);if(master==2)dma_valid=0;else req_valid[master]=0;
    watchdog=0;
    do begin @(negedge clk);watchdog++;need(watchdog<10000,"response makes progress");end
    while(!(master==2?dma_rsp_valid:rsp_valid[master]));
    repeat(hold)@(negedge clk);
    if(master==2)dma_rsp_ready=1;else rsp_ready[master]=1;
    @(negedge clk);if(master==2)dma_rsp_ready=0;else rsp_ready[master]=0;
    need(!pending[master],"returned owner checked exactly once");
  endtask
  initial begin
    logic[15:0] ids[4];logic[63:0] address;
    cycles=0;injected=0;memory_ready=0;memory_rsp_valid=0;
    ids='{16'hfffe,16'hffff,16'h0000,16'h0001};requests[0]='0;requests[1]='0;dma_request='0;
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    void'($value$plusargs("NEG_CHANNEL=%d",negative_channel));void'($value$plusargs("NEG_KIND=%d",negative_kind));
    repeat(3)@(negedge clk);rst_n=1;
    for(int master=0;master<3;master++)for(int gap=0;gap<2;gap++)for(int generation=0;generation<4;generation++)begin
      repeat(gap==0?0:7)@(negedge clk);
      address=(master==2?64'h20000000:64'h80000000)+64'(generation*64+gap*8);
      access(master,ids[generation],address,gap==0?0:7);
      $display("CHANNEL_CELL master=%0d gap=%0d generation=%0d",master,gap,generation);cells++;
    end
    repeat(3)@(negedge clk);
    for(int n=0;n<6;n++)begin
      need(accepted_count[n]>0&&accepted_count[n]==response_count[n],$sformatf("all owners complete channel=%0d",n));
      $display("CHANNEL_COUNTS channel=%0d accepted=%0d completed=%0d",n,accepted_count[n],response_count[n]);
    end
    need(negative_channel==-1,"negative stimulus was not exercised");
    $display("CPU06_RESPONSE_REVIEW_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
  initial begin #10000000;$fatal(1,"CPU06_RESPONSE_REVIEW_TIMEOUT");end
endmodule
