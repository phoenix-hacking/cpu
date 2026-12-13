`timescale 1ns/1ps
// Five independent producer reservations. The I/O chiplet accepts requests
// through a Gray FIFO, times the capacity tier, and gathers simultaneous
// controller replies in reserved slots before crossing back.
module cpu25_tier_mgr import cpu22_pkg::*; #(
  parameter int EXTRA=12, GAP=4, WIDTH=256,LATENCY=2,DEPTH=4
)(
  input logic clk,rst_n,io_clk,
  input logic [4:0] valid_i,output logic [4:0] ready_o,input transfer_t req_i[5],
  output logic [4:0] reply_o,output line_t data_o[5],
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  input cpu25_pkg::control_t req_ctl,rsp_ctl,
  output cpu25_pkg::health_t req_status,rsp_status,
  output cpu25_pkg::tiers_t tiers_o,output logic idle_o,fault_o
);
  localparam int B=$bits(transfer_t);
  logic [B-1:0] bits[5];
  logic req_valid,req_ready,remote_valid,remote_ready;
  logic [2:0] producer,port_id;
  transfer_t transfer,remote;
  logic [4:0] active;
  logic [15:0] age[5];
  logic timeout;
  (* ASYNC_REG="TRUE" *) logic [1:0] release_io,errors;
  logic mc_error,mc_idle,collision;
  always_ff @(posedge io_clk)
    if(!rst_n) release_io<=0;
    else release_io<={release_io[0],1'b1};
  wire io_rst_n=release_io[1];
  assign idle_o=active==0 && req_status.empty && rsp_status.empty;
  assign fault_o=errors[1] || timeout;
  for(genvar k=0;k<5;k++) begin: pack_transfer assign bits[k]=req_i[k];end
  cpu25_bridge #(.N(5),.W(B),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) request(
    .clk,.rst_n,.control_i(req_ctl),.valid_i,.ready_o,.data_i(bits),
    .valid_o(req_valid),.ready_i(req_ready),.index_o(producer),.data_o(transfer),.health_o(req_status));
  cpu25_async_fifo #(.W(B+3)) outbound(
    .wclk(clk),.wrst_n(rst_n),.wvalid(req_valid),.wready(req_ready),.wdata({producer,transfer}),
    .rclk(io_clk),.rrst_n(io_rst_n),.rvalid(remote_valid),.rready(remote_ready),.rdata({port_id,remote}));

  logic [4:0] issue,accept,returned,waiting,selected,buffered;
  transfer_t pending[5];
  logic [15:0] delay_q[5],spacing[2];
  line_t result[5],saved[5];
  logic [2:0] winner,rotate;
  logic send_ok;
  assign remote_ready=!waiting[port_id];
  always_comb begin
    winner=0;selected=0;
    for(int i=4;i>=0;i--) begin
      int k;
      k=(int'(rotate)+i)%5;
      if(buffered[k]) winner=3'(k);
      issue[k]=waiting[k] && delay_q[k]==0 &&
        (!pending[k].dest[1] || spacing[pending[k].dest[0]]==0);
    end
    if(send_ok && |buffered) selected[winner]=1;
  end
  cpu22_controllers controllers(.clk(io_clk),.rst_n(io_rst_n),.valid_i(issue),.ready_o(accept),
    .req_i(pending),.reply_o(returned),.data_o(result),.cmd_o,.rd_i,.fault_o(mc_error),.idle_o(mc_idle));
  always_ff @(posedge io_clk) begin
    if(!io_rst_n) begin
      waiting<=0;buffered<=0;rotate<=0;collision<=0;
      for(int d=0;d<2;d++) spacing[d]<=0;
      for(int i=0;i<5;i++) begin pending[i]<='0;delay_q[i]<=0;saved[i]<=0;end
    end else begin
      for(int d=0;d<2;d++) if(spacing[d]!=0) spacing[d]<=spacing[d]-1'b1;
      for(int i=0;i<5;i++) begin
        if(delay_q[i]!=0) delay_q[i]<=delay_q[i]-1'b1;
        if(accept[i]) begin
          waiting[i]<=0;
          if(pending[i].dest[1]) spacing[pending[i].dest[0]]<=16'(GAP);
        end
        if(returned[i]) begin
          if(buffered[i]) collision<=1;
          saved[i]<=result[i];buffered[i]<=1;
        end
        if(selected[i]) begin buffered[i]<=0;rotate<=i==4 ? 0 : 3'(i+1);end
      end
      if(remote_valid && remote_ready) begin
        waiting[port_id]<=1;pending[port_id]<=remote;
        delay_q[port_id]<=remote.dest[1] ? 16'(EXTRA) : 0;
      end
    end
  end
  logic [130:0] inbound_bits;
  logic in_valid,in_ready,complete;
  line_t word_out;
  logic [2:0] owner;
  cpu25_async_fifo #(.W(131)) inbound(
    .wclk(io_clk),.wrst_n(io_rst_n),.wvalid(|buffered),.wready(send_ok),.wdata({winner,saved[winner]}),
    .rclk(clk),.rrst_n(rst_n),.rvalid(in_valid),.rready(in_ready),.rdata(inbound_bits));
  cpu25_d2d_link #(.W(131),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) response(
    .clk,.rst_n,.control_i(rsp_ctl),.valid_i(in_valid),.ready_o(in_ready),.data_i(inbound_bits),
    .valid_o(complete),.ready_i(1'b1),.data_o({owner,word_out}),.health_o(rsp_status));
  for(genvar k=0;k<5;k++) begin: responses
    assign reply_o[k]=complete && owner==3'(k) && active[k] && !fault_o;
    assign data_o[k]=word_out;
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      active<=0;errors<=0;timeout<=0;tiers_o<='0;
      for(int k=0;k<5;k++) age[k]<=0;
    end else begin
      errors<={errors[0],mc_error || collision};
      if(complete && (owner>=5 || !active[owner])) timeout<=1;
      for(int k=0;k<5;k++) begin
        if(active[k] && !reply_o[k]) begin
          age[k]<=age[k]+1'b1;
          if(age[k]==4095) timeout<=1;
        end
        if(reply_o[k]) active[k]<=0;
        if(ready_o[k]) begin
          if(active[k]) timeout<=1;
          active[k]<=1;age[k]<=0;
          if(req_i[k].dest[1]) tiers_o.slow<=tiers_o.slow+1;else tiers_o.fast<=tiers_o.fast+1;
          if(req_i[k].write) tiers_o.writes<=tiers_o.writes+1;else tiers_o.reads<=tiers_o.reads+1;
          if(k==4 && req_i[k].write) tiers_o.copy_lines<=tiers_o.copy_lines+1;
        end
      end
    end
  end
endmodule
