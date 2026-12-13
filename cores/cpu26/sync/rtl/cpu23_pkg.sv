`timescale 1ns/1ps
package cpu23_pkg;
  typedef struct packed {
    logic [63:0] va,vsatp,hgatp;
    logic [23:0] did;
    logic [19:0] pid,pscid;
    logic pv,supervisor,store,execute,sum,mxr,host_mxr;
  } translation_t;
  typedef struct packed {
    logic [63:0] pa,htval,htinst;
    logic [5:0] cause;
    logic [1:0] level;
    logic hit;
  } outcome_t;
  typedef struct packed {
    logic [23:0] did;
    logic [19:0] pid;
    logic pv,write;
    logic [7:0] strobe; // zero selects the default full-word write
    logic [15:0] tag;
    logic [63:0] iova,data;
  } dma_t;
  typedef struct packed {
    dma_t owner;
    logic [11:0] cause;
    logic [63:0] data,pa;
  } completion_t;
endpackage
