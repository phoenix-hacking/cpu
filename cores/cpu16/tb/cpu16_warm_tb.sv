`timescale 1ns/1ps
// Three boots, one persistent provider. Inject a duplicate fault reply
// from the previous boot while the same vector element has a new owner.
module cpu16_warm_tb #(parameter int WIDTH=4);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam logic [31:0] LOAD={7'd1,5'd0,5'd2,3'd6,5'd8,7'h07};
  localparam logic [31:0] STORE={7'd1,5'd0,5'd3,3'd6,5'd8,7'h27};
  bit clk, rst_n, valid, ready, rv, rr, warm, reset_done, local_n, stopped;
  always #5 clk=~clk;
  mem_req_t req;
  mem_rsp_t rsp, reply;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  cpu14_qualification_pkg::reset_debug_t guard;
  logic [63:0] mem[512];
  logic [15:0] old_tag;
  bit pending, replay, draining, reset_seen;
  int unsigned cycles, seed, rnd, delay_q, boot, loads, stores, zeros, late_count;
  int unsigned load_commits, store_commits, pc;
  cpu16_ooo #(.WIDTH(WIDTH)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
    .quiesce_i(1'b0),.warm_reset_i(warm),.external_coherent_idle_i(!pending&&!rv),
    .warm_reset_done_o(reset_done),.core_reset_no(local_n),.admission_stop_o(stopped),
    .reset_debug_o(guard),.transport_recycle_ack_i(1'b0),.mode_i(2'd0),.steering_i(1'b0),
    .writeback_enable_i(1'b1),.read_port_limit_i(2'd2),.write_port_limit_i(2'd2),
    .remote_port_limit_i(2'd1),.local_latency_i(8'd1),.remote_latency_i(8'd2),
    .prediction_enable_i(1'b0),.gshare_i(1'b1),.commit_ready_i(|rnd[3:2]),
    .memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),.snoop_valid_i(1'b0),.snoop_addr_i('0),
    .req_valid_o(valid),.req_ready_i(ready),.req_o(req),.rsp_valid_i(rv),.rsp_ready_o(rr),
    .rsp_i(rsp),.retire_o(trace),.csr_state_o(csrs)
  );
  task automatic emit(input logic [31:0] insn);
    mem[pc/8][(pc%8)*8+:32]=insn;
    pc+=4;
  endtask
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=1;
    rnd=seed|32'h80000000;
    mem['h300/8]=64'h23456789_12345678;
    mem['h308/8]=64'h456789ab_3456789a;
    emit(32'h00000517); // auipc x10,0
    emit(32'h20000093); // addi x1,x0,512
    emit(32'h30009073); // VS initial
    emit({2'b11,10'd16,5'd4,3'd7,5'd0,7'h57});
    emit(32'h30050113); // x2 = input
    emit(32'h34050193); // x3 = output
    emit(32'h38050213); // x4 = reset-state observation
    emit({7'd1,5'd0,5'd4,3'd6,5'd8,7'h27});
    emit(LOAD);
    emit(STORE);
    emit(32'h10500073);
    repeat (4) @(negedge clk);
    rst_n=1;
  end
  assign ready=rst_n && !pending && !rv && |rnd[1:0];

  always @(posedge clk) if (rst_n) begin
    cycles<=cycles+1;
    rnd<={rnd[30:0],rnd[31]^rnd[21]^rnd[1]^rnd[0]};
    if (cycles>18000) $fatal(1,"CPU16_WARM_TIMEOUT boot=%0d loads=%0d stores=%0d",boot,loads,stores);
    warm<=0;
    if (draining && !stopped) $fatal(1,"CPU16_WARM_ADMISSION");
    if (!local_n) begin
      if (!draining || pending || rv || guard.outstanding || guard.accepted!=guard.completed)
        $fatal(1,"CPU16_WARM_EARLY");
      reset_seen<=1;
    end
    if (rv && rr) rv<=0;
    if (pending && !rv) begin
      if (delay_q!=0) delay_q<=delay_q-1;
      else begin
        rv<=1;
        if (replay) begin
          rsp<='{id:old_tag,rdata:'1,error:1,sc_success:0};
          replay<=0;
          late_count<=late_count+1;
        end else begin
          rsp<=reply;
          pending<=0;
        end
      end
    end
    if (valid && ready) begin
      int unsigned a;
      bit trigger_reset;
      a=req.addr[31:0]-32'h80000000;
      if (req.addr<BASE || req.addr>=BASE+4096) $fatal(1,"CPU16_WARM_ADDRESS");
      pending<=1;
      reply<='{id:req.id,rdata:mem[a/8],error:0,sc_success:0};
      trigger_reset=0;
      if (!req.instruction) begin
        if (req.size!=2 || a[1:0]!=0) $fatal(1,"CPU16_WARM_SIZE");
        if (req.kind==MEM_WRITE) begin
          if (req.wstrb!=(8'h0f<<a[2:0])) $fatal(1,"CPU16_WARM_STROBE");
          if (a>='h380) begin
            if (a!='h380+4*zeros || zeros>=4 || 32'(req.wdata>>(8*a[2:0]))!=0)
              $fatal(1,"CPU16_WARM_VRF");
            zeros<=zeros+1;
          end else begin
            if (a!='h340+4*stores || stores>=4 || loads!=4 ||
                32'(req.wdata>>(8*a[2:0]))!=32'(mem['h300/8+stores/2]>>(32*stores[0])))
              $fatal(1,"CPU16_WARM_STORE");
            trigger_reset=boot==1 && stores==1;
            stores<=stores+1;
          end
          for (int i=0;i<8;i++) if (req.wstrb[i]) mem[a/8][8*i+:8]<=req.wdata[8*i+:8];
        end else begin
          if (req.kind!=MEM_READ || a!='h300+4*loads || loads>=4 || zeros!=4)
            $fatal(1,"CPU16_WARM_LOAD");
          trigger_reset=boot==0 && loads==1;
          if (boot!=0 && loads==1) begin
            if (req.id==old_tag) $fatal(1,"CPU16_WARM_REUSE");
            replay<=1;
          end
          loads<=loads+1;
        end
      end
      if (trigger_reset) begin
        warm<=1;
        draining<=1;
        old_tag<=req.id;
      end
      delay_q<=trigger_reset ? 12 : 32'(rnd[7:6]);
    end

    for (int i=0;i<WIDTH;i++) if (trace[i].valid) begin
      if (trace[i].trap) $fatal(1,"CPU16_WARM_TRAP pc=%h cause=%h",trace[i].pc,trace[i].cause);
      if (trace[i].insn==LOAD) load_commits<=load_commits+1;
      if (trace[i].insn==STORE) store_commits<=store_commits+1;
      if (trace[i].insn==32'h10500073) begin
        if (boot!=2 || guard.warm_resets!=2 || guard.stale!=2 || late_count!=2 ||
            load_commits!=3 || store_commits!=2 || stores!=4 || loads!=4 || zeros!=4 ||
            mem['h340/8]!=mem['h300/8] || mem['h348/8]!=mem['h308/8])
          $fatal(1,"CPU16_WARM_INCOMPLETE");
        $display("CPU16_WARM_PASS width=%0d seed=%0d resets=%0d stale=%0d load_commits=%0d store_commits=%0d cycles=%0d",
                 WIDTH,seed,guard.warm_resets,guard.stale,load_commits,store_commits,cycles);
        $finish;
      end
    end
    if (reset_done) begin
      if (!reset_seen || !draining || guard.warm_resets!=64'(boot)+1 ||
          csrs.mstatus[10:9]!=0 || loads!=4 || zeros!=4 || stores!=4*boot ||
          load_commits!=boot+1 || store_commits!=boot ||
          (boot==1 && (mem['h340/8]!=mem['h300/8] || mem['h348/8]!=mem['h308/8])))
        $fatal(1,"CPU16_WARM_DRAIN boot=%0d loads=%0d stores=%0d",boot,loads,stores);
      boot<=boot+1;
      zeros<=0;
      loads<=0;
      stores<=0;
      draining<=0;
      reset_seen<=0;
    end
  end
endmodule
