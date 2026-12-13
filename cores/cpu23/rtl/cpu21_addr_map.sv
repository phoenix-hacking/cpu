`timescale 1ns/1ps
module cpu21_addr_map import cpu21_pkg::*; (
  input logic [23:0] addr_i, input logic two_i,hash_i,
  output loc_t loc_o
);
  // An entire 16-byte line stays on one channel. In single-channel mode
  // the otherwise interleaved bit becomes the most significant row bit.
  always_comb begin
    loc_o.offset=addr_i[2:0];
    loc_o.col={addr_i[8:5],addr_i[3]};
    loc_o.bank=addr_i[11:9];
    loc_o.rank=addr_i[12];
    loc_o.channel=two_i && (addr_i[4] ^ (hash_i && addr_i[13]));
    loc_o.row={!two_i && addr_i[4],addr_i[23:13]};
  end
endmodule
