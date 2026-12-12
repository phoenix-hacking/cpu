`timescale 1ns/1ps
module cpu15_kernel_tb(input bit clk, rst_n);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  localparam int BYTES=128*1024*1024, WIDTH=6;
  logic req_valid,req_ready,rsp_valid,rsp_ready,tx_valid,rx_ready;
  logic[7:0] tx_data;
  mem_req_t req;
  mem_rsp_t rsp;
  retire_t retired[2][WIDTH];
  csr_state_t csr[2];
  logic [1:0] msip,mtip,meip,seip;
  logic[63:0] ticks,cycles,max_cycles,events[2],supervisor[2],traps[2],pcs[2];
  byte unsigned memory[BYTES],rom[128];
  string image,dtb,tail;
  int image_bytes;
  logic linux_seen,init_seen;
  logic[63:0] user_events[2];
  longint unsigned physical_kernel[2],virtual_kernel[2];
  logic[1:0] user_sv39;
  cpu15_boot_epoch_soc dut(.clk_i(clk),.rst_ni(rst_n),.rx_valid_i(1'b0),.rx_ready_o(rx_ready),.rx_data_i(8'b0),
    .tx_valid_o(tx_valid),.tx_ready_i(1'b1),.tx_data_o(tx_data),.external_irq_i(1'b0),
    .mem_req_valid_o(req_valid),.mem_req_ready_i(req_ready),.mem_req_o(req),
    .mem_rsp_valid_i(rsp_valid),.mem_rsp_ready_o(rsp_ready),.mem_rsp_i(rsp),.retire_o(retired),.csr_o(csr),
    .msip_o(msip),.mtip_o(mtip),.meip_o(meip),.seip_o(seip),.time_o(ticks));
  assign req_ready=!rsp_valid;
  function automatic bit ends(input string s,suffix);
    return s.len()>=suffix.len() && s.substr(s.len()-suffix.len(),s.len()-1)==suffix;
  endfunction
  task automatic rom_word(input int offset,input logic[31:0] word);
    for(int n=0;n<4;n++)rom[offset+n]=word[n*8+:8];
  endtask
  /* verilator lint_off BLKSEQ */
  always @(posedge clk)begin
    if(!rst_n)begin cycles<=0;rsp_valid<=0;rsp<='0;end
    else begin
      cycles<=cycles+1;
      if(cycles%100000==0)begin
        $display("CPU15_PROGRESS cycles=%0d retired=%0d/%0d supervisor=%0d/%0d vm=%0d/%0d",
          cycles,events[0],events[1],supervisor[0],supervisor[1],virtual_kernel[0],virtual_kernel[1]);
        $fflush();
      end
      if(rsp_valid&&rsp_ready)rsp_valid<=0;
      if(req_valid&&req_ready)begin
        logic[63:0] aligned;
        aligned=req.addr&~64'd7;
        rsp_valid<=1;rsp<='0;rsp.id<=req.id;
        if(aligned>=BASE&&aligned<BASE+64'(BYTES))begin
          for(int n=0;n<8;n++)begin
            if(req.kind==MEM_WRITE&&req.wstrb[n])memory[int'(aligned-BASE)+n]=req.wdata[n*8+:8];
            rsp.rdata[n*8+:8]<=memory[int'(aligned-BASE)+n];
          end
        end else if(req.kind==MEM_READ&&aligned>=64'h1000&&aligned<64'h1080)begin
          for(int n=0;n<8;n++)rsp.rdata[n*8+:8]<=rom[int'(aligned-64'h1000)+n];
        end else begin
          rsp.error<=1;
          $display("CPU15_BOOT_UNMAPPED cycles=%0d addr=%h kind=%d instruction=%b",cycles,req.addr,req.kind,req.instruction);
        end
      end
      if(tx_valid)begin
        $write("%c",tx_data);
        tail={tail,string'(tx_data)};
        if(tail.len()>128)tail=tail.substr(tail.len()-128,tail.len()-1);
        if(ends(tail,"Linux version "))linux_seen=1;
        if(ends(tail,"Run /init as init process"))init_seen=1;
        if(ends(tail,"CPU15_LINUX_SMP_SHARED_FAIL"))$fatal(1,"SMP Linux init rejected affinity, CPU identity or the shared counter");
        if(ends(tail,"CPU15_LINUX_SMP_SHARED_OK"))begin
          if(!linux_seen||!init_seen||user_events[0]<1000||user_events[1]<1000||user_sv39!=2'b11)
            $fatal(1,"SMP Linux marker lacks kernel/init and independent per-hart Sv39 U-mode retirement");
          $display("CHECKED CPU15_LINUX_SMP cycles=%0d u_events=%0d/%0d s_events=%0d/%0d traps=%0d/%0d",
            cycles,user_events[0],user_events[1],supervisor[0],supervisor[1],traps[0],traps[1]);$finish;
        end
        if($test$plusargs("COPY_PROBE")&&ends(tail,"CPU15_RAM_COPY_PROBE_OK\n"))begin
          $display("CHECKED CPU15_CHECKPOINT_COPY cycles=%0d events=%0d/%0d",cycles,events[0],events[1]);$finish;
        end
        if($test$plusargs("COPY_PROBE")&&ends(tail,"CPU15_RAM_COPY_PROBE_FAIL\n"))
          $fatal(1,"checked byte-copy verification failed");
        if(tx_data==10)$fflush();
      end
      if(cycles>=max_cycles)$fatal(1,"CPU15_BOOT watchdog cycles=%0d pc=%h/%h events=%0d/%0d s=%0d/%0d modes=%0d/%0d",
        cycles,pcs[0],pcs[1],events[0],events[1],supervisor[0],supervisor[1],csr[0].privilege,csr[1].privilege);
    end
  end
  always @(negedge clk)if(rst_n)
    for(int h=0;h<2;h++)for(int l=0;l<WIDTH;l++)if(retired[h][l].valid)begin
      events[h]++;pcs[h]=retired[h][l].pc;
      if(retired[h][l].privilege==PRIV_S)supervisor[h]++;
      if(retired[h][l].privilege==PRIV_S&&!retired[h][l].trap)begin
        if(csr[h].satp[63:60]==0&&retired[h][l].pc>=64'h80200000&&retired[h][l].pc<64'h81000000)begin
          physical_kernel[h]++;
          if(physical_kernel[h]==1||physical_kernel[h]==128)
            $display("CPU15_PHYSICAL hart=%0d cycles=%0d pc=%h insn=%h count=%0d",
                     h,cycles,retired[h][l].pc,retired[h][l].insn,physical_kernel[h]);
        end
        if(csr[h].satp[63:60]==8&&retired[h][l].pc>=64'hffffffff80000000&&
           retired[h][l].pc<64'hffffffff81000000)begin
          virtual_kernel[h]++;
          if(virtual_kernel[h]<=16||virtual_kernel[h]%256==0)begin
            $display("CPU15_VIRTUAL hart=%0d cycles=%0d pc=%h insn=%h count=%0d",
                     h,cycles,retired[h][l].pc,retired[h][l].insn,virtual_kernel[h]);
            $fflush();
          end
          if(virtual_kernel[h]==4096&&$test$plusargs("SV39_CHECKPOINT"))begin
            if(physical_kernel[h]<128||events[1-h]<1000)$fatal(1,"CPU15_KERNEL_HANDOFF");
            $display("CPU15_SV39_PASS hart=%0d cycles=%0d physical=%0d virtual_retired=%0d other_hart=%0d",
                     h,cycles,physical_kernel[h],virtual_kernel[h],events[1-h]);
            $finish;
          end
        end
      end
      if(retired[h][l].privilege==PRIV_U)begin
        user_events[h]++;
        if(csr[h].satp[63:60]==4'd8)user_sv39[h]=1;
      end
      if(retired[h][l].trap)begin
        traps[h]++;
        if(traps[h]<=12)$display("CPU15_BOOT_TRAP hart=%0d pc=%h cause=%h tval=%h",h,retired[h][l].pc,retired[h][l].cause,retired[h][l].tval);
      end
      if(events[h]%1000000==0)$display("CPU15_BOOT hart=%0d cycles=%0d pc=%h retired=%0d s=%0d",h,cycles,pcs[h],events[h],supervisor[h]);
    end
  /* verilator lint_on BLKSEQ */
  initial begin
    int f,n;
    physical_kernel='{default:0};virtual_kernel='{default:0};
    events='{default:0};supervisor='{default:0};traps='{default:0};pcs='{default:0};tail="";
    max_cycles=250000000;linux_seen=0;init_seen=0;user_events='{default:0};user_sv39=0;
    if($value$plusargs("MAX_CYCLES=%d",max_cycles))begin end
    if(!$value$plusargs("IMAGE=%s",image)||!$value$plusargs("IMAGE_BYTES=%d",image_bytes)||
       image_bytes<=0||image_bytes>=32'h07f00000||!$value$plusargs("DTB=%s",dtb))$fatal(1,"Invalid guest inputs");
    foreach(memory[i])memory[i]=0;
    foreach(rom[i])rom[i]=0;
    f=$fopen(image,"rb");if(f==0)$fatal(1,"missing image");
    n=$fread(memory,f,0,image_bytes);
    if(n!=image_bytes||$fgetc(f)!=-1)$fatal(1,"wrong image length");
    $fclose(f);
    f=$fopen(dtb,"rb");if(f==0)$fatal(1,"missing DTB");
    n=$fread(memory,f,32'h07f00000,65536);
    if(n<40||$fgetc(f)!=-1)$fatal(1,"wrong DTB length");
    $fclose(f);
    // csrr a0,mhartid; load 0x87f00000 in a1 and jump to 0x80000000.
    rom_word(0,32'hf1402573);rom_word(4,32'h87f005b7);rom_word(8,32'h02059593);rom_word(12,32'h0205d593);
    rom_word(16,32'h800002b7);rom_word(20,32'h02029293);rom_word(24,32'h0202d293);rom_word(28,32'h00028067);
  end
endmodule
