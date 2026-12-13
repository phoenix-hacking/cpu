`timescale 1ns/1ps
module cpu26_compute #(parameter int T=64,parameter bit HASH=0)(
  input logic clk,rst_n,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,input logic [1:0] test_home_i,
  input logic [6:0] test_hart_i,input logic [3:0] check_xor_i,
  output logic [3:0] corrected_o,poison_o,output cpu22_pkg::line_id_t error_line_o[4],
  output logic [T-1:0] core_stop_o,input logic [63:0] time_i,input logic [2*T-1:0] commit_i,
  input logic [23:0] irq_i[T],
  output logic [20:0] index_o[T],input logic [63:0] rom_i[T],
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  output logic [2*T-1:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[T],
  output logic [1:0][63:0] satp_o[T],scratch_o[T],
  input logic manage_i,restart_i,remove_i,readonly_i,
  input logic [11:0] page_i,input logic [1:0] dest_i,
  output logic manage_ready_o,done_o,reject_o,
  output logic [15:0] generation_o,output logic [31:0] moves_o,
  output logic idle_o,fault_o,output cpu22_pkg::event_t event_o[4],output cpu22_pkg::counters_t pmu_o[4]
);
  logic [T-1:0] v,a,rv,ra,snoop,shoot,ack,quiet,bad,rom_valid;
  logic [2*T-1:0] cancel;
  logic stop,error,drained;
  // Keep normal requests enabled while previously dispatched operations
  // drain. Only after all tiles are quiet may the fabric stop accepting
  // traffic. Otherwise a frozen page walk could span the shootdown.
  typedef enum logic [1:0] {RUN,QUIESCE,SUBMIT,MANAGE} phase_t;
  phase_t phase;
  logic restart,remove,protect,issue,can_issue;
  logic [11:0] page;
  logic [1:0] dest;
  assign manage_ready_o=rst_n && phase==RUN;
  assign issue=phase==SUBMIT;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      phase<=RUN;restart<=0;remove<=0;protect<=0;page<=0;dest<=0;
    end else case(phase)
      RUN: if(manage_i) begin
        restart<=restart_i;remove<=remove_i;protect<=readonly_i;
        page<=page_i;dest<=dest_i;phase<=QUIESCE;
      end
      QUIESCE: if((&quiet) && rom_valid==0 && drained) phase<=SUBMIT;
      SUBMIT: if(can_issue) phase<=MANAGE;
      MANAGE: if(done_o || reject_o) phase<=RUN;
      default: phase<=RUN;
    endcase
  end
  // A committed write changes the observed version even if a preceding
  // eviction removed the directory entry for a speculative reader.
  logic [3:0][20:0] changes;
  for(genvar d=0;d<4;d++) begin: write_ports
    assign changes[d]={event_o[d].valid && event_o[d].write,
                       event_o[d].pkt.req.payload.addr[23:4]};
  end
  logic [63:0] addr;
  cpu17_pkg::request_t q[T];
  cpu17_pkg::response_t r[T],rom_rsp[T];
  assign core_stop_o=bad;
  assign fault_o=|bad || error;
  assign idle_o=drained && rom_valid==0 && !stop && phase==RUN;
  cpu22_numa #(.T(T),.HASH(HASH)) fabric(.clk,.rst_n,.code_xor_i,.parity_xor_i,.test_home_i,.corrected_o,.poison_o,.error_line_o,.valid_i(v),.ready_o(a),.request_i(q),
    .valid_o(rv),.ready_i(ra),.response_o(r),.clear_i(cancel),.snoop_o(snoop),.address_o(addr),
    .progress_i('1),.return_i('1),.manage_i(issue),.restart_i(restart),.remove_i(remove),
    .readonly_i(protect),.page_i(page),.dest_i(dest),.manage_ready_o(can_issue),.done_o,.reject_o,.stop_o(stop),.shoot_o(shoot),.ack_i(ack),.ack_gen_i(generation_o),
    .generation_o,.moves_o,.cmd_o,.rd_i,.idle_o(drained),.fault_o(error),.event_o,.pmu_o);
  for(genvar t=0;t<T;t++) begin: tile
    logic req,ready,take;
    wire fetch=q[t].payload.instruction;
    assign index_o[t]=q[t].payload.addr[23:3];
    assign v[t]=req && !fetch && !rom_valid[t];
    assign ready=!rom_valid[t] && a[t];
    assign ra[t]=take && !rom_valid[t];
    always_ff @(posedge clk) begin
      ack[t]<=rst_n && shoot[t];
      rom_valid[t]<=rst_n && ((req && ready && fetch) || (rom_valid[t] && !take));
      if(req && ready && fetch) begin
        rom_rsp[t].owner<=q[t].owner;
        rom_rsp[t].payload<='{rom_i[t],q[t].payload.addr[63:24]!=40'h80,1'b0,q[t].owner.local_id};
      end
      for(int h=0;h<2;h++) cancel[2*t+h]<=rst_n && trace_o[t][4*h].valid &&
        (trace_o[t][4*h].trap || trace_o[t][4*h].insn inside {32'h30200073,32'h10200073});
    end
    cpu21_smp_processor cpu(.clk_i(clk),
      .check_xor_i(test_hart_i[6:1]==6'(t) ? ({4'b0,check_xor_i} << (4*test_hart_i[0])) : 8'b0),.rst_ni(rst_n),.tile_i(6'(t)),.epoch_i(32'd22),
      .time_i,.irq_i(irq_i[t]),.commit_ready_i(commit_i[2*t+:2]),.writes_i(changes),.snoop_i(1'b0),.snoop_addr_i(addr),
      .valid_o(req),.ready_i(ready),.request_o(q[t]),.valid_i(rv[t] || rom_valid[t]),.ready_o(take),
      .response_i(rom_valid[t] ? rom_rsp[t] : r[t]),.halted_o(halted_o[2*t+:2]),.trace_o(trace_o[t]),
      .flush_i(shoot[t] && !ack[t]),.freeze_i(phase!=RUN),.quiet_o(quiet[t]),
      .satp_o(satp_o[t]),.scratch_o(scratch_o[t]),.fault_o(bad[t]));
  end
endmodule
