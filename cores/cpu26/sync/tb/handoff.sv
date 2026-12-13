`timescale 1ns/1ps
// Exercise the same four-tile DUT with fetch disabled. No Linux images needed.
module handoff;
  import cpu24_pkg::*;
  bit clk,rst_n,submit,consume,map_write,cfg,manage,do_move,restore;
  bit [3:0] sleep_mask;
  logic [23:0] irq[4];
  bit [11:0] pending;
  logic map_ready,ready,complete,can_manage,finished,rejected,fault,idle,cfg_ready;
  logic migrate_ready,restoring,transferred;
  logic [3:0] off;
  logic [11:0] saved_irq;
  logic [6:0] target;
  logic [15:0] gen,map_gen;
  logic [31:0] writes,reads,walks;
  logic [63:0] rom[4];
  cpu22_pkg::event_t events[4];
  command_t job;
  completion_t result;
  mapping_t mapping;
  capability_t src,dst;
  image_t saved,returned;
  int cycle,stores;
  always #5 clk=~clk;
  `include "sync/tb/dram.svh"
  always @(posedge clk) if(rst_n) begin
    if(cycle>20000) $fatal(1,"timeout");
    for(int d=0;d<4;d++) if(events[d].valid && events[d].write) begin
      if(events[d].pkt.req.payload.addr!=64'h803d0040 ||
         events[d].after_data[63:0]!={32'd3990,32'h76543210})
        $fatal(1,"invalid commit");
      stores++;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;

  bit io_clk;
  always #7 io_clk=~io_clk;
  cpu25_pkg::control_t ctl[6];
  cpu25_pkg::health_t health[6];
  bit flip,reset;
  always_comb begin
    for(int i=0;i<6;i++) ctl[i]='0;
    ctl[0].flip=flip;ctl[0].reset_tx=reset;
  end
  cpu26_pkg::debug_req_t dbg;
  logic [3:0] poison;
  bit [71:0] scratch_mask,code_mask;
  logic ue;
  int errors;
  always @(posedge clk) if(ue) errors++;
  always_comb begin
    dbg='0;dbg.verified=1;dbg.auth=1;dbg.test_enable=1;
  end
  cpu26_sync #(.T(4)) dut(.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),
    .io_clk,.ctl_i(ctl),.health_o(health),
    .debug_i(dbg),.injection_i('0),.valid_i(0),.req_i('0),.principal_i(3),
    .assigned_device_i('h23),.link_xor_i(0),.retry_limit_i(0),.ready_i(1),.reader_i(0),
    .clear_i(0),.bank_i(1),.period_i(0),.code_xor_i(code_mask),.parity_xor_i(0),
    .test_home_i(0),.test_hart_i(0),.check_xor_i(0),.poison_o(poison),
    .scratch_xor_i(scratch_mask),.scratch_ue_o(ue),
    .cfg_write(cfg),.offset(16),.wdata('h20002002),.cfg_ready,
    .dma_valid(0),.dma('0),.dma_take(0),.walk_reads(walks),
    .pins(0),.aw(0),.addr(0),.av(0),.file_id(1),.sel(0),.wr(0),.claim(0),.value(0),
    .rebind(0),.owner(0),.msi(0),.dest(0),.did(0),.version(0),.identity(0),
    .guest_file('{default:0}),.irq_i(irq),.rom_i(rom),.cmd_o(cmd),.rd_i(rd),
    .manage_i(manage),.restart_i(1),.remove_i(0),.readonly_i(0),.page_i(0),.dest_i(0),
    .manage_ready_o(can_manage),.done_o(finished),.reject_o(rejected),.generation_o(gen),
    .step_i(0),.sleep_i(sleep_mask),.off_o(off),.src_i(0),.dst_i(7),.src_o(src),.dst_o(dst),
    .migrate_i(do_move),.allowed_i(1),.restored_i(restore),.required_i(src.profile),
    .saved_i(saved),.image_o(returned),.task_irq_i(pending),.target_o(target),
    .migrate_ready_o(migrate_ready),.restore_o(restoring),.pending_o(saved_irq),
    .transferred_o(transferred),.submit_i(submit),.command_i(job),.ready_o(ready),
    .map_valid_i(map_write),.map_i(mapping),.map_ready_o(map_ready),.map_generation_o(map_gen),
    .pause_i(0),.abort_i(0),.reset_i(0),.irq_enable_i(0),.consume_i(consume),
    .complete_o(complete),.completion_o(result),.reads_o(reads),.writes_o(writes),
    .idle_o(idle),.fault_o(fault),.event_o(events));

  task automatic initialize();
    repeat(6) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    while(!cfg_ready || !map_ready) @(negedge clk);
    cfg=1;map_write=1;
    @(negedge clk);cfg=0;map_write=0;
    job.generation=map_gen;
  endtask
  task automatic start_job();
    submit=1;#1;
    while(!ready) @(negedge clk);
    @(negedge clk);submit=0;
  endtask
  task automatic finish_job(input status_t expected);
    while(!complete && !fault) @(negedge clk);
    if(fault || result.status!=expected || result.visible!=9'(expected==OK) ||
       result.tag!=job.tag || result.generation!=job.generation) $fatal(1,"completion");
    consume=1;@(negedge clk);consume=0;
    while(!idle) @(negedge clk);
  endtask
  initial begin
    ram[0]['h1000+35*4]=1;ram[0]['h1001+35*4]=64'h800020000008000c;
    ram[0]['h1800]='h20004001;ram[0]['h2000]='h20004401;ram[0]['h2200]='h200f40df;
    ram[0]['h7a000]='h2372;ram[0]['h7a008]=64'hfeedface76543210;
    mapping='0;mapping.ctx=3;mapping.rd=1;mapping.wr=1;
    job='0;job.ctx=3;job.tag=12;job.b=1;job.c='h44;
    job.m=1;job.n=1;job.k=1;job.lda=1;job.ldb=1;job.ldc=4;
    initialize();
    sleep_mask=9;
    while(!migrate_ready) @(negedge clk);
    if(off!=9 || src.compact_core || !dst.compact_core) $fatal(1,"profile");
    saved='0;saved.x[31]='hdead;saved.v[7][255:192]='haabb;saved.satp='h8000;
    pending=1;do_move=1;@(negedge clk);do_move=0;
    pending=4;@(negedge clk);
    if(!restoring || target!=7 || saved_irq!=5 || saved!=returned) $fatal(1,"mailbox");
    pending=0;restore=1;@(negedge clk);restore=0;
    if(!transferred || returned!='0) $fatal(1,"restore");
    sleep_mask=0;repeat(6) @(negedge clk);
    if(off!=0) $fatal(1,"wake");
    start_job();
    while(map_ready) @(negedge clk);
    // Corrupt the first request, then retrain the retained ledger.
    flip=1;
    while(health[0].crc_errors==0) @(negedge clk);
    flip=0;reset=1;@(negedge clk);reset=0;
    if(!can_manage) $fatal(1,"missing barrier");
    manage=1;@(negedge clk);manage=0;
    while(!finished && !rejected && !fault) @(negedge clk);
    if(rejected || fault || gen!=1) $fatal(1,"shootdown");
    finish_job(OK);
    if(stores!=1 || writes!=1 || reads!=2 || walks<6) $fatal(1,"DMA retranslation");
    $display("HANDOFF_PASS mailbox=1 generation=%0d pte=%0d stores=%0d",gen,walks,stores);
    if(health[0].retrains!=1 || health[0].resent==0 || health[0].poison ||
       health[0].delivered!=health[0].admitted) $fatal(1,"replay debt");
    $display("RETRAIN_PASS crc=%0d resent=%0d resets=%0d",health[0].crc_errors,
             health[0].resent,health[0].retrains);
    scratch_mask=3;start_job();finish_job(BUS_ERROR);
    if(errors!=1 || stores!=1) $fatal(1,"scratch poison");
    scratch_mask=0;code_mask=3;start_job();
    while(!fault && !complete) @(negedge clk);
    repeat(10) begin
      if(!fault || !poison[0] || complete || stores!=1) $fatal(1,"home poison");
      @(negedge clk);
    end
    rst_n=0;code_mask=0;
    // Discard the old timing epoch only after the cold reset. Keep DRAM data.
    @(negedge io_clk);
    io_cycle=0;
    for(int d=0;d<4;d++) for(int c=0;c<2;c++) hist[d][c]=new();
    initialize();start_job();finish_job(OK);
    if(stores!=2 || writes!=1 || fault || |poison) $fatal(1,"cold restart");
    $display("POISON_PASS scratch=1 directory=1 restart=1 stores=%0d",stores);
    $finish;
  end
endmodule
