`timescale 1ns/1ps
// Four independent 16x8 banks, implemented as resettable distributed RAM.
// Each issue reads a complete outer product. Refills and reads never overlap.
module cpu24_tensor_sram(
  input logic clk,clear_i,fill_i,input logic [1:0] bank_i,
  input logic [3:0] index_i,input logic [7:0] data_i,
  input logic [71:0] scratch_xor_i,
  output logic [3:0] ce_o,ue_o,
  output logic [3:0][7:0] operands_o
);
  for(genvar b=0;b<4;b++) begin: banks
    cpu26_ecc_pkg::code_t mem[16];
    cpu26_ecc_pkg::result_t decoded;
    assign decoded=cpu26_ecc_pkg::decode(mem[index_i] ^ (b==0 ? scratch_xor_i : '0));
    assign operands_o[b]=decoded.data[7:0];
    assign ce_o[b]=decoded.ce;
    assign ue_o[b]=decoded.ue;
    always_ff @(posedge clk) begin
      if(clear_i) for(int k=0;k<16;k++) mem[k]<=0;
      else if(fill_i && bank_i==2'(b)) mem[index_i]<=cpu26_ecc_pkg::encode({56'd0,data_i});
    end
  end
endmodule
