`timescale 1ns/1ps
// Preload only the free token register of an empty core. No ready, valid,
// allocation, retirement or reset decision is overridden.
module cpu15_token_tb #(parameter int WIDTH=6);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  localparam logic [63:0] START='1-64'(WIDTH);
  bit clk,rst_n,external_idle,warm,commit_ok,stale_sent,post;
  logic quiet,done,stop,req_valid,rsp_ready,core_reset_n;
  logic [7:0] occupied;
  mem_req_t req;
  mem_rsp_t rsp,pending,old_rsp;
  bit pending_valid,duplicate;
  retire_t retired[WIDTH];
  logic [63:0] tokens[WIDTH],next_token,next_pc,frozen;
  cpu14_qualification_pkg::reset_debug_t stats;
  int before_count,after_count;
  always #5 clk=~clk;
  assign rsp=duplicate?old_rsp:pending;

  cpu15_core #(.WIDTH(WIDTH)) dut (
    .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i('0),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b0),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
    .quiesce_i(1'b0),.warm_reset_i(warm),.external_coherent_idle_i(external_idle),
    .transport_recycle_ack_i(1'b0),.quiescent_o(quiet),.warm_reset_done_o(done),
    .core_reset_no(core_reset_n),.admission_stop_o(stop),.occupied_o(occupied),.reset_debug_o(stats),
    .mode_i('0),.steering_i(1'b0),.writeback_enable_i(1'b1),.read_port_limit_i(2'd2),
    .write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),.local_latency_i(8'd1),.remote_latency_i(8'd2),
    .prediction_enable_i(1'b0),.gshare_i(1'b1),.commit_ready_i(commit_ok),
    .memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),.snoop_valid_i(1'b0),.snoop_addr_i('0),
    .req_valid_o(req_valid),.req_ready_i(!pending_valid),.req_o(req),
    .rsp_valid_i(pending_valid),.rsp_ready_o(rsp_ready),.rsp_i(rsp),
    .retire_o(retired),.retire_token_o(tokens));

  always @(posedge clk) if(rst_n) begin
    if(pending_valid && rsp_ready) begin
      if(duplicate)begin
        if(!stats.outstanding) $fatal(1,"STALE_WITHOUT_OWNER");
        duplicate<=0; stale_sent<=1;
      end else pending_valid<=0;
    end
    if(req_valid && !pending_valid) begin
      if(req.kind!=MEM_READ) $fatal(1,"UNEXPECTED_WRITE");
      pending<='{rdata:{2{32'h00700093}}, id:req.id, default:'0};
      pending_valid<=1;
      if(!post) old_rsp<='{rdata:64'h0, id:req.id, default:'0};
      if(post && !stale_sent) begin
        if(req.id==old_rsp.id) $fatal(1,"TAG_REUSE");
        duplicate<=1;
      end
    end
    for(int i=0;i<WIDTH;i++) if(retired[i].valid) begin
      if(!commit_ok || retired[i].trap || !retired[i].rd_write ||
         retired[i].rd!=1 || retired[i].rd_data!=7 || retired[i].pc!=next_pc ||
         tokens[i]==0 || tokens[i]!=next_token) $fatal(1,"TOKEN_RETIREMENT");
      next_token++; next_pc+=4;
      if(post) after_count++; else before_count++;
    end
  end

  initial begin
    next_pc=BASE; next_token=START;
    repeat(5) @(negedge clk);
    force dut.backend.token_q=START;
    rst_n=1;
    @(negedge clk);
    release dut.backend.token_q;
    #1;
    if(dut.backend.token_q!=START || stop) $fatal(1,"TOKEN_PRELOAD");
    while(!stop)begin
      @(negedge clk);
      if(dut.backend.token_q>START && !stop) $fatal(1,"TOKEN_BOUNDARY");
    end
    frozen=dut.backend.token_q;
    if(frozen<=START || !occupied[0]) $fatal(1,"TOKEN_LAST_GROUP");
    repeat(8)begin
      @(negedge clk);
      if(!stop || !occupied[0] || quiet || dut.backend.token_q!=frozen ||
         |dut.backend_dispatch_ready || !core_reset_n) $fatal(1,"TOKEN_HELD");
    end
    commit_ok=1;
    while(|occupied || pending_valid) @(negedge clk);
    repeat(20)begin
      @(negedge clk);
      if(!stop || quiet || done || !core_reset_n || dut.backend.token_q!=frozen)
        $fatal(1,"TOKEN_EARLY_RESET");
    end
    if(before_count==0 || next_token!=frozen || stats.accepted!=stats.completed)
      $fatal(1,"TOKEN_DRAIN");
    external_idle=1;
    while(!quiet) @(negedge clk);
    repeat(5)begin
      @(negedge clk);
      if(!quiet || !stop || !core_reset_n || stats.warm_resets!=0)
        $fatal(1,"TOKEN_QUIET");
    end
    warm=1; @(negedge clk); warm=0;
    while(!done) @(negedge clk);
    if(stats.warm_resets!=1 || dut.backend.token_q!=1 || |occupied)
      $fatal(1,"TOKEN_RESTART");
    post=1;next_token=1;next_pc=BASE;
    while(after_count<16) @(negedge clk);
    if(stats.stale!=1 || !stale_sent || stop) $fatal(1,"TOKEN_LATE_RESPONSE");
    $display("CPU15_TOKEN_PASS width=%0d start=%h frozen=%h drained=%0d restarted=%0d stale=%0d epoch=%0d",
      WIDTH,START,frozen,before_count,after_count,stats.stale,stats.warm_resets);
    $finish;
  end
  initial begin
    repeat(3000) @(posedge clk); $fatal(1,"TOKEN_TIMEOUT");
  end
endmodule
