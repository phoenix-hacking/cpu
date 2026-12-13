`timescale 1ns/1ps
// Uncached integration profile. A tile owns exactly one transport slot.
// A global round robin serializes admission. The held arbiter choice is
// independent of upstream changes during a DRAM queue stall.
/* verilator lint_off PINCONNECTEMPTY */
module cpu21_system import cpu21_pkg::*; (
  input logic clk,rst_n, input cfg_t cfg_i, input logic [63:0] time_i,
  input logic [63:0] commit_i, input logic [63:0] rom_i[32],
  output logic [8:0] word_o[32], output cpu05_pkg::retire_t [7:0] trace_o[32],
  output logic [63:0] halted_o,output logic idle_o,fault_o,
  output cmd_t cmd_o[CH],input logic [63:0] rd_data_i[CH],
  output logic accept_o,reply_o,output req_t request_o,output rsp_t response_o,
  output status_t status_o
);
  import cpu05_pkg::*;
  logic [31:0] offer,occupied,local_reply,in_mem,drain,take,broken,errors,pending;
  logic [4:0] first,selected,parked,target;
  logic lock,match_id,found,cfg_error,ready,valid,request_valid,response_ready;
  req_t packets[32];
  key_t saved_key[32];
  assign target=response_o.key.hart[5:1];
  assign match_id=occupied[target] && !pending[target] && !local_reply[target] && response_o.key==saved_key[target];
  assign response_ready=match_id && take[target];
  assign reply_o=valid && response_ready;
  assign fault_o=cfg_error || (|broken) || (valid && (!match_id || response_o.error));
  assign idle_o=!(|occupied || |offer || lock || valid || status_o.occupied!=0);
  always_comb begin
    found=0; selected=parked;
    for(int i=0;i<32;i++) begin
      logic [4:0] index;
      index=first+5'(i);
      if(!lock && !found && pending[index]) begin
        selected=index;
        found=1;
      end
    end
    request_valid=found || lock;
    request_o=packets[selected];
  end
  assign accept_o=request_valid && ready;
  always_ff @(posedge clk) begin
    if(!rst_n) begin first<=0; parked<=0; lock<=0; end
    else begin
      lock<=request_valid && !ready;
      if(request_valid) parked<=selected;
      if(accept_o) first<=selected+1'b1;
    end
  end
  for(genvar t=0;t<32;t++) begin: tile
    cpu17_pkg::request_t req;
    cpu17_pkg::response_t rsp;
    cpu17_pkg::memory_id_t saved;
    logic [63:0] instruction;
    logic returning;
    req_t capture;
    wire code=req.payload.instruction && req.payload.addr[63:12]==52'h80000 &&
              req.payload.kind==MEM_READ;
    assign in_mem[t]=!req.payload.instruction && req.payload.addr[63:24]==40'h80 &&
                     req.payload.addr[23:12]!=0 && req.payload.kind inside {MEM_READ,MEM_WRITE};
    assign word_o[t]=req.payload.addr[11:3];
    assign drain[t]=!occupied[t];
    assign capture.key='{2'b0,{5'(t),req.owner.hart},16'd0,
                            req.owner.ticket[23:8],req.owner.ticket[7:0]};
    assign capture.addr={req.payload.addr[31:3],3'b000};
    assign capture.len=8;
    assign capture.write=req.payload.kind==MEM_WRITE;
    assign capture.mask={8'b0,req.payload.wstrb};
    assign capture.data={64'b0,req.payload.wdata};
    assign returning=occupied[t] && (local_reply[t] || (valid && target==5'(t) && match_id));
    assign rsp.owner=saved;
    assign rsp.payload='{local_reply[t] ? instruction : response_o.data[63:0],
                         errors[t] || (!local_reply[t] && response_o.error),1'b0,saved.local_id};
    always_ff @(posedge clk) begin
      if(!rst_n) begin
        occupied[t]<=0; local_reply[t]<=0; errors[t]<=0;
        saved<='0; saved_key[t]<='0; instruction<=0; pending[t]<=0; packets[t]<='0;
      end else begin
        if(accept_o && selected==5'(t)) pending[t]<=0;
        if(returning && take[t]) occupied[t]<=0;
        if(offer[t] && drain[t]) begin
          occupied[t]<=1; saved<=req.owner; saved_key[t]<=capture.key;
          pending[t]<=in_mem[t]; packets[t]<=capture;
          local_reply[t]<=!in_mem[t]; errors[t]<=!(code || in_mem[t]); instruction<=rom_i[t];
        end
      end
    end
    cpu21_processor cpu(.clk_i(clk),.rst_ni(rst_n),.tile_i(5'(t)),.epoch_i(0),
      .time_i,.irq_i('0),.commit_ready_i(commit_i[2*t+:2]),
      .snoop_i(accept_o && request_o.write),.snoop_addr_i({32'b0,request_o.addr}),
      .valid_o(offer[t]),.ready_i(drain[t]),.request_o(req),
      .valid_i(returning),.ready_o(take[t]),.response_i(rsp),
      .halted_o(halted_o[2*t+:2]),.trace_o(trace_o[t]),.freeze_i(1'b0),.quiet_o(),
      .satp_o(),.scratch_o(),.fault_o(broken[t]));
  end
  cpu21_core memory(.clk,.rst_n,.cfg_i,.cfg_error_o(cfg_error),
    .restart_i(1'b0),.restart_ready_o(),.restarted_o(),.epoch_o(),
    .req_valid_i(request_valid),.req_ready_o(ready),.req_i(request_o),
    .rsp_valid_o(valid),.rsp_ready_i(response_ready),.rsp_o(response_o),
    .cmd_o,.rd_data_i,.status_o);
`ifndef SYNTHESIS
  assert property (@(posedge clk) disable iff(!rst_n)
    request_valid && !ready |=> request_valid && $stable(request_o));
`endif
endmodule
/* verilator lint_on PINCONNECTEMPTY */
