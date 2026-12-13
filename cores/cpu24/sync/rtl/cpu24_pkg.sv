`timescale 1ns/1ps
package cpu24_pkg;
  typedef struct packed {
    logic [1:0] ctx;
    logic [15:0] generation,tag;
    logic [3:0] guest_file;
    logic [31:0] guest_epoch;
    logic [31:0] a,b,c;
    logic [7:0] m,n,k;
    logic [15:0] lda,ldb,ldc;
    logic [1:0] format_id;
  } command_t;
  typedef enum logic [2:0] {OK,BAD_DESCRIPTOR,PROTECTION,BUS_ERROR,ABORTED,RESET} status_t;
  typedef struct packed {
    logic [1:0] ctx;
    logic [15:0] generation,tag;
    logic [3:0] guest_file;
    logic [31:0] guest_epoch;
    status_t status;
    logic [8:0] visible;
    logic [31:0] fault_va;
  } completion_t;
  // A trusted device driver allocates one contiguous 16 KiB aperture per
  // context. Each bit independently authorizes one 4 KiB page.
  typedef struct packed {
    logic [1:0] ctx;
    logic [17:0] vpn;
    logic [9:0] ppn;
    logic [3:0] rd,wr;
  } mapping_t;
  typedef struct packed {
    logic [63:0] isa;
    logic [15:0] vlen;
    logic [7:0] elen,flen;
    logic [3:0] privileges;
    logic [3:0] vm_modes;
    logic [7:0] vector_profile;
  } profile_t;
  typedef struct packed {
    logic [6:0] hart;
    logic [5:0] tile;
    logic [1:0] node;
    logic compact_core;
    logic [2:0] lanes;
    profile_t profile;
  } capability_t;
  typedef struct packed {
    logic [31:0][63:0] x,f;
    logic [31:0][255:0] v;
    logic [63:0] pc,satp,sstatus,sepc,scause,stval,sscratch,stvec,sie;
    logic [63:0] vl,vtype,vstart;
    logic [7:0] fcsr;
    logic [2:0] vcsr;
    logic [1:0] privilege_level;
    logic [15:0] asid;
  } image_t;
  function automatic logic legal(command_t d);
    logic [63:0] a,b,c,ea,eb,ec;
    a=64'(d.a);b=64'(d.b);c=64'(d.c);
    ea=a+(64'(d.m)-1)*64'(d.lda)+64'(d.k);
    eb=b+(64'(d.k)-1)*64'(d.ldb)+64'(d.n);
    ec=c+(64'(d.m)-1)*64'(d.ldc)+4*64'(d.n);
    return d.format_id==0 && d.m inside {[1:16]} && d.n inside {[1:16]} &&
      d.k inside {[1:16]} && d.lda>=16'(d.k) && d.ldb>=16'(d.n) &&
      d.ldc>=4*16'(d.n) && d.ldc[1:0]==0 && d.c[1:0]==0 &&
      ea<=64'h100000000 && eb<=64'h100000000 && ec<=64'h100000000 &&
      (ec<=a || ea<=c) && (ec<=b || eb<=c);
  endfunction
endpackage
