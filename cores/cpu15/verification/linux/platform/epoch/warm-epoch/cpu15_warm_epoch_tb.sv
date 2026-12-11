`timescale 1ns/1ps
module cpu15_warm_epoch_tb;
  localparam int BOOT_TAGS=1;
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  localparam int BYTES=128*1024*1024, WIDTH=6;
  bit clk;
  initial forever #5 clk=~clk;
  logic rst_n,req_valid,req_ready,rsp_valid,rsp_ready,tx_valid,rx_ready;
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
  logic hsm_smoke, copy_probe;
  logic [63:0] observed_barriers[2];
  logic warm, request_sent, warm_ack_overlap, phase_written, phase_restarted;
  logic [63:0] overlap_cycle;
  always @(negedge clk)if(!rst_n)begin
    warm<=0;request_sent<=0;phase_written<=0;phase_restarted<=0;
  end else begin
    for(int l=0;l<WIDTH;l++)begin
      if(retired[0][l].valid&&!retired[0][l].trap&&retired[0][l].mem_valid&&
         retired[0][l].mem_write&&retired[0][l].mem_addr==64'h80002000)begin
        if(retired[0][l].mem_wdata==64'd1)phase_written<=1;
        if(retired[0][l].mem_wdata==64'd2)phase_restarted<=1;
      end
    end
    if(!request_sent&&phase_written&&dut.cores_i.recycle_request[0])begin
      warm<=1;request_sent<=1;
    end
    if(dut.cores_i.boot_reset_debug[0].warm_resets==1)warm<=0;
  end
  logic [63:0] last_rd[2][32];
  logic [63:0] last_stores[2], last_loads[2], sample_period;
  cpu15_warm_epoch_soc #(.BOOT_TAGS(BOOT_TAGS)) dut(.clk_i(clk),.rst_ni(rst_n),.warm_i({1'b0,warm}),.rx_valid_i(1'b0),.rx_ready_o(rx_ready),.rx_data_i(8'b0),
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
    if(!rst_n)begin cycles<=0;rsp_valid<=0;rsp<='0;observed_barriers<='{default:0};warm_ack_overlap<=0;overlap_cycle<=0;end
    else begin
      cycles<=cycles+1;
      if(warm && dut.cores_i.recycle_ack[0])begin
        if(!warm_ack_overlap)overlap_cycle<=cycles;
        warm_ack_overlap<=1;
      end
      for(int h=0;h<2;h++)begin
        if(dut.cores_i.recycle_ack[h])begin
          if(!dut.cores_i.recycle_request[h]||!dut.cores_i.epoch_idle||
             dut.cores_i.boot_reset_debug[h].allocated_tags!=17'd1||
             dut.cores_i.boot_reset_debug[h].accepted!=dut.cores_i.boot_reset_debug[h].completed)
            $fatal(1,"CPU15_MIN_EPOCH_UNSAFE_ACK hart=%0d",h);
          observed_barriers[h]<=observed_barriers[h]+1;
        end
      end
      if(dut.cores_i.epoch.accepted[0]&&dut.cores_i.request[0].id!=16'd0)
        $fatal(1,"CPU15_MIN_EPOCH_NONZERO_TAG hart=0");
      if(dut.cores_i.epoch.accepted[1]&&dut.cores_i.request[1].id!=16'd0)
        $fatal(1,"CPU15_MIN_EPOCH_NONZERO_TAG hart=1");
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
        if(hsm_smoke&&ends(tail,"CPU15_SBI_HSM_FAIL\n"))$fatal(1,"SMP HSM payload rejected the boot ABI or HSM result");
        if(hsm_smoke&&ends(tail,"CPU15_SBI_HSM_OK\n"))begin
          if(supervisor[0]==0||supervisor[1]==0)$fatal(1,"HSM token missing real supervisor retirement on both harts");
          $display("CHECKED CPU15_SBI_HSM cycles=%0d s_events=%0d/%0d traps=%0d/%0d",
            cycles,supervisor[0],supervisor[1],traps[0],traps[1]);$finish;
        end
        if(copy_probe&&ends(tail,"CPU15_WARM_EPOCH_BAD\n"))
          $fatal(1,"CPU15_WARM_EPOCH_WRONG_DATA");
        if(copy_probe&&ends(tail,"CPU15_WARM_EPOCH_OK\n"))begin
          if(!request_sent||!warm_ack_overlap||overlap_cycle==0||
             dut.cores_i.boot_reset_debug[0].warm_resets!=1||dut.cores_i.boot_reset_debug[1].warm_resets!=0||
             dut.cores_i.boot_reset_debug[0].stale!=0||dut.cores_i.boot_reset_debug[1].stale!=0||
             observed_barriers[0]==0||observed_barriers[1]==0||!phase_restarted)
            $fatal(1,"CPU15_WARM_EPOCH_COVERAGE");
          $display("CHECKED CPU15_WARM_EPOCH cycles=%0d tags=1 recycles=%0d/%0d stale=0/0 resets=1/0 overlap=%0d events=%0d/%0d",
                   cycles,observed_barriers[0],observed_barriers[1],overlap_cycle,events[0],events[1]);
          $finish;
        end
        if(tx_data==10)$fflush();
      end
      if(sample_period!=0&&cycles!=0&&cycles%sample_period==0)begin
        for(int h=0;h<2;h++)
          $display("CPU15_HSM_PROGRESS cycles=%0d hart=%0d pc=%h mode=%0d retired=%0d supervisor=%0d ra=%h a0=%h a1=%h a2=%h a5=%h last_load=%h last_store=%h",
            cycles,h,pcs[h],csr[h].privilege,events[h],supervisor[h],last_rd[h][1],
            last_rd[h][10],last_rd[h][11],last_rd[h][12],last_rd[h][15],last_loads[h],last_stores[h]);
        $display("CPU15_BOOT_TRANSPORT tags=%0d/%0d exhausted=%b/%b accepted=%0d/%0d completed=%0d/%0d recycles=%0d/%0d",
          dut.cores_i.boot_reset_debug[0].allocated_tags,dut.cores_i.boot_reset_debug[1].allocated_tags,
          dut.cores_i.boot_reset_debug[0].exhausted,dut.cores_i.boot_reset_debug[1].exhausted,
          dut.cores_i.boot_reset_debug[0].accepted,dut.cores_i.boot_reset_debug[1].accepted,
          dut.cores_i.boot_reset_debug[0].completed,dut.cores_i.boot_reset_debug[1].completed,
          dut.cores_i.boot_recycles[0],dut.cores_i.boot_recycles[1]);
        $fflush();
      end
      if(cycles>=max_cycles)$fatal(1,"CPU15_BOOT watchdog cycles=%0d pc=%h/%h events=%0d/%0d s=%0d/%0d modes=%0d/%0d",
        cycles,pcs[0],pcs[1],events[0],events[1],supervisor[0],supervisor[1],csr[0].privilege,csr[1].privilege);
    end
  end
  always @(negedge clk)if(rst_n)
    for(int h=0;h<2;h++)for(int l=0;l<WIDTH;l++)if(retired[h][l].valid)begin
      events[h]++;pcs[h]=retired[h][l].pc;
      if(retired[h][l].rd_write&&!retired[h][l].trap&&retired[h][l].rd!=0)
        last_rd[h][retired[h][l].rd]=retired[h][l].rd_data;
      if(retired[h][l].mem_valid&&!retired[h][l].trap)
        if(retired[h][l].mem_write)last_stores[h]=retired[h][l].mem_addr;
        else last_loads[h]=retired[h][l].mem_addr;
      if(retired[h][l].privilege==PRIV_S)supervisor[h]++;
      if(retired[h][l].trap)begin
        traps[h]++;
        if(traps[h]<=12)$display("CPU15_BOOT_TRAP hart=%0d pc=%h cause=%h tval=%h",h,retired[h][l].pc,retired[h][l].cause,retired[h][l].tval);
      end
      if(events[h]%1000000==0)$display("CPU15_BOOT hart=%0d cycles=%0d pc=%h retired=%0d s=%0d",h,cycles,pcs[h],events[h],supervisor[h]);
    end
  /* verilator lint_on BLKSEQ */
  initial begin
    int f,n;
    rst_n=0;events='{default:0};supervisor='{default:0};traps='{default:0};pcs='{default:0};tail="";
    foreach(last_rd[h,r])last_rd[h][r]=0;
    last_stores='{default:0};last_loads='{default:0};sample_period=0;
    if($value$plusargs("PROBE_EVERY=%d",sample_period))begin end
    max_cycles=100000000;hsm_smoke=$test$plusargs("HSM_SMOKE");copy_probe=$test$plusargs("COPY_PROBE");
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
    repeat(5)@(negedge clk);rst_n=1;
  end
endmodule
