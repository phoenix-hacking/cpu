`timescale 1ns/1ps
// A queued demand and a reserved completion are separate resources. An
// endpoint can queue a second request while the first reply is stalled.
// Neither resource is used by a probe, acknowledgement or writeback.
module cpu18_endpoint(
  input logic clk_i,rst_ni,
  input logic valid_i,output logic ready_o,input cpu18_pkg::req_t req_i,
  output logic valid_o,input logic ready_i,output cpu18_pkg::rsp_t rsp_o,
  output logic pending_o,available_o,active_o,output cpu18_pkg::req_t head_o,
  input logic start_i,retry_i,finish_i,input cpu18_pkg::rsp_t result_i
);
  assign ready_o=rst_ni && !pending_o;
  assign available_o=pending_o && !active_o && !valid_o;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      pending_o<=0; active_o<=0; valid_o<=0; head_o<='0; rsp_o<='0;
    end else begin
      if(valid_i && ready_o) begin pending_o<=1; head_o<=req_i; end
      if(start_i || retry_i) pending_o<=0;
      if(start_i) active_o<=1;
      if(valid_o && ready_i) valid_o<=0;
      if(finish_i || retry_i) begin
        active_o<=0; valid_o<=1; rsp_o<=result_i;
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    valid_o && !ready_i |=> valid_o && $stable(rsp_o));
  always @(posedge clk_i) if(rst_ni) begin
    assert(!finish_i || (active_o && !valid_o)) else $fatal(1,"C18_ENDPOINT_TERMINAL");
    assert(!(start_i || retry_i) || available_o);
    assert($onehot0({start_i,retry_i,finish_i}));
  end
`endif
endmodule
