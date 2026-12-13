`timescale 1ns/1ps
// In-order command decoder. Every invalidation is conservatively global.
// Reject reserved bits before allowing any state or completion-memory change.
module cpu23_invq(
  input logic [63:0] lo,hi,
  output logic illegal,invalidate,fence,write_completion,wsi,
  output logic [63:0] addr,output logic [31:0] data
);
  always_comb begin
    illegal=0;invalidate=0;fence=0;write_completion=0;wsi=0;
    data=lo[63:32];addr={hi[61:0],2'b0};
    case(lo[9:0])
      10'h001,10'h081:begin
        illegal=lo[11] || |lo[43:34] || |lo[63:60] || |hi[9:0] || |hi[63:62] ||
                (lo[7] && lo[32]);
        invalidate=!illegal;
      end
      10'h003,10'h083:begin
        illegal=|lo[11:10] || lo[32] || |lo[39:34] || hi!=0 || (lo[7] && !lo[33]);
        invalidate=!illegal;
      end
      10'h002:begin
        illegal=|lo[31:14] || |hi[63:62];
        fence=!illegal;write_completion=lo[10] && !illegal;wsi=lo[11] && !illegal;
      end
      default:illegal=1;
    endcase
  end
endmodule
