`timescale 1ns/1ps
module cpu15_boot_epoch_barrier_tb;
  import cpu05_pkg::*;
  bit clk;
  always #5 clk=~clk;
  logic rst_n, idle, backing_release, board_valid, board_ready, b_rsp_valid, b_rsp_ready;
  logic [1:0] requests, ready, responses, rsp_ready, f_requests, f_ready, recycle, acknowledged;
  mem_req_t req[2], board_req;
  mem_rsp_t rsp[2], board_rsp;
  int checks, accepted, completed;
  cpu15_boot_epoch_barrier uut(.clk_i(clk),.rst_ni(rst_n),.recycle_request_i(recycle),
    .recycle_ack_o(acknowledged),.externally_idle_o(idle),.hart_req_valid_i(requests),
    .hart_rsp_ready_i(rsp_ready),.hart_req_ready_o(ready),.fabric_req_valid_o(f_requests),
    .fabric_req_ready_i(f_ready),.fabric_rsp_valid_i(responses),
    .board_req_fire_i(board_valid && board_ready),.board_rsp_fire_i(b_rsp_valid && b_rsp_ready),
    .board_rsp_valid_i(b_rsp_valid));
  cpu06_fabric #(.L1_LINES(4),.L2_LINES(8)) fabric(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(f_requests),.req_ready_o(f_ready),.req_i(req),
    .rsp_valid_o(responses),.rsp_ready_i(rsp_ready),.rsp_o(rsp),
    .reservation_clear_i(2'b0),.quiesce_i(2'b0),.quiesce_done_o(),.quiesce_error_o(),
    .snoop_pause_i(2'b0),.dma_req_valid_i(1'b0),.dma_req_ready_o(),.dma_req_i('0),
    .dma_rsp_valid_o(),.dma_rsp_ready_i(1'b1),.dma_rsp_o(),.msip_o(),
    .mem_req_valid_o(board_valid),.mem_req_ready_i(board_ready),.mem_req_o(board_req),
    .mem_rsp_valid_i(b_rsp_valid),.mem_rsp_ready_o(b_rsp_ready),.mem_rsp_i(board_rsp),
    .event_o(),.cache_o(),.l2_hits_o(),.l2_misses_o(),.l2_writebacks_o());
  logic board_pending;
  assign board_ready = !board_pending;
  assign b_rsp_valid = board_pending && backing_release;
  always_ff @(posedge clk)
    if(!rst_n)begin board_pending<=0;board_rsp<='0;accepted<=0;completed<=0;end
    else begin
      if(board_valid&&board_ready)begin
        board_pending<=1;
        board_rsp<='{id:board_req.id,error:0,sc_success:0,rdata:(64'hfee1_dead_0000_0000|board_req.addr)};
      end
      if(b_rsp_valid&&b_rsp_ready)board_pending<=0;
      if(|(f_requests&f_ready))accepted<=accepted+1;
      if(|(responses&rsp_ready))completed<=completed+1;
    end
  task automatic check(input logic condition,input string label);
    if(!condition)$fatal(1,"%s",label);
    checks++;
  endtask
  task automatic offer(input int h,input logic[63:0] addr,input logic[15:0] tag);
    req[h]='{addr:addr,wdata:0,wstrb:0,size:3,kind:MEM_READ,amo:0,instruction:1,id:tag};
    requests[h]=1;
  endtask
  initial begin
    rst_n=0;requests=0;rsp_ready=0;recycle=0;backing_release=0;req='{default:'0};checks=0;
    repeat(3)@(negedge clk);
    rst_n=1;
    @(negedge clk);offer(0,64'h1000,16'h1234);
    do @(posedge clk); while(!ready[0]);
    @(negedge clk);requests[0]=0;
    do @(negedge clk); while(!board_pending);
    recycle=2'b11; offer(1,64'h1080,16'h1234);
    repeat(3)begin
      @(negedge clk);
      check(acknowledged==0&&!idle&&ready==0&&f_requests==0,"epoch acknowledged while physical board response unpaid");
    end
    backing_release=1;
    do @(negedge clk); while(!responses[0]);
    repeat(3)begin
      @(negedge clk);
      check(acknowledged==0&&responses==1&&rsp[0].id==16'h1234 && rsp[0].rdata==64'hfee1_dead_0000_1000,
            "epoch acknowledged while a held old hart response still exists");
    end
    rsp_ready=1;
    @(negedge clk);rsp_ready=0;
    check(acknowledged==2'b11&&idle&&accepted==1&&completed==1&&ready==0,
          "barrier failed to stamp both requests at the drained boundary");
    recycle=0;
    do @(posedge clk);while(!ready[1]);
    @(negedge clk);requests[1]=0;
    do @(negedge clk);while(!responses[1]);
    check(responses==2&&rsp[1].id==16'h1234&&rsp[1].rdata==64'hfee1_dead_0000_1080,
          "fresh request with recycled tag did not obey the new owner and data");
    rsp_ready=2;
    @(negedge clk);rsp_ready=0;
    check(responses==0&&accepted==2&&completed==2&&idle,"recycled epoch did not cleanly drain");
    $display("CHECKED CPU15_BOOT_EPOCH_BARRIER checks=%0d accepted=%0d completed=%0d",checks,accepted,completed);
    $finish;
  end
  initial begin #10000; $fatal(1,"epoch barrier watchdog"); end
endmodule
