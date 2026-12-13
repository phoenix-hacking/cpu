`timescale 1ns/1ps
// Trusted scheduler/runtime ports. Interrupt routing, context save/restore
// and mapping allocation are explicit platform responsibilities.
module cpu24_system import cpu24_pkg::*; #(
  parameter int T=64,BIG=T/2,parameter bit HASH=0
)(
  input logic clk,rst_n,input logic [63:0] time_i,input logic [2*T-1:0] commit_i,
  input logic [23:0] irq_i[T],
  output logic [20:0] index_o[T],input logic [63:0] rom_i[T],
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  output logic [2*T-1:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[T],
  output logic [1:0][63:0] satp_o[T],scratch_o[T],
  input logic manage_i,restart_i,remove_i,readonly_i,
  input logic [11:0] page_i,input logic [1:0] dest_i,
  output logic manage_ready_o,done_o,reject_o,
  output logic [15:0] generation_o,output logic [31:0] moves_o,
  output logic idle_o,fault_o,output cpu22_pkg::event_t event_o[4],output cpu22_pkg::counters_t pmu_o[4],
  input logic [T-1:0] step_i,sleep_i,output logic [T-1:0] isolated_o,off_o,
  input logic [6:0] src_i,dst_i,output capability_t src_o,dst_o,
  output logic source_present_o,target_present_o,
  input logic migrate_i,allowed_i,restored_i,input profile_t required_i,
  input image_t saved_i,input logic [11:0] task_irq_i,
  output logic migrate_ready_o,migrate_reject_o,restore_o,transferred_o,
  output image_t image_o,output logic [6:0] target_o,output logic [11:0] pending_o,
  input logic submit_i,input command_t command_i,output logic ready_o,
  input logic map_valid_i,input mapping_t map_i,output logic map_ready_o,
  output logic [15:0] map_generation_o,
  input logic pause_i,abort_i,reset_i,irq_enable_i,consume_i,
  output logic paused_o,busy_o,reset_done_o,irq_o,complete_o,
  output completion_t completion_o,output logic [31:0] reads_o,writes_o,macs_o
);
  localparam int W=$clog2(T);
  logic valid,ready,reply,cluster_idle;
  cpu17_pkg::request_t request;
  cpu17_pkg::response_t response;
  assign idle_o=cluster_idle && !busy_o && !restore_o;
  cpu24_cluster #(.T(T),.BIG(BIG),.HASH(HASH)) cluster(
    .clk,.rst_n,.time_i,.commit_i,.irq_i,.index_o,.rom_i,.cmd_o,.rd_i,.halted_o,.trace_o,
    .satp_o,.scratch_o,.manage_i,.restart_i,.remove_i,.readonly_i,.page_i,.dest_i,
    .manage_ready_o,.done_o,.reject_o,.generation_o,.moves_o,.idle_o(cluster_idle),
    .fault_o,.event_o,.pmu_o,.step_i,.sleep_i,.isolated_o,.off_o,
    .dma_busy_i(busy_o),.dma_valid_i(valid),.dma_ready_o(ready),.dma_i(request),
    .dma_rsp_valid_o(reply),.dma_rsp_o(response));
  cpu24_offload offload(.clk,.rst_n,.submit_i,.command_i,.ready_o,.map_valid_i,.map_i,
    .map_ready_o,.generation_o(map_generation_o),.pause_i,.abort_i,.reset_i,.irq_enable_i,
    .consume_i,.paused_o,.busy_o,.reset_done_o,.irq_o,.complete_o,.completion_o,
    .reads_o,.writes_o,.macs_o,.dma_valid_o(valid),.dma_ready_i(ready),.dma_o(request),
    .dma_rsp_valid_i(reply),.dma_rsp_i(response));
  cpu24_cap_rom #(.T(T),.BIG(BIG)) source_rom(.hart_i(src_i),.cap_o(src_o),.present_o(source_present_o));
  cpu24_cap_rom #(.T(T),.BIG(BIG)) target_rom(.hart_i(dst_i),.cap_o(dst_o),.present_o(target_present_o));
  wire absent=!source_present_o || !target_present_o;
  cpu24_migration scheduler(.clk,.rst_n,.request_i(migrate_i),
    .source_quiet_i(absent || off_o[src_i[W:1]]),.target_quiet_i(absent || off_o[dst_i[W:1]]),
    .allowed_i(allowed_i && !absent),.src_i(src_o),.dst_i(dst_o),.required_i,.saved_i,
    .irq_i(task_irq_i),.ready_o(migrate_ready_o),.rejected_o(migrate_reject_o),
    .restore_o,.restored_i,.image_o,.target_o,.pending_o,.transferred_o);
`ifndef SYNTHESIS
  initial assert(BIG>=0 && BIG<=T && T inside {4,8,16,32,64});
`endif
endmodule
