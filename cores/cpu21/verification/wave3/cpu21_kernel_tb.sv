`timescale 1ns/1ps
module cpu21_kernel_tb;
  import cpu05_pkg::*;
  import cpu21_pkg::*;
  import cpu21_history::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [63:0] image[1<<21],dram[1<<21];
  logic [20:0] word_index;
  logic [11:0] irq[2];
  logic offer,take,response,consume,stale,exhausted,failed;
  logic req_valid,req_ready,rsp_valid,rsp_ready;
  logic [63:0] rd_data[CH];
  cpu17_pkg::request_t packet;
  cpu17_pkg::response_t result;
  req_t req;
  rsp_t rsp;
  cfg_t cfg;
  cmd_t cmd[CH];
  retire_t retired[2][4];
  csr_state_t csr[2];
  history hist[CH];
  int cycles,records,supervisor,relocation,entry,visit,vectors,atomics,loads,stores,accepted,complete;
  int mode;
  string file_name;
  logic [63:0] start_pc,primary,lottery,output_base,arrived;
  cpu21_tile tile(.clk_i(clk),.rst_ni(rst_n),.smt_enable_i(1'b0),.solo_hart_i(1'b0),
    .epoch_i(0),.switch_i('0),.tuning_i('0),.tile_id_i('0),.freeze_i(1'b0),.quiet_o(),
    .snoop_i(1'b0),.snoop_addr_i('0),.depth_o(),.runahead_o(),.switch_ready_o(),
    .switch_done_o(),.switch_reject_o(),.draining_o(),.domain_o(),.epoch_o(),
    .trap_wait_o(),.vector_busy_o(),.vstart_o(),.vl_o(),.counts_o(),.predictor_o(),
    .irq_i(irq),.time_i(64'(cycles)),.commit_ready_i(2'b01),
    .req_valid_o(offer),.req_ready_i(take),.req_o(packet),
    .rsp_valid_i(response),.rsp_ready_o(consume),.rsp_i(result),
    .stale_o(stale),.exhausted_o(exhausted),.retire_o(retired),.csr_o(csr),
    .enabled_o(),.halted_o(),.fetch_o(),.mem_grant_o(),.issued_o(),.stats_o());
  cpu21_boot_bridge bridge(.clk,.rst_n,.valid_i(offer),.ready_o(take),.packet_i(packet),
    .valid_o(response),.ready_i(consume),.packet_o(result),.word_o(word_index),.rom_i(image[word_index]),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(req),.rsp_valid_i(rsp_valid),
    .rsp_ready_o(rsp_ready),.rsp_i(rsp),.fault_o(failed));
  cpu21_core memory(.clk,.rst_n,.cfg_i(cfg),.cfg_error_o(),.restart_i(1'b0),.restart_ready_o(),
    .restarted_o(),.epoch_o(),.req_valid_i(req_valid),.req_ready_o(req_ready),.req_i(req),
    .rsp_valid_o(rsp_valid),.rsp_ready_i(rsp_ready),.rsp_o(rsp),.cmd_o(cmd),.rd_data_i(rd_data),.status_o());
  task automatic observe(retire_t t);
    if(t.order!=64'(records) || t.interrupt_taken) $fatal(1,"K21_ORDER");
    if(records<16) begin
      if(t.pc!=64'h80000000+4*64'(records) || t.privilege!=PRIV_M) $fatal(1,"K21_FIRMWARE");
    end else begin
      if(t.privilege!=PRIV_S || (records==16 && t.pc!=64'h80200000)) $fatal(1,"K21_PRIV");
      supervisor++;
    end
    if(t.trap) begin
      if(t.cause!=12 || t.pc[63] || csr[0].satp[63:60]!=8 || relocation!=0)
        $fatal(1,"K21_TRAP pc=%h cause=%h",t.pc,t.cause);
      relocation++;
    end
    if(!t.trap && t.insn[6:0]==7'h2f) begin
      if(!t.mem_write || !t.mem_valid || t.rd_data!=0 || t.insn[31:27]!=0 ||
         t.mem_addr!=(atomics==0 ? lottery : arrived)) $fatal(1,"K21_ATOMIC addr=%h value=%h",t.mem_addr,t.rd_data);
      atomics++;
    end
    if(t.pc==start_pc) begin
      if(entry!=0 || relocation!=1 || csr[0].satp[63:60]!=8 || atomics!=1) $fatal(1,"K21_KERNEL");
      entry=cycles;
      $display("K21_ENTRY pc=%h cycles=%0d records=%0d",t.pc,cycles,records); $fflush();
    end
    if(t.pc==primary) begin
      if(entry==0 || visit!=0) $fatal(1,"K21_PRIMARY");
      visit=cycles;
    end
    if(!t.trap && t.insn[6:0]==7'h57) vectors++;
    records++;
  endtask
  always @(posedge clk) if(rst_n) begin
    cycles++;
    if(req_valid && req_ready) accepted++;
    if(rsp_ready && rsp_valid) complete++;
    for(int c=0;c<CH;c++) begin
      int index;
      fault_t fault;
      fault=hist[c].observe(cycles,cmd[c]);
      if(fault!=OK) $fatal(1,"K21_TIMING %s",fault.name());
      index=physical(c,cmd[c],cfg)/8;
      if(cmd[c].op==READ || cmd[c].op==WRITE) begin
        if(index!=int'(req.addr[23:3]) || req.key!=cmd[c].key || req.write!=(cmd[c].op==WRITE))
          $fatal(1,"K21_ADDR");
        if(cmd[c].op==READ) begin rd_data[c]<=dram[index]; loads++; end
        else begin
          for(int i=0;i<8;i++) if(cmd[c].mask[i]) dram[index][8*i+:8]<=cmd[c].data[8*i+:8];
          stores++;
        end
      end
    end
    for(int i=0;i<4;i++) if(retired[0][i].valid) observe(retired[0][i]);
    if(stale || exhausted || failed || cycles>600000)
      $fatal(1,"K21_TIMEOUT cycles=%0d retired=%0d addr=%h kind=%d",cycles,records,packet.payload.addr,packet.payload.kind);
    if(atomics==2 && accepted==complete) begin
      if(entry==0 || visit==0 || vectors<2 || accepted!=loads+stores ||
         dram[output_base[23:3]]!=64'h0000000500000003 ||
         dram[output_base[23:3]+1]!=64'h0000000900000007 ||
         dram[arrived[23:3]][32*arrived[2]+:32]!=1 || hist[0].count[REF]==0 || hist[1].count[REF]==0)
        $fatal(1,"K21_VECTOR entry=%0d visit=%0d vectors=%0d",entry,visit,vectors);
      $display("K21_PASS mode=%0d cycles=%0d records=%0d supervisor=%0d entry=%0d probe=%0d vectors=%0d atomics=%0d loads=%0d stores=%0d refresh=%0d user=0",
        mode,cycles,records,supervisor,entry,visit,vectors,atomics,loads,stores,hist[0].count[REF]+hist[1].count[REF]);
      $finish;
    end
  end
  initial begin
    if(!$value$plusargs("IMAGE=%s",file_name) || !$value$plusargs("START=%h",start_pc) ||
       !$value$plusargs("PROBE=%h",primary) || !$value$plusargs("LOTTERY=%h",lottery) ||
       !$value$plusargs("OUTPUT=%h",output_base) || !$value$plusargs("ARRIVED=%h",arrived) ||
       !$value$plusargs("MAP=%d",mode)) $fatal(1,"K21_ARGS");
    cfg='{two_channels:1,hashed:mode[0],closed_page:0,bounded:1,half_queue:0,trcd:4,interval:128,banks:8};
    irq[0]=0;irq[1]=0;
    hist[0]=new();hist[1]=new();
    for(int k=0;k<2097152;k++) begin image[k]=0;dram[k]=0;end
    $readmemh(file_name,image); $readmemh(file_name,dram);
    repeat(5) @(negedge clk); rst_n=1;
  end
endmodule
