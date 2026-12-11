`timescale 1ns/1ps
// CPU15 boot board only: the two-hart fabric serializes requests and produces
// exactly one held response per accepted transfer. DMA is not enabled here.
// A global barrier gates new admissions and acknowledges only after the last
// fabric response is consumed and the board return slot has drained.
module cpu15_boot_epoch_barrier (
  input  logic clk_i, rst_ni,
  input  logic [1:0] recycle_request_i,
  output logic [1:0] recycle_ack_o,
  output logic externally_idle_o,
  input  logic [1:0] hart_req_valid_i, hart_rsp_ready_i,
  output logic [1:0] hart_req_ready_o,
  output logic [1:0] fabric_req_valid_o,
  input  logic [1:0] fabric_req_ready_i, fabric_rsp_valid_i,
  input  logic board_req_fire_i, board_rsp_fire_i, board_rsp_valid_i
);
  logic [1:0] live_q, accepted, returned;
  logic board_live_q, gate;
  // No incoming offer owns a tag until the actual fabric handshake.
  assign gate = |recycle_request_i;
  assign fabric_req_valid_o = hart_req_valid_i & {2{!gate}};
  assign hart_req_ready_o = fabric_req_ready_i & {2{!gate}};
  assign accepted = fabric_req_valid_o & fabric_req_ready_i;
  assign returned = fabric_rsp_valid_i & hart_rsp_ready_i;
  assign externally_idle_o = live_q==0 && !board_live_q && !board_rsp_valid_i &&
                            !board_req_fire_i && fabric_rsp_valid_i==0;
  assign recycle_ack_o = recycle_request_i & {2{externally_idle_o}};
  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      live_q <= '0;
      board_live_q <= 0;
    end else begin
      assert ($onehot0(accepted) && $onehot0(live_q));
      assert (!(|(accepted & live_q)) && !(|(returned & ~live_q)));
      assert (!(board_req_fire_i && board_live_q));
      assert (!board_rsp_fire_i || board_live_q);
      assert (!(|recycle_ack_o) || (accepted==0 && returned==0 && externally_idle_o));
      live_q <= (live_q | accepted) & ~returned;
      board_live_q <= (board_live_q || board_req_fire_i) && !board_rsp_fire_i;
    end
  end
endmodule
