`timescale 1ns/1ps
// Physical vector versions. Each slot can hold VLEN/8 narrow elements.
// Slot 0/1 hold sources. Slots 2/3 hold low/high or parent/child results.
// All accesses, including fill and drain, use the same physical ports.
module cpu16_versions #(
  parameter int VLEN = 256,
  parameter int LANES = 2,
  parameter int BANKS = 2,
  localparam int N = VLEN/8,
  localparam int PORTS = 2*LANES,
  localparam int EW = $clog2(N)
) (
  input logic clk_i, rst_ni,
  input logic [BANKS-1:0] read_ready_i, write_ready_i,
  input logic [PORTS-1:0] read_i, write_i,
  input logic [1:0] slot_i [PORTS],
  input logic [4:0] base_i [PORTS],
  input logic [EW-1:0] element_i [PORTS],
  input logic [31:0] data_i [PORTS],
  output logic [PORTS-1:0] grant_o,
  output logic [31:0] data_o [PORTS]
);
  localparam int ROWS = 4*N/BANKS;
  localparam int RW = $clog2(ROWS);
  logic [31:0] words [BANKS][ROWS];
  logic [RW-1:0] raddr [BANKS], waddr [BANKS];
  logic [31:0] wdata [BANKS], rdata [BANKS];
  logic [BANKS-1:0] re, we;
  logic [PORTS-1:0] readers [BANKS], unused_writers [BANKS];

  // Oldest element first, lower slot first. The requester removes each
  // granted slot independently, retaining all others until serviced.
  always_comb begin
    re = '0;
    we = '0;
    grant_o = '0;
    for (int b=0; b<BANKS; b++) begin
      raddr[b] = 0;
      waddr[b] = 0;
      wdata[b] = 0;
      readers[b] = '0;
      unused_writers[b] = '0;
    end
    for (int p=0; p<PORTS; p++) begin
      logic [(BANKS>1 ? $clog2(BANKS) : 1)-1:0] bank;
      logic [RW-1:0] row;
      bank = $bits(bank)'((int'(base_i[p])+int'(element_i[p])) % BANKS);
      row = RW'(int'(slot_i[p])*(N/BANKS)+int'(element_i[p])/BANKS);
      if (rst_ni && read_i[p] && !re[bank] && read_ready_i[bank]) begin
        re[bank] = 1;
        readers[bank][p] = 1;
        raddr[bank] = row;
        grant_o[p] = 1;
      end
      if (rst_ni && write_i[p] && !we[bank] && write_ready_i[bank]) begin
        we[bank] = 1;
        unused_writers[bank][p] = 1;
        waddr[bank] = row;
        wdata[bank] = data_i[p];
        grant_o[p] = 1;
      end
    end
  end
  for (genvar b=0; b<BANKS; b++) begin : banks
    assign rdata[b] = words[b][raddr[b]];
    // Unowned rows need no reset. No read may precede its owning fill.
    always_ff @(posedge clk_i) if (we[b]) words[b][waddr[b]] <= wdata[b];
`ifndef SYNTHESIS
    assert property (@(posedge clk_i) $onehot0(readers[b]) && $onehot0(unused_writers[b]));
    assert property (@(posedge clk_i) re[b] |-> read_ready_i[b] && rst_ni);
    assert property (@(posedge clk_i) we[b] |-> write_ready_i[b] && rst_ni);
`endif
  end
  always_comb begin
    for (int p=0; p<PORTS; p++) begin
      data_o[p] = 0;
      for (int b=0; b<BANKS; b++) if (readers[b][p]) data_o[p] = rdata[b];
    end
  end
endmodule
