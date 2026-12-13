`timescale 1ns/1ps
// Exercise the same four-tile DUT with fetch disabled. No Linux images needed.
module combined;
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
  logic boot;
  int cycle,stores;
  always #5 clk=~clk;
  `include "tb/dram.svh"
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

  cpu26_pkg::debug_req_t dbg;
  logic [3:0] poison;
  bit [71:0] scratch_mask,code_mask;
  logic ue;
  int errors;
  always @(posedge clk) if(ue) errors++;
  always_comb begin
    dbg='0;dbg.verified=1;dbg.auth=1;dbg.test_enable=1;
  end
  cpu27_pkg::config_t policy[2];
  logic [31:0] instr[2][8];
  logic [63:0] pc[2],fault_pc[2];
  logic [1:0] stop;
  function automatic logic [31:0] image(int h,i);
    if(i>=8 && i<264) return {12'(i),5'b0,3'b0,5'd14,7'h13};
    if(i==272 && h==1) return 32'h00000163; // taken +2 faults at IALIGN=32
    case(i>=264 ? i-256 : i)
      0:return 32'h04003083; // ld x1,64(x0)
      8:return 32'h00840463; // beq x8,x8,+8
      9:return 32'hffffffff;
      10:return 32'h401404b3; // sub x9,x8,x1
      11:return 32'h0010c533; // xor x10,x1,x1
      12:return 32'h029485b3; // mul x11,x9,x9
      13:return 32'h00958633; // add x12,x11,x9
      14:return 32'h00048463; // beq x9,x0,+8
      15:return 32'h00100693; // addi x13,x0,1
      default:if(i<8) return {12'(h+1),5'(i),3'b0,5'(i+1),7'h13};
              else return 32'hffffffff;
    endcase
  endfunction
  for(genvar h=0;h<2;h++) for(genvar l=0;l<8;l++)
    assign instr[h][l]=image(h,int'(pc[h]>>2)+l);
  cpu27_pkg::retire_t retired[2][8];
  cpu27_pkg::stats_t status[2];
  logic [3:0] n[2],accepted[2];
  logic [1:0] trap;
  logic empty;
  int committed[2],peak,max_commit,max_issue;
  cpu27_pkg::issue_t launch[2][8];
  bit wide;
  always @(posedge clk) if(rst_n && wide) begin
    int width,ports,used;
    width=0;ports=0;used=int'(status[0].used)+int'(status[1].used);
    if(used>peak) peak=used;
    for(int h=0;h<2;h++) for(int k=0;k<8;k++) begin
      width+=int'(retired[h][k].valid);
      ports+=int'(launch[h][k].valid);
    end
    if(width>max_commit) max_commit=width;
    if(ports>max_issue) max_issue=ports;
    if(fault || int'(accepted[0])+int'(accepted[1])>8) $fatal(1,"backend fault");
    for(int h=0;h<2;h++) for(int l=0;l<8;l++) if(retired[h][l].valid) begin
      logic [63:0] expected,delta;
      delta=7*(1+64'(h));
      if(committed[h]>=8 && committed[h]<264) expected=64'(committed[h]);
      else case(committed[h]>=264 ? committed[h]-256 : committed[h])
        8,14:expected=1;
        9:expected=delta;
        10,13:expected=0;
        11:expected=delta*delta;
        12:expected=delta*delta+delta;
        default:expected=64'hfeedface76543210+64'(committed[h])*(1+64'(h));
      endcase
      if(int'(retired[h][l].id.seq)!=committed[h] || int'(retired[h][l].id.hart)!=h ||
         retired[h][l].data!=expected)
        $fatal(1,"wide load consumer %d %d %h",h,committed[h],retired[h][l].data);
      committed[h]++;
    end
  end
  cpu27_system #(.T(4)) dut(.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),
    .boot_o(boot),
    .debug_i(dbg),.injection_i('0),.valid_i(0),.req_i('0),.principal_i(3),
    .assigned_device_i('h23),.link_xor_i(0),.retry_limit_i(0),.ready_i(1),.reader_i(0),
    .clear_i(0),.bank_i(1),.period_i(0),.code_xor_i(code_mask),.parity_xor_i(0),
    .test_home_i(0),.test_hart_i(0),.check_xor_i(0),.poison_o(poison),
    .scratch_xor_i(scratch_mask),.scratch_ue_o(ue),
    .cfg_write(cfg),.offset(16),.wdata('h20002002),.cfg_ready,
    .window_run_i(wide),.window_epoch_i(1),.policy_i(policy),.fetch_count_i(n),.words_i(instr),
    .pc_o(pc),.fault_pc_o(fault_pc),.stopped_o(stop),.accepted_o(accepted),.commit_o(retired),.launch_o(launch),.status_o(status),.trap_o(trap),.empty_o(empty),.walk_reads(walks),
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
  initial begin
    ram[0]['h1000+35*4]=1;ram[0]['h1001+35*4]=64'h800020000008000c;
    ram[0]['h1800]='h20004001;ram[0]['h2000]='h20004401;ram[0]['h2200]='h200f40df;
    ram[0]['h7a000]='h2372;ram[0]['h7a008]=64'hfeedface76543210;
    mapping='0;mapping.ctx=3;mapping.rd=1;mapping.wr=1;
    job='0;job.ctx=3;job.tag=12;job.b=1;job.c='h44;
    job.m=1;job.n=1;job.k=1;job.lda=1;job.ldb=1;job.ldc=4;
    for(int h=0;h<2;h++) begin
      policy[h]='{256,16,264,1,1,1,1};
      n[h]=8;
    end
    initialize();wide=1;
    while(!(&stop && empty)) @(negedge clk);
    if(committed[0]!=271 || committed[1]!=271 || fault_pc[0]!=1088 || fault_pc[1]!=1088 ||
       walks<3) $fatal(1,"coherent load or precise PC");
    $display("COMBINED_PASS h0=%0d h1=%0d pte=%0d fault_pc=%0d peak=%0d issue=%0d commit=%0d",
             committed[0],committed[1],walks,fault_pc[0],peak,max_issue,max_commit);
    if(peak!=512 || max_commit!=8 || max_issue!=8) $fatal(1,"system capacity");
    $finish;
  end
endmodule
