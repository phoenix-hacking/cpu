`timescale 1ns/1ps
// Boot and differential programs use identical cold, unified RAM. Observe
// both retirement ports and every accepted memory transaction and return.
module cpu20_kernel_tb;
  import cpu05_pkg::*;
  import cpu17_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [11:0] irq[2];
  logic [1:0] halted,enabled,commit_ready;
  logic valid,stale,exhausted;
  request_t req;
  retire_t trace[2][4];
  csr_state_t csrs[2];
  int cycle,leader,delay_cycles,fd,quiet,last[2],count[2],limit;
  logic [63:0] pc[2];
  string image,log_path;
  bit differential;
  assign irq='{default:0};
  assign commit_ready= differential ? {cycle%13>2,cycle%7>1} :
                      cycle<640 ? (leader==0 ? 2'b01 : 2'b10) : 2'b11;
  logic ready,rv,rr,snoop;
  logic [63:0] snoop_addr;
  response_t rsp;
  cpu20_tile dut(
    .clk_i(clk),.rst_ni(rst_n),.smt_enable_i(1'b1),.solo_hart_i(1'b0),.epoch_i(32'd17),
    .switch_i('0),.tuning_i('0),.irq_i(irq),.time_i(64'(cycle)),.commit_ready_i(commit_ready),
    .tile_id_i(0),.freeze_i(0),.snoop_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_o(valid),.req_ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.stale_o(stale),.exhausted_o(exhausted),
    .retire_o(trace),.enabled_o(enabled),.halted_o(halted),.csr_o(csrs));
  cpu17_home #(.SYSTEM_RAM(1)) ram(
    .clk_i(clk),.rst_ni(rst_n),.clear_i(dut.reservation_clear),.valid_i(valid),.ready_o(ready),
    .req_i(req),.delay_i(12'(delay_cycles)),.valid_o(rv),.ready_i(rr),.rsp_o(rsp),
    .peer_valid_i(0),.peer_word_i(0),.peer_data_i(0),.peer_mask_i(0),
    .probe_o(snoop),.probe_addr_o(snoop_addr));

  task automatic observe(int h,retire_t t);
    if (t.privilege==PRIV_U || t.privilege==2 || t.interrupt_taken ||
        (t.trap && (differential || t.cause!=12 || t.privilege!=PRIV_S ||
                    t.pc[63] || csrs[h].satp[63:60]!=8)))
      $fatal(1,"G17_TRAP hart=%0d pc=%h priv=%d cause=%h tval=%h",h,t.pc,t.privilege,t.cause,t.tval);
    last[h]=cycle;
    pc[h]=t.pc;
    count[h]++;
    $fdisplay(fd,"R %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x",
      cycle,h,t.order,t.pc,t.next_pc,t.insn,t.length,t.privilege,t.rd_write,t.rd,t.rd_data,
      t.mem_valid,t.mem_write,t.mem_addr,t.mem_rdata,t.mem_wdata,t.mem_mask,t.trap,t.cause,
      csrs[h].satp,csrs[h].sscratch,t.fp_write);
    if (t.trap || t.insn==32'h10500073 || t.insn[6:0]==7'h2f ||
        (t.insn[31:20]==12'h140 && t.insn[6:0]==7'h73)) begin
      $display("G17_EVENT cycle=%0d hart=%d pc=%h insn=%h rd=%h scratch=%h",cycle,h,t.pc,t.insn,t.rd_data,csrs[h].sscratch);
      $fflush(fd);
      $fflush();
    end
  endtask
  always @(posedge clk) if (rst_n) begin
    cycle++;
    if ((valid && req.payload.addr[63:24]!=40'h80) || stale || exhausted || enabled!=3)
      $fatal(1,"G17_FABRIC addr=%h stale=%b exhausted=%b enabled=%b",req.payload.addr,stale,exhausted,enabled);
    if (dut.out_valid && dut.out_ready)
      $fdisplay(fd,"Q %x %x %x %x %x %x %x %x %x %x %x %x %x",cycle,req.owner.hart,req.owner.epoch,
        req.owner.ticket,req.owner.local_id,req.payload.id,req.payload.instruction,req.payload.kind,
        req.payload.addr,req.payload.size,req.payload.wdata,req.payload.wstrb,req.payload.amo);
    if (dut.in_valid && dut.in_ready)
      $fdisplay(fd,"A %x %x %x %x %x %x %x %x %x",cycle,dut.inbound.owner.hart,dut.inbound.owner.epoch,
        dut.inbound.owner.ticket,dut.inbound.owner.local_id,dut.inbound.payload.id,
        dut.inbound.payload.rdata,dut.inbound.payload.sc_success,dut.inbound.payload.error);
    for(int h=0;h<2;h++) begin
      for(int l=0;l<4;l++) if(trace[h][l].valid) observe(h,trace[h][l]);
      if(!halted[h] && cycle-last[h]>30000) $fatal(1,"G17_STALL hart=%0d pc=%h",h,pc[h]);
    end
    if(cycle%50000==0) begin
      $display("G17_PROGRESS cycle=%0d pc0=%h pc1=%h",cycle,pc[0],pc[1]);
      $fflush(fd);
      $fflush();
    end
    if (cycle>limit) $fatal(1,"G17_TIMEOUT");
    if (&halted && !(|dut.occupied) && !dut.out_valid && !dut.in_valid) quiet++;
    else quiet=0;
    if (quiet==8) begin
      $fdisplay(fd,"E %x %x %x",cycle,count[0],count[1]);
      $fclose(fd);
      for(int h=0;h<2;h++) begin
        cpu20_vm_pkg::counts_t c;
        c=dut.vm_reply[h].counts;
        if(!differential && (c.hits==0 || c.large_pages==0 || c.reads<2)) $fatal(1,"A20_KERNEL_TRANSLATION");
        $display("A20_VM hart=%0d hits=%0d walks=%0d pwc=%0d reads=%0d merged=%0d large=%0d",
                 h,c.hits,c.starts,c.prefixes,c.reads,c.merged,c.large_pages);
      end
      $display("G17_DRAIN cycles=%0d retired=%0d,%0d",cycle,count[0],count[1]);
      $finish;
    end
  end
  initial begin
    if (!$value$plusargs("IMAGE=%s",image) || !$value$plusargs("LOG=%s",log_path))
      $fatal(1,"G17_INPUT");
    if (!$value$plusargs("LIMIT=%d",limit)) limit=5000000;
    if (!$value$plusargs("DELAY=%d",delay_cycles)) delay_cycles=0;
    if (!$value$plusargs("LEADER=%d",leader)) leader=0;
    differential=$test$plusargs("DIFF");
    fd=$fopen(log_path,"w");
    if(fd==0) $fatal(1,"G17_LOG");
    $readmemh(image,ram.ram);
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
