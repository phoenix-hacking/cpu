`timescale 1ns/1ps
// Per-hart external interrupt routing. File zero belongs exclusively to
// HS. The trusted guest selector may select a single nonzero VS file.
module cpu23_core(
  input logic [11:0] sources,
  input logic [3:0] files,
  input logic [1:0] guest,
  input logic iommu,
  output logic [11:0] routed
);
  always_comb begin
    routed=sources;
    routed[9]=sources[9] || files[0] || iommu;
    routed[10]=sources[10] || (guest!=0 && files[guest]);
  end
endmodule
