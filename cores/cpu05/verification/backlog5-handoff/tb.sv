`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
module cpu05_backlog5_handoff_tb;
  import cpu05_pkg::*;
  localparam logic[63:0] BASE=64'h80000000,VM=64'h8000000000080004;
  localparam int BYTES=131072;
  logic clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n,req_valid,req_ready,rsp_valid,rsp_ready,busy;
  mem_req_t req,held;
  mem_rsp_t rsp;
  logic tx_valid,rx_ready,flush_done,flush_error,halted;
  logic[7:0] tx_data;
  retire_t retired;
  csr_state_t csr;
  logic[63:0] ticks,hits,misses,writebacks;
  logic[11:0] irq;
  cpu05_soc dut(.clk_i(clk),.rst_ni(rst_n),.external_irq_i(1'b0),
    .rx_valid_i(1'b0),.rx_data_i(8'b0),.rx_ready_o(rx_ready),
    .tx_valid_o(tx_valid),.tx_data_o(tx_data),.tx_ready_i(1'b1),
    .mem_req_valid_o(req_valid),.mem_req_ready_i(req_ready),.mem_req_o(req),
    .mem_rsp_valid_i(rsp_valid),.mem_rsp_ready_o(rsp_ready),.mem_rsp_i(rsp),
    .flush_i(1'b0),.flush_done_o(flush_done),.flush_error_o(flush_error),
    .retire_o(retired),.csr_state_o(csr),.halted_o(halted),.time_o(ticks),
    .irq_o(irq),.cache_hits_o(hits),.cache_misses_o(misses),.writebacks_o(writebacks));
  byte unsigned memory[BYTES];
  logic[63:0] shadow[32];
  logic[63:0] physical_address,expected_data,captured_read,incoming_satp;
  logic captured_error;
  int region,condition,strict_stage,delay_cycles,delay_left,cycles,checks,events,stage;
  int m_events,s_events,u_events,region_reads,device_requests,walk_reads,held_cycles;
  int unused_args;
  string image_path;
  function automatic logic[63:0] word_at(input logic[63:0] address);
    logic[63:0] result;int index;
    result=0;index=int'((address&~64'd7)-BASE);
    if(address>=BASE&&index<=BYTES-8)
      for(int n=0;n<8;n++)result[n*8+:8]=memory[index+n];
    return result;
  endfunction
  task automatic write_word(input logic[63:0] address,value);
    for(int n=0;n<8;n++)memory[int'(address-BASE)+n]=value[n*8+:8];
  endtask
  task automatic check(input logic value,input string what);
    checks++;
    if(!value)$fatal(1,"CPU05_HANDOFF_CHECK %s",what);
  endtask
  always @(negedge clk)begin
    if(!rst_n)req_ready<=0;
    else req_ready<=!busy&&!rsp_valid&&(cycles%4!=0);
  end
  /* verilator lint_off BLKSEQ */
  always @(posedge clk)begin
    if(!rst_n)begin
      busy<=0;rsp_valid<=0;rsp<='0;held<='0;delay_left<=0;cycles<=0;
      captured_read<=0;captured_error<=0;
    end else begin
      cycles<=cycles+1;
      if(req_valid&&!req_ready)held_cycles++;
      if(rsp_valid&&rsp_ready)rsp_valid<=0;
      if(req_valid&&req_ready)begin
        check(!busy&&!rsp_valid,"single external owner");
        check(req.kind==MEM_READ,"read-only handoff workload has no RAM write");
        held<=req;busy<=1;delay_left<=delay_cycles;
        captured_read<=word_at(req.addr);
        captured_error<=req.addr<BASE||req.addr>=BASE+64'(BYTES);
        if(req.addr>=BASE+64'h4000&&req.addr<BASE+64'h8000)walk_reads++;
      end else if(busy)begin
        if(delay_left==0)begin
          busy<=0;rsp_valid<=1;rsp<='0;rsp.id<=held.id;
          rsp.error<=captured_error;rsp.rdata<=captured_read;
        end else delay_left<=delay_left-1;
      end
      if(dut.lv&&dut.lr&&dut.lq.addr<BASE)begin
        check(region!=0&&dut.lq.addr==physical_address,"actual physical device route");
        check(dut.lq.kind==MEM_READ&&!dut.lq.instruction,"single read with no device side effect");
        check(dut.lq.size==(region==1?3'd0:region==3?3'd2:3'd3),"device width");
        device_requests++;
      end
      if(cycles>50000)$fatal(1,"CPU05_HANDOFF_CHECK watchdog pc=%h mode=%0d",retired.pc,csr.privilege);
    end
  end
  always @(negedge clk)if(rst_n&&retired.valid)begin
    logic[63:0] expected_address,expected_current_satp;
    int rejected;
    check(retired.order==64'(events),"contiguous retirement order");events++;
    check(!retired.trap,"no trap can substitute for payload execution");
    case(retired.privilege)
      PRIV_M:m_events++;
      PRIV_S:s_events++;
      PRIV_U:u_events++;
      default:$fatal(1,"CPU05_HANDOFF_CHECK bad privilege");
    endcase
    if(retired.rd_write&&retired.rd!=0)shadow[retired.rd]=retired.rd_data;
    if(retired.rd_write&&retired.rd==23)begin
      expected_address=stage==0?physical_address:64'h40001000+(physical_address&64'hfff);
      // CPU5's retirement memory address is physical. The separately tracked
      // architectural a2 register supplies the independently checked VA.
      check(shadow[12]==expected_address,"architectural region virtual operand");
      check(retired.mem_valid&&!retired.mem_write&&retired.mem_addr==physical_address,"retired region physical address and direction");
      check(retired.rd_data==expected_data,"independent RAM/device data value");
      check(retired.privilege==(stage==2?PRIV_U:PRIV_S),"region access at intended boot milestone");
      region_reads++;
    end
    if(retired.rd_write&&retired.rd==31)begin
      check(retired.rd_data==64'h501+64'(stage)&&stage<3,"ordered actual milestone instruction");
      check(region_reads==stage+1,"exactly one checked region read before milestone");
      check(shadow[23]==expected_data,"observed region result retained");
      expected_current_satp=stage==0?incoming_satp:VM;
      check(csr.satp==expected_current_satp,"actual current satp matches transition");
      check(retired.privilege==(stage==2?PRIV_U:PRIV_S),"milestone privilege");
      // These comparisons are the contract checker. The stimulus condition
      // never changes a contract value, and never drives the DUT directly.
      rejected=0;
      if(shadow[20]!=0)rejected|=1;
      if(shadow[21]!=64'h80010000||shadow[24]!=64'hedfe0dd0)rejected|=2;
      if(shadow[22]!=0)rejected|=4;
      $display("HANDOFF_OBSERVATION stage=%0d region=%0d condition=%0d hart=%016h dtb=%016h initial_satp=%016h current_satp=%016h dtb_magic=%016h data=%016h rejected=%0d privilege=%0d order=%0d",stage,region,condition,shadow[20],shadow[21],shadow[22],csr.satp,shadow[24],shadow[23],rejected,retired.privilege,retired.order);
      if(strict_stage==stage&&rejected!=0)$fatal(1,"CPU05_HANDOFF_REJECT stage=%0d region=%0d mask=%0d",stage,region,rejected);
      check(rejected==(condition==0?0:condition==1?1:condition==2?2:4),"checker detects exactly the injected firmware field");
      stage++;
      if(stage==3)begin
        check(m_events>0&&s_events>0&&u_events>0,"M/S/U all architecturally executed");
        check(walk_reads>0&&hits>0&&misses>0&&held_cycles>0,"real translation/cache/backpressure paths");
        check(device_requests==(region==0?0:3),"no extra or missing physical device operation");
        $display("CHECKED CPU05_HANDOFF condition=%0d region=%0d stages=3 region_reads=%0d device_requests=%0d walks=%0d events=%0d m=%0d s=%0d u=%0d checks=%0d",condition,region,region_reads,device_requests,walk_reads,events,m_events,s_events,u_events,checks);
        $finish;
      end
    end
  end
  /* verilator lint_on BLKSEQ */
  initial begin
    rst_n=0;region=0;condition=0;strict_stage=-1;delay_cycles=3;
    cycles=0;checks=0;events=0;stage=0;m_events=0;s_events=0;u_events=0;
    region_reads=0;device_requests=0;walk_reads=0;held_cycles=0;
    unused_args=$value$plusargs("REGION=%d",region);
    unused_args=$value$plusargs("CONDITION=%d",condition);
    unused_args=$value$plusargs("STRICT_STAGE=%d",strict_stage);
    unused_args=$value$plusargs("DELAY=%d",delay_cycles);
    check(region>=0&&region<4&&condition>=0&&condition<5,"finite stimulus configuration");
    image_path="cores/cpu05/verification/backlog5-handoff/payload.hex";
    for(int n=0;n<BYTES;n++)memory[n]=0;
    for(int n=0;n<32;n++)shadow[n]=0;
    $readmemh(image_path,memory);
    case(region)
      0:begin physical_address=64'h8000d000;expected_data=64'h1122334455667788;end
      1:begin physical_address=64'h10000005;expected_data=64'h60;end
      2:begin physical_address=64'h02004000;expected_data=64'hffffffffffffffff;end
      3:begin physical_address=64'h0c000004;expected_data=0;end
      default:$fatal(1,"CPU05_HANDOFF_CHECK undefined region");
    endcase
    incoming_satp=condition==3?64'd1:condition==4?VM:64'd0;
    write_word(BASE+64'hf000,condition==1?64'd1:64'd0);
    write_word(BASE+64'hf008,condition==2?64'h80010008:64'h80010000);
    write_word(BASE+64'hf010,incoming_satp);
    write_word(BASE+64'hf018,physical_address);
    write_word(BASE+64'hf020,64'(region));
    write_word(BASE+64'hd000,64'h1122334455667788);
    // Independent SV39 page-table bytes: identity supervisor code and MMIO,
    // one user code page, and one translated RAM/device page. A/D preset.
    write_word(BASE+64'h4000,64'hcf);
    write_word(BASE+64'h4008,((BASE+64'h6000)>>2)|1);
    write_word(BASE+64'h4010,((BASE+64'h5000)>>2)|1);
    write_word(BASE+64'h5000,(BASE>>2)|64'hcf);
    write_word(BASE+64'h6000,((BASE+64'h7000)>>2)|1);
    write_word(BASE+64'h7000,((BASE+64'h8000)>>2)|64'hdb);
    write_word(BASE+64'h7008,((physical_address&~64'hfff)>>2)|64'hd7);
    repeat(5)@(negedge clk);rst_n=1;
  end
endmodule
