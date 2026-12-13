`timescale 1ns/1ps
/* verilator lint_off PINCONNECTEMPTY */
module cpu20_system(
  input logic restart_i,output logic restart_ready_o,
  input logic adaptive_i,output cpu20_pkg::pmu_t pmu_o[16],
  input logic clk_i,rst_ni,input logic [63:0] time_i,input logic [31:0] commit_ready_i,
  input cpu20_net_pkg::enable_t enable_i[16],
  output logic [8:0] rom_word_o[16],input logic [63:0] rom_data_i[16],
  output logic [31:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[16],
  output logic idle_o,output logic [15:0] fault_o,
  output cpu20_net_pkg::mask_t sent_o[16],output cpu20_net_pkg::msg_t [3:0] messages_o[16],
  output cpu20_net_pkg::mask_t delivered_o[16],output cpu20_net_pkg::msg_t [3:0] receipts_o[16]
);
  import cpu20_net_pkg::*;
  mask_t valid[N],ready[N],rx[N],take[N],bad[N],ones[N];
  logic [15:0] neterr,quiet;
  logic net_idle;
  assign idle_o=net_idle && &quiet;
  // A coordinated restart resets the processors after WFI and a complete
  // transport drain. Data, private owners and directory serials survive.
  logic [31:0] epoch;
  logic restart;
  assign restart_ready_o=rst_ni && !restart && &halted_o && idle_o && !(&epoch);
  always_ff @(posedge clk_i) restart<=restart_ready_o && restart_i;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) epoch<=20;
    else if(restart) epoch<=epoch+1'b1;
  end
  cpu20_mesh mesh(.clk_i,.rst_ni,.enable_i,.valid_i(valid),.ready_o(ready),.message_i(messages_o),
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
    assign fault_o[t]=neterr[t] || failed || cpu_fault || |bad[t];
    cpu20_processor processor(.clk_i,.rst_ni(rst_ni && !restart),.tile_i(4'(t)),.epoch_i(epoch+32'(restart)),.time_i,.irq_i('0),
      .commit_ready_i(commit_ready_i[2*t+:2]),.snoop_i(snoop),.snoop_addr_i(addr),.valid_o(v),.ready_i(a),
      .request_o(q),.valid_i(rv),.ready_o(ra),.response_i(r),.halted_o(halted_o[2*t+:2]),
      .trace_o(trace_o[t]),.freeze_i(1'b0),.quiet_o(),.satp_o(),.scratch_o(),.fault_o(cpu_fault));
    cpu20_home home(.restart_i(restart),.adaptive_i,.pmu_o(pmu_o[t]),.clk_i,.rst_ni,.node_i(4'(t)),.rx_i(rx[t]),.take_o(take[t]),.in_i(receipts_o[t]),
      .tx_o(valid[t]),.ready_i(ready[t]),.out_o(messages_o[t]),.valid_i(v),.ready_o(a),.request_i(q),
      .valid_o(rv),.ready_rsp_i(ra),.response_o(r),.word_o(rom_word_o[t]),.rom_i(rom_data_i[t]),
      .snoop_o(snoop),.snoop_addr_o(addr),.fault_o(failed),.idle_o(quiet[t]));
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
