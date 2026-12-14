`timescale 1ns/1ps
// Independent boundary tests: drive architectural CSR transactions and bus
// requests, check specified values/effects, never call a DUT reference helper.
module cpu04_backlog3_device_tb;
  import cpu04_pkg::*;
  logic clk;
  always #5 clk=~clk;
  logic rst_n=0;
  logic cv=0,cr=0,cw=0,cc=0,retired=0,tv=0,mret=0;
  logic [11:0] ca=0;
  logic [1:0] cop=0;
  logic [31:0] cs=0,rd,pc=0,cause=0,tval=0;
  logic illegal,msi=0,mti=0,mei=0,ip,iw,mi,wi;
  logic [31:0] ic,vector,epc;
  logic [1:0] priv,dpriv;
  /* verilator lint_off UNUSEDSIGNAL */
  csr_state_t state; // Individual obligations inspect relevant fields below.
  /* verilator lint_on UNUSEDSIGNAL */
  logic [31:0] pa=0;
  logic [4:0] pn=4;
  logic pw=0,px=0,allow;
  logic [1:0] pp=PRIV_U;
  bus_req_t driven[3],requests[3],dma_req,mem_req,io_req;
  bus_rsp_t responses[3],mem_rsp,io_rsp;
  logic [2:0] ready,rsp_ready,driven_rsp_ready=0;
  logic dma_override=0,dma_ready,mem_ready,mem_rsp_ready,io_ready,io_rsp_ready;
  /* verilator lint_off UNUSEDSIGNAL */
  bus_observe_t obs;
  /* verilator lint_on UNUSEDSIGNAL */
  logic rxvalid=0,rxready,txvalid,txready=0;
  logic [7:0] rxdata=0,txdata;
  logic [31:0] gpio_in=0,gpio_out,dma_bytes;
  logic [63:0] timer;
  logic soft_irq,timer_irq,ext_irq,dma_busy,mmio_accept;
  byte unsigned memory[81920];
  byte unsigned console[$];
  logic memory_pending;
  int delay_q;
  logic [31:0] memory_data;
  logic memory_error;
  int clocks,accepted_memory,dma_writes,accepted_mmio,checks=0;
  logic inject_error=0;
  logic [31:0] value;
  int before_count;
  int hold_response=0,accept_delay=0,response_delay=0;
  bit block_memory=0;
  bit mutate_uart=0;
  bit resource_tracking=0;int completed_ahead[3];int maximum_owned;
  // Ordered testbench accounting deliberately uses blocking updates.
  /* verilator lint_off BLKSEQ */
  always @(posedge clk)if(rst_n&&resource_tracking)begin
    int owners;owners=0;
    for(int h=0;h<3;h++)begin
      if(responses[h].valid)owners++;
      if(!driven[h].valid||ready[h])completed_ahead[h]=0;
      else for(int j=0;j<3;j++)if(j!=h&&responses[j].valid&&rsp_ready[j])completed_ahead[h]++;
      if(completed_ahead[h]>2)$fatal(1,"CPU04_B3_ARB_BOUNDED_WAIT");
    end
    if(owners>maximum_owned)maximum_owned=owners;
    if(owners>1)$fatal(1,"CPU04_B3_ARB_SINGLE_OWNER");
  end
  /* verilator lint_on BLKSEQ */
  // Dedicated real PMP instance for the full finite edge product. Its oracle
  // is specified by unencoded byte intervals, independently of the RTL's
  // TOR/NA4/NAPOT decoder and first-intersection implementation.
  logic [PMP_ENTRIES-1:0][7:0] edge_cfg='0;
  logic [PMP_ENTRIES-1:0][31:0] edge_addr='0;
  logic [1:0] edge_privilege=PRIV_U;
  logic [31:0] edge_address=0;
  logic [4:0] edge_bytes=0;
  logic edge_write=0,edge_execute=0,edge_allow;
  int edge_hits[3][6][2][2][3][4][6];
  int edge_allowed[3][6][2][2][3][4][6];
  int edge_checks=0;

  cpu04_csr csr (
    .clk_i(clk),.rst_ni(rst_n),.csr_valid_i(cv),.csr_addr_i(ca),.csr_op_i(cop),
    .csr_source_i(cs),.csr_read_i(cr),.csr_write_i(cw),.csr_commit_i(cc),
    .csr_rdata_o(rd),.csr_illegal_o(illegal),.retire_success_i(retired),
    .trap_valid_i(tv),.trap_pc_i(pc),.trap_cause_i(cause),.trap_tval_i(tval),
    .mret_commit_i(mret),.irq_software_i(msi),.irq_timer_i(mti),.irq_external_i(mei),
    .time_i(timer),.irq_pending_o(ip),.irq_wake_o(iw),.irq_cause_o(ic),
    .trap_vector_o(vector),.mret_pc_o(epc),.mret_illegal_o(mi),.wfi_illegal_o(wi),
    .privilege_o(priv),.data_privilege_o(dpriv),.state_o(state)
  );
  cpu04_pmp pmp (.cfg_i(state.pmpcfg),.addr_i(state.pmpaddr),.privilege_i(pp),
    .address_i(pa),.bytes_i(pn),.write_i(pw),.execute_i(px),.allow_o(allow));
  cpu04_pmp edge_pmp (.cfg_i(edge_cfg),.addr_i(edge_addr),.privilege_i(edge_privilege),
    .address_i(edge_address),.bytes_i(edge_bytes),.write_i(edge_write),
    .execute_i(edge_execute),.allow_o(edge_allow));
  assign requests[0]=driven[0];
  assign requests[1]=driven[1];
  assign requests[2]=dma_override ? driven[2] : dma_req;
  assign rsp_ready={dma_override ? driven_rsp_ready[2] : dma_ready,driven_rsp_ready[1:0]};
  cpu04_fabric fabric (.clk_i(clk),.rst_ni(rst_n),.master_req_i(requests),
    .master_req_ready_o(ready),.master_rsp_o(responses),.master_rsp_ready_i(rsp_ready),
    .mem_req_o(mem_req),.mem_req_ready_i(mem_ready),.mem_rsp_i(mem_rsp),.mem_rsp_ready_o(mem_rsp_ready),
    .mmio_req_o(io_req),.mmio_req_ready_i(io_ready),.mmio_rsp_i(io_rsp),.mmio_rsp_ready_o(io_rsp_ready),.observe_o(obs));
  cpu04_peripherals devices (.clk_i(clk),.rst_ni(rst_n),.req_i(io_req),.req_ready_o(io_ready),
    .rsp_o(io_rsp),.rsp_ready_i(io_rsp_ready),.dma_req_o(dma_req),.dma_req_ready_i(ready[2]),
    .dma_rsp_i(responses[2]),.dma_rsp_ready_o(dma_ready),.uart_rx_valid_i(rxvalid),
    .uart_rx_ready_o(rxready),.uart_rx_data_i(rxdata),.uart_tx_valid_o(txvalid),
    .uart_tx_ready_i(txready),.uart_tx_data_o(txdata),.gpio_i(gpio_in),.gpio_o(gpio_out),
    .time_o(timer),.irq_software_o(soft_irq),.irq_timer_o(timer_irq),.irq_external_o(ext_irq),
    .dma_busy_o(dma_busy),.dma_bytes_o(dma_bytes),.mmio_accept_o(mmio_accept));

  function automatic int index_of(input logic [31:0] a);
    if (a < 32'h10000) return int'(a);
    if (a >= 32'h20000000 && a < 32'h20004000) return 65536+int'(a-32'h20000000);
    return -1;
  endfunction
  assign mem_ready=!block_memory && !memory_pending && !mem_rsp.valid && (accept_delay==0 || clocks%(accept_delay+1)==0);
  always @(posedge clk) begin
    if (!rst_n) begin
      memory_pending<=0; mem_rsp<='0; clocks<=0; delay_q<=0;
      memory_data<=0;memory_error<=0;
      accepted_memory<=0; dma_writes<=0; accepted_mmio<=0;
      console.delete();
    end else begin
      clocks<=clocks+1;
      if (mmio_accept) accepted_mmio<=accepted_mmio+1;
      if (txvalid && txready) console.push_back(txdata ^ (mutate_uart ? 8'h1 : 8'h0));
      if (mem_rsp.valid && mem_rsp_ready) mem_rsp.valid<=0;
      if (memory_pending) begin
        if (delay_q==0) begin
          mem_rsp.valid<=1; mem_rsp.rdata<=memory_data; mem_rsp.error<=memory_error; memory_pending<=0;
        end else delay_q<=delay_q-1;
      end
      if (mem_req.valid && mem_ready) begin
        int location;
        logic err;
        location=index_of(mem_req.addr);
        err=location<0 || (inject_error && mem_req.addr==32'h20000200);
        accepted_memory<=accepted_memory+1;
        memory_pending<=1; delay_q<=response_delay;
        memory_error<=err;
        memory_data<=err ? 0 : {memory[location+3],memory[location+2],memory[location+1],memory[location]};
        if (mem_req.write && !err) begin
          if (obs.master==2) dma_writes<=dma_writes+1;
          for (int lane=0; lane<4; lane++)
            if (mem_req.wstrb[lane]) memory[location+lane]<=mem_req.wdata[lane*8+:8];
        end
      end
    end
  end

  task automatic check(input bit condition,input string label);
    if (!condition) $fatal(1,"CPU04 UNIT: %s",label);
    checks++;
  endtask
  task automatic ticks(input int count);
    repeat(count) begin @(posedge clk); #1; end
  endtask
  task automatic csr_access(input logic [11:0] a,input logic [1:0] op,
    input logic [31:0] operand,input bit read_enable,input bit write_enable,
    input bit expect_illegal,output logic [31:0] result);
    @(negedge clk);
    ca=a;cop=op;cs=operand;cr=read_enable;cw=write_enable;cv=1;
    #1;
    check(illegal===expect_illegal,$sformatf("CSR %03x legality",a));
    result=rd;
    cc=!expect_illegal;retired=!expect_illegal;
    @(posedge clk);#1;
    @(negedge clk);cv=0;cc=0;retired=0;
  endtask
  task automatic csr_write(input logic [11:0] a,input logic [31:0] data);
    logic [31:0] unused_result;
    csr_access(a,2'b01,data,0,1,0,unused_result);
  endtask
  task automatic pmp_check(input logic [31:0] address,input logic [4:0] bytes,
    input logic [1:0] mode,input bit write_access,input bit execute_access,input bit expected,input string label);
    pa=address;pn=bytes;pp=mode;pw=write_access;px=execute_access;#1;
    check(allow===expected,label);
  endtask
  task automatic bus_access(input logic [1:0] master,input logic [31:0] address,
    input bit write_access,input logic [31:0] data,input logic [3:0] mask,
    input bit expected_error,output logic [31:0] result);
    bus_rsp_t held;
    @(negedge clk);
    driven[master]='{valid:1,addr:address,write:write_access,wdata:data,wstrb:mask};
    do begin @(posedge clk); end while(!ready[master]);
    @(negedge clk);driven[master].valid=0;
    while(!responses[master].valid) begin @(negedge clk); end
    held=responses[master];
    // A responder must not execute a read-clear/pop/write again while held.
    repeat(hold_response) begin @(posedge clk);#1;check(responses[master]===held,"response held under backpressure");end
    check(held.error===expected_error,$sformatf("bus %08x error",address));
    result=held.rdata;
    @(negedge clk);driven_rsp_ready[master]=1;
    @(posedge clk);#1;
    @(negedge clk);driven_rsp_ready[master]=0;
  endtask
  task automatic write_reg(input logic [31:0] address,input logic [31:0] data);
    logic [31:0] unused_result;
    bus_access(1,address,1,data,4'hf,0,unused_result);
  endtask
  task automatic read_reg(input logic [31:0] address,output logic [31:0] result);
    bus_access(1,address,0,0,0,0,result);
  endtask
  task automatic dma_descriptor(input logic [31:0] source,destination,length);
    write_reg(32'h10003000,source);write_reg(32'h10003004,destination);
    write_reg(32'h10003008,length);write_reg(32'h1000300c,1);
  endtask
  task automatic wait_dma;
    int n;
    n=0;
    while(dma_busy && n<5000) begin ticks(1);n++;end
    check(!dma_busy,"DMA progress under fair memory responses");
  endtask
  task automatic push_rx(input byte unsigned data);
    @(negedge clk);rxdata=data;rxvalid=1;
    do begin @(posedge clk);end while(!rxready);
    @(negedge clk);rxvalid=0;
  endtask


  task automatic cold;
    @(negedge clk);rst_n=0;
    for(int n=0;n<3;n++)driven[n]='0;
    driven_rsp_ready=0;dma_override=0;txready=0;rxvalid=0;gpio_in=0;
    cv=0;cc=0;retired=0;tv=0;mret=0;inject_error=0;block_memory=0;
    ticks(3);@(negedge clk);rst_n=1;ticks(3);
  endtask
  task automatic uart_matrix;
    int count,delays[3];logic[31:0] x,st;bit expected_irq;
    delays='{0,3,13};
    for(int direction=0;direction<2;direction++)for(int occupancy=0;occupancy<3;occupancy++)
      for(int delay=0;delay<3;delay++)for(int enabled=0;enabled<2;enabled++)for(int bad=0;bad<2;bad++)begin
        cold();count=occupancy==0?0:occupancy==1?2:4;hold_response=delays[delay];
        write_reg(32'h1000000c,32'(enabled)<<(direction==0?1:0));
        for(int n=0;n<count;n++)begin
          if(direction==0)write_reg(32'h10000000,32'h41+32'(n));
          else push_rx(8'h51+8'(n));
        end
        check(ext_irq==(enabled!=0&&(direction==0?count==0:count!=0)),"UART initial level interrupt");
        if(direction==1&&count==4)check(!rxready,"full RX backpressures source");
        if(bad!=0)begin
          bus_access(1,direction==0?32'h10000008:32'h10000004,1,32'hff,15,1,x);
          read_reg(32'h10000008,st);
          check((direction==0?st[2:0]:st[10:8])==3'(count),"rejected register write has no FIFO effect");
        end else if(direction==0)begin
          fork
            bus_access(1,32'h10000000,1,32'h41+32'(count),15,0,x);
            begin ticks(7);@(negedge clk);txready=1;end
          join
          ticks(20);@(negedge clk);txready=0;
          check(console.size()==count+1,"UART exact accepted byte count");
          for(int n=0;n<count+1;n++)check(console[n]==8'h41+8'(n),"UART ordered byte payload");
          check(ext_irq==(enabled!=0),"TX empty level transition");
        end else begin
          bus_access(1,32'h10000004,0,0,0,0,x);
          check(x==(count==0?0:32'h80000051),"RXDATA snapshot and single pop");
          read_reg(32'h10000008,st);check(st[10:8]==3'(count==0?0:count-1),"held read clears exactly one byte");
          expected_irq=enabled!=0&&count>1;check(ext_irq==expected_irq,"RX level after single pop");
          for(int n=1;n<count;n++)begin read_reg(32'h10000004,x);check(x==32'h80000051+32'(n),"remaining RX byte order");end
          check(!ext_irq,"RX IRQ clears after last byte");
        end
        $display("B3_CELL group=uart key=%0d/%0d/%0d/%0d/%0d",direction,occupancy,delay,enabled,bad);
      end
  endtask
  task automatic gpio_matrix;
    logic[31:0] x,expected;int delays[3];
    delays='{0,3,13};
    for(int op=0;op<4;op++)for(int edge_present=0;edge_present<2;edge_present++)for(int delay=0;delay<3;delay++)
      for(int enabled=0;enabled<2;enabled++)for(int lane=0;lane<4;lane++)begin
        cold();hold_response=delays[delay];write_reg(32'h10002008,enabled!=0?32'hffffffff:0);
        @(negedge clk);gpio_in=edge_present!=0?32'h01010101:0;ticks(6);
        check(ext_irq==(enabled!=0&&edge_present!=0),"GPIO enabled rising IRQ");
        case(op)
          0:begin
            bus_access(1,32'h10002000,1,32'hfedcba98,4'(1<<lane),0,x);
            expected=32'hfedcba98&(32'hff<<(lane*8));
            read_reg(32'h10002000,x);check(x==expected&&gpio_out==expected,"GPIO write strobes and readback");
          end
          1:begin
            bus_access(1,32'h1000200c,1,32'hffffffff,4'(1<<lane),0,x);
            read_reg(32'h1000200c,x);expected=(edge_present!=0?32'h01010101:0)&~(32'hff<<(lane*8));
            check(x==expected,"GPIO masked W1C pending value");check(ext_irq==(enabled!=0&&expected!=0),"GPIO W1C IRQ level");
          end
          2:begin bus_access(1,32'h10002004,1,32'hffffffff,15,1,x);read_reg(32'h10002004,x);check(x==gpio_in,"GPIO RO error leaves synchronizer value");end
          3:begin bus_access(1,32'h100020fc,0,0,0,1,x);check(gpio_out==0,"unknown GPIO offset has no output effect");end
        endcase
        $display("B3_CELL group=gpio key=%0d/%0d/%0d/%0d/%0d",op,edge_present,delay,enabled,lane);
      end
  endtask
  task automatic dma_matrix;
    int lengths[4],delays[3],base_reads,base_writes;logic[31:0] src,dst,x;bit error_expected;
    lengths='{0,1,4,7};delays='{0,3,11};
    for(int direction=0;direction<2;direction++)for(int offset=0;offset<4;offset++)
      for(int length_index=0;length_index<4;length_index++)for(int delay=0;delay<3;delay++)begin
        cold();hold_response=delays[delay];accept_delay=delay;response_delay=delays[delay];
        src=32'h20000100+32'(offset);dst=32'h20000200+32'(3-offset);
        if(direction!=0)begin x=src;src=dst;dst=x;end
        for(int n=0;n<16;n++)begin memory[index_of(src)+n]=8'h70+8'(n);memory[index_of(dst)+n]=8'h11;end
        base_reads=accepted_memory;base_writes=dma_writes;
        // CPU port initializes and reads the same uncached aperture. The DMA
        // ownership transfer is a completed CPU response then COMMAND start.
        bus_access(1,{src[31:2],2'b00},0,0,0,0,x);
        dma_descriptor(src,dst,32'(lengths[length_index]));wait_dma();read_reg(32'h10003010,x);
        check(x[2:0]==2&&dma_bytes==32'(lengths[length_index]),"DMA valid transfer completed");
        check(dma_writes-base_writes==lengths[length_index],"DMA exactly one acknowledged write per byte");
        for(int n=0;n<16;n++)check(memory[index_of(dst)+n]==(n<lengths[length_index]?8'h70+8'(n):8'h11),"DMA copied prefix and untouched guard bytes");
        bus_access(1,{dst[31:2],2'b00},0,0,0,0,x);
        check(accepted_memory-base_reads==2+lengths[length_index]*2,"CPU and DMA no hidden cache transactions");
        $display("B3_CELL group=dma key=%0d/%0d/%0d/%0d",direction,offset,length_index,delay);
      end
    for(int master=0;master<3;master++)for(int region=0;region<5;region++)for(int write_access=0;write_access<2;write_access++)
      for(int delay=0;delay<3;delay++)begin
        cold();hold_response=delays[delay];accept_delay=delay;response_delay=delays[delay];dma_override=1;
        case(region)
          0:src=32'h20000100;
          1:src=32'h20000200;
          2:src=32'h10002000;
          3:src=32'h00008000;
          4:src=32'h30000000;
        endcase
        inject_error=region==1;error_expected=region==1||region==4||(master==2&&region>=2);
        base_reads=accepted_memory;base_writes=accepted_mmio;
        bus_access(2'(master),src,1'(write_access),32'h12345678,15,error_expected,x);
        if(master==2&&region>=2)check(accepted_memory==base_reads&&accepted_mmio==base_writes,"DMA firewall denies before target side effect");
        if(region==0&&write_access!=0)check(memory[index_of(src)]==8'h78,"allowed memory store commits");
        $display("B3_CELL group=master key=%0d/%0d/%0d/%0d",master,region,write_access,delay);
      end
  endtask
  task automatic reset_matrix;
    logic[31:0] x;int guard;
    for(int master=0;master<3;master++)for(int phase=0;phase<3;phase++)for(int irq=0;irq<2;irq++)for(int duration=0;duration<2;duration++)begin
      cold();response_delay=31;accept_delay=0;hold_response=0;
      write_reg(32'h10001010,32'(irq));write_reg(32'h10003014,1);
      if(master==2)begin
        memory[65536]=8'h7a;dma_descriptor(32'h20000000,32'h20000100,4);
      end else begin
        @(negedge clk);driven[master]='{valid:1,write:0,addr:32'h20000000,wdata:0,wstrb:0};
      end
      guard=0;
      if(phase==0)block_memory=1;
      while(!(phase==0?mem_req.valid:phase==1?memory_pending:mem_rsp.valid))begin ticks(1);guard++;check(guard<2000,"reset requested ownership phase reached");end
      @(negedge clk);rst_n=0;for(int h=0;h<3;h++)driven[h]='0;driven_rsp_ready=0;
      ticks(duration==0?1:5);@(negedge clk);rst_n=1;block_memory=0;ticks(5);
      check(!dma_busy&&!mem_req.valid&&!mem_rsp.valid&&!io_rsp.valid&&ready==0,"joint reset canceled every active owner");
      check(!soft_irq&&!ext_irq&&gpio_out==0&&dma_bytes==0,"joint reset clears peripheral interrupt and DMA state");
      for(int h=0;h<3;h++)check(!responses[h].valid,"no old response survives joint reset");
      response_delay=0;bus_access(1,32'h20000000,0,0,0,0,x);check(!memory_pending,"new epoch completes a fresh request");
      $display("B3_CELL group=cold key=%0d/%0d/%0d/%0d",master,phase,irq,duration);
    end
  endtask

  task automatic resource_worker(input int master);
    logic[31:0] x;
    for(int n=0;n<8;n++)bus_access(2'(master),32'h20001000+32'(master*32+n*4),1,32'hcafe0000+32'(master*8+n),15,0,x);
  endtask
  task automatic resource_matrix;
    int starts[2],elapsed[2];
    for(int schedule=0;schedule<2;schedule++)begin
      cold();dma_override=1;accept_delay=0;response_delay=3;hold_response=0;
      for(int n=0;n<96;n++)memory[65536+4096+n]=0;
      foreach(completed_ahead[h])completed_ahead[h]=0;maximum_owned=0;resource_tracking=1;starts[schedule]=clocks;
      if(schedule==0)begin resource_worker(0);resource_worker(1);resource_worker(2);end
      else begin fork resource_worker(0);resource_worker(1);resource_worker(2);join end
      elapsed[schedule]=clocks-starts[schedule];resource_tracking=0;
      check(accepted_memory==24&&maximum_owned==1,"resource experiment exactly 24 one-owner completions");
      for(int n=0;n<24;n++)check({memory[65536+4096+4*n+3],memory[65536+4096+4*n+2],memory[65536+4096+4*n+1],memory[65536+4096+4*n]}==32'hcafe0000+32'(n),"same architectural resource-experiment image");
      $display("B3_METRIC experiment=arbiter schedule=%0d operations=24 cycles=%0d maximum_owned=%0d",schedule,elapsed[schedule],maximum_owned);
      $display("B3_CELL group=resource key=%0d",schedule);
    end
    check(elapsed[1]<=elapsed[0],"concurrent requests preserve work and avoid software request gaps");
  endtask
  initial begin
    clk=0;mem_rsp='0;mutate_uart=$test$plusargs("MUTATE_UART");
    for(int n=0;n<3;n++)driven[n]='0;
    for(int n=0;n<81920;n++)memory[n]=0;
    uart_matrix();gpio_matrix();dma_matrix();reset_matrix();resource_matrix();
    $display("B3_PASS cells=488 checks=%0d",checks);$finish;
  end
  initial begin #20000000;$fatal(1,"CPU04_B3_DEVICE_WATCHDOG");end
endmodule
