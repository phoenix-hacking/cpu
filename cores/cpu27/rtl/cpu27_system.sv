`timescale 1ns/1ps
// The service island is always clocked. Compute stays in reset until ROM
// validation. Only the authorized DFT principal can disturb compute reads.
module cpu27_system import cpu24_pkg::*; #(parameter int T=64,BIG=T/2,parameter bit HASH=0)(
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
  output completion_t completion_o,output logic [31:0] reads_o,writes_o,macs_o,
  output logic matrix_reject,
  // Trusted register ports are downstream of platform privilege decode.
  input logic cfg_write,input logic [11:0] offset,input logic [63:0] wdata,
  output logic [63:0] rdata,output logic cfg_ready,io_irq,
  output logic [31:0] commands,fences,cache_hits,io_hits,walk_reads,
  input logic [4:1] pins,input logic aw,input logic [13:0] addr,
  input logic [31:0] av,output logic [31:0] ar,
  input logic [3:0] file_id,input logic [7:0] sel,input logic wr,claim,
  input logic [63:0] value,output logic [63:0] readback,output logic [31:0] topei,
  input logic rebind,input logic [23:0] owner,output logic [31:0] epoch,
  input logic msi,input logic [3:0] dest,input logic [23:0] did,
  input logic [31:0] version,identity,output logic rejected,output logic [15:0] irq,
  input logic [1:0] guest_file[4],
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
  input logic [71:0] scratch_xor_i,output logic scratch_ce_o,scratch_ue_o,
  input cpu26_pkg::debug_req_t debug_i,input cpu26_pkg::injection_t injection_i,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,input logic [1:0] test_home_i,
  input logic [6:0] test_hart_i,input logic [3:0] check_xor_i,
  output logic [3:0] corrected_o,poison_o,output logic [T-1:0] core_stop_o,
  output logic boot_o,halt_o,allowed_o,locked_o,service_busy_o,bist_done_o,fail_o,
  output logic [63:0] debug_data_o,
  input logic valid_i,output logic service_ready_o,input cpu26_pkg::request_t req_i,
  input logic [1:0] principal_i,input logic [7:0] assigned_device_i,
  input logic [7:0] link_xor_i,input logic [1:0] retry_limit_i,
  output logic valid_o,input logic ready_i,output cpu26_pkg::response_t rsp_o,
  input logic [1:0] reader_i,input logic clear_i,input logic [2:0] bank_i,
  output logic [63:0] log_o,output logic [3:0] service_irq_o,
  input logic [7:0] period_i,output logic service_pending_o,
  output logic [31:0] scans_o,repairs_o,drops_o,injection_cycle_o,
  input logic window_run_i,input logic [15:0] window_epoch_i,
  input cpu27_pkg::config_t policy_i[2],input logic [3:0] fetch_count_i[2],
  input logic [31:0] words_i[2][8],output logic [63:0] pc_o[2],fault_pc_o[2],
  output logic [1:0] stopped_o,
  output logic [3:0] accepted_o[2],output cpu27_pkg::id_t rename_o[2][8],
  output cpu27_pkg::retire_t commit_o[2][8],output cpu27_pkg::stats_t status_o[2],
  output logic [1:0] trap_o,output cpu27_pkg::id_t trap_id_o[2],
  output cpu27_pkg::issue_t launch_o[2][8],output logic empty_o
);
  // This build assigns the external device port to the large-window
  // backend. The matrix engine remains a concurrent IOMMU client.
  logic dma_valid,dma_ready,dma_done,idle,reading;
  cpu23_pkg::dma_t dma;
  cpu23_pkg::completion_t response;
  logic dispatch_turn,pick;
  logic [3:0] offered[2],count_i[2];
  cpu27_pkg::uop_t bundle_i[2][8];
  cpu27_pkg::control_t recover_i[2];
  // At most eight renames, eight launches and eight retirements per cycle.
  // A stalled thread cannot monopolize dispatch by holding a valid bundle.
  assign pick=(offered[dispatch_turn]!=0) ? dispatch_turn : ~dispatch_turn;
  always_ff @(posedge clk)
    if(!rst_n || !boot_o) dispatch_turn<=0;
    else dispatch_turn<=~pick;
  for(genvar h=0;h<2;h++) begin: instruction_supply
    assign count_i[h]=pick==1'(h) ? offered[h] : 0;
    assign recover_i[h]='0;
    cpu27_fetch front(.clk,.rst_n(rst_n && boot_o),
      .words_i(words_i[h]),.valid_i(fetch_count_i[h]),
      .pc_o(pc_o[h]),.fault_pc_o(fault_pc_o[h]),.stopped_o(stopped_o[h]),
      .bundle_o(bundle_i[h]),.count_o(offered[h]),.accepted_i(accepted_o[h]),
      .names_i(rename_o[h]),.commit_i(commit_o[h]),.trap_i(trap_o[h]),.trap_id_i(trap_id_o[h]));
  end
  assign idle_o=idle && empty_o;
  cpu27_core #(.T(T),.BIG(BIG),.HASH(HASH)) platform(.dma_take(1'b1),.idle_o(idle),.*);
  cpu27_engine backend(.clk,.rst_n(rst_n && boot_o),
    .run_i(window_run_i && !halt_o && !fault_o),.epoch_i(window_epoch_i),
    .device_i(assigned_device_i),.read_o(reading),.read_ready_i(dma_ready),
    .request_o(dma),.response_i(dma_done),.data_i(response),.*);
  assign dma_valid=reading;
endmodule
