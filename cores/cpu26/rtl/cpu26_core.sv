`timescale 1ns/1ps
// The service island is always clocked. Compute stays in reset until ROM
// validation. Only the authorized DFT principal can disturb compute reads.
module cpu26_core import cpu26_pkg::*; #(parameter int T=64,parameter bit HASH=0)(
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

  input debug_req_t debug_i,input injection_t injection_i,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,input logic [1:0] test_home_i,
  input logic [6:0] test_hart_i,input logic [3:0] check_xor_i,
  output logic [3:0] corrected_o,poison_o,output logic [T-1:0] core_stop_o,
  output logic boot_o,halt_o,allowed_o,locked_o,busy_o,bist_done_o,fail_o,
  output logic [63:0] debug_data_o,
  input logic valid_i,output logic ready_o,input request_t req_i,
  input logic [1:0] principal_i,input logic [7:0] assigned_device_i,
  input logic [7:0] link_xor_i,input logic [1:0] retry_limit_i,
  output logic valid_o,input logic ready_i,output response_t rsp_o,
  input logic [1:0] reader_i,input logic clear_i,input logic [2:0] bank_i,
  output logic [63:0] log_o,output logic [3:0] irq_o,
  input logic [7:0] period_i,output logic pending_o,
  output logic [31:0] scans_o,repairs_o,drops_o,injection_cycle_o
);
  logic test_mode,run;
  logic [3:0] service_irq,reported;
  logic [63:0] service_log,home_log[4];
  logic [3:0] home_irq[4];
  cpu22_pkg::line_id_t error_line[4];
  assign run=rst_n && boot_o;
  cpu26_ras_ctrl service(
    .warm_i(1'b0),.done_o(bist_done_o),.test_o(test_mode),
    .clear_i(clear_i && bank_i==0),.log_o(service_log),.irq_o(service_irq),
    .link_xor_i(test_mode ? link_xor_i : '0),.*);
  cpu26_compute #(.T(T),.HASH(HASH)) compute(
    .rst_n(run),.commit_i(halt_o ? '0 : commit_i),
    .code_xor_i(test_mode ? code_xor_i : '0),
    .parity_xor_i(test_mode ? parity_xor_i : '0),
    .check_xor_i(test_mode ? check_xor_i : '0),
    .error_line_o(error_line),.*);
  // Dedicated records prevent simultaneous homes losing an event. Only
  // host domain 0 can read addresses from the shared address space.
  for(genvar d=0;d<4;d++) begin: machine
    report_t alert;
    always_comb begin
      alert='0;
      alert.address=error_line[d];
      alert.status=poison_o[d] ? POISON : CORRECTED;
    end
    always_ff @(posedge clk) reported[d]<=run && poison_o[d];
    cpu26_telemetry events(.clk,.rst_n,
      .valid_i(run && (corrected_o[d] || (poison_o[d] && !reported[d]))),
      .report_i(alert),.reader_i,.clear_i(clear_i && bank_i==3'(d+1)),
      .log_o(home_log[d]),.irq_o(home_irq[d]));
  end
  always_comb begin
    irq_o=service_irq;
    log_o=bank_i==0 ? service_log : 0;
    for(int d=0;d<4;d++) begin
      irq_o|=home_irq[d];
      if(bank_i==3'(d+1)) log_o=home_log[d];
    end
    if(reader_i==0 && bank_i==5) log_o=64'(core_stop_o);
    irq_o[0]|=run && fault_o;
  end
endmodule
