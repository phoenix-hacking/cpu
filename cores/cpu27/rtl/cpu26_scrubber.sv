`timescale 1ns/1ps
// One outstanding repair. Skip a stale snapshot on any intervening
// write to its slot, including a second upset. No wrapping version tag.
module cpu26_scrubber(
  input logic clk,rst_n,enable_i,input logic [7:0] period_i,
  input logic occupied_i,change_i,input logic [3:0] changed_i,
  input logic repair_i,input logic [63:0] corrected_i,
  output logic scan_o,pending_o,commit_o,output logic [3:0] index_o,
  output logic [63:0] data_o,output logic [31:0] scans_o,repairs_o,drops_o
);
  logic [7:0] delay_q;
  assign scan_o=enable_i && period_i!=0 && delay_q==0 && !pending_o && !occupied_i;
  assign commit_o=enable_i && pending_o && !occupied_i;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      scans_o<=0;repairs_o<=0;drops_o<=0;index_o<=0;
      data_o<=0;pending_o<=0;delay_q<=0;
    end else if(!enable_i) begin
      pending_o<=0;delay_q<=0;index_o<=0;
    end else if(pending_o) begin
      if((change_i && changed_i==index_o) || commit_o) begin
        if(commit_o) repairs_o<=repairs_o+1;
        else drops_o<=drops_o+1;
        pending_o<=0;index_o<=index_o+1'b1;
      end
    end else if(scan_o) begin
      scans_o<=scans_o+1;
      delay_q<=period_i-1'b1;
      if(repair_i) begin pending_o<=1;data_o<=corrected_i;end
      else index_o<=index_o+1'b1;
    end else if(delay_q!=0) delay_q<=delay_q-1'b1;
  end
endmodule
