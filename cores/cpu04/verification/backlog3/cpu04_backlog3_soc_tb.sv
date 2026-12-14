`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
package cpu04_soc_test_pkg;
  /* verilator lint_off DECLFILENAME */
  // Device reads use an independently predicted value captured when the device
  // accepts the read, rather than the later live register or DUT load result.
  class cpu04_soc_reference extends cpu04_ref_pkg::cpu04_reference;
    bit [31:0] io_address,io_value;
    function void capture_read(input bit [31:0] address,value);
      io_address=address;io_value=value;
    endfunction
    virtual function bit address_valid(input bit [31:0] address,input int unsigned size);
      if(address>=32'h10000000 && address<32'h10004000)
        return size<=32'h10004000-address;
      return super.address_valid(address,size);
    endfunction
    virtual function bit [7:0] get_byte(input bit [31:0] address);
      if(address>=32'h10000000 && address<32'h10004000) begin
        if((address&32'hfffffffc)!=io_address)$fatal(1,"SoC reference has no captured MMIO read");
        return io_value[8*address[1:0]+:8];
      end
      return super.get_byte(address);
    endfunction
    virtual function void put_byte(input bit [31:0] address,input bit [7:0] value);
      if(address>=32'h10000000 && address<32'h10004000) return;
      super.put_byte(address,value);
    endfunction
  endclass
  /* verilator lint_on DECLFILENAME */
endpackage
/* verilator lint_on DECLFILENAME */

// Executed bare-metal firmware, differential architectural checking, independent
// timer/DMA MMIO predictions, passive exact-once device accounting and debug.
module cpu04_backlog3_soc_tb;
  import cpu01_pkg::*;
  import cpu03_pkg::*;
  import cpu04_pkg::*;
  import cpu04_soc_test_pkg::*;
  logic clk,rst_n;
  always #5 clk=~clk;
  logic req_valid,req_ready,req_write,rsp_valid,rsp_ready,rsp_error;
  logic [31:0] req_addr,req_wdata,rsp_rdata;
  logic [3:0] req_wstrb;
  logic tx_valid,rx_ready,tx_ready;
  logic [7:0] tx_data;
  logic [31:0] gpio_out,dma_bytes,trap_pc,trap_cause,trap_value;
  logic [63:0] cycles,instret,timer;
  logic halted,sleeping,dma_busy,mmio_accept;
  logic halt_req,resume_req,step_req;
  cpu01_retire_t trace_data;
  /* verilator lint_off UNUSEDSIGNAL */
  cpu03_debug_t debug_data;
  priv_req_t control;
  /* verilator lint_on UNUSEDSIGNAL */
  csr_state_t csr_data;
  bus_observe_t bus_data;
  cpu04_soc_reference reference;
  byte unsigned memory[81920];
  byte unsigned console[$],expected_console[$];
  typedef struct packed {
    logic [31:0] address,wdata,rdata;
    logic [3:0] mask;
    logic write;
  } io_event_t;
  io_event_t io_events[$];
  logic pending;
  logic [31:0] saved_data;
  logic saved_write;
  logic [1:0] saved_master;
  int delay_q,clock_count,comparisons,checks,dma_completions,io_count,held_count;
  logic [63:0] expected_time,expected_compare;
  logic expected_timer_enable;
  logic [31:0] expected_dma_src,expected_dma_dst,expected_dma_len;
  logic expected_dma_busy,expected_dma_done,expected_dma_write;
  int expected_dma_position;
  logic completed;
  int sleeping_cycles;
  int unsigned seed=1,max_delay=7;
  logic [31:0] rng;
  logic held;
  logic [68:0] held_payload;
  string firmware;

  cpu04_soc dut (
    .clk_i(clk),.rst_ni(rst_n),.mem_req_valid_o(req_valid),.mem_req_ready_i(req_ready),
    .mem_req_addr_o(req_addr),.mem_req_write_o(req_write),.mem_req_wdata_o(req_wdata),
    .mem_req_wstrb_o(req_wstrb),.mem_rsp_valid_i(rsp_valid),.mem_rsp_ready_o(rsp_ready),
    .mem_rsp_rdata_i(rsp_rdata),.mem_rsp_error_i(rsp_error),
    .irq_software_i(1'b0),.irq_external_i(1'b0),
    .uart_rx_valid_i(1'b0),.uart_rx_ready_o(rx_ready),.uart_rx_data_i(8'b0),
    .uart_tx_valid_o(tx_valid),.uart_tx_ready_i(tx_ready),.uart_tx_data_o(tx_data),
    .gpio_i(32'b0),.gpio_o(gpio_out),.debug_halt_i(halt_req),
    .debug_resume_i(resume_req),.debug_step_i(step_req),.halted_o(halted),.sleeping_o(sleeping),
    .trap_pc_o(trap_pc),.trap_cause_o(trap_cause),.trap_value_o(trap_value),
    .cycle_o(cycles),.instret_o(instret),.time_o(timer),.dma_busy_o(dma_busy),
    .dma_bytes_o(dma_bytes),.mmio_accept_o(mmio_accept),.retire_o(trace_data),
    .debug_o(debug_data),.csr_o(csr_data),.control_o(control),.bus_o(bus_data)
  );

  function automatic int location(input logic [31:0] address);
    if(address<32'h10000)return int'(address);
    if(address>=32'h20000000 && address<32'h20004000)return 65536+int'(address-32'h20000000);
    return -1;
  endfunction
  function automatic logic [31:0] next_random(input logic [31:0] number);
    logic [31:0] x;
    x=number^(number<<13);x=x^(x>>17);return x^(x<<5);
  endfunction
  function automatic bit io_address(input logic [31:0] address);
    return address>=32'h10000000 && address<32'h10004000;
  endfunction
  task automatic check(input bit condition,input string label);
    if(!condition)$fatal(1,"CPU04 SoC: %s",label);
    checks++;
  endtask
  assign req_ready=rst_n && !pending && !rsp_valid && rng[1:0]!=0;
  // rng changes with an NBA; a combinational ready pin must never change in
  // this bench's active-edge bookkeeping before the device samples it.
  assign tx_ready=rst_n && rng[4:2]!=0;

  // All prediction state belongs to this bench. Only timing of legal interrupt
  // entry comes from the engine; cause eligibility and resulting state do not.
  /* verilator lint_off BLKSEQ */
  always @(posedge clk) begin : environment_and_checker
    bit interrupt_edge;
    cpu01_retire_t expected;
    io_event_t io;
    logic [63:0] old_time;
    logic [31:0] expected_dma_address,expected_dma_data;
    byte unsigned expected_tx;
    int index;
    if(!rst_n)begin
      pending<=0;rsp_valid<=0;rsp_rdata<=0;rsp_error<=0;delay_q<=0;
      saved_data<=0;saved_write<=0;saved_master<=0;
      held<=0;held_payload<=0;rng<=seed|1;
      clock_count=0;comparisons=0;checks=0;dma_completions=0;io_count=0;held_count=0;
      sleeping_cycles=0;completed=0;
      expected_time=0;expected_compare='1;expected_timer_enable=1;
      expected_dma_src=0;expected_dma_dst=0;expected_dma_len=0;
      expected_dma_busy=0;expected_dma_done=0;expected_dma_write=0;expected_dma_position=0;
      io_events.delete();console.delete();expected_console.delete();
      reference.reset_state();
    end else begin
      clock_count++;
      rng<=next_random(rng);
      check(timer===expected_time,"independent timer count");
      old_time=expected_time;
      reference.tick(old_time,0,old_time>=expected_compare,0);
      interrupt_edge=control.trap_valid && control.trap_interrupt;
      if(expected_timer_enable)expected_time++;
      if(sleeping)sleeping_cycles++;
      if(held)check(req_valid && {req_write,req_wstrb,req_addr,req_wdata}===held_payload,"external request stable under wait");
      held<=req_valid&&!req_ready;held_payload<={req_write,req_wstrb,req_addr,req_wdata};
      if(held)held_count++;
      if(tx_valid&&tx_ready)begin
        check(expected_console.size()!=0,"UART has a corresponding software write");
        expected_tx=expected_console.pop_front();
        check(tx_data===expected_tx,"UART output ordered/exactly once");
        console.push_back(tx_data);
      end
      if(rsp_valid && rsp_ready)begin
        rsp_valid<=0;
        if(saved_master==2)begin
          check(expected_dma_busy,"DMA completion has an active descriptor");
          if(saved_write)begin
            expected_dma_position++;dma_completions++;
            if(expected_dma_position==int'(expected_dma_len))begin
              expected_dma_busy=0;expected_dma_done=1;
            end
            expected_dma_write=0;
          end else expected_dma_write=1;
        end
      end
      if(pending)begin
        if(delay_q==0)begin pending<=0;rsp_valid<=1;rsp_rdata<=saved_data;rsp_error<=0;end
        else delay_q<=delay_q-1;
      end
      if(req_valid&&req_ready)begin
        index=location(req_addr);
        check(index>=0 && req_addr[1:0]==0,"SoC memory region/alignment");
        pending<=1;delay_q<=int'(rng%32'(max_delay+1));
        saved_write<=req_write;saved_master<=bus_data.master;
        saved_data<={memory[index+3],memory[index+2],memory[index+1],memory[index]};
        if(bus_data.master==2)begin
          check(expected_dma_busy,"DMA request follows software ownership transfer");
          check(req_write===expected_dma_write,"DMA alternates owned read and write");
          expected_dma_address=(req_write?expected_dma_dst:expected_dma_src)+32'(expected_dma_position);
          check(req_addr=={expected_dma_address[31:2],2'b00},"DMA byte address");
          if(req_write)begin
            expected_dma_data={24'b0,reference.get_byte(expected_dma_src+32'(expected_dma_position))}<<(8*expected_dma_address[1:0]);
            check(req_wstrb==(4'b1<<expected_dma_address[1:0]) && req_wdata==expected_dma_data,"DMA payload independently matches source");
            reference.put_byte(expected_dma_address,8'(req_wdata>>(8*expected_dma_address[1:0])));
          end
        end
        if(req_write)begin
          for(int lane=0;lane<4;lane++)if(req_wstrb[lane])memory[index+lane]<=req_wdata[8*lane+:8];
          if(req_addr==32'h20003ff0)begin
            check(req_wdata==32'hc0040004 && req_wstrb==15,"firmware success signature");
            check(!completed,"completion signature written exactly once");completed=1;
          end
        end
      end
      if(mmio_accept)begin
        check(bus_data.grant && bus_data.master==1 && !bus_data.error && io_address(bus_data.addr),"only CPU owns MMIO acceptance");
        io='0;io.address=bus_data.addr;io.write=bus_data.write;io.wdata=bus_data.wdata;io.mask=bus_data.wstrb;
        io_count++;
        if(!bus_data.write)begin
          case(bus_data.addr)
            32'h10001000:io.rdata=old_time[31:0];
            32'h10003010:io.rdata={30'b0,expected_dma_done,expected_dma_busy};
            default:$fatal(1,"Unexpected demo MMIO read %08h",bus_data.addr);
          endcase
        end else begin
          check(bus_data.wstrb==15,"firmware uses aligned word device writes");
          case(bus_data.addr)
            32'h10000000:expected_console.push_back(bus_data.wdata[7:0]);
            32'h10001008:expected_compare[31:0]=bus_data.wdata;
            32'h1000100c:expected_compare[63:32]=bus_data.wdata;
            32'h10002000:check(bus_data.wdata==32'ha5,"denied U store never reaches GPIO");
            32'h10003000:expected_dma_src=bus_data.wdata;
            32'h10003004:expected_dma_dst=bus_data.wdata;
            32'h10003008:expected_dma_len=bus_data.wdata;
            32'h1000300c:begin
              check(bus_data.wdata==1 && !expected_dma_busy && expected_dma_len==8,"demo DMA start descriptor");
              expected_dma_busy=1;expected_dma_done=0;expected_dma_write=0;expected_dma_position=0;
            end
            default:$fatal(1,"Unexpected demo MMIO write %08h",bus_data.addr);
          endcase
        end
        io_events.push_back(io);
      end
      #1;
      if(trace_data.valid)begin
        // The queued device result is based on the independent device model at
        // acceptance; no observed CPU register value seeds the reference.
        if(!trace_data.trap && (trace_data.mem_rmask!=0 || trace_data.mem_wmask!=0) && io_address(trace_data.mem_addr))begin
          check(io_events.size()!=0,"retiring MMIO owns one accepted request");
          io=io_events[0];reference.capture_read(io.address,io.rdata);
        end
        if(interrupt_edge)expected=reference.interrupt_event();
        else expected=reference.step();
        if(trace_data!==expected)begin
          $display("expected %p",expected);$display("observed %p",trace_data);
          $fatal(1,"CPU04_SOC_DIFF event=%0d",comparisons);
        end
        comparisons++;
        if(expected.trap)begin
          check(trap_pc==expected.pc && trap_cause==expected.cause && trap_value==expected.tval,"trap sideband");
        end else if((expected.mem_rmask!=0 || expected.mem_wmask!=0) && io_address(expected.mem_addr))begin
          io=io_events.pop_front();
          check(io.address=={expected.mem_addr[31:2],2'b00},"MMIO architectural address");
          check(io.write==(expected.mem_wmask!=0),"MMIO architectural direction");
          if(io.write)check(io.mask==expected.mem_wmask && io.wdata==expected.mem_wdata,"MMIO write data/strobes");
          else check(io.rdata==expected.mem_rdata,"MMIO read data snapshot");
        end
      end
      // mip is a live level CSR, so the post-edge state reflects the new timer.
      reference.arch.mip=expected_time>=expected_compare ? 32'h80 : 32'b0;
      if(csr_data!==reference.arch)begin
        $display("expected CSR %p",reference.arch);$display("observed CSR %p",csr_data);
        $fatal(1,"CPU04_SOC_CSR event=%0d",comparisons);
      end
    end
  end
  /* verilator lint_on BLKSEQ */

  task automatic ticks(input int count);
    repeat(count)begin @(negedge clk);end
  endtask
  task automatic wait_halt;
    int n;
    n=0;while(!control.debug_halted && n<10000)begin ticks(1);n++;end
    check(control.debug_halted && halted,"debug drain reaches architectural boundary");
  endtask

  task automatic boot(input int duration);
    @(negedge clk);rst_n=0;halt_req=0;resume_req=0;step_req=0;ticks(duration);
    reference=new();
    for(int i=0;i<81920;i++)memory[i]=0;
    foreach(reference.memory[i])reference.memory[i]=0;
    foreach(reference.shared_memory[i])reference.shared_memory[i]=0;
    foreach(reference.device_memory[i])reference.device_memory[i]=0;
    $readmemh(firmware,memory,0,1791);
    for(int i=0;i<1792;i++)reference.put_byte(32'(i),memory[i]);
    @(negedge clk);rst_n=1;
  endtask
  task automatic finish_image;
    logic [63:0] before_order;
    int guard;guard=0;
    while(!completed)begin ticks(1);guard++;check(guard<150000,"firmware boot completes under bounded endpoint delays");end
    halt_req=1;wait_halt();halt_req=0;
    check(reference.sync_traps==2 && reference.interrupt_traps==1,"one denied U store, U ECALL, timer interrupt");
    check(reference.regs[20]==1 && reference.regs[21]==1 && reference.regs[22]==1 && reference.regs[23]==0,"firmware handler counts");
    check(gpio_out==32'ha5,"GPIO isolation held");
    check(dma_completions==8 && dma_bytes==8 && !dma_busy,"eight DMA bytes completed");
    for(int i=0;i<8;i++)check(memory[65536+i]===memory[65792+i],"external shared buffer copy");
    check(console.size()==4 && console[0]=="B" && console[1]=="O" && console[2]=="K" && console[3]==10,"firmware console BOK newline");
    check(expected_console.size()==0 && io_events.size()==0,"no unaccounted device effects");
    check(sleeping_cycles>0 && reference.wfi_hits>=1,"WFI actually slept and resumed");
    check(rx_ready && bus_data.grants_i>0 && bus_data.grants_d>0 && bus_data.grants_dma==16,"all three fabric masters exercised");
    before_order=reference.order;ticks(5);check(reference.order==before_order,"halt preserves architectural state");
    step_req=1;ticks(1);step_req=0;ticks(1);wait_halt();
    check(reference.order==before_order+1,"debug single step retires one instruction");
    resume_req=1;ticks(1);resume_req=0;ticks(40);halt_req=1;wait_halt();
    check(reference.order>before_order+1,"debug resume executes again");
    check(cycles==reference.arch.mcycle && instret==reference.arch.minstret,"public architectural counters");

  endtask
  initial begin
    int guard;bit reached;
    clk=0;rst_n=0;halt_req=0;resume_req=0;step_req=0;reference=new();
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    firmware="cores/cpu04/firmware/protected_demo.hex";
    for(int phase=0;phase<4;phase++)for(int duration=0;duration<2;duration++)begin
      boot(4);guard=0;reached=0;
      while(!reached)begin
        ticks(1);guard++;check(guard<150000,"full SoC reset target phase reached");
        case(phase)
          0:reached=pending&&saved_master==0;
          1:reached=pending&&saved_master==2&&!saved_write;
          2:reached=pending&&saved_master==2&&saved_write;
          3:reached=sleeping;
        endcase
      end
      // Cold reset is asserted jointly on the actual SoC and memory endpoint.
      // Each new epoch intentionally reloads the immutable boot image.
      boot(duration==0?1:7);finish_image();
      check(!pending&&!rsp_valid,"reboot reaches a drained full-SoC boundary");
      $display("B3_CELL group=soc key=%0d/%0d",phase,duration);
    end
    $display("B3_PASS cells=8 checks=%0d",checks);$finish;
  end
  initial begin #50000000;$fatal(1,"CPU04 SoC watchdog pc=%08h",reference.pc);end
endmodule
