`timescale 1ns/1ps
// The board adapter maps the service bank at 0x10000000, reserves the
// remaining host banks as zero and records the driver's notification writes.
module cpu26_firmware_tb;
  import cpu26_pkg::*;
  bit clk,rst_n,run,poison,issue;
  always #5 clk=~clk;
  request_t command;
  response_t response;
  debug_req_t dbg;
  injection_t plan;
  logic ready,rv,boot;
  logic [3:0] irq;
  logic [63:0] log_word;
  bit [63:0] ram[4096];
  logic [1:0] halted;
  logic fault,req_valid,rsp_ready;
  logic [1:0][63:0] satp,scratch;
  logic quiet;
  bit returned;
  cpu05_pkg::retire_t [7:0] trace;
  cpu17_pkg::request_t req;
  cpu17_pkg::response_t reply;
  int cycle,observations,acks,exits,retires;
  wire accepted=req_valid && !returned;
  wire write=accepted && req.payload.kind==cpu05_pkg::MEM_WRITE;
  wire [63:0] addr=req.payload.addr;
  wire clear=write && addr==64'h10000000 && req.payload.wdata==1;
  cpu26_ras_ctrl service(.clk,.rst_n,.warm_i(0),.debug_i(dbg),.injection_i(plan),
    .boot_o(boot),.halt_o(),.allowed_o(),.locked_o(),.busy_o(),.done_o(),.fail_o(),.test_o(),
    .debug_data_o(),.valid_i(issue),.ready_o(ready),.req_i(command),.principal_i(0),
    .assigned_device_i(7),.link_xor_i(0),.retry_limit_i(0),.valid_o(rv),.ready_i(1),
    .rsp_o(response),.reader_i(0),.clear_i(clear),.log_o(log_word),.irq_o(irq),.period_i(0),
    .pending_o(),.scans_o(),.repairs_o(),.drops_o(),.injection_cycle_o());
  cpu21_smp_processor cpu(.clk_i(clk),.rst_ni(run),.tile_i(0),.epoch_i(26),
    .time_i(64'(cycle)),.irq_i(0),.commit_ready_i('1),.writes_i('0),.snoop_i(0),.snoop_addr_i(0),
    .valid_o(req_valid),.ready_i(!returned),.request_o(req),.valid_i(returned),.ready_o(rsp_ready),
    .response_i(reply),.halted_o(halted),.trace_o(trace),.flush_i(0),.freeze_i(&halted),.quiet_o(quiet),
    .satp_o(satp),.scratch_o(scratch),.check_xor_i(0),.fault_o(fault));
  always @(posedge clk) begin
    cycle++;
    if(cycle>30000) $fatal(1,"FW_TIMEOUT run=%b boot=%b halted=%b quiet=%b valid=%b returned=%b addr=%h retires=%d events=%d acks=%d exits=%d",run,boot,halted,quiet,req_valid,returned,addr,retires,observations,acks,exits);
    if(run) begin
      if(fault || !boot) $fatal(1,"FW_CPU_FAULT");
      for(int i=0;i<8;i++) if(trace[i].valid) begin
        if(trace[i].trap) $fatal(1,"FW_TRAP pc=%h cause=%d",trace[i].pc,trace[i].cause);
        if($test$plusargs("TRACE")) $display("FW_RETIRE cycle=%d slot=%d pc=%h",cycle,i,trace[i].pc);
        retires++;
      end
      if(returned && rsp_ready) returned<=0;
      if(accepted) begin
        if($test$plusargs("TRACE")) $display("FW_TRANSFER cycle=%d addr=%h write=%d data=%h",cycle,addr,write,req.payload.wdata);
        returned<=1;
        reply.owner<=req.owner;
        reply.payload<='{64'd0,1'b0,1'b0,req.owner.local_id};
        if(addr>=64'h80000000 && addr<64'h80008000) begin
          reply.payload.rdata<=ram[addr[14:3]];
          if(write) for(int i=0;i<8;i++) if(req.payload.wstrb[i])
            ram[addr[14:3]][8*i+:8]<=req.payload.wdata[8*i+:8];
        end else begin
          if(req.owner.hart || addr<64'h10000000 || addr>64'h10000048 || |addr[2:0])
            $fatal(1,"FW_ADDRESS %h",addr);
          if(addr==64'h10000000) reply.payload.rdata<=log_word;
          if(write) begin
            if(req.payload.wstrb!=8'hff) $fatal(1,"FW_STROBE");
            case(addr)
              64'h10000040: begin
                if(!irq[0] || req.payload.wdata!=(poison ? 64'h260007030202 : 64'h260007030101))
                  $fatal(1,"FW_REPORT %h",req.payload.wdata);
                observations++;
              end
              64'h10000000: begin
                if(observations!=1 || !clear) $fatal(1,"FW_ACK");
                acks++;
              end
              64'h10000048: begin
                if(irq!=0 || req.payload.wdata!=(poison ? 2 : 1)) $fatal(1,"FW_ACTION");
                exits++;
              end
              default:$fatal(1,"FW_MMIO");
            endcase
          end
        end
      end
      if(&halted && quiet) begin
        if(observations!=1 || acks!=1 || exits!=1 || irq!=0) $fatal(1,"FW_MISSING");
        $display("FIRMWARE_PASS poison=%0d records=%0d cycles=%0d notifications=%0d acks=%0d",poison,retires,cycle,observations,acks);
        $finish;
      end
    end
  end
  initial begin
    $readmemh("obj_dir/firmware.hex",ram);
    poison=$test$plusargs("POISON");dbg='0;plan='0;command='0;
    repeat(4) @(negedge clk);rst_n=1;dbg.verified=1;dbg.auth=1;dbg.test_enable=1;
    @(negedge clk);dbg.start=1;dbg.op=INJECT;plan.arm=1;plan.index=3;plan.mask=poison ? 3 : 1;
    @(negedge clk);dbg.start=0;plan.arm=0;
    @(negedge clk);command.op=DMA_READ;command.addr=3;command.id.device=7;command.id.ticket=16'h2600;
    if(!ready) $fatal(1,"FW_BOOT");
    issue=1;@(negedge clk);issue=0;
    while(!rv) @(negedge clk);
    if(!irq[0] || response.status!=(poison ? POISON : CORRECTED)) $fatal(1,"FW_SETUP");
    dbg='0;run=1;
  end
endmodule
