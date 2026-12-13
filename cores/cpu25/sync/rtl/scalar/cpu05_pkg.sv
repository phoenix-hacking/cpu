`timescale 1ns/1ps
package cpu05_pkg;
  localparam logic [1:0] PRIV_U=2'b00, PRIV_S=2'b01, PRIV_M=2'b11;
  localparam int PMP_ENTRIES=16;
  // Physical implementation: 56 address bits, Sv39 PPN[43:0].
  localparam logic [63:0] MISA_VALUE=64'h800000000014112d; // RV64 IMAFDC, S/U
  typedef enum logic [2:0] {MEM_READ, MEM_WRITE, MEM_LR, MEM_SC, MEM_AMO} mem_kind_t;
  typedef struct packed {
    logic [63:0] addr, wdata;
    logic [7:0] wstrb;
    logic [2:0] size;
    mem_kind_t kind;
    logic [4:0] amo;
    logic instruction;
    logic [15:0] id;
  } mem_req_t;
  typedef struct packed {
    logic [63:0] rdata;
    logic error, sc_success;
    logic [15:0] id;
  } mem_rsp_t;
  typedef struct packed {
    logic valid;
    logic [63:0] order, pc, next_pc;
    logic [31:0] insn;
    logic [2:0] length;
    logic [1:0] privilege;
    logic rd_write;
    logic [4:0] rd;
    logic [63:0] rd_data;
    logic fp_write;
    logic [4:0] fd;
    logic [63:0] fd_data;
    logic [4:0] fflags;
    logic mem_valid, mem_write;
    logic [63:0] mem_addr, mem_rdata, mem_wdata;
    logic [7:0] mem_mask;
    logic trap, interrupt_taken;
    logic [63:0] cause, tval;
  } retire_t;
  typedef struct packed {
    logic [1:0] privilege;
    logic [63:0] mstatus, mie, mip, mtvec, mscratch, mepc, mcause, mtval;
    logic [63:0] medeleg, mideleg, stvec, sscratch, sepc, scause, stval, satp;
    logic [63:0] mcounteren, scounteren, mcountinhibit, mcycle, minstret;
    logic virt,host_mxr;
    logic [63:0] hstatus,hgatp,hedeleg,hideleg,hvip,hcounteren,htimedelta;
    logic [63:0] vsstatus,vsie,vstvec,vsscratch,vsepc,vscause,vstval,vsatp;
    logic [7:0] fcsr;
    logic [PMP_ENTRIES-1:0][7:0] pmpcfg;
    logic [PMP_ENTRIES-1:0][53:0] pmpaddr;
  } csr_state_t;
  function automatic logic [63:0] sext32(input logic [31:0] x);
    return {{32{x[31]}},x};
  endfunction
  function automatic logic [63:0] byte_merge(input logic [63:0] old_value,new_value,
                                            input logic [7:0] mask);
    logic [63:0] v;
    v=old_value;
    for(int i=0;i<8;i++) if(mask[i]) v[i*8+:8]=new_value[i*8+:8];
    return v;
  endfunction
endpackage
