`timescale 1ns/1ps
// CLINT-style MTIME/MTIMECMP subset for the BACKLOG5 two-hart Linux fixture.
// MSIP is owned by cpu06_fabric and must not be decoded here.
module backlog5_boot_timer (
  input logic clk_i, rst_ni,
  input logic req_valid_i,
  output logic req_ready_o,
  input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o,
  output logic [63:0] time_o,
  output logic [1:0] mtip_o
);
  import cpu05_pkg::*;
  localparam logic [63:0] CMP0 = 64'h0200_4000;
  localparam logic [63:0] CMP1 = 64'h0200_4008;
  localparam logic [63:0] TIME = 64'h0200_bff8;
  logic [63:0] cmp_q [2];
  logic [63:0] aligned, read_value;
  logic legal;
  logic [7:0] lane_mask;
  assign req_ready_o = !rsp_valid_o || rsp_ready_i;
  assign mtip_o[0] = time_o >= cmp_q[0];
  assign mtip_o[1] = time_o >= cmp_q[1];
  always_comb begin
    aligned = {req_i.addr[63:3], 3'b0};
    lane_mask = req_i.size == 3 ? 8'hff : (req_i.addr[2] ? 8'hf0 : 8'h0f);
    legal = !req_i.instruction &&
      (req_i.kind inside {MEM_READ, MEM_WRITE}) &&
      ((req_i.size == 3 && req_i.addr[2:0] == 0) ||
       (req_i.size == 2 && req_i.addr[1:0] == 0)) &&
      ((req_i.kind != MEM_WRITE) || ((req_i.wstrb & ~lane_mask) == 0));
    read_value = 0;
    case (aligned)
      CMP0: read_value = cmp_q[0];
      CMP1: read_value = cmp_q[1];
      TIME: read_value = time_o;
      default: legal = 0;
    endcase
  end
  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      time_o <= 0;
      cmp_q[0] <= '1;
      cmp_q[1] <= '1;
      rsp_valid_o <= 0;
      rsp_o <= '0;
    end else begin
      time_o <= time_o + 64'd1;
      if (rsp_valid_o && rsp_ready_i) rsp_valid_o <= 0;
      if (req_valid_i && req_ready_o) begin
        rsp_valid_o <= 1;
        rsp_o <= '{id:req_i.id, error:!legal, rdata:(legal && req_i.kind == MEM_READ) ? read_value : 64'b0, sc_success:1'b0};
        if (legal && req_i.kind == MEM_WRITE) begin
          case (aligned)
            CMP0: cmp_q[0] <= byte_merge(cmp_q[0], req_i.wdata, req_i.wstrb);
            CMP1: cmp_q[1] <= byte_merge(cmp_q[1], req_i.wdata, req_i.wstrb);
            TIME: time_o <= byte_merge(time_o, req_i.wdata, req_i.wstrb);
            default: ;
          endcase
        end
      end
    end
  end
endmodule
