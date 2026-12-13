`timescale 1ns/1ps
// Examine only a completed architectural read. The next candidate must
// be an aligned line in this bank of the RAM page. Speculative fills
// never advance the chain. Bound each observed chain to two suggestions.
module cpu21_smp_pointer(
  input logic clk_i,rst_ni,flush_i,enabled_i,read_i,domain_i,
  input logic [3:0] home_i,source_i,input logic [63:0] value_i,
  input logic [7:0] version_i,input logic [15:0] allowed_i,
  output cpu21_mesh_pkg::hint_t hint_o,output logic continuation_o,cycle_o,exhausted_o
);
  logic [1:0] valid;
  logic [3:0] expected[2];
  logic [7:0] version[2];
  logic [15:0] visited[2];
  logic [1:0] used[2];
  wire [3:0] dest=value_i[11:8];
  wire normal=value_i[63:12]==52'h80001 && value_i[7:0]=={home_i,4'b0};
  wire tracking=valid[domain_i] && version[domain_i]==version_i && expected[domain_i]==source_i;
  wire accept=read_i && enabled_i && !flush_i && rst_ni;
  assign continuation_o=accept && tracking;
  assign cycle_o=accept && (source_i==dest || (tracking && visited[domain_i][dest]));
  assign exhausted_o=continuation_o && used[domain_i]>=2;
  assign hint_o.valid=accept && normal && !cycle_o && !exhausted_o &&
                      allowed_i[source_i] && allowed_i[dest];
  assign hint_o.address=value_i;
  assign hint_o.domain=domain_i;
  assign hint_o.version=version_i;
  always_ff @(posedge clk_i) begin
    if(!rst_ni || flush_i || !enabled_i) valid<=0;
    else if(read_i) begin
      valid[domain_i]<=hint_o.valid;
      expected[domain_i]<=dest;
      version[domain_i]<=version_i;
      used[domain_i]<=tracking ? used[domain_i]+1'b1 : 1;
      visited[domain_i]<=(tracking ? visited[domain_i] : 0) | (16'd1<<source_i);
    end
  end
endmodule
