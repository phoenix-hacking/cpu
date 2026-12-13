`timescale 1ns/1ps
package cpu27_pkg;
  // A decoded issue interface. The platform adapter supplies RV64 operations
  // and translates memory requests. All ports use the same core clock.
  typedef enum logic [3:0] {ADD,ADDI,SUB,XOR64,MUL,LD,BEQ,VEC,ILLEGAL} op_t;
  typedef struct packed {
    logic hart;
    logic [15:0] epoch;
    logic [31:0] seq;
    logic [8:0] slot,p;
    logic [3:0] gen;
  } id_t;
  typedef struct packed {
    op_t op;
    logic [4:0] rd;
    logic [2:0][4:0] rs;
    logic [63:0] imm;
    logic hold_check;
  } uop_t;
  typedef struct packed {
    logic valid,last,fault;
    id_t id;
    logic [63:0] data;
  } result_t;
  typedef struct packed {
    logic valid;
    id_t id;
    uop_t uop;
    logic [2:0][63:0] src;
  } issue_t;
  typedef struct packed {
    logic valid;
    id_t id;
    logic [4:0] rd;
    logic [63:0] data;
  } retire_t;
  typedef struct packed {
    logic branch,replay,irq,validate;
    id_t branch_id,replay_id,check_id;
  } control_t;
  typedef struct packed {
    logic [9:0] depth,iq,prfs;
    logic hierarchical,prefer_ready,indexed,early;
  } config_t;
  typedef struct packed {
    logic [9:0] used,active,ready_count,promoted,released,allocated,killed;
    logic [9:0] waiting,partial,checkpoints,loads,conflicts;
    logic [9:0] map_refs,consumer_refs,branch_refs,replay_refs,vector_refs,producer_refs;
    logic [8:0] head;
    logic locked,exhausted;
  } stats_t;
  function automatic logic same(input id_t a,b,input logic ignore_gen);
    id_t tmp;
    tmp=a;
    if(ignore_gen) tmp.gen=b.gen;
    return tmp==b;
  endfunction
  function automatic logic [63:0] execute(input issue_t x);
    case (x.uop.op)
      ADDI,LD:return x.src[0]+x.uop.imm;
      SUB:return x.src[0]-x.src[1];
      XOR64:return x.src[0]^x.src[1];
      MUL:return x.src[0]*x.src[1];
      BEQ:return 64'(x.src[0]==x.src[1]);
      VEC:return x.src[0]+x.src[1]+x.src[2];
      default:return x.src[0]+x.src[1];
    endcase
  endfunction
endpackage
