`timescale 1ns/1ps
// Matched-board OpenSBI and Linux bring-up, separate from the archived CPU5 fixtures.
module cpu05_matched_boot_tb;
  import cpu05_pkg::*;
  logic clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n,req_valid,req_ready,rsp_valid,rsp_ready;
  mem_req_t req,held;
  mem_rsp_t rsp;
  logic tx_valid,rx_ready,rx_valid,flush_done,flush_error,halted;
  logic[7:0] tx_data,rx_data;
  retire_t retired;
  csr_state_t csr;
  logic[63:0] ticks,hits,misses,writebacks;
  logic[11:0] irq;
  cpu05_soc #(.RESET_PC(64'h1000),.L2_LINES(256)) dut(.clk_i(clk),.rst_ni(rst_n),.external_irq_i(1'b0),
    .rx_valid_i(rx_valid),.rx_data_i(rx_data),.rx_ready_o(rx_ready),.tx_valid_o(tx_valid),.tx_data_o(tx_data),.tx_ready_i(1'b1),
    .mem_req_valid_o(req_valid),.mem_req_ready_i(req_ready),.mem_req_o(req),
    .mem_rsp_valid_i(rsp_valid),.mem_rsp_ready_o(rsp_ready),.mem_rsp_i(rsp),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),.retire_o(retired),.csr_state_o(csr),
    .halted_o(halted),.time_o(ticks),.irq_o(irq),.cache_hits_o(hits),.cache_misses_o(misses),.writebacks_o(writebacks));
  localparam logic[63:0] BASE=64'h80000000;
  localparam int BYTES=128*1024*1024;
  byte unsigned memory[BYTES];
  byte unsigned rom[128];
  logic busy;
  logic[63:0] captured_read;
  logic captured_error;
  longint unsigned cycles,max_cycles,events,traps,user_events,console_bytes;
  string image_path,dtb_path,text_tail,command_text;
  int command_index;
  logic command_started,linux_seen,init_seen,smoke_mode;
  longint unsigned trace_start,trace_end;
  int expected_image_bytes;
  integer image_file,dtb_file,loaded,dtb_loaded;
  function automatic logic[63:0] read_word(input logic[63:0] address);
    logic[63:0] value;
    longint unsigned aligned;
    value=0;aligned=address&~64'd7;
    if(aligned>=BASE&&aligned<BASE+64'(BYTES))
      for(int n=0;n<8;n++)value[n*8+:8]=memory[int'(aligned-BASE)+n];
    else if(aligned>=64'h1000&&aligned<64'h1080)
      for(int n=0;n<8;n++)value[n*8+:8]=rom[int'(aligned-64'h1000)+n];
    return value;
  endfunction
  function automatic bit ends_with(input string text_string,suffix);
    int size,suffix_size;
    size=text_string.len();suffix_size=suffix.len();
    return size>=suffix_size&&text_string.substr(size-suffix_size,size-1)==suffix;
  endfunction
  task automatic rom_word(input int offset,input logic[31:0] value);
    for(int n=0;n<4;n++)rom[offset+n]=value[n*8+:8];
  endtask
  assign req_ready=!busy&&!rsp_valid;
  assign rx_valid=command_started&&command_index<command_text.len();
  assign rx_data=rx_valid?command_text[command_index]:8'b0;
  /* verilator lint_off BLKSEQ */
  always @(posedge clk)begin
    if(!rst_n)begin
      busy<=0;rsp_valid<=0;rsp<='0;held<='0;captured_read<=0;captured_error<=0;
      cycles<=0;
    end else begin
      cycles<=cycles+1;
      if(rsp_valid&&rsp_ready)rsp_valid<=0;
      if(req_valid&&req_ready)begin
        held<=req;busy<=1;captured_read<=read_word(req.addr);
        captured_error<=!((req.addr>=BASE&&req.addr<BASE+64'(BYTES))||
          (req.kind==MEM_READ&&req.addr>=64'h1000&&req.addr<64'h1080));
      end else if(busy)begin
        busy<=0;rsp_valid<=1;rsp<='0;rsp.id<=held.id;rsp.error<=captured_error;
        if(held.kind==MEM_READ)rsp.rdata<=captured_read;
        else if(!captured_error)for(int n=0;n<8;n++)if(held.wstrb[n])memory[int'((held.addr&~64'd7)-BASE)+n]=held.wdata[n*8+:8];
      end
      if(rx_valid&&rx_ready)command_index++;
      if(tx_valid)begin
        console_bytes++;$write("%c",tx_data);
        text_tail={text_tail,string'(tx_data)};
        if(text_tail.len()>512)text_tail=text_tail.substr(text_tail.len()-512,text_tail.len()-1);
        if(ends_with(text_tail,"Linux version "))linux_seen=1;
        if(ends_with(text_tail,"Run /init as init process"))init_seen=1;
        if(!smoke_mode&&ends_with(text_tail,"CPU05_MATCHED_LINUX_USER_FAIL"))$fatal(1,"CPU05 user-mode init detected a bad uname result");
        if(!smoke_mode&&linux_seen&&init_seen&&user_events>1000&&csr.satp[63:60]==4'd8&&
           ends_with(text_tail,"CPU05_MATCHED_LINUX_USER_OK"))begin
          $display("\nCHECKED CPU05_LINUX cycles=%0d events=%0d user_events=%0d traps=%0d console_bytes=%0d cache_hits=%0d cache_misses=%0d",cycles,events,user_events,traps,console_bytes,hits,misses);
          $finish;
        end
        if(smoke_mode&&ends_with(text_tail,"CPU05_SBI_SMOKE_FAIL\n"))$fatal(1,"CPU05 SBI smoke payload reported failure");
        if(smoke_mode&&ends_with(text_tail,"CPU05_SBI_TIMER_TRAP_OK\n"))begin
          $display("CHECKED CPU05_SBI_SMOKE cycles=%0d events=%0d traps=%0d console_bytes=%0d",cycles,events,traps,console_bytes);
          $finish;
        end
        if(tx_data==10)$fflush();
      end
      if(cycles>=max_cycles)$fatal(1,"CPU05_LINUX watchdog cycles=%0d events=%0d user_events=%0d pc=%h insn=%h privilege=%0d linux_seen=%0d init_seen=%0d",cycles,events,user_events,retired.pc,retired.insn,csr.privilege,linux_seen,init_seen);
    end
  end
  always @(negedge clk)if(rst_n&&retired.valid)begin
    events++;
    if(events>=trace_start&&events<trace_end)
      $display("RETIRE %0d pc=%h insn=%h next=%h rd=%0d write=%0b value=%h mem=%0b addr=%h data=%h",
               events,retired.pc,retired.insn,retired.next_pc,retired.rd,retired.rd_write,retired.rd_data,
               retired.mem_valid,retired.mem_addr,retired.mem_rdata);
    if(retired.privilege==PRIV_U)user_events++;
    if(retired.trap)begin
      traps++;
      if(traps<=16)$display("LINUX_PROBE trap pc=%h insn=%h cause=%h tval=%h mode=%0d target=%h",retired.pc,retired.insn,retired.cause,retired.tval,retired.privilege,retired.next_pc);
    end
    if(events%1000000==0)begin $display("LINUX_PROBE events=%0d cycles=%0d pc=%h mode=%0d traps=%0d",events,cycles,retired.pc,csr.privilege,traps);$fflush();end
  end
  /* verilator lint_on BLKSEQ */
  initial begin
    rst_n=0;events=0;traps=0;user_events=0;console_bytes=0;text_tail="";command_index=0;
    command_started=0;linux_seen=0;init_seen=0;command_text="echo CPU5_$(uname -s)_OK\n";
    max_cycles=100000000;
    if($value$plusargs("MAX_CYCLES=%d",max_cycles))begin end
    smoke_mode=$test$plusargs("SBI_SMOKE");
    trace_start=0;trace_end=0;
    if($value$plusargs("TRACE_START=%d",trace_start))begin end
    if($value$plusargs("TRACE_END=%d",trace_end))begin end
    if(!$value$plusargs("IMAGE=%s",image_path)||!$value$plusargs("IMAGE_BYTES=%d",expected_image_bytes)||
       expected_image_bytes<=0||expected_image_bytes>=32'h07f00000)$fatal(1,"Supply +IMAGE and bounded +IMAGE_BYTES");
    dtb_path="cores/cpu05/firmware/cpu05.dtb";
    if($value$plusargs("DTB=%s",dtb_path))begin end
    for(int n=0;n<BYTES;n++)memory[n]=0;
    for(int n=0;n<128;n++)rom[n]=0;
    image_file=$fopen(image_path,"rb");if(image_file==0)$fatal(1,"Cannot open +IMAGE");
    loaded=$fread(memory,image_file,0,expected_image_bytes);
    if(loaded!=expected_image_bytes||$fgetc(image_file)!=-1)$fatal(1,"Guest image length mismatch");
    $fclose(image_file);
    dtb_file=$fopen(dtb_path,"rb");if(dtb_file==0)$fatal(1,"Missing CPU5 DTB");
    dtb_loaded=$fread(memory,dtb_file,32'h07f00000);$fclose(dtb_file);
    if(dtb_loaded<40||dtb_loaded>65536)$fatal(1,"Invalid DTB length");
    rom_word(0,32'h00000513);rom_word(4,32'h87f005b7);rom_word(8,32'h02059593);rom_word(12,32'h0205d593);
    rom_word(16,32'h800002b7);rom_word(20,32'h02029293);rom_word(24,32'h0202d293);rom_word(28,32'h00028067);
    $display("LINUX_PROBE image_bytes=%0d dtb_bytes=%0d RAM_BYTES=%0d max_cycles=%0d",loaded,dtb_loaded,BYTES,max_cycles);
    repeat(5)@(negedge clk);rst_n=1;
  end
  logic unused_signals;
  assign unused_signals=^{flush_done,flush_error,halted,ticks,irq,writebacks,held,retired,csr};
endmodule
