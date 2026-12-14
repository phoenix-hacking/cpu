`timescale 1ns/1ps
// CPU4 architectural and peripheral contracts. The instruction engine remains
// cpu03_system; these types describe the additional protected MCU platform.
package cpu04_pkg;
  localparam int PMP_ENTRIES = 2; // Reduced formal priority/overlap configuration.
  localparam logic [1:0] PRIV_U = 2'b00;
  localparam logic [1:0] PRIV_M = 2'b11;
  localparam logic [31:0] MISA_VALUE = 32'h40101104; // RV32, I M C U
  localparam logic [31:0] MSTATUS_MASK = 32'h00221888;
  localparam logic [31:0] IRQ_MASK = 32'h00000888;

  localparam logic [31:0] RAM_BASE = 32'h00000000;
  localparam logic [31:0] RAM_BYTES = 32'h00010000;
  localparam logic [31:0] UART_BASE = 32'h10000000;
  localparam logic [31:0] TIMER_BASE = 32'h10001000;
  localparam logic [31:0] GPIO_BASE = 32'h10002000;
  localparam logic [31:0] DMA_BASE = 32'h10003000;
  localparam logic [31:0] SHARED_BASE = 32'h20000000;
  localparam logic [31:0] SHARED_BYTES = 32'h00004000;

  typedef struct packed {
    logic valid;
    logic [31:0] addr;
    logic write;
    logic [31:0] wdata;
    logic [3:0] wstrb;
  } bus_req_t;
  typedef struct packed {
    logic valid;
    logic [31:0] rdata;
    logic error;
  } bus_rsp_t;

  typedef struct packed {
    logic [1:0] privilege;
    logic [31:0] mstatus, mie, mip, mtvec, mscratch, mepc, mcause, mtval;
    logic [31:0] mcounteren, mcountinhibit;
    logic [63:0] mcycle, minstret;
    logic [PMP_ENTRIES-1:0][7:0] pmpcfg;
    logic [PMP_ENTRIES-1:0][31:0] pmpaddr;
  } csr_state_t;

  typedef struct packed {
    logic grant;
    logic [1:0] master; // 0=I$, 1=D$, 2=DMA
    logic [31:0] addr;
    logic write;
    logic [31:0] wdata;
    logic [3:0] wstrb;
    logic error;
    logic [63:0] grants_i, grants_d, grants_dma;
  } bus_observe_t;

  function automatic logic [31:0] byte_merge(
    input logic [31:0] old_value, new_value,
    input logic [3:0] strobe
  );
    logic [31:0] value;
    value = old_value;
    for (int lane=0; lane<4; lane++)
      if (strobe[lane]) value[lane*8 +: 8] = new_value[lane*8 +: 8];
    return value;
  endfunction

  function automatic logic in_shared(input logic [31:0] address);
    return address >= SHARED_BASE && address < SHARED_BASE + SHARED_BYTES;
  endfunction
endpackage
