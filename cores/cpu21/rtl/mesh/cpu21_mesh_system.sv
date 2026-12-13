`timescale 1ns/1ps
/* verilator lint_off PINCONNECTEMPTY */
module cpu21_mesh_system(
  input cpu21_pkg::cfg_t cfg_i,
  output cpu21_pkg::cmd_t cmd_o[2],input logic [63:0] rd_data_i[2],
  output cpu21_pkg::status_t status_o,output cpu21_pkg::req_t accepted_o,
  output cpu21_pkg::rsp_t completed_o,output logic issue_o,complete_o,
  input logic adaptive_i,output cpu21_mesh_pkg::pmu_t pmu_o[32],
  input logic clk_i,rst_ni,input logic [63:0] time_i,input logic [63:0] commit_ready_i,
  input cpu21_mesh_net_pkg::enable_t enable_i[32],
  output logic [8:0] rom_word_o[32],input logic [63:0] rom_data_i[32],
  output logic [63:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[32],
  output logic idle_o,output logic [31:0] fault_o,
  output cpu21_mesh_net_pkg::mask_t sent_o[32],output cpu21_mesh_net_pkg::msg_t [3:0] messages_o[32],
  output cpu21_mesh_net_pkg::mask_t delivered_o[32],output cpu21_mesh_net_pkg::msg_t [3:0] receipts_o[32]
);
  import cpu21_mesh_net_pkg::*;
  mask_t valid[N],ready[N],rx[N],take[N],bad[N],ones[N];
  logic [31:0] neterr,quiet;
  logic net_idle,dram_idle,dram_fault;
  logic [31:0] present,permit,reply;
  cpu21_pkg::req_t requests[32];
  cpu21_mesh_arb arb(.clk_i,.rst_ni,.cfg_i,.valid_i(present),.ready_o(permit),
    .requests_i(requests),.reply_o(reply),.completed_o,.accepted_o,.issue_o,.complete_o,
    .cmd_o,.rd_data_i,.status_o,.idle_o(dram_idle),.fault_o(dram_fault));
  assign idle_o=net_idle && dram_idle && &quiet;
  cpu21_mesh_fabric mesh(.clk_i,.rst_ni,.enable_i,.valid_i(valid),.ready_o(ready),.message_i(messages_o),
    .reject_o(bad),.reject_ready_i(ones),.rejected_o(),.valid_o(rx),.ready_i(take),
    .message_o(receipts_o),.taps_o(),.level_o(),.fault_o(neterr),.idle_o(net_idle));
  for(genvar t=0;t<N;t++) begin: nodes
    cpu17_pkg::request_t q;
    cpu17_pkg::response_t r;
    logic v,a,rv,ra,snoop,failed,cpu_fault;
    logic [63:0] addr;
    assign ones[t]='1;
    assign sent_o[t]=valid[t]&ready[t];
    assign delivered_o[t]=rx[t]&take[t];
    assign fault_o[t]=dram_fault || neterr[t] || failed || cpu_fault || |bad[t];
    cpu21_processor processor(.clk_i,.rst_ni,.tile_i(5'(t)),.epoch_i(32'd19),.time_i,.irq_i('0),
      .commit_ready_i(commit_ready_i[2*t+:2]),.snoop_i(snoop),.snoop_addr_i(addr),.valid_o(v),.ready_i(a),
      .request_o(q),.valid_i(rv),.ready_o(ra),.response_i(r),.halted_o(halted_o[2*t+:2]),
      .trace_o(trace_o[t]),.freeze_i(1'b0),.quiet_o(),.satp_o(),.scratch_o(),.fault_o(cpu_fault));
    cpu21_mesh_home home(.mem_valid_o(present[t]),.mem_ready_i(permit[t]),.mem_req_o(requests[t]),
      .mem_reply_i(reply[t]),.mem_rsp_i(completed_o),.adaptive_i,.pmu_o(pmu_o[t]),.clk_i,.rst_ni,.node_i(5'(t)),.rx_i(rx[t]),.take_o(take[t]),.in_i(receipts_o[t]),
      .tx_o(valid[t]),.ready_i(ready[t]),.out_o(messages_o[t]),.valid_i(v),.ready_o(a),.request_i(q),
      .valid_o(rv),.ready_rsp_i(ra),.response_o(r),.word_o(rom_word_o[t]),.rom_i(rom_data_i[t]),
      .snoop_o(snoop),.snoop_addr_o(addr),.fault_o(failed),.idle_o(quiet[t]));
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
