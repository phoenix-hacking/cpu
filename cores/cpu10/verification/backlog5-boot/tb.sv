`timescale 1ns/1ps
module backlog5_boot_tb(input bit clk,rst_n);
 import cpu05_pkg::*;
 localparam int CPU=10, HARTS=2,BYTES=128*1024*1024;
 localparam logic[63:0] BASE=64'h80000000;
 logic rv,rr,sv,sr,txv;logic[7:0] tx;
 mem_req_t req;mem_rsp_t rsp;retire_t retired[2][2];csr_state_t csr[2];
 logic[63:0] memory[BYTES/8];byte unsigned rom[128];
 longint unsigned cycles,max_cycles,events[2],supervisor[2],user_events[2],traps[2],last_pc[2];
 logic[1:0] user_sv39,kernel_sv39;
 string image,dtb,tail;int image_bytes;
 logic linux_seen,init_seen,negative_marker;
 backlog5_boot_board dut(.clk_i(clk),.rst_ni(rst_n),.tx_valid_o(txv),.tx_data_o(tx),
  .mem_req_valid_o(rv),.mem_req_ready_i(rr),.mem_req_o(req),
  .mem_rsp_valid_i(sv),.mem_rsp_ready_o(sr),.mem_rsp_i(rsp),.retired,.csr);
 assign rr=!sv;
 function automatic bit ends(input string s,t);
   return s.len()>=t.len()&&s.substr(s.len()-t.len(),s.len()-1)==t;
 endfunction
 task automatic word(input int off,input logic[31:0] x);
   for(int n=0;n<4;n++)rom[off+n]=x[n*8+:8];
 endtask
 /* verilator lint_off BLKSEQ */
 always @(posedge clk)begin
  if(!rst_n)begin cycles<=0;sv<=0;rsp<='0;end
  else begin
   cycles<=cycles+1;
   if(sv&&sr)sv<=0;
   if(rv&&rr)begin
    logic[63:0] a;a=req.addr&~64'd7;sv<=1;rsp<='0;rsp.id<=req.id;
    assert(req.kind inside {MEM_READ,MEM_WRITE})else $fatal(1,"BOOT_ATOMIC_ESCAPED_CACHE");
    if(a>=BASE&&a<BASE+64'(BYTES))begin
     for(int n=0;n<8;n++)begin
      if(req.kind==MEM_WRITE&&req.wstrb[n])memory[int'((a-BASE)>>3)][n*8+:8]=req.wdata[n*8+:8];
      rsp.rdata[n*8+:8]<=memory[int'((a-BASE)>>3)][n*8+:8];
     end
    end else if(req.kind==MEM_READ&&a>=64'h1000&&a<64'h1080)
     for(int n=0;n<8;n++)rsp.rdata[n*8+:8]<=rom[int'(a-64'h1000)+n];
    else begin rsp.error<=1;$display("BOOT_UNMAPPED cpu=%0d address=%h",CPU,req.addr);end
   end
   if(txv)begin
    $write("%c",tx);tail={tail,string'(tx)};
    if(tail.len()>256)tail=tail.substr(tail.len()-256,tail.len()-1);
    if(ends(tail,"Linux version "))linux_seen=1;
    if(ends(tail,"Run /init as init process"))init_seen=1;
    if(ends(tail,"CPU_BOOT_LINUX_USER_FAIL")||ends(tail,"CPU_BOOT_SMP_SHARED_FAIL"))
      $fatal(1,"BOOT_GUEST_RESULT_MISMATCH");
    if(ends(tail,HARTS==1?"CPU_BOOT_LINUX_USER_OK":"CPU_BOOT_SMP_SHARED_OK"))begin
      assert(linux_seen&&init_seen)else $fatal(1,"BOOT_MISSING_KERNEL_INIT");
      for(int h=0;h<HARTS;h++)begin
        assert(user_events[h]>1000&&supervisor[h]>1000&&kernel_sv39[h]&&user_sv39[h])
          else $fatal(1,"BOOT_MISSING_HART_EXECUTION hart=%0d",h);
      end
      assert(!negative_marker)else $fatal(1,"BOOT_NEGATIVE_COMPLETION_OBSERVER");
      $display("\nCHECKED BACKLOG5_LINUX cpu=%0d harts=%0d cycles=%0d events=%0d/%0d user=%0d/%0d supervisor=%0d/%0d traps=%0d/%0d",
       CPU,HARTS,cycles,events[0],events[1],user_events[0],user_events[1],supervisor[0],supervisor[1],traps[0],traps[1]);
      $finish;
    end
    if(tx==10)$fflush();
   end
   if(cycles>=max_cycles)$fatal(1,"BOOT_WATCHDOG cpu=%0d cycles=%0d pc=%h/%h events=%0d/%0d user=%0d/%0d",
    CPU,cycles,last_pc[0],last_pc[1],events[0],events[1],user_events[0],user_events[1]);
  end
 end
 always @(negedge clk)if(rst_n)begin
  for(int h=0;h<HARTS;h++)for(int l=0;l<2;l++)if(retired[h][l].valid)begin
   assert(retired[h][l].order==events[h])else $fatal(1,"BOOT_RETIRE_ORDER");
   events[h]++;last_pc[h]=retired[h][l].pc;
   if(retired[h][l].trap)begin
     traps[h]++;
     assert(!retired[h][l].rd_write&&!retired[h][l].fp_write&&!retired[h][l].mem_write)
       else $fatal(1,"BOOT_TRAP_SIDE_EFFECT");
     if(traps[h]<=12)$display("BOOT_TRAP cpu=%0d hart=%0d pc=%h cause=%h tval=%h",CPU,h,retired[h][l].pc,retired[h][l].cause,retired[h][l].tval);
   end
   if(retired[h][l].privilege==PRIV_S)begin supervisor[h]++;if(csr[h].satp[63:60]==8)kernel_sv39[h]=1;end
   if(retired[h][l].privilege==PRIV_U)begin user_events[h]++;if(csr[h].satp[63:60]==8)user_sv39[h]=1;end
   if(events[h]%1000000==0)begin
     $display("BOOT_PROGRESS cpu=%0d hart=%0d cycles=%0d events=%0d pc=%h user=%0d",CPU,h,cycles,events[h],last_pc[h],user_events[h]);$fflush();
   end
  end
 end
 /* verilator lint_on BLKSEQ */
 initial begin
   int f,n,value;
   events='{default:0};supervisor='{default:0};user_events='{default:0};traps='{default:0};last_pc='{default:0};
   user_sv39=0;kernel_sv39=0;linux_seen=0;init_seen=0;tail="";
   negative_marker=$test$plusargs("NEGATIVE_COMPLETION");max_cycles=800000000;
   if($value$plusargs("MAX_CYCLES=%d",max_cycles))begin end
   if(!$value$plusargs("IMAGE=%s",image)||!$value$plusargs("DTB=%s",dtb)||
      !$value$plusargs("IMAGE_BYTES=%d",image_bytes)||image_bytes<=0||image_bytes>=32'h07f00000)
      $fatal(1,"BOOT_BAD_INPUTS");
   foreach(memory[i])memory[i]=0;foreach(rom[i])rom[i]=0;
   f=$fopen(image,"rb");if(f==0)$fatal(1,"BOOT_MISSING_IMAGE");
   for(n=0;n<image_bytes;n++)begin
     value=$fgetc(f);if(value<0)$fatal(1,"BOOT_IMAGE_SIZE");memory[n>>3][(n&7)*8+:8]=8'(value);
   end
   if($fgetc(f)!=-1)$fatal(1,"BOOT_IMAGE_SIZE");$fclose(f);
   f=$fopen(dtb,"rb");if(f==0)$fatal(1,"BOOT_MISSING_DTB");n=0;
   value=$fgetc(f);
   while(value>=0&&n<65536)begin
     memory[(32'h07f00000+n)>>3][(n&7)*8+:8]=8'(value);n++;value=$fgetc(f);
   end
   if(n<40||value>=0)$fatal(1,"BOOT_DTB_SIZE");$fclose(f);
   assert(memory[32'h00fe0000][31:0]==32'hedfe0dd0)else $fatal(1,"BOOT_DTB_MAGIC");
   word(0,32'hf1402573);word(4,32'h87f005b7);word(8,32'h02059593);word(12,32'h0205d593);
   word(16,32'h800002b7);word(20,32'h02029293);word(24,32'h0202d293);word(28,32'h00028067);
   $display("BOOT_INPUTS cpu=%0d harts=%0d image_bytes=%0d dtb_bytes=%0d",CPU,HARTS,image_bytes,n);
 end
endmodule
