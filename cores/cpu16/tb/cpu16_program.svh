// Included inside each program bench. The only DUT connections are the
// public host ports. Images are loaded while the hart is in cold reset.
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam logic [31:0] MRET=32'h30200073, WFI=32'h10500073;
  /* verilator lint_off BLKSEQ */
  bit clk, rst_n, valid, ready, rv, rr, commit_ok, pending, inject;
  logic [11:0] irq;
  always #5 clk=~clk;
  mem_req_t req;
  mem_rsp_t rsp;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  logic [63:0] mem[4096];
  int unsigned seed, rand_q, cycles, delay_q, pc, requests, stalled;
  wire [31:0] addr=req.addr[31:0]-32'h80000000;
  wire accepted=valid && ready;
  cpu16_ooo #(.WIDTH(WIDTH),.VLEN(VLEN),.LANES(LANES)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(irq),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!pending&&!rv),
    .transport_recycle_ack_i(1'b0),.mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
    .commit_ready_i(commit_ok),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
    .snoop_valid_i(1'b0),.snoop_addr_i('0),.req_valid_o(valid),.req_ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.retire_o(trace),.csr_state_o(csrs)
  );
  function automatic logic [31:0] addi(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] ld(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd3,5'(rd),7'h03};
  endfunction
  function automatic logic [31:0] csr(int addr, rd, rs, op=1);
    return {12'(addr),5'(rs),3'(op),5'(rd),7'h73};
  endfunction
  task automatic emit(logic [31:0] instruction);
    mem[pc/8][(pc%8)*8+:32]=instruction;
    pc+=4;
  endtask

  function automatic logic [31:0] vmem(bit store, int regno, base, bit vm=1,
                                       int width=6, op=0, mode=0, nf=0);
    return {3'(nf),1'b0,2'(mode),vm,5'(op),5'(base),3'(width),5'(regno),store ? 7'h27 : 7'h07};
  endfunction
  function automatic logic [31:0] vseti(int length, vtype=16);
    return {2'b11,10'(vtype),5'(length),3'd7,5'd0,7'h57};
  endfunction
  task automatic check_rd(retire_t r, logic [63:0] value);
    if (!r.rd_write || r.rd!==r.insn[11:7] || r.rd_data!==value)
      $fatal(1,"CPU16_PROGRAM_X%0d pc=%x wanted=%h got=%h",r.rd,r.pc,value,r.rd_data);
  endtask
  task automatic check_pc(retire_t r, int offset);
    if ($test$plusargs("TRACE"))
      $display("pc=%x insn=%x trap=%b cause=%x tval=%x rd=%d data=%x",r.pc,r.insn,
               r.trap,r.cause,r.tval,r.rd,r.rd_data);
    if (r.pc!==BASE+64'(offset) || r.insn!==mem[offset/8][(offset%8)*8+:32])
      $fatal(1,"CPU16_PROGRAM_ORDER wanted=%x got=%x",offset,r.pc);
  endtask
  assign ready=rst_n && !pending && !rv && (|rand_q[1:0]);
  assign commit_ok=|rand_q[4:3];
  // A failed physical write has no effect. Capture response identity at
  // acceptance and hold the payload through response backpressure.
  always @(posedge clk) begin
    if (!rst_n) begin
      rand_q<=seed|32'h8000_0000;
      cycles<=0; requests<=0; stalled<=0;
      pending<=0; rv<=0; rsp<='0;
    end else begin
      cycles<=cycles+1;
      rand_q<={rand_q[30:0],rand_q[31]^rand_q[21]^rand_q[1]^rand_q[0]};
      if (cycles>100000) $fatal(1,"CPU16_PROGRAM_TIMEOUT");
      if (valid && !ready) stalled<=stalled+1;
      if (rv && rr) rv<=0;
      if (pending) begin
        if (delay_q==0) begin pending<=0;rv<=1;end
        else delay_q<=delay_q-1;
      end
      if (accepted) begin
        if (req.addr<BASE || req.addr>=BASE+'h8000 ||
            !(req.kind inside {MEM_READ,MEM_WRITE})) $fatal(1,"CPU16_PROGRAM_ADDRESS %x",req.addr);
        requests<=requests+1;
        pending<=1;delay_q<=32'(rand_q[7:6]);
        rsp<='{id:req.id,rdata:mem[addr/8],error:inject,sc_success:0};
        if (req.kind==MEM_WRITE && !inject)
          for(int b=0;b<8;b++) if(req.wstrb[b]) mem[addr/8][8*b+:8]<=req.wdata[8*b+:8];
      end
    end
  end
