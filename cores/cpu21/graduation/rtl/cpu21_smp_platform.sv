`timescale 1ns/1ps
/* verilator lint_off PINCONNECTEMPTY */
module cpu21_smp_platform #(parameter bit LARGE=0)(
  input cpu21_pkg::cfg_t cfg_i,output cpu21_pkg::cmd_t cmd_o[2],input logic [63:0] rd_data_i[2],
  output cpu21_pkg::status_t status_o,output cpu21_pkg::req_t accepted_o,
  output cpu21_pkg::rsp_t completed_o,output logic issue_o,complete_o,
  input logic adaptive_i,output cpu21_mesh_pkg::pmu_t pmu_o[16],
  input logic restart_i,input logic [15:0] trained_i,output logic restart_ready_o,restarted_o,
  output logic [15:0] epoch_o,
  input logic [15:0] irq_valid_i,output logic [15:0] irq_ready_o,
  input logic [15:0][3:0] irq_dest_i,input logic [15:0][23:0] irq_mask_i,
  output logic [1:0][63:0] satp_o[16],scratch_o[16],
  output cpu21_smp_net_pkg::tap_t [4:0] taps_o[16],output cpu21_smp_net_pkg::counts_t [4:0] level_o[16],
  input logic clk_i,rst_ni,input logic [63:0] time_i,input logic [31:0] commit_ready_i,
  input cpu21_smp_net_pkg::enable_t enable_i[16],
  output logic [20:0] rom_word_o[16],input logic [63:0] rom_data_i[16],
  output logic [31:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[16],
  output logic idle_o,output logic [15:0] fault_o,
  output cpu21_smp_net_pkg::mask_t sent_o[16],output cpu21_smp_net_pkg::msg_t [3:0] messages_o[16],
  output cpu21_smp_net_pkg::mask_t delivered_o[16],output cpu21_smp_net_pkg::msg_t [3:0] receipts_o[16]
);
  import cpu21_smp_net_pkg::*;
  mask_t valid[N],ready[N],rx[N],take[N],bad[N],ones[N];
  logic [15:0] neterr,quiet;
  logic net_idle,freeze,rotate;
  logic [15:0] cpu_quiet;
  cpu21_smp_retrain control(.clk_i,.rst_ni,.request_i(restart_i),.quiet_i(idle_o && &cpu_quiet),
    .trained_i,.ready_o(restart_ready_o),.freeze_o(freeze),.rotate_o(rotate),.done_o(restarted_o),.epoch_o);
  logic dram_idle,dram_fault;
  logic [31:0] present,permit,reply;
  cpu21_pkg::req_t requests[32];
  assign present[31:16]=0;
  for(genvar k=16;k<32;k++) begin: unused_ports
    assign requests[k]='0;
  end
  cpu21_mesh_arb arb(.clk_i,.rst_ni,.cfg_i,.valid_i(present),.ready_o(permit),
    .requests_i(requests),.reply_o(reply),.completed_o,.accepted_o,.issue_o,.complete_o,
    .cmd_o,.rd_data_i,.status_o,.idle_o(dram_idle),.fault_o(dram_fault));
  assign idle_o=net_idle && dram_idle && &quiet;
  cpu21_smp_fabric #(.GUARDED(1)) mesh(.clk_i,.rst_ni(rst_ni && !rotate),.epoch_i(epoch_o),
    .late_epoch_i('0),.late_src_i('0),.late_dir_i('0),.late_i('0),.late_release_i('0),.discarded_o(),
    .enable_i,.valid_i(valid),.ready_o(ready),.message_i(messages_o),
    .reject_o(bad),.reject_ready_i(ones),.rejected_o(),.valid_o(rx),.ready_i(take),
    .message_o(receipts_o),.taps_o,.level_o,.fault_o(neterr),.idle_o(net_idle));
  for(genvar t=0;t<N;t++) begin: nodes
    cpu17_pkg::request_t q;
    cpu17_pkg::response_t r;
    logic v,a,rv,ra,snoop,failed,cpu_fault;
    logic [63:0] addr;
    logic [23:0] irq;
    logic [1:0] clear;
    logic irq_ready;
    assign irq_ready_o[t]=irq_ready && !freeze;
    for(genvar h=0;h<2;h++) begin: traps
      always_ff @(posedge clk_i) clear[h]<=rst_ni && trace_o[t][4*h].valid &&
        (trace_o[t][4*h].trap || trace_o[t][4*h].insn inside {32'h30200073,32'h10200073});
    end
    assign ones[t]='1;
    assign sent_o[t]=valid[t]&ready[t];
    assign delivered_o[t]=rx[t]&take[t];
    assign fault_o[t]=dram_fault || neterr[t] || failed || cpu_fault || |bad[t];
    cpu21_smp_processor processor(.clk_i,.rst_ni,.tile_i(4'(t)),.epoch_i(32'd20),.time_i,.irq_i(irq),
      .commit_ready_i(commit_ready_i[2*t+:2]),.snoop_i(snoop),.snoop_addr_i(addr),.valid_o(v),.ready_i(a),
      .request_o(q),.valid_i(rv),.ready_o(ra),.response_i(r),.halted_o(halted_o[2*t+:2]),
      .trace_o(trace_o[t]),.freeze_i(freeze),.quiet_o(cpu_quiet[t]),.satp_o(satp_o[t]),.scratch_o(scratch_o[t]),.fault_o(cpu_fault));
    cpu21_smp_full_home #(.LARGE(LARGE)) home(
      .mem_valid_o(present[t]),.mem_ready_i(permit[t]),.mem_req_o(requests[t]),
      .mem_reply_i(reply[t]),.mem_rsp_i(completed_o),
      .adaptive_i,.pmu_o(pmu_o[t]),.epoch_i(epoch_o),.rotate_i(rotate),.clear_i(clear),.irq_valid_i(irq_valid_i[t] && !freeze),
      .irq_ready_o(irq_ready),.irq_dest_i(irq_dest_i[t]),.irq_mask_i(irq_mask_i[t]),.irq_o(irq),
      .clk_i,.rst_ni,.node_i(4'(t)),.rx_i(rx[t]),.take_o(take[t]),.in_i(receipts_o[t]),
      .tx_o(valid[t]),.ready_i(ready[t]),.out_o(messages_o[t]),.valid_i(v),.ready_o(a),.request_i(q),
      .valid_o(rv),.ready_rsp_i(ra),.response_o(r),.word_o(rom_word_o[t]),.rom_i(rom_data_i[t]),
      .snoop_o(snoop),.snoop_addr_o(addr),.fault_o(failed),.idle_o(quiet[t]));
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
