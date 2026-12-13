`timescale 1ns/1ps
// Four harts, host file 0 and guest files 1-3 per hart. Bindings are
// managed by trusted software. An epoch can never wrap into a prior owner.
module cpu23_aia(
  input logic clk,rst_n,input logic [4:1] pins,
  input logic aw,input logic [13:0] addr,input logic [31:0] av,output logic [31:0] ar,
  input logic [3:0] file_id,input logic [7:0] sel,input logic wr,claim,
  input logic [63:0] value,output logic [63:0] readback,output logic [31:0] topei,
  input logic rebind,input logic [23:0] owner,output logic [31:0] epoch,
  input logic msi,input logic [3:0] dest,input logic [23:0] did,
  input logic [31:0] version,input logic [31:0] identity,
  // A matrix completion and an external MSI can arrive together.
  input logic matrix_post,input logic [3:0] matrix_dest,
  input logic [23:0] matrix_did,input logic [31:0] matrix_version,
  output logic matrix_reject,
  output logic rejected,output logic [15:0] irq
);
  logic send;
  logic [31:0] target;
  logic [23:0] owners[16];
  logic [31:0] versions[16],top[16];
  logic [63:0] rv[16];
  logic [15:0] live;
  cpu23_aplic aplic(.clk,.rst_n,.pins,.write_i(aw),.addr,.value(av),.readback(ar),.send,.target);
  assign rejected=msi && (!live[dest] || owners[dest]!=did || versions[dest]!=version ||
    identity==0 || identity>63 || (rebind && file_id==dest));
  assign matrix_reject=matrix_post && (!live[matrix_dest] || matrix_dest[1:0]==0 ||
    owners[matrix_dest]!=matrix_did || versions[matrix_dest]!=matrix_version ||
    (rebind && file_id==matrix_dest));
  assign epoch=versions[file_id];assign readback=rv[file_id];assign topei=top[file_id];
  for(genvar i=0;i<16;i++) begin: files
    wire selected=file_id==4'(i);
    wire reassign=selected && rebind;
    wire wired=send && {target[19:18],target[13:12]}==4'(i);
    wire direct=msi && !rejected && dest==4'(i);
    wire offload=matrix_post && !matrix_reject && matrix_dest==4'(i);
    wire [63:0] posts=(offload ? 64'd1<<24 : 0) |
                          (wired ? 64'd1<<target[5:0] : 0) | (direct ? 64'd1<<identity[5:0] : 0);
    cpu23_imsic imsic(.clk,.rst_n,.clear(reassign),.select_i(sel),.write_i(selected && wr),
      .value_i(value),.claim_i(selected && claim),.posts,.value_o(rv[i]),.topei(top[i]),.irq(irq[i]));
    always_ff @(posedge clk) begin
      if(!rst_n) begin owners[i]<=0;versions[i]<=0;live[i]<=0;end
      else if(reassign) begin
        owners[i]<=owner;live[i]<=!(&versions[i]);
        if(!(&versions[i])) versions[i]<=versions[i]+1;
      end
    end
  end
endmodule
