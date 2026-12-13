`timescale 1ns/1ps
module cpu04_backlog2_timer_tb;
  /* verilator lint_off BLKSEQ */
  import cpu04_pkg::*;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0,ready,rsp_ready=0,dma_ready,rxready,txvalid;
  bus_req_t req='0,dma_req;bus_rsp_t rsp;
  logic[7:0] txdata;logic[31:0] gpio,dma_bytes;logic[63:0] timer;
  logic soft_irq,timer_irq,ext_irq,dma_busy,accepted;
  logic[63:0] model_time,model_compare;
  bit model_enable;int checks=0,cells=0;
  cpu04_peripherals dut(.clk_i(clk),.rst_ni(rst_n),.req_i(req),.req_ready_o(ready),.rsp_o(rsp),.rsp_ready_i(rsp_ready),
    .dma_req_o(dma_req),.dma_req_ready_i(1'b0),.dma_rsp_i('0),.dma_rsp_ready_o(dma_ready),
    .uart_rx_valid_i(1'b0),.uart_rx_ready_o(rxready),.uart_rx_data_i(8'b0),.uart_tx_valid_o(txvalid),.uart_tx_ready_i(1'b0),.uart_tx_data_o(txdata),
    .gpio_i(32'b0),.gpio_o(gpio),.time_o(timer),.irq_software_o(soft_irq),.irq_timer_o(timer_irq),.irq_external_o(ext_irq),
    .dma_busy_o(dma_busy),.dma_bytes_o(dma_bytes),.mmio_accept_o(accepted));
  task automatic check(input bit okay,input string why);
    checks++;if(!okay)$fatal(1,"CPU04_B2_TIMER %s",why);
  endtask
  function automatic logic[31:0] merged(input logic[31:0] prior,value,input logic[3:0] mask);
    logic[31:0] result;result=prior;
    for(int b=0;b<4;b++)if(mask[b])result[b*8+:8]=value[b*8+:8];
    return result;
  endfunction
  always @(posedge clk) begin
    logic[31:0] old_half;
    if(!rst_n)begin model_time=0;model_compare='1;model_enable=1;end
    else begin
      if(req.valid&&ready&&req.write&&(req.addr==TIMER_BASE||req.addr==TIMER_BASE+4))begin
        // A time-half write cancels this edge's tick for the entire counter.
        old_half=req.addr[2]?model_time[63:32]:model_time[31:0];
        if(req.addr[2])model_time[63:32]=merged(old_half,req.wdata,req.wstrb);
        else model_time[31:0]=merged(old_half,req.wdata,req.wstrb);
      end else if(model_enable)model_time++;
      if(req.valid&&ready&&req.write)case(req.addr-TIMER_BASE)
        8:model_compare[31:0]=merged(model_compare[31:0],req.wdata,req.wstrb);
        12:model_compare[63:32]=merged(model_compare[63:32],req.wdata,req.wstrb);
        20:if(req.wstrb[0])model_enable=req.wdata[0];
        default:;
      endcase
    end
    #1;if(rst_n)begin
      check(timer==model_time,"full independent counter on every edge");
      check(timer_irq==(model_time>=model_compare),"exact interrupt level including intermediate half-written compare");
    end
  end
  task automatic access(input int offset,input bit wr,input logic[31:0] data,input int hold,input logic[3:0] mask=4'hf);
    logic[31:0] expected;bus_rsp_t saved;
    @(negedge clk);req='{valid:1'b1,addr:TIMER_BASE+32'(offset),write:wr,wdata:data,wstrb:mask};
    do @(posedge clk);while(!ready);
    case(offset)0:expected=model_time[31:0];4:expected=model_time[63:32];8:expected=model_compare[31:0];12:expected=model_compare[63:32];20:expected={31'b0,model_enable};default:expected=0;endcase
    // Sample on the request's pre-edge value, before the autonomous tick.
    // Read results are checked below against a pre-handshake snapshot instead.
    @(negedge clk);req.valid=0;saved=rsp;
    check(rsp.valid&&!rsp.error,"timer request produces one successful response");
    repeat(hold)begin @(negedge clk);check(rsp==saved,"response retained with no duplicated side effect");end
    rsp_ready=1;@(negedge clk);rsp_ready=0;
  endtask
  task automatic read_checked(input int offset,input int hold);
    logic[31:0] expected;bus_rsp_t saved;
    @(negedge clk);req='{valid:1'b1,addr:TIMER_BASE+32'(offset),write:1'b0,wdata:0,wstrb:0};
    while(!ready)@(negedge clk);
    case(offset)0:expected=model_time[31:0];4:expected=model_time[63:32];8:expected=model_compare[31:0];12:expected=model_compare[63:32];default:expected=0;endcase
    @(posedge clk);@(negedge clk);req.valid=0;saved=rsp;
    check(rsp.valid&&!rsp.error&&rsp.rdata==expected,"read-half is pre-acceptance snapshot");
    repeat(hold)begin @(negedge clk);check(rsp==saved,"held read snapshot stable while counter advances");end
    rsp_ready=1;@(negedge clk);rsp_ready=0;
  endtask
  initial begin
    logic[63:0] boundary,compare_value;int hold;
    repeat(3)@(negedge clk);rst_n=1;
    for(int edge_class=0;edge_class<5;edge_class++)for(int order=0;order<3;order++)for(int relation=0;relation<3;relation++)
      for(int enabled=0;enabled<2;enabled++)for(int pressure=0;pressure<3;pressure++)begin
        hold=pressure==0?0:pressure==1?1:7;
        access(20,1,0,hold);
        case(edge_class)0:boundary=0;1:boundary=64'hfffffffe;2:boundary=64'hffffffff;3:boundary=64'h100000000;default:boundary=64'hfffffffffffffffe;endcase
        access(0,1,boundary[31:0],hold);access(4,1,boundary[63:32],hold);
        compare_value=relation==0?boundary-1:relation==1?boundary:boundary+1;
        access(20,1,32'(enabled),hold);
        if(order==0)begin access(8,1,compare_value[31:0],hold);access(12,1,compare_value[63:32],hold);end
        else if(order==1)begin access(12,1,compare_value[63:32],hold);access(8,1,compare_value[31:0],hold);end
        else begin access(8,1,'1,hold);access(12,1,compare_value[63:32],hold);access(8,1,compare_value[31:0],hold);end
        read_checked(0,hold);read_checked(4,hold);read_checked(8,hold);read_checked(12,hold);
        repeat(4)@(negedge clk);
        $display("B2_CELL group=timer key=%0d/%0d/%0d/%0d/%0d",edge_class,order,relation,enabled,pressure);cells++;
      end
    $display("B2_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
  logic unused_signals;assign unused_signals=^{dma_req,dma_ready,rxready,txvalid,txdata,gpio,dma_bytes,soft_irq,ext_irq,dma_busy,accepted};
endmodule
