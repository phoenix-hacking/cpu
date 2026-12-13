`timescale 1ns/1ps
// Observe an arbitrary bank across one transition. No reachability assumption
// on its starting state. Only commands allowed by the actual guard can enter.
module cpu21_guard_formal import cpu21_pkg::*; (
  input logic clk,rst_n,closed,
  input logic [3:0] watch,
  input op_t request,input logic [3:0] target,input logic [11:0] row,
  output logic transition_bad,window_bad,witness
);
  cmd_t cmd;
  bank_t banks[NB],prior;
  logic [1:0] ref_ready,maintenance;
  logic acted,precharged,accessed,mode,reset,locked;
  logic [3:0] tracked;
  logic [11:0] expected;
  logic [8:0] acts;
  logic [5:0] writes;
  logic [3:0] pre;
  logic [2:0] reads;
  logic [11:0] refresh;
  cpu21_timing_guard guard(.clk,.rst_n,.closed_i(closed),.cmd_i(cmd),
    .bank_o(banks),.refresh_ready_o(ref_ready),.maintenance_o(maintenance));
  always_comb begin
    cmd='0; cmd.rank=target[3]; cmd.bank=target[2:0]; cmd.row=row;
    case(request)
      ACT: if(banks[target].can_act) cmd.op=ACT;
      PRE: if(banks[target].can_pre) cmd.op=PRE;
      WRITE: if(banks[target].can_write && banks[target].row==row) cmd.op=WRITE;
      READ: if(banks[target].can_read && banks[target].row==row) cmd.op=READ;
      REF: if(ref_ready[target[3]]) cmd.op=REF;
      default: cmd.op=NOP;
    endcase
  end
  always_ff @(posedge clk) begin
    tracked<=watch; prior<=banks[watch]; expected<=row; mode<=closed; reset<=!rst_n;
    acted<=cmd.op==ACT && target==watch;
    precharged<=cmd.op==PRE && target==watch;
    accessed<=(cmd.op==WRITE || cmd.op==READ) && target==watch;
    if(!rst_n) begin
      acts<=0; writes<=0; pre<=0; reads<=0; refresh<=0; locked<=0;
    end else begin
      // A second independent history watches bank zero for the bounded
      // recovery checks. Other banks may consume arbitrary legal cycles.
      acts<={acts[7:0],cmd.op==ACT && target==0};
      pre<={pre[2:0],cmd.op==PRE && target==0};
      writes<={writes[4:0],cmd.op==WRITE && target==0};
      reads<={reads[1:0],cmd.op==READ && target==0};
      refresh<={refresh[10:0],cmd.op==REF && !target[3]};
      if(cmd.op==WRITE && target==0) locked<=1;
    end
  end
  always_comb begin
    bank_t next;
    next=banks[tracked];
    if(reset) transition_bad=next.opened || next.closing || !next.can_act;
    else transition_bad=
      next.opened!=(acted || (prior.opened && !precharged)) ||
      next.closing!=(!precharged && (prior.closing || (accessed && mode))) ||
      next.row!=(acted ? expected : prior.row) ||
      (acted && (next.can_pre || next.can_write || next.can_read)) ||
      (precharged && (next.can_act || ref_ready[tracked[3]])) ||
      (accessed && next.can_pre) ||
      (next.opened && (next.can_act || ref_ready[tracked[3]])) ||
      ((!next.opened || next.closing) && (next.can_read || next.can_write));
    window_bad=(banks[0].can_pre && (|acts[7:0] || |reads[1:0] || |writes[4:0])) ||
               (banks[0].can_act && (|pre[2:0] || |refresh[10:0])) ||
               ((banks[0].can_read || banks[0].can_write) && |acts[2:0]) ||
               (ref_ready[0] && (|pre[2:0] || |refresh[10:0]));
    witness=locked && cmd.op==PRE && target==0;
  end
endmodule
