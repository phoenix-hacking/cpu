`timescale 1ns/1ps
// One hart, cold RAM, no initramfs. Linux executes from its Image header
// through early Sv39 setup and a built-in supervisor-only vector test.
module cpu16_kernel_tb #(parameter int WIDTH=4);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000, ENTRY=64'h8020_0000;
  localparam int WORDS=2*1024*1024;
  bit clk, rst_n, valid, ready, rv, rr, recycle, wake;
  mem_req_t req;
  mem_rsp_t rsp;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  logic [63:0] mem[WORDS];
  logic [63:0] kernel_pc, probe_pc, handler_pc, size_pc, last_pc, previous_pc;
  int cycles, supervisor, machine, high, relocations, events, returns, transfers;
  int entries, kernel, probe, handlers, pc, last_retire, marks;
  int loads, stores, adds, sized;
  bit check_return;
  logic [63:0] expected_pc;
  int fd;
  string image, output_path;
  bit verbose;
  always #5 clk=~clk;
  cpu16_ooo #(.WIDTH(WIDTH),.ENTRIES(8),.VLEN(256),.LANES(2)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(wake ? 12'h020 : 12'd0),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b0),.runahead_enable_i(1'b0),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!rv),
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

  // Typed records are replayed by a second SV executable. No DUT state is
  // modified through hierarchy. Snapshot all 32 registers even with VS Off.
  task automatic snapshot(int kind,logic [63:0] event_data);
    $fdisplay(fd,"%x %x %x %x %x %x",kind,event_data,64'(csrs.mstatus[10:9]),
      dut.service.vector_unit.type_q,64'(dut.service.vector_unit.vl_q),
      64'(dut.service.vector_unit.start_q));
    $fdisplay(fd,"5 %x 0 0 0 0",64'(dut.service.vector_unit.vcsr_q));
    for (int j=0;j<128;j++)
      $fdisplay(fd,"6 %x %x 0 0 0",j,dut.service.vector_unit.vrf[j%2][j/2]);
  endtask
  task automatic observe(retire_t r);
    if (verbose) $display("RET c=%d pc=%h insn=%h rd=%d value=%h",cycles,r.pc,r.insn,r.rd,r.rd_data);
    last_retire=cycles;
    previous_pc=last_pc;
    last_pc=r.pc;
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
    if (r.pc==kernel_pc && !r.trap) begin
      if (entries!=1 || high==0 || kernel!=0) $fatal(1,"KERNEL_START_ORDER");
      kernel++;
      $display("K9_START_KERNEL pc=%h cycles=%0d s=%0d",r.pc,cycles,supervisor);
      $fflush();
    end
    if (r.pc==probe_pc && !r.trap) begin
      if (kernel!=1 || probe!=0) $fatal(1,"KERNEL_PROBE_ORDER");
      probe++;
    end
    if (r.pc==size_pc && !r.trap) begin
      if (probe!=1 || sized!=0) $fatal(1,"KERNEL_VSIZE");
      sized++;
    end
    if (check_return) begin
      if (r.pc!=expected_pc || r.trap) $fatal(1,"KERNEL_RESUME");
      check_return=0;
    end
    if (probe!=0 && !r.trap) begin
      if (r.insn[6:0]==7'h07 && r.insn[14:12]==0) loads++;
      if (r.insn[6:0]==7'h27 && r.insn[14:12]==0) stores++;
      if (r.insn[6:0]==7'h57 && r.insn[14:12]==3 && r.insn[31:26]==0) adds++;
    end
    if (r.pc==handler_pc) handlers++;
    if (r.trap) begin
      $display("K9_TRAP cycles=%0d pc=%h cause=%h stval=%h vs=%0d",cycles,r.pc,r.cause,r.tval,csrs.mstatus[10:9]);
      $fflush();
      if (probe==0) begin
        if (r.cause!=12 || relocations!=0 || r.pc[63] || csrs.satp[63:60]!=8)
          $fatal(1,"KERNEL_EARLY_TRAP");
        relocations++;
      end else begin
        if (csrs.scause!=r.cause || csrs.sepc!=r.pc || csrs.stvec!=handler_pc ||
            !csrs.mstatus[8] || events!=returns || r.rd_write || r.interrupt_taken!=wake ||
            (wake && previous_pc+4!=r.pc)) $fatal(1,"KERNEL_TRAP_FRAME");
        expected_pc=r.pc+(r.interrupt_taken ? 64'd0 : 64'd4);
        snapshot(2,r.cause);
        events++;
        wake<=0;
      end
    end else if (r.insn==32'h10500073) begin
      if (probe==0 || wake) $fatal(1,"KERNEL_UNEXPECTED_WFI");
      wake<=1;
    end else if (r.insn==32'h10200073) begin
      if (events!=returns+1 || handlers!=events) $fatal(1,"KERNEL_SRET");
      check_return=1;
      returns++;
      $fdisplay(fd,"3 %x 0 0 0 0",returns);
    end else if (r.insn[31:20]==12'h140 && r.insn[14:12]==1 && r.insn[6:0]==7'h73 && probe!=0) begin
      if (csrs.sscratch==64'h900) begin
        if (kernel!=1 || probe!=1 || entries!=1 || relocations!=1 || events!=18 ||
            handlers!=18 || returns!=18 || marks!=54) $fatal(1,"KERNEL_INCOMPLETE");
        if (sized!=1 || loads!=72 || stores!=24 || adds!=6 || transfers!=24576)
          $fatal(1,"KERNEL_INSTRUCTIONS");
        $display("K9_VECTOR vsize_calls=%0d vle8=%0d vse8=%0d vadd_vi=%0d",sized,loads,stores,adds);
        $fdisplay(fd,"9 %x %x 0 0 0",events,transfers);
        $fclose(fd);
        $display("K9_BOOT_PASS width=%0d cycles=%0d machine=%0d supervisor=%0d high=%0d user=0 traps=%0d returns=%0d transfers=%0d",
                 WIDTH,cycles,machine,supervisor,high,events,returns,transfers);
        $finish;
      end else begin
        $display("K9_MARK id=%h cycles=%0d",csrs.sscratch,cycles);
        $fflush();
        if (csrs.sscratch<256 || csrs.sscratch>=1024) $fatal(1,"KERNEL_GUEST_ERROR %h",csrs.sscratch);
        if (csrs.sscratch[9:8]==2) snapshot(1,csrs.sscratch);
        else $fdisplay(fd,"1 %x %x 0 0 0",csrs.sscratch,64'(csrs.mstatus[10:9]));
        marks++;
      end
    end
  endtask
  always @(posedge clk) if (rst_n) begin
    cycles++;
    if (dut.service.vector_unit.req_valid_o && dut.service.vector_unit.req_ready_i) begin
      cpu16_pkg::request_t v;
      v=dut.service.vreq;
      transfers++;
      $fdisplay(fd,"4 %x %x %x %x %x",v.write,v.addr,v.data,v.id.element,v.size);
    end
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe(trace[l]);
    if (cycles%50000==0) begin
      $display("K9_PROGRESS cycles=%0d s=%0d pc=%h satp=%h",cycles,supervisor,last_pc,csrs.satp);
      $fflush();
    end
    if (cycles>5000000 || cycles-last_retire>30000) $fatal(1,"KERNEL_TIMEOUT pc=%h",last_pc);
  end
  initial begin
    if (!$value$plusargs("IMAGE=%s",image) || !$value$plusargs("LOG=%s",output_path) ||
        !$value$plusargs("START=%h",kernel_pc) || !$value$plusargs("PROBE=%h",probe_pc) ||
        !$value$plusargs("SIZE=%h",size_pc) || !$value$plusargs("HANDLER=%h",handler_pc)) $fatal(1,"KERNEL_INPUT");
    verbose=$test$plusargs("TRACE");
    fd=$fopen(output_path,"w");
    if (fd==0) $fatal(1,"KERNEL_TRACE");
    $readmemh(image,mem);
    firmware();
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
