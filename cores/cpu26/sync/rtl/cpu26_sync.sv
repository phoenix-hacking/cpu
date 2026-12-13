`timescale 1ns/1ps
// The service island is always clocked. Compute stays in reset until ROM
// validation. Only the authorized DFT principal can disturb compute reads.
module cpu26_sync import cpu24_pkg::*; #(parameter int T=64,BIG=T/2,parameter bit HASH=0)(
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
  input logic io_clk,input cpu25_pkg::control_t ctl_i[6],
  output cpu25_pkg::health_t health_o[6],output cpu25_pkg::tiers_t tiers_o,
  // Trusted register ports are downstream of platform privilege decode.
  input logic cfg_write,input logic [11:0] offset,input logic [63:0] wdata,
  output logic [63:0] rdata,output logic cfg_ready,io_irq,
  input logic dma_valid,output logic dma_ready,input cpu23_pkg::dma_t dma,
  output logic dma_done,input logic dma_take,output cpu23_pkg::completion_t response,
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
  output logic [31:0] scans_o,repairs_o,drops_o,injection_cycle_o
);
  logic test_mode,run;
  logic [3:0] service_irq,reported;
  logic [63:0] service_log,home_log[4];
  logic [3:0] home_irq[4];
  cpu22_pkg::line_id_t error_line[4];
  assign run=rst_n && boot_o;
  // The trusted adapter supplies the domain and device on each admission.
  // The queued job then owns its captured generation and guest epoch.
  logic job_ready,external_ready;
  wire device_match=assigned_device_i=={6'd8,principal_i};
  wire job_allowed=device_match && command_i.ctx==principal_i;
  wire dma_allowed=device_match && dma.did=={16'd0,assigned_device_i};
  assign ready_o=job_ready && job_allowed;
  assign dma_ready=external_ready && dma_allowed;
  cpu25_pkg::control_t controls[6];
  for(genvar k=0;k<6;k++) assign controls[k]=test_mode ? ctl_i[k] : '0;
  cpu26_ras_ctrl service(.ready_o(service_ready_o),.pending_o(service_pending_o),.busy_o(service_busy_o),
    .warm_i(1'b0),.done_o(bist_done_o),.test_o(test_mode),
    .clear_i(clear_i && bank_i==0),.log_o(service_log),.irq_o(service_irq),
    .link_xor_i(test_mode ? link_xor_i : '0),.*);
  cpu26_sync_compute #(.T(T),.BIG(BIG),.HASH(HASH)) compute(
    .rst_n(run),.ctl_i(controls),
    .ready_o(job_ready),.submit_i(submit_i && job_allowed),
    .dma_ready(external_ready),.dma_valid(dma_valid && dma_allowed),
    .scratch_xor_i(test_mode ? scratch_xor_i : '0),
    .commit_i(halt_o ? '0 : commit_i),
    .code_xor_i(test_mode ? code_xor_i : '0),
    .parity_xor_i(test_mode ? parity_xor_i : '0),
    .check_xor_i(test_mode ? check_xor_i : '0),
    .error_line_o(error_line),.*);
  // Dedicated records prevent simultaneous homes losing an event. Only
  // host domain 0 can read addresses from the shared address space.
  for(genvar d=0;d<4;d++) begin: machine
    cpu26_pkg::report_t alert;
    always_comb begin
      alert='0;
      alert.address=error_line[d];
      alert.status=poison_o[d] ? cpu26_pkg::POISON : cpu26_pkg::CORRECTED;
    end
    always_ff @(posedge clk) reported[d]<=run && poison_o[d];
    cpu26_telemetry events(.clk,.rst_n,
      .valid_i(run && (corrected_o[d] || (poison_o[d] && !reported[d]))),
      .report_i(alert),.reader_i,.clear_i(clear_i && bank_i==3'(d+1)),
      .log_o(home_log[d]),.irq_o(home_irq[d]));
  end
  always_comb begin
    service_irq_o=service_irq;
    log_o=bank_i==0 ? service_log : 0;
    for(int d=0;d<4;d++) begin
      service_irq_o|=home_irq[d];
      if(bank_i==3'(d+1)) log_o=home_log[d];
    end
    if(reader_i==0 && bank_i==5) log_o=64'(core_stop_o);
    service_irq_o[0]|=run && fault_o;
  end
endmodule
