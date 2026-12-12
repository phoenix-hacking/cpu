`timescale 1ns/1ps
package cpu08_pkg;
  // Shared execution boundary for the three distinct scheduling designs.
  localparam int FU_COUNT=5;
  localparam int FU_ALU0=0, FU_ALU1=1, FU_MDU=2, FU_FP=3, FU_SERIAL=4;
  typedef enum logic[2:0] {OP_ALU,OP_MDU,OP_FP,OP_CONTROL,OP_SERIAL} op_kind_t;
  typedef struct packed {
    logic[63:0] pc,predicted_pc;
    logic[31:0] raw,insn;
    logic[2:0] length;
    logic[1:0] privilege;
    op_kind_t kind;
    logic[2:0] source_used,source_fp;
    logic[2:0][4:0] source_reg;
    logic destination_valid,destination_fp;
    logic[4:0] destination;
    logic[2:0] frm;
    logic fp_dirty,serializing;
    logic fault,interrupt_taken;
    logic[63:0] cause,tval;
  } uop_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token;
    uop_t uop;
    logic[2:0][63:0] operand,source_token;
  } issue_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token,value,next_pc;
    logic[4:0] flags;
    logic fault,interrupt_taken,serial_flush;
    logic[63:0] cause,tval;
    logic mem_valid,mem_write;
    logic[63:0] mem_addr,mem_rdata,mem_wdata;
    logic[7:0] mem_mask;
  } result_t;
  typedef struct packed {
    logic valid;
    logic[63:0] token;
    uop_t uop;
    logic[2:0][63:0] source_token;
    logic[7:0] physical_destination,stale_destination;
  } allocation_t;
  typedef struct packed {
    logic[63:0] cycles,dispatched,issued,completed,retired;
    logic[63:0] out_of_order_completions,raw_waits,waw_stalls,queue_full_stalls;
    logic[63:0] result_conflicts,stale_results,recoveries,head_waits;
    logic[63:0] integer_allocations,fp_allocations,reclaimed;
    logic[15:0] occupancy,max_occupancy,free_integer,free_fp;
    logic[31:0] integer_busy,fp_busy;
  } backend_debug_t;

  function automatic result_t fault_result(input uop_t u,input logic[63:0] token);
    result_t r;
    logic unused_uop_metadata;
    unused_uop_metadata=^u;
    r='0;r.valid=1;r.token=token;r.fault=1;r.interrupt_taken=u.interrupt_taken;
    r.cause=u.cause;r.tval=u.tval;r.next_pc=u.pc;
    return r;
  endfunction
  function automatic cpu05_pkg::retire_t retirement(input uop_t u,input result_t r,input logic[63:0] order_id);
    cpu05_pkg::retire_t e;
    logic unused_pipeline_metadata;
    unused_pipeline_metadata=^{u,r};
    e='0;e.valid=1;e.order=order_id;e.pc=u.pc;e.insn=u.raw;e.length=u.length;
    e.privilege=u.privilege;e.next_pc=r.next_pc;e.rd=u.destination;e.fd=u.destination;
    e.trap=r.fault;e.interrupt_taken=r.interrupt_taken;e.cause=r.cause;e.tval=r.tval;
    if(!r.fault)begin
      e.rd_write=u.destination_valid&&!u.destination_fp&&u.destination!=0;
      e.fp_write=u.destination_valid&&u.destination_fp;
      e.rd_data=r.value;e.fd_data=r.value;e.fflags=r.flags;
      e.mem_valid=r.mem_valid;e.mem_write=r.mem_write;e.mem_addr=r.mem_addr;
      e.mem_rdata=r.mem_rdata;e.mem_wdata=r.mem_wdata;e.mem_mask=r.mem_mask;
    end
    return e;
  endfunction
endpackage
