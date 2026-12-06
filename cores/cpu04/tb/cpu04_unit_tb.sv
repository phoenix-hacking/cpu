`timescale 1ns/1ps
// Independent boundary tests: drive architectural CSR transactions and bus
// requests, check specified values/effects, never call a DUT reference helper.
module cpu04_unit_tb;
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
  assign mem_ready=!memory_pending && !mem_rsp.valid && clocks%4!=0;
  always @(posedge clk) begin
    if (!rst_n) begin
      memory_pending<=0; mem_rsp<='0; clocks<=0; delay_q<=0;
      memory_data<=0;memory_error<=0;
      accepted_memory<=0; dma_writes<=0; accepted_mmio<=0;
      console.delete();
    end else begin
      clocks<=clocks+1;
      if (mmio_accept) accepted_mmio<=accepted_mmio+1;
      if (txvalid && txready) console.push_back(txdata);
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
        memory_pending<=1; delay_q<=clocks%5;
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
    repeat(3) begin @(posedge clk);#1;check(responses[master]===held,"response held under backpressure");end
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

  initial begin
    logic [1:0] grants[9];
    clk=0;
    for (int i=0;i<3;i++) driven[i]='0;
    mem_rsp='0;
    for (int i=0;i<81920;i++) memory[i]=0;
    ticks(3);@(negedge clk);rst_n=1;ticks(2);
    check(priv==PRIV_M && state.mstatus==0 && state.pmpcfg=='0,"cold CSR reset");
    csr_access(12'h301,2,0,1,0,0,value);check(value==32'h40101104,"fixed misa");
    csr_write(12'h301,0);csr_access(12'h301,2,0,1,0,0,value);check(value==32'h40101104,"misa write ignored");
    csr_access(12'hf11,2,0,1,0,0,value);check(value==0,"read-only CSR suppression");
    csr_access(12'hf11,2,0,1,1,1,value);
    csr_access(12'h777,1,0,0,1,1,value);
    csr_write(12'h340,32'h12345678);
    csr_access(12'h340,2,32'h80000000,1,1,0,value);check(value==32'h12345678,"CSRRS old value");
    csr_access(12'h340,3,32'h00005600,1,1,0,value);check(value==32'h92345678,"CSRRC old value");
    check(state.mscratch==32'h92340078,"CSR set/clear result");
    csr_write(12'h300,32'hffffffff);check(state.mstatus==32'h00221888,"mstatus WARL");
    csr_write(12'h305,32'h123);check(state.mtvec==32'h120,"mtvec mode WARL");
    csr_write(12'h341,32'h123);check(epc==32'h122,"mepc bit zero fixed");
    csr_write(12'hB02,32'd99);check(state.minstret==99,"minstret write suppresses own retirement");
    csr_access(12'hB02,2,0,1,0,0,value);check(value==99 && state.minstret==100,"minstret pre-instruction read");

    csr_write(12'h3b0,32'h40);csr_write(12'h3b1,32'h7f);
    csr_write(12'h3a0,32'h00001f11); // first NA4 read only; second NAPOT RWX.
    pmp_check(32'h100,4,PRIV_U,0,0,1,"NA4 read");
    pmp_check(32'h100,4,PRIV_U,1,0,0,"lowest entry denies store despite permissive overlap");
    pmp_check(32'h100,4,PRIV_M,1,0,1,"unlocked M bypass");
    pmp_check(32'hfe,4,PRIV_M,0,1,0,"partial match fails even in M");
    pmp_check(32'h104,4,PRIV_U,1,0,1,"NAPOT interior");
    pmp_check(32'h400,4,PRIV_U,0,0,0,"unmatched U denied");
    pmp_check(32'hffffffff,4,PRIV_M,0,0,0,"range wraparound denied");
    csr_write(12'h3a0,0);csr_write(12'h3b0,32'h40);csr_write(12'h3b1,32'h80);
    csr_write(12'h3a0,32'h00008900);
    pmp_check(32'h100,4,PRIV_U,0,0,1,"TOR low edge");
    pmp_check(32'h1ff,2,PRIV_U,0,0,0,"TOR straddle");
    pmp_check(32'h100,4,PRIV_M,1,0,0,"locked entry enforces M permission");
    csr_write(12'h3b0,0);csr_write(12'h3b1,0);csr_write(12'h3a0,0);
    check(state.pmpaddr[0]==32'h40 && state.pmpaddr[1]==32'h80 && state.pmpcfg[1]==8'h89,"locked TOR locks preceding address");
    csr_write(12'h3bf,32'hffffffff);check(state.pmpaddr[15]==32'h3fffffff,"physical-address WARL mask, entry15");
    csr_write(12'h3a3,32'h02000000);check(state.pmpcfg[15]==0,"reserved W without R WARL");

    csr_write(12'h306,1);csr_write(12'h300,32'h00220088);
    @(negedge clk);mret=1;retired=1;@(posedge clk);#1;@(negedge clk);mret=0;retired=0;
    check(priv==PRIV_U && dpriv==PRIV_U && state.mstatus[3] && !state.mstatus[17] && mi && wi,"MRET restores U and clears MPRV");
    csr_access(12'h300,2,0,1,0,1,value);
    csr_access(12'hc00,2,0,1,0,0,value);
    csr_access(12'hc02,2,0,1,0,1,value);
    @(negedge clk);tv=1;pc=32'h122;cause=8;tval=0;
    @(posedge clk);#1;@(negedge clk);tv=0;
    check(priv==PRIV_M && state.mepc==32'h122 && state.mcause==8 && state.mstatus[7] && !state.mstatus[3],"precise U trap stack");
    csr_write(12'h304,32'h888);msi=1;mti=1;mei=1;#1;
    check(iw && !ip,"WFI wake independent of global MIE");
    csr_write(12'h300,8);check(ip && ic==32'h8000000b,"external interrupt highest priority");
    mei=0;#1;check(ic==32'h80000003,"software interrupt before timer");
    msi=0;#1;check(ic==32'h80000007,"timer interrupt cause");
    csr_write(12'h305,32'h101);cause=32'h80000007;#1;check(vector==32'h11c,"vectored interrupt target");
    cause=5;#1;check(vector==32'h100,"synchronous trap direct target");mti=0;

    $display("CPU04 unit: CSR/PMP/trap/interrupt checks complete");
    for(int c=0;c<4;c++) write_reg(32'h10000000,32'h41+32'(c));
    check(!txready && txvalid,"UART full FIFO retains output");
    before_count=accepted_mmio;
    fork
      begin write_reg(32'h10000000,32'h45);end
      begin ticks(12);check(accepted_mmio==before_count,"full FIFO has no premature write effect");@(negedge clk);txready=1;end
    join
    ticks(10);check(console.size()==5,"exactly five UART writes despite stalled response");
    for(int c=0;c<5;c++)check(console[c]==8'h41+8'(c),"UART FIFO byte order");
    write_reg(32'h1000000c,1);push_rx(8'ha5);push_rx(8'h5a);check(ext_irq,"UART RX level interrupt");
    read_reg(32'h10000004,value);check(value==32'h800000a5,"RX pop once with held response");
    read_reg(32'h10000004,value);check(value==32'h8000005a,"RX second byte not duplicated");
    read_reg(32'h10000004,value);check(value==0 && !ext_irq,"empty RX read has no pop");
    for(int c=1;c<=4;c++)push_rx(8'(c));
    check(!rxready && ext_irq,"RX full FIFO backpressures peer");
    fork
      begin
        ticks(7);read_reg(32'h10000004,value);check(value==32'h80000001,"RX full boundary oldest byte");
      end
      begin push_rx(8'd5);end
    join
    check(!rxready,"RX peer's held byte fills released slot exactly once");
    for(int c=2;c<=5;c++)begin
      read_reg(32'h10000004,value);check(value==(32'h80000000|32'(c)),"RX full/pop/push ordering");
    end
    check(rxready && !ext_irq,"RX drain returns empty state");
    bus_access(1,32'h10000008,1,1,15,1,value);
    bus_access(1,32'h10000ffc,0,0,0,1,value);
    bus_access(1,32'h40000000,1,32'hbad,15,1,value);
    write_reg(32'h10002008,1);@(negedge clk);gpio_in=1;ticks(5);check(ext_irq,"GPIO synchronizer rising event");
    read_reg(32'h1000200c,value);check(value==1,"GPIO pending latch");
    write_reg(32'h1000200c,1);check(!ext_irq,"GPIO W1C acknowledgement");
    bus_access(1,32'h10002000,1,32'h12345678,4'b0101,0,value);check(gpio_out==32'h00340078,"GPIO byte strobes");

    write_reg(32'h10001014,0);write_reg(32'h10001000,32'hfffffffe);write_reg(32'h10001004,0);
    read_reg(32'h10001000,value);check(value==32'hfffffffe,"frozen timer low");
    write_reg(32'h10001008,32'hffffffff);write_reg(32'h1000100c,1);write_reg(32'h10001008,1);
    write_reg(32'h10001014,1);ticks(10);check(timer[63:32]==1 && timer_irq,"timer low rollover and compare");
    write_reg(32'h10001008,32'hffffffff);write_reg(32'h1000100c,32'hffffffff);check(!timer_irq,"timer interrupt clears via compare");
    write_reg(32'h10001010,1);check(soft_irq,"software pending register");write_reg(32'h10001010,0);check(!soft_irq,"software interrupt clear");

    for(int i=0;i<8;i++)memory[65537+i]=8'hd0+8'(i);
    before_count=dma_writes;
    dma_descriptor(32'h20000001,32'h20000101,8);wait_dma();
    read_reg(32'h10003010,value);check(value[2:0]==3'b010 && dma_bytes==8,"DMA completion status");
    check(dma_writes-before_count==8,"DMA writes exactly once per byte");
    for(int i=0;i<8;i++)check(memory[65793+i]==8'hd0+8'(i),"DMA unaligned byte copy");
    write_reg(32'h10003014,1);check(ext_irq,"DMA completion IRQ");write_reg(32'h10003010,2);check(!ext_irq,"DMA W1C completion IRQ");
    before_count=accepted_memory;
    dma_descriptor(32'hffffffff,0,0);read_reg(32'h10003010,value);
    check(value[2:0]==2 && accepted_memory==before_count,"zero-length DMA has no accesses");
    dma_descriptor(32'h10000000,32'h20000100,4);read_reg(32'h10003010,value);
    check(value[15:8]==1 && value[2] && accepted_memory==before_count,"DMA cannot access UART/CPU-protected ranges");
    dma_descriptor(32'h20000000,32'h20000100,32'hffffffff);read_reg(32'h10003010,value);
    check(value[15:8]==1 && accepted_memory==before_count,"overflowing DMA descriptor rejected before traffic");
    dma_descriptor(32'h20000000,32'h20000001,8);read_reg(32'h10003010,value);
    check(value[15:8]==2 && accepted_memory==before_count,"overlapping DMA copy rejected");
    inject_error=1;dma_descriptor(32'h20000200,32'h20000300,4);wait_dma();inject_error=0;
    read_reg(32'h10003010,value);check(value[15:8]==3 && dma_bytes==0,"DMA bus read error stops copying");
    memory[66048]=8'h99;
    inject_error=1;dma_descriptor(32'h20000001,32'h20000200,4);wait_dma();inject_error=0;
    read_reg(32'h10003010,value);
    check(value[15:8]==3 && dma_bytes==0 && memory[66048]==8'h99,"DMA write error suppresses failed byte");
    dma_descriptor(32'h20000001,32'h20000101,8);
    bus_access(1,32'h10003000,1,32'h10000000,15,1,value);
    wait_dma();read_reg(32'h10003000,value);
    check(value==32'h20000001,"busy descriptor write errors without replacing owner");
    dma_override=1;before_count=accepted_mmio;
    bus_access(2,32'h10000000,1,32'hff,15,1,value);
    check(accepted_mmio==before_count,"fabric independently rejects DMA MMIO bypass");dma_override=0;

    // All three masters remain continuously requesting. With fair targets,
    // every three completed grants must contain each owner exactly once.
    @(negedge clk);dma_override=1;driven_rsp_ready=3'b111;
    driven[0]='{valid:1,addr:32'h40,write:0,wdata:0,wstrb:0};
    driven[1]='{valid:1,addr:32'h44,write:0,wdata:0,wstrb:0};
    driven[2]='{valid:1,addr:32'h20000000,write:0,wdata:0,wstrb:0};
    for(int g=0;g<9;g++)begin
      do begin @(posedge clk);end while(!obs.grant);
      grants[g]=obs.master;
      if(g>=3)check(grants[g]==grants[g-3],"round-robin repeat under three saturated masters");
      @(negedge clk);
    end
    check(grants[0]!=grants[1] && grants[1]!=grants[2] && grants[0]!=grants[2],"round-robin no starvation across three owners");
    for(int m=0;m<3;m++)driven[m].valid=0;
    ticks(20);@(negedge clk);driven_rsp_ready=0;dma_override=0;
    check(!mem_req.valid && !memory_pending && !mem_rsp.valid,"fairness traffic drained before ownership change");

    // Joint reset while a memory response is owned must forget that owner in
    // both fabric and endpoint; it must not recreate an old DMA transaction.
    dma_descriptor(32'h20000001,32'h20000101,8);
    while(!memory_pending) ticks(1);
    @(negedge clk);rst_n=0;ticks(3);@(negedge clk);rst_n=1;ticks(12);
    check(!dma_busy && !mem_req.valid && accepted_memory==0 && !io_rsp.valid,"cold reset cancels DMA/fabric/endpoint ownership");
    check(state.pmpcfg=='0 && state.privilege==PRIV_M && gpio_out==0 && console.size()==0,"cold reset clears locks and peripherals");
    $display("PASS CPU04_UNIT checks=%0d",checks);
    $finish;
  end
  initial begin #2000000;$fatal(1,"CPU04 unit watchdog");end
endmodule
