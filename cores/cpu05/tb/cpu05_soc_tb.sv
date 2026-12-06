`timescale 1ns/1ps
module cpu05_soc_tb;
  import cpu05_pkg::*;
  logic clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n,req_valid,req_ready,rsp_valid,rsp_ready;
  mem_req_t req,held;
  mem_rsp_t rsp;
  logic tx_valid,tx_ready,rx_ready,rx_valid,rx_started,external_irq;
  logic flush,flush_done,flush_error,halted;
  logic[7:0] tx_data,rx_data;
  retire_t retired;
  csr_state_t csr;
  logic[63:0] ticks,hits,misses,writebacks;
  logic[11:0] irq;
  cpu05_soc dut(.clk_i(clk),.rst_ni(rst_n),.external_irq_i(external_irq),
    .rx_valid_i(rx_valid),.rx_data_i(rx_data),.rx_ready_o(rx_ready),.tx_valid_o(tx_valid),.tx_data_o(tx_data),.tx_ready_i(tx_ready),
    .mem_req_valid_o(req_valid),.mem_req_ready_i(req_ready),.mem_req_o(req),
    .mem_rsp_valid_i(rsp_valid),.mem_rsp_ready_o(rsp_ready),.mem_rsp_i(rsp),
    .flush_i(flush),.flush_done_o(flush_done),.flush_error_o(flush_error),.retire_o(retired),.csr_state_o(csr),
    .halted_o(halted),.time_o(ticks),.irq_o(irq),.cache_hits_o(hits),.cache_misses_o(misses),.writebacks_o(writebacks));
  localparam logic[63:0] BASE=64'h80000000;
  localparam int BYTES=131072;
  byte unsigned memory[BYTES];
  logic busy;
  int delay_left,cycles,seed,max_delay,unused_random;
  int checks,events,traps,interrupts,uart_bytes,wait_cycles,held_cycles,walk_reads;
  int m_events,s_events,u_events;
  int rx_bytes,rx_held_cycles,device_operations,bus_device_operations,device_reads,device_writes;
  int plic_claims,plic_completions,pending_reads,device_markers;
  int s_irq_rises,s_irq_falls,m_irq_rises,m_irq_falls;
  logic previous_s_irq,previous_m_irq;
  logic[6:0] signature_stores;
  logic[23:0] device_signature_stores;
  typedef struct packed {
    logic write_access;
    logic[63:0] address,value;
    logic[2:0] size;
  } expected_device_t;
  expected_device_t expected_devices[$];
  string output_text,firmware_path;
  logic[63:0] captured_read;
  logic captured_error;
  assign rx_valid=rx_started&&rx_bytes<2;
  assign rx_data=rx_bytes==0?8'ha6:8'h5c;
  function automatic bit device_address(input logic[63:0] address);
    return (address>=64'h0c000000&&address<64'h10000000)||
      (address>=64'h10000000&&address<64'h10000008);
  endfunction
  function automatic logic[63:0] device_signature(input int index);
    case(index)
      0:return 2; 1:return 64'h402; 2:return 10; 3:return 0;
      4:return 2; 5:return 64'ha6; 6:return 4; 7:return 64'h61;
      8:return 64'h402; 9:return 10; 10:return 64'h5c; 11:return 1;
      12:return 64'h60; 13:return 2; 14:return 1; 15:return 0;
      16,17,18:return 0; 19:return 2; 20:return 64'h402;
      21:return 2; 22:return 3; 23:return 64'h504c4943;
      default:return '1;
    endcase
  endfunction
  task automatic expect_device(input logic write_access,input logic[63:0] address,value,input logic[2:0] size);
    expected_device_t item;
    item.write_access=write_access;item.address=address;item.value=value;item.size=size;
    expected_devices.push_back(item);
  endtask
  function automatic logic[63:0] read_word(input logic[63:0] address);
    logic[63:0] result;
    int index;
    result=0;index=int'((address&~64'd7)-BASE);
    if(index>=0&&index<=BYTES-8)for(int n=0;n<8;n++)result[n*8+:8]=memory[index+n];
    return result;
  endfunction
  task automatic check(input logic condition,input string message);
    checks++;
    if(!condition)$fatal(1,"CPU05_SOC %s",message);
  endtask
  always @(negedge clk)begin
    if(!rst_n)begin req_ready<=0;tx_ready<=0;end
    else begin req_ready<=!busy&&!rsp_valid&&($urandom_range(0,3)!=0);tx_ready<=($urandom_range(0,3)!=0);end
  end
  // Testbench ledger and byte-memory updates are intentionally ordered.
  /* verilator lint_off BLKSEQ */
  always @(posedge clk)begin
    if(!rst_n)begin
      busy<=0;rsp_valid<=0;rsp<='0;held<='0;delay_left<=0;cycles<=0;
      captured_read<=0;captured_error<=0;
      rx_bytes<=0;rx_held_cycles<=0;
    end else begin
      cycles<=cycles+1;
      if(req_valid&&!req_ready)held_cycles++;
      if(halted)wait_cycles++;
      if(rx_valid&&rx_ready)rx_bytes<=rx_bytes+1;
      if(rx_valid&&!rx_ready)rx_held_cycles<=rx_held_cycles+1;
      // Observe the accepted device-side bus, independently of the retirement
      // monitor, so duplicate or missing peripheral side effects cannot hide.
      if(dut.lv&&dut.lr&&device_address(dut.lq.addr))begin
        expected_device_t expected_item;
        logic[7:0] expected_mask;
        check(bus_device_operations<expected_devices.size(),"no extra device bus operation");
        expected_item=expected_devices[bus_device_operations];
        expected_mask=(expected_item.size==0?8'h01:8'h0f)<<expected_item.address[2:0];
        check(dut.lq.addr==expected_item.address&&dut.lq.size==expected_item.size&&
          !dut.lq.instruction&&dut.lq.kind==(expected_item.write_access?MEM_WRITE:MEM_READ),
          $sformatf("device bus operation %0d address/size/kind",bus_device_operations));
        if(expected_item.write_access)check(dut.lq.wstrb==expected_mask&&
          dut.lq.wdata==(expected_item.value<<(int'(expected_item.address[2:0])*8)),
          "device write payload and byte lanes");
        bus_device_operations++;
      end
      if(rsp_valid&&rsp_ready)rsp_valid<=0;
      if(req_valid&&req_ready)begin
        check(!busy&&!rsp_valid,"one downstream request outstanding");
        check(req.kind==MEM_READ||req.kind==MEM_WRITE,"L2 serializes atomic requests");
        held<=req;busy<=1;delay_left<=$urandom_range(0,32'(max_delay));
        captured_read<=read_word(req.addr);
        captured_error<=req.addr<BASE||req.addr>=BASE+64'(BYTES);
        if(req.kind==MEM_READ&&req.addr>=BASE+64'h4000&&req.addr<BASE+64'h7000)walk_reads++;
      end else if(busy)begin
        if(delay_left==0)begin
          busy<=0;rsp_valid<=1;rsp<='0;rsp.id<=held.id;rsp.error<=captured_error;
          if(held.kind==MEM_READ)rsp.rdata<=captured_read;
          else if(!captured_error)begin
            for(int n=0;n<8;n++)if(held.wstrb[n])memory[int'((held.addr&~64'd7)-BASE)+n]=held.wdata[n*8+:8];
          end
        end else delay_left<=delay_left-1;
      end
      if(tx_valid&&tx_ready)begin output_text={output_text,string'(tx_data)};uart_bytes++;end
      if(cycles>150000)$fatal(1,"CPU05_SOC watchdog pc=%h mode=%0d trap=%0d cause=%0d uart=%s",retired.pc,csr.privilege,retired.trap,retired.cause,output_text);
    end
  end
  always @(negedge clk)if(rst_n)begin
    if(irq[9]&&!previous_s_irq)s_irq_rises++;
    if(!irq[9]&&previous_s_irq)s_irq_falls++;
    if(irq[11]&&!previous_m_irq)m_irq_rises++;
    if(!irq[11]&&previous_m_irq)m_irq_falls++;
    previous_s_irq=irq[9];previous_m_irq=irq[11];
    if(retired.valid)begin
    check(retired.order==64'(events),"retirement order contiguous");events++;
    case(retired.privilege)PRIV_M:m_events++;PRIV_S:s_events++;PRIV_U:u_events++;default:$fatal(1,"bad privilege");endcase
    if(retired.trap)begin
      check(!retired.rd_write&&!retired.fp_write&&!retired.mem_write,"trap has no architectural write");
      if(retired.interrupt_taken)begin
        check(retired.cause==64'h8000000000000007&&retired.privilege==PRIV_S,"machine timer taken from supervisor WFI");interrupts++;
      end else begin
        case(traps)
          0:check(retired.cause==15&&retired.tval==64'h40002000&&retired.privilege==PRIV_U,"user store page fault");
          1:check(retired.cause==7&&retired.tval==64'h40003000&&retired.privilege==PRIV_U,"user PMP store fault");
          2:check(retired.cause==13&&retired.tval==64'h40004000&&retired.privilege==PRIV_U,"user unmapped load fault");
          3:check(retired.cause==8&&retired.privilege==PRIV_U,"user ECALL delegated to supervisor");
          default:$fatal(1,"unexpected synchronous trap pc=%h cause=%0d tval=%h",retired.pc,retired.cause,retired.tval);
        endcase
        traps++;
      end
    end
    if(retired.mem_write&&retired.mem_addr>=BASE+64'hc000&&retired.mem_addr<=BASE+64'hc030)
      signature_stores[retired.mem_addr[5:3]]=1;
    if(retired.mem_valid&&device_address(retired.mem_addr))begin
      expected_device_t expected_item;
      logic[7:0] expected_mask;
      logic[63:0] lane_mask;
      check(device_operations<expected_devices.size(),"no extra retired device operation");
      expected_item=expected_devices[device_operations];
      expected_mask=(expected_item.size==0?8'h01:8'h0f)<<expected_item.address[2:0];
      lane_mask=(expected_item.size==0?64'hff:64'hffffffff)<<(int'(expected_item.address[2:0])*8);
      check(retired.mem_addr==expected_item.address&&retired.mem_write==expected_item.write_access&&
        retired.mem_mask==expected_mask&&!retired.trap,"retired device address/direction/lanes");
      if(expected_item.write_access)begin
        device_writes++;
        check(retired.mem_wdata==(expected_item.value<<(int'(expected_item.address[2:0])*8)),"retired device write value");
        if(retired.mem_addr==64'h0c200004||retired.mem_addr==64'h0c201004)plic_completions++;
        if(retired.mem_addr==64'h0c201000)check(irq[9]==(expected_item.value==0),"threshold masks or exposes pending sources");
        if(retired.mem_addr==64'h0c201004)check(irq[9]==(plic_completions==1),"RX level re-pends only while a byte remains");
        if(retired.mem_addr==64'h0c002000)check(irq[11]==(expected_item.value==2),"machine enable routes external source");
      end else begin
        device_reads++;
        check(retired.rd_write&&retired.rd_data==expected_item.value&&
          (retired.mem_rdata&lane_mask)==(expected_item.value<<(int'(expected_item.address[2:0])*8)),
          $sformatf("independent device read operation %0d expected %h got %h",device_operations,expected_item.value,retired.rd_data));
        if(retired.mem_addr==64'h0c001000)pending_reads++;
        if((retired.mem_addr==64'h0c200004||retired.mem_addr==64'h0c201004)&&expected_item.value!=0)plic_claims++;
      end
      device_operations++;
    end
    if(retired.mem_write&&retired.mem_addr>=BASE+64'hc040&&retired.mem_addr<=BASE+64'hc0f8)begin
      int signature_index;
      signature_index=int'((retired.mem_addr-(BASE+64'hc040))>>3);
      check(retired.mem_mask==8'hff,"full device signature write");
      device_signature_stores[signature_index]=1;
      if(signature_index==0)begin
        device_markers++;
        check(retired.mem_wdata==64'(device_markers)&&device_markers<=2,"ordered device stimulus markers");
        if(device_markers==1)begin rx_started=1;external_irq=1;end
        else external_irq=0;
      end else check(retired.mem_wdata==device_signature(signature_index),"device result signature at retirement");
    end
    end
  end
  /* verilator lint_on BLKSEQ */
  initial begin
    rst_n=0;flush=0;checks=0;events=0;traps=0;interrupts=0;uart_bytes=0;wait_cycles=0;held_cycles=0;walk_reads=0;
    m_events=0;s_events=0;u_events=0;signature_stores=0;output_text="";
    rx_started=0;external_irq=0;device_operations=0;bus_device_operations=0;device_reads=0;device_writes=0;
    plic_claims=0;plic_completions=0;pending_reads=0;device_markers=0;device_signature_stores=0;
    s_irq_rises=0;s_irq_falls=0;m_irq_rises=0;m_irq_falls=0;previous_s_irq=0;previous_m_irq=0;
    // Hand-derived device protocol oracle. Source10(priority3) wins over
    // source1(priority2); a claimed level cannot re-pend before completion.
    expect_device(1,64'h0c000004,2,2);expect_device(1,64'h0c000028,3,2);
    expect_device(1,64'h0c002080,64'h402,2);expect_device(1,64'h0c201000,3,2);
    expect_device(1,64'h10000001,1,0);expect_device(0,64'h0c001000,64'h402,2);
    expect_device(1,64'h0c201000,0,2);expect_device(0,64'h0c201004,10,2);
    expect_device(1,64'h0c201000,2,2);expect_device(0,64'h0c201004,0,2);
    expect_device(0,64'h0c001000,2,2);expect_device(0,64'h10000000,64'ha6,0);
    expect_device(0,64'h10000002,4,0);expect_device(0,64'h10000005,64'h61,0);
    expect_device(1,64'h0c201004,10,2);expect_device(0,64'h0c001000,64'h402,2);
    expect_device(0,64'h0c201004,10,2);expect_device(0,64'h10000000,64'h5c,0);
    expect_device(1,64'h0c201004,10,2);expect_device(0,64'h10000002,1,0);
    expect_device(0,64'h10000005,64'h60,0);expect_device(0,64'h0c001000,2,2);
    expect_device(1,64'h0c002000,2,2);expect_device(0,64'h0c200004,1,2);
    expect_device(0,64'h0c200004,0,2);expect_device(1,64'h0c200004,1,2);
    expect_device(0,64'h0c001000,0,2);expect_device(0,64'h0c200004,0,2);
    expect_device(0,64'h0c201004,0,2);expect_device(0,64'h0c002000,2,2);
    expect_device(0,64'h0c002080,64'h402,2);expect_device(0,64'h0c201000,2,2);
    expect_device(0,64'h0c000028,3,2);expect_device(1,64'h10000001,0,0);
    expect_device(1,64'h0c002080,0,2);expect_device(1,64'h0c002000,0,2);
    expect_device(1,64'h10000000,83,0);expect_device(1,64'h10000000,86,0);
    expect_device(1,64'h10000000,51,0);expect_device(1,64'h10000000,57,0);
    expect_device(1,64'h10000000,32,0);expect_device(1,64'h10000000,79,0);
    expect_device(1,64'h10000000,75,0);expect_device(1,64'h10000000,10,0);
    seed=1;max_delay=7;
    unused_random=$value$plusargs("SEED=%d",seed);unused_random=$value$plusargs("MAX_DELAY=%d",max_delay);
    unused_random=$urandom(seed);
    firmware_path="cores/cpu05/firmware/supervisor_demo.hex";
    for(int n=0;n<BYTES;n++)memory[n]=0;
    $readmemh(firmware_path,memory);
    repeat(5)@(negedge clk);rst_n=1;
    wait(output_text=="SV39 OK\n");wait(halted);@(negedge clk);flush=1;
    wait(flush_done);#1;check(!flush_error,"L2 flush completes without memory error");
    check(read_word(BASE+64'hc000)==0,"ABI hart ID a0");
    check(read_word(BASE+64'hc008)==64'h80010000,"ABI device-tree a1");
    check(read_word(BASE+64'hc010)==0,"ABI satp initially Bare");
    check(read_word(BASE+64'hc018)==64'h12345678,"translated user store");
    check(read_word(BASE+64'hc020)==4,"four recovered delegated exceptions");
    check(read_word(BASE+64'hc028)==1,"timer interrupt handler completed");
    check(read_word(BASE+64'hc030)==64'h43505535,"supervisor completion signature");
    check(read_word(BASE+64'hc038)==0,"no unexpected machine trap");
    check(read_word(BASE+64'hd000)==64'h1122334455667788,"read-only page sentinel preserved");
    check(read_word(BASE+64'he000)==64'h8877665544332211,"PMP-denied sentinel preserved");
    for(int n=0;n<24;n++)check(read_word(BASE+64'hc040+64'(n)*8)==device_signature(n),"device signature in flushed backing memory");
    check(device_signature_stores==24'hffffff&&device_markers==2,"every device signature written and both stimuli applied");
    check(device_operations==44&&bus_device_operations==44&&device_operations==expected_devices.size(),"exact accepted and retired device operation counts");
    check(device_reads==22&&device_writes==22&&plic_claims==3&&plic_completions==3&&pending_reads==5,"exact peripheral side effect counts");
    check(rx_bytes==2&&rx_held_cycles>0&&rx_ready&&!rx_valid,"two received bytes, held input and fully drained receiver");
    check(s_irq_rises==2&&s_irq_falls==2&&m_irq_rises==1&&m_irq_falls==1&&!irq[9]&&!irq[11],"exact PLIC routing and deassertion transitions");
    check(signature_stores==7'h7f,"every ABI/result field written architecturally");
    check(traps==4&&interrupts==1&&uart_bytes==8,"exact trap and console counts");
    check(m_events>0&&s_events>0&&u_events>0&&wait_cycles>0,"all privilege levels and WFI exercised");
    check(hits>0&&misses>0&&writebacks>0&&walk_reads>0,"cache and page-table memory paths exercised");
    $display("CHECKED CPU05_SOC seed=%0d max_delay=%0d events=%0d checks=%0d traps=%0d interrupts=%0d uart_bytes=%0d wait_cycles=%0d held_cycles=%0d walks=%0d cache_hits=%0d cache_misses=%0d writebacks=%0d rx_bytes=%0d rx_held_cycles=%0d device_operations=%0d device_reads=%0d device_writes=%0d plic_claims=%0d plic_completions=%0d pending_reads=%0d s_irq_rises=%0d m_irq_rises=%0d",seed,max_delay,events,checks,traps,interrupts,uart_bytes,wait_cycles,held_cycles,walk_reads,hits,misses,writebacks,rx_bytes,rx_held_cycles,device_operations,device_reads,device_writes,plic_claims,plic_completions,pending_reads,s_irq_rises,m_irq_rises);
    $finish;
  end
  logic unused_signals;
  assign unused_signals=^{ticks,irq,unused_random,held,retired,csr};
  assert property(@(posedge clk) disable iff(!rst_n) rx_valid&&!rx_ready |=> rx_valid&&$stable(rx_data));
endmodule
