`timescale 1ns/1ps
// Physical byte-range protection. First *intersecting* entry wins, including
// partial intersections; therefore a later permissive entry cannot rescue a
// straddling access. A widened endpoint prevents wraparound from granting it.
module cpu04_pmp (
  input logic [cpu04_pkg::PMP_ENTRIES-1:0][7:0] cfg_i,
  input logic [cpu04_pkg::PMP_ENTRIES-1:0][31:0] addr_i,
  input logic [1:0] privilege_i,
  input logic [31:0] address_i,
  input logic [4:0] bytes_i,
  input logic write_i,
  input logic execute_i,
  output logic allow_o
);
  import cpu04_pkg::*;
  logic matched;
  logic [33:0] first_byte, limit, low_bound, high_bound, encoded, mask;
  logic permission;
  integer trailing;
  logic counting;

  always_comb begin
    first_byte = {2'b00,address_i};
    limit = first_byte + {29'b0,bytes_i};
    allow_o = privilege_i == PRIV_M;
    matched = 1'b0;
    low_bound = '0;
    high_bound = '0;
    encoded = '0;
    mask = '0;
    permission = 1'b0;
    trailing = 0;
    counting = 1'b0;
    for (int entry=0; entry<PMP_ENTRIES; entry++) begin
      low_bound = '0;
      high_bound = '0;
      encoded = {2'b0,addr_i[entry]};
      case (cfg_i[entry][4:3])
        2'b01: begin // TOR includes the previous address even if it is OFF.
          if (entry != 0) low_bound = {addr_i[entry-1],2'b00};
          high_bound = {addr_i[entry],2'b00};
        end
        2'b10: begin
          low_bound = {addr_i[entry],2'b00};
          high_bound = low_bound + 34'd4;
        end
        2'b11: begin
          trailing = 0;
          counting = 1'b1;
          for (int bit_index=0; bit_index<32; bit_index++) begin
            if (counting && addr_i[entry][bit_index]) trailing++;
            else counting = 1'b0;
          end
          // An NAPOT encoding with n trailing ones denotes 2**(n+3) bytes.
          mask = (34'd1 << (trailing + 1)) - 34'd1;
          low_bound = (encoded & ~mask) << 2;
          high_bound = low_bound + (34'd1 << (trailing + 3));
        end
        default: ;
      endcase
      if (!matched && cfg_i[entry][4:3] != 0 && low_bound < high_bound &&
          first_byte < high_bound && limit > low_bound) begin
        matched = 1'b1;
        permission = (privilege_i == PRIV_M && !cfg_i[entry][7]) ||
                     (execute_i ? cfg_i[entry][2] :
                      (write_i ? cfg_i[entry][1] : cfg_i[entry][0]));
        allow_o = first_byte >= low_bound && limit <= high_bound && permission;
      end
    end
    if (bytes_i == 0 || limit > 34'h100000000) allow_o = 1'b0;
  end
endmodule
