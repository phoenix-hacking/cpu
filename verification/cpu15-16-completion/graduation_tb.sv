`timescale 1ns/1ps
// One hart, cold RAM, no initramfs. Linux executes from its Image header
// through early Sv39 setup and the first instruction of start_kernel.
module graduation_tb #(parameter int WIDTH=4);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000, ENTRY=64'h8020_0000;
  localparam int WORDS=2*1024*1024;
  bit clk, rst_n, valid, ready, rv, rr, recycle;
  mem_req_t req;
  mem_rsp_t rsp;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  logic [63:0] mem[WORDS];
  logic [63:0] kernel_pc, last_pc;
  int cycles, supervisor, machine, high, relocations, entries, pc, last_retire;
  bit quiet, warm, reset_done, exhausted, running, stopped;
  bit limit_test, bad_order;
  cpu08_pkg::allocation_t alloc[WIDTH];
  string image;
  always #5 clk=~clk;
`ifdef CPU16
  cpu16_guarded_core
`else
  cpu15_guarded_core
`endif
  #(.WIDTH(WIDTH), .ENTRIES(8)
`ifdef SMALL_LIMIT
    ,.TOKEN_LIMIT(64'd61)
`endif
  ) dut(
    .token_exhausted_o(exhausted),.quiescent_o(quiet),.warm_reset_done_o(reset_done),
    .core_reset_no(running),.admission_stop_o(stopped),.allocation_o(alloc),
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'd0),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b0),.runahead_enable_i(1'b0),
    .quiesce_i(1'b0),.warm_reset_i(warm),.external_coherent_idle_i(!rv),
    .transport_recycle_ack_i(recycle),.transport_recycle_request_o(recycle),
    .mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
    .commit_ready_i(1'b1),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
    .snoop_valid_i(1'b0),.snoop_addr_i('0),.req_valid_o(valid),.req_ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.retire_o(trace),.csr_state_o(csrs)
  );

  task automatic emit(logic [31:0] insn);
    mem[pc/8][(pc%8)*8+:32]=insn;
    pc+=4;
  endtask
  task automatic firmware();
    // a0=hart 0, a1=DTB, supervisor PC at the 2 MiB Image offset.
    emit(32'h00200297); // auipc t0,0x200
    emit(32'h00e00597); // auipc a1,0xe00
    emit(32'hffc58593); // addi a1,a1,-4
    emit(32'h00000513);
    emit(32'h34129073); // mepc=t0
    emit(32'hfff00313);
    emit(32'h3b031073); // pmpaddr0=-1
    emit(32'h30231073); // delegate supported synchronous exceptions
    emit(32'h00f00313);
    emit(32'h3a031073); // pmpcfg0=TOR RWX
    emit(32'h02000313);
    emit(32'h30331073); // delegate STIP
    emit(32'h00100313);
    emit(32'h00b31313); // MPP=S
    emit(32'h30031073);
    emit(32'h30200073);
  endtask

  assign ready=rst_n && !rv;
  always @(posedge clk) begin
    if (!rst_n) begin rv<=0; rsp<='0; end
    else begin
      if (rv && rr) rv<=0;
      if (valid && ready) begin
        if (req.addr<BASE || req.addr>=BASE+64'h1000000 ||
            !(req.kind inside {MEM_READ,MEM_WRITE,MEM_AMO}))
          $fatal(1,"KERNEL_BUS pc=%h addr=%h kind=%d",last_pc,req.addr,req.kind);
        rv<=1;
        rsp<='{id:req.id,rdata:mem[req.addr[23:3]],default:'0};
        // Linux sets and clears task flags using AMOOR.D and AMOAND.D.
        // This provider has only one hart and one outstanding transaction.
        if (req.kind==MEM_AMO) begin
          if (req.size!=3 || req.wstrb!='1 || req.addr[2:0]!=0) $fatal(1,"KERNEL_AMO_SIZE");
          case (req.amo)
            5'd8: mem[req.addr[23:3]]<=mem[req.addr[23:3]] | req.wdata;
            5'd12: mem[req.addr[23:3]]<=mem[req.addr[23:3]] & req.wdata;
            default: $fatal(1,"KERNEL_AMO %d",req.amo);
          endcase
        end
        if (req.kind==MEM_WRITE) for (int b=0;b<8;b++) if (req.wstrb[b])
          mem[req.addr[23:3]][8*b+:8]<=req.wdata[8*b+:8];
      end
    end
  end

  task automatic observe(retire_t r);
    last_retire=cycles;
    last_pc=r.pc;
    if (limit_test) begin
      if (r.trap || r.pc<BASE || r.pc>=BASE+128) $fatal(1,"LIMIT_RETIRE");
      return;
    end
    if (r.privilege==PRIV_M) begin
      if (entries!=0 || r.trap || r.pc!=BASE+4*64'(machine)) $fatal(1,"KERNEL_MACHINE %h",r.pc);
      machine++;
      return;
    end
    if (r.privilege!=PRIV_S) $fatal(1,"KERNEL_NON_SUPERVISOR %h",r.pc);
    if (supervisor==0 && (r.pc!=ENTRY || machine!=16)) $fatal(1,"KERNEL_HANDOFF");
    supervisor++;
    if (r.pc==ENTRY) entries++;
    if (r.pc[63]) begin
      if (csrs.satp[63:60]!=8) $fatal(1,"KERNEL_SV39");
      high++;
    end
    if (r.trap) begin
      if (r.cause!=12 || relocations!=0 || r.pc[63] || csrs.satp[63:60]!=8)
        $fatal(1,"KERNEL_EARLY_TRAP");
      relocations++;
    end
    if (r.pc==kernel_pc && !r.trap) begin
      if (entries!=1 || high==0 || relocations!=1) $fatal(1,"KERNEL_START_ORDER");
      $display("BOOT_PASS width=%0d pc=%h cycles=%0d machine=%0d supervisor=%0d high=%0d relocation=%0d satp=%h",
        WIDTH,r.pc,cycles,machine,supervisor,high,relocations,csrs.satp);
      $finish;
    end
  endtask

  int epochs, admitted, stalls;
  always @(posedge clk) if (rst_n) begin
    cycles++;
    if (!running) admitted=0;
    if (running && limit_test) begin
      for (int l=0;l<WIDTH;l++) if (alloc[l].valid) begin
        admitted++;
        if (exhausted || alloc[l].token!=64'(admitted)+64'(bad_order))
          $fatal(1,"LIMIT_IDENTITY");
      end
      if (exhausted) begin
        if (!stopped || admitted>60 || admitted<=60-WIDTH) $fatal(1,"LIMIT_BOUND");
        stalls++;
      end
    end
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe(trace[l]);
    if (cycles>5000000 || cycles-last_retire>30000) $fatal(1,"TIMEOUT pc=%h",last_pc);
  end

  initial begin
    limit_test=$test$plusargs("LIMIT");
    bad_order=$test$plusargs("BAD_ORDER");
    if (limit_test) begin
      repeat(31) emit(32'h00108093);
      emit(32'hf85ff06f); // jump back 124 bytes
    end else begin
      if (!$value$plusargs("IMAGE=%s",image) || !$value$plusargs("START=%h",kernel_pc))
        $fatal(1,"KERNEL_INPUT");
      $readmemh(image,mem);
      firmware();
    end
    repeat(5) @(negedge clk);
    rst_n=1;
    if (limit_test) begin
      repeat (3) begin
        do @(negedge clk); while (!(quiet && exhausted));
        repeat (8) begin
          @(negedge clk);
          if (!quiet || !exhausted || rv || valid) $fatal(1,"LIMIT_DRAIN");
        end
        epochs++;
        $display("DRAIN epoch=%0d admitted=%0d",epochs,admitted);
        warm=1;
        @(negedge clk);
        warm=0;
        do @(negedge clk); while (!reset_done);
        if (exhausted || admitted!=0) $fatal(1,"LIMIT_RESET");
      end
      do @(negedge clk); while (admitted==0);
      $display("LIMIT_PASS width=%0d epochs=%0d stalls=%0d",WIDTH,epochs,stalls);
      $finish;
    end
  end
endmodule
