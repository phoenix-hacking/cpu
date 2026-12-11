`timescale 1ns/1ps
module cpu15_boot_ext_irq_tb;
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
  int external_traps[2];
  cpu15_boot_soc dut(.clk_i(clk),.rst_ni(rst_n),.rx_valid_i(1'b0),.rx_ready_o(rx_ready),.rx_data_i(8'b0),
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
        if(ends(tail,"CPU15_EXTERNAL_IRQ_FAIL\n"))$fatal(1,"bare-metal external IRQ payload reported failure");
        if(ends(tail,"CPU15_EXTERNAL_IRQ_OK\n"))begin
          if(external_traps[0]!=1||external_traps[1]!=1||meip!=0||seip!=0)$fatal(1,"unexpected external IRQ count or asserted output");
          $display("CHECKED CPU15_EXTERNAL_IRQ cycles=%0d M0=%0d S1=%0d",cycles,external_traps[0],external_traps[1]);$finish;
        end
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
      if(retired[h][l].trap)begin
        traps[h]++;
        if(!retired[h][l].interrupt_taken||
          (h==0&&(retired[h][l].privilege!=PRIV_M||retired[h][l].cause[62:0]!=11))||
          (h==1&&(retired[h][l].privilege!=PRIV_S||retired[h][l].cause[62:0]!=9)))
          $fatal(1,"unexpected trap hart=%0d cause=%h privilege=%d",h,retired[h][l].cause,retired[h][l].privilege);
        external_traps[h]++;
        if(traps[h]<=12)$display("CPU15_BOOT_TRAP hart=%0d pc=%h cause=%h tval=%h",h,retired[h][l].pc,retired[h][l].cause,retired[h][l].tval);
      end
      if(events[h]%1000000==0)$display("CPU15_BOOT hart=%0d cycles=%0d pc=%h retired=%0d s=%0d",h,cycles,pcs[h],events[h],supervisor[h]);
    end
  /* verilator lint_on BLKSEQ */
  initial begin
    int f,n;
    rst_n=0;events='{default:0};supervisor='{default:0};traps='{default:0};pcs='{default:0};tail="";
    max_cycles=30000;external_traps='{default:0};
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
