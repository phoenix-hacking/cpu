`timescale 1ns/1ps
// Reference system. Immutable instruction page plus one coherent data page.
// One reserved bridge return per tile retains the entire inner transport ID.
/* verilator lint_off PINCONNECTEMPTY */
module cpu18_system(
  input logic clk_i,rst_ni,hash_i,input logic [15:0] epoch_i,
  input logic [63:0] time_i,input logic [23:0] irq_i[8],input logic [15:0] commit_ready_i,
  output logic [8:0] rom_word_o[8],input logic [63:0] rom_data_i[8],
  input cpu18_pkg::flow_t flow_i[8],
  output logic [15:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[8],
  output cpu18_pkg::pmu_t pmu_o,output logic idle_o,output logic [7:0] fault_o
);
  import cpu18_pkg::*;
  import cpu05_pkg::*;
  mask_t send,take,reply,accept,occupied,offer,drain,local_valid,local_ready;
  mask_t snoop_mask,busy,exhausted;
  logic snoop;
  logic [7:0] snoop_line;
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
    wire code=q.payload.instruction && q.payload.addr[63:12]==52'h80000 && q.payload.kind==MEM_READ;
    wire data=!q.payload.instruction && q.payload.addr[63:12]==52'h80001 &&
              q.payload.kind inside {MEM_READ,MEM_WRITE};
    assign replay[i]='0;
    assign rom_word_o[i]=q.payload.addr[11:3];
    assign send[i]=offer[i] && !occupied[i] && data;
    assign drain[i]=!occupied[i] && take[i];
    assign demands[i]='{q.payload.kind==MEM_WRITE ? GETM : GETS,q.payload.addr[11:0],
        q.payload.wdata,q.payload.wstrb,q.owner.ticket[7:0],q.owner.hart,q.owner.hart,1'b0};
    assign accept[i]=local_ready[i] && occupied[i] && !local_reply;
    assign local_valid[i]=occupied[i] && (local_reply || reply[i]);
    wire bad_id=reply[i] && (returns[i].key.tag!=saved.ticket[7:0] ||
      returns[i].key.src!=3'(i) || returns[i].key.hart!=saved.hart || returns[i].retry ||
      returns[i].key.epoch!=saved.epoch[15:0]);
    assign fault_o[i]=cpu_fault || exhausted[i] || bad_id;
    assign r.owner=saved;
    assign r.payload='{local_reply ? instruction : returns[i].data[64*half+:64],
        failed || bad_id,1'b0,saved.local_id};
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
      .clk_i,.rst_ni,.tile_i(3'(i)),.epoch_i({16'b0,epoch_i}),.time_i,.irq_i(irq_i[i]),
      .commit_ready_i(commit_ready_i[2*i+:2]),.snoop_i(snoop && snoop_mask[i]),
      .snoop_addr_i({52'h80001,snoop_line,4'b0}),.valid_o(offer[i]),.ready_i(drain[i]),
      .request_o(q),.valid_i(local_valid[i]),.ready_o(local_ready[i]),.response_i(r),
      .halted_o(halted_o[2*i+:2]),.trace_o(trace_o[i]),.fault_o(cpu_fault));
  end
  cpu18_core fabric(.clk_i,.rst_ni,.hash_i,.epoch_i,.valid_i(send),.ready_o(take),.req_i(demands),
    .valid_o(reply),.ready_i(accept),.rsp_o(returns),.flow_i,.replay_i(replay),
    .event_o(),.review_o(),.pending_o(),.active_o(),.retry_o(),.busy_o(busy),.exhausted_o(exhausted),
    .snoop_o(snoop),.snoop_line_o(snoop_line),.snoop_mask_o(snoop_mask),.pmu_o);
endmodule
/* verilator lint_on PINCONNECTEMPTY */
