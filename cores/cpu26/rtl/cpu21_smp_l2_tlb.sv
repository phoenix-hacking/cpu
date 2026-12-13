`timescale 1ns/1ps
// Two write banks, one per walker, both visible to either lookup port.
// PWC entries name non-leaf prefixes. Prefer the deepest matching prefix.
module cpu21_smp_l2_tlb #(parameter bit PREFIX=0)(
  input logic clk_i,rst_ni,flush_i,
  input cpu21_smp_vm_pkg::query_t [1:0] query_i,
  output logic [1:0] hit_o,output cpu21_smp_vm_pkg::entry_t [1:0] selected_o,
  input logic [1:0] put_i,input cpu21_smp_vm_pkg::entry_t [1:0] entry_i
);
  import cpu21_smp_vm_pkg::*;
  localparam int W=PREFIX ? 2 : 3;
  localparam int N=1<<W;
  entry_t entries[2][N];
  logic [N-1:0] valid[2];
  logic [W-1:0] hand[2];
  always_comb begin
    hit_o='0;selected_o='0;
    for(int h=0;h<2;h++) for(int b=0;b<2;b++) for(int j=0;j<N;j++) begin
      if(valid[b][j] && page_match(entries[b][j],query_i[h]) &&
         (!hit_o[h] || entries[b][j].level<selected_o[h].level)) begin
        hit_o[h]=1;
        selected_o[h]=entries[b][j];
      end
    end
  end
  always_ff @(posedge clk_i) begin
    for(int h=0;h<2;h++) begin
      if(!rst_ni || flush_i) begin valid[h]<=0;hand[h]<=0; end
      else if(put_i[h]) begin
        entries[h][hand[h]]<=entry_i[h];
        valid[h][hand[h]]<=1;
        hand[h]<=hand[h]+1'b1;
      end
    end
  end
endmodule
