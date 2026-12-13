`timescale 1ns/1ps
package cpu26_pkg;
  typedef enum logic [2:0] {LOAD,STORE,PROBE,EVICT,DMA_READ,DMA_WRITE,REPAIR,RESERVED} op_t;
  typedef enum logic [2:0] {OK,CORRECTED,POISON,LINK,CONTROL,REJECT,TEST_FAIL} status_t;
  typedef struct packed {
    logic [1:0] domain;
    logic [6:0] hart;
    logic [7:0] epoch,device;
    logic [15:0] ticket;
  } id_t;
  typedef struct packed {
    id_t id;
    op_t op;
    logic [1:0] addr;
    logic [7:0] mask;
    logic [63:0] data;
  } request_t;
  typedef struct packed {
    id_t id;
    status_t status;
    logic [1:0] retries;
    logic [63:0] data;
  } response_t;
  typedef struct packed {
    status_t status;
    logic [1:0] domain;
    logic [19:0] address;
    logic [7:0] device;
    logic [15:0] ticket;
  } report_t;
  typedef enum logic [2:0] {HALT,RESUME,REG_READ,REG_WRITE,MEM_READ,MEM_WRITE,MBIST,INJECT} debug_t;
  typedef struct packed {
    logic start,verified,auth,lock,test_enable;
    logic [1:0] principal,target;
    debug_t op;
    logic [1:0] addr;
    logic [63:0] data;
  } debug_req_t;
  typedef struct packed {
    logic arm,persistent;
    logic [3:0] index;
    logic [71:0] mask;
    logic [15:0] delay_cycles;
  } injection_t;
  function automatic logic [7:0] crc8(input request_t msg);
    logic [7:0] c;
    c=8'hff;
    for(int i=$bits(request_t)-1;i>=0;i--)
      c={c[6:0],1'b0} ^ ((c[7]^msg[i]) ? 8'h07 : 0);
    return c;
  endfunction
endpackage
