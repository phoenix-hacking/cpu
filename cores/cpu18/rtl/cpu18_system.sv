`timescale 1ns/1ps
// Page profile or 16 MiB physical aperture with immutable instruction image.
// One reserved bridge return per tile retains the entire inner transport ID.
/* verilator lint_off PINCONNECTEMPTY */
module cpu18_system #(parameter bit LARGE=0)(
  input logic restart_i,output logic restart_ready_o,restarted_o,
  output logic [1:0][63:0] satp_o[8],scratch_o[8],
  input logic clk_i,rst_ni,hash_i,input logic [15:0] epoch_i,
  input logic [63:0] time_i,input logic [23:0] irq_i[8],input logic [15:0] commit_ready_i,
  output logic [20:0] rom_word_o[8],input logic [63:0] rom_data_i[8],
  input cpu18_pkg::flow_t flow_i[8],
  output logic [15:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[8],
  output cpu18_pkg::pmu_t pmu_o,output logic idle_o,output logic [7:0] fault_o
);
  import cpu18_pkg::*;
  import cpu05_pkg::*;
  mask_t send,take,reply,accept,occupied,offer,drain,local_valid,local_ready;
  mask_t snoop_mask,busy,exhausted;
  logic snoop;
  logic [19:0] snoop_line;
  logic [15:0] epoch,clear_reservation;
  mask_t quiet;
  logic freezing,can_rotate,rotated;
  logic restart_fabric;
  always_ff @(posedge clk_i) restart_fabric<=rst_ni && freezing && &quiet && idle_o && can_rotate && !restart_fabric;
  assign restart_ready_o=can_rotate && !freezing && !restarted_o;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin freezing<=0; restarted_o<=0; end
    else begin
      restarted_o<=rotated;
      if(restart_ready_o && restart_i) freezing<=1;
      if(rotated) freezing<=0;
    end
  end
  req_t demands[8];
  rsp_t returns[8];
  packet_t replay[8];
  assign idle_o=!(|occupied || |offer || |busy || |reply);
  for(genvar i=0;i<8;i++) begin: tiles
    cpu17_pkg::request_t q;
    cpu17_pkg::response_t r;
    cpu17_pkg::memory_id_t saved;
    logic local_reply,failed,cpu_fault,half;
    logic [63:0] instruction;
    wire in_ram=q.payload.addr[63:24]==40'h80;
    wire code=q.payload.instruction && (LARGE ? in_ram : q.payload.addr[63:12]==52'h80000)
              && q.payload.kind==MEM_READ;
    wire data=!q.payload.instruction && (LARGE ? in_ram : q.payload.addr[63:12]==52'h80001)
              && q.payload.kind inside {MEM_READ,MEM_WRITE,MEM_LR,MEM_SC,MEM_AMO};
    wire atomic=q.payload.kind inside {MEM_LR,MEM_SC,MEM_AMO};
    wire [23:0] offset=LARGE ? q.payload.addr[23:0] : {12'b0,q.payload.addr[11:0]};
    wire [7:0] strobes=q.payload.kind==MEM_LR ?
      (q.payload.size==3 ? 8'hff : (q.payload.addr[2] ? 8'hf0 : 8'h0f)) : q.payload.wstrb;
    // LR/SC reservations survive ordinary fences, and are cleared on traps.
    for(genvar l=0;l<2;l++) begin: clear
      wire [31:0] instruction_at_head=trace_o[i][l*4].insn;
      always_ff @(posedge clk_i) clear_reservation[2*i+l]<=rst_ni && trace_o[i][l*4].valid &&
        (trace_o[i][l*4].trap || instruction_at_head inside {32'h30200073,32'h10200073});
    end
    assign replay[i]='0;
    assign rom_word_o[i]=q.payload.addr[23:3];
    assign send[i]=offer[i] && !occupied[i] && data;
    assign drain[i]=!occupied[i] && take[i];
    assign demands[i]='{q.payload.kind inside {MEM_WRITE,MEM_SC,MEM_AMO} ? GETM : GETS,offset,
        q.payload.wdata,strobes,q.owner.ticket[7:0],q.owner.hart,q.owner.hart,1'b0,atomic,q.payload.amo};
    assign accept[i]=local_ready[i] && occupied[i] && !local_reply;
    assign local_valid[i]=occupied[i] && (local_reply || reply[i]);
    wire bad_id=reply[i] && (returns[i].key.tag!=saved.ticket[7:0] ||
      returns[i].key.src!=3'(i) || returns[i].key.hart!=saved.hart || returns[i].retry ||
      returns[i].key.epoch!=saved.epoch[15:0]);
    assign fault_o[i]=cpu_fault || exhausted[i] || bad_id;
    assign r.owner=saved;
    assign r.payload='{local_reply ? instruction : returns[i].data[64*half+:64],
        failed || bad_id,!local_reply && returns[i].sc_success,saved.local_id};
    always_ff @(posedge clk_i) begin
      if(!rst_ni) begin
        occupied[i]<=0; local_reply<=0; failed<=0; saved<='0; half<=0; instruction<=0;
      end else begin
        if(local_valid[i] && local_ready[i]) occupied[i]<=0;
        if(offer[i] && drain[i]) begin
          occupied[i]<=1; saved<=q.owner; half<=q.payload.addr[3];
          local_reply<=!data; failed<=!(data || code); instruction<=rom_data_i[i];
        end
      end
    end
    cpu18_processor cpu(
      .clk_i,.rst_ni(rst_ni && !rotated),.tile_i(3'(i)),.epoch_i({16'b0,rst_ni ? epoch : epoch_i}),.time_i,.irq_i(irq_i[i]),
      .commit_ready_i(commit_ready_i[2*i+:2]),.snoop_i(snoop && snoop_mask[i]),
      .freeze_i(freezing),.quiet_o(quiet[i]),.satp_o(satp_o[i]),.scratch_o(scratch_o[i]),
      .snoop_addr_i(LARGE ? {40'h80,snoop_line,4'b0} : {52'h80001,snoop_line[7:0],4'b0}),.valid_o(offer[i]),.ready_i(drain[i]),
      .request_o(q),.valid_i(local_valid[i]),.ready_o(local_ready[i]),.response_i(r),
      .halted_o(halted_o[2*i+:2]),.trace_o(trace_o[i]),.fault_o(cpu_fault));
  end
  cpu18_core #(.LARGE(LARGE)) fabric(.restart_i(restart_fabric),.reduced_i(1'b0),
    .clear_i(clear_reservation),.restart_ready_o(can_rotate),.restarted_o(rotated),.epoch_o(epoch),.clk_i,.rst_ni,.hash_i,.epoch_i,.valid_i(send),.ready_o(take),.req_i(demands),
    .valid_o(reply),.ready_i(accept),.rsp_o(returns),.flow_i,.replay_i(replay),
    .event_o(),.review_o(),.pending_o(),.active_o(),.retry_o(),.busy_o(busy),.exhausted_o(exhausted),
    .snoop_o(snoop),.snoop_line_o(snoop_line),.snoop_mask_o(snoop_mask),.pmu_o);
endmodule
/* verilator lint_on PINCONNECTEMPTY */
