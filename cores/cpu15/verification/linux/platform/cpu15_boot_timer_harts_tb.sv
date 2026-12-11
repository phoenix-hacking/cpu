`timescale 1ns/1ps
module cpu15_boot_timer_harts_tb;
  import cpu05_pkg::*;
  import cpu11_pkg::*;
  localparam int WIDTH=6;
  localparam logic [63:0] BASE=64'h80000000;
  logic clk, rst_n;
  initial begin clk=0; forever #5 clk=~clk;end
  logic [1:0][11:0] irq;
  logic [1:0] ended, mtip;
  int interrupts[2];
  int cycles;
  logic [63:0] time_value;
  memory_policy_t policy[2];
  retire_t retired[2][WIDTH];
  logic request,ready,response,accept_response,other_request,other_ready,other_response,other_accept;
  mem_req_t payload,other_payload;
  mem_rsp_t reply,other_reply;
  byte unsigned ram[8192];
  string path;
  always_comb begin
    irq='0;
    irq[0][7]=mtip[0]; irq[1][7]=mtip[1];
    policy='{default:memory_policy_t'(0)};
  end
  cpu13_smp #(.RESET_PC(BASE),.WIDTH(WIDTH),.ENTRIES(16),.L1_LINES(16),.L2_LINES(64)) cpu(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(time_value),.fusion_enable_i(2'b00),.opcache_enable_i(2'b00),
    .single_step_i(2'b00),.prediction_enable_i(2'b11),.gshare_i(2'b11),.commit_ready_i(2'b11),
    .memory_policy_i(policy),.hart_reset_i(2'b00),.quiesce_i(2'b00),
    .dma_req_valid_i(1'b0),.dma_req_i('0),.dma_rsp_ready_i(1'b1),
    .mem_req_valid_o(request),.mem_req_ready_i(ready),.mem_req_o(payload),
    .mem_rsp_valid_i(response),.mem_rsp_ready_o(accept_response),.mem_rsp_i(reply),.retire_o(retired));
  cpu15_boot_timer_route route(
    .clk_i(clk),.rst_ni(rst_n),.req_valid_i(request),.req_ready_o(ready),.req_i(payload),
    .rsp_valid_o(response),.rsp_ready_i(accept_response),.rsp_o(reply),
    .other_req_valid_o(other_request),.other_req_ready_i(other_ready),.other_req_o(other_payload),
    .other_rsp_valid_i(other_response),.other_rsp_ready_o(other_accept),.other_rsp_i(other_reply),
    .time_o(time_value),.mtip_o(mtip));
  assign other_ready=!other_response;
  /* verilator lint_off BLKSEQ */
  always @(posedge clk) begin
    if(!rst_n)begin other_response<=0;other_reply<='0;ended<=0;cycles<=0;end
    else begin
      cycles<=cycles+1;
      if(other_response&&other_accept)other_response<=0;
      if(other_request&&other_ready)begin
        other_response<=1;
        other_reply<='0;
        other_reply.id<=other_payload.id;
        if(other_payload.addr>=BASE&&other_payload.addr<BASE+64'(8192))begin
          for(int n=0;n<8;n++) begin
            if(other_payload.kind==MEM_WRITE&&other_payload.wstrb[n])
              ram[int'((other_payload.addr&~64'd7)-BASE)+n]=other_payload.wdata[8*n+:8];
            other_reply.rdata[8*n+:8]<=ram[int'((other_payload.addr&~64'd7)-BASE)+n];
          end
        end else if(other_payload.addr inside {64'h10000100,64'h10000108} &&
                    other_payload.kind==MEM_WRITE && other_payload.wstrb=='1)begin
          int h;
          h=int'(other_payload.addr[3]);
          if(ended[h]||other_payload.wdata!=(64'h71a000|64'(h)))$fatal(1,"wrong or duplicate hart signature");
          ended[h]<=1;
        end else other_reply.error<=1;
      end
      if(cycles>30000)$fatal(1,"CPU15 timer hart watchdog ended=%b traps=%0d/%0d",ended,interrupts[0],interrupts[1]);
    end
  end
  always @(negedge clk)if(rst_n)begin
    for(int h=0;h<2;h++)for(int l=0;l<WIDTH;l++)if(retired[h][l].valid&&retired[h][l].trap)begin
      if(!retired[h][l].interrupt_taken||retired[h][l].cause[62:0]!=7||
         retired[h][l].privilege!=PRIV_M)$fatal(1,"unexpected hart trap %0d cause %h",h,retired[h][l].cause);
      interrupts[h]++;
    end
    if(ended==2'b11)begin
      if(interrupts[0]!=1||interrupts[1]!=1||mtip!=0)$fatal(1,"wrong timer delivery count");
      $display("CHECKED CPU15_BOOT_HARTS cycles=%0d machine_timer_traps=%0d/%0d",cycles,interrupts[0],interrupts[1]);$finish;
    end
  end
  /* verilator lint_on BLKSEQ */
  initial begin
    int f, count;
    rst_n=0;interrupts='{default:0};
    if(!$value$plusargs("ROM=%s",path))$fatal(1,"missing ROM");
    f=$fopen(path,"rb");if(f==0)$fatal(1,"unable to open ROM");
    foreach(ram[i])ram[i]=0;
    count=$fread(ram,f);$fclose(f);
    if(count<=0||count>4096)$fatal(1,"invalid ROM size");
    repeat(4)@(negedge clk);rst_n=1;
  end
endmodule
