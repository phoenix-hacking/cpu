`timescale 1ns/1ps
// Stable circular rank. Ready-first admits the oldest ready positions,
// then fills unused capacity in age order. No unsigned token comparison.
module cpu27_promote #(parameter int N=8)(
  input int unsigned head_i,limit_i,
  input logic prefer_ready_i,
  input logic [N-1:0] waiting_i,ready_i,
  output logic [N-1:0] active_o
);
  always_comb begin
    int used,slot;
    used=0;
    active_o='0;
    for(int pass=0;pass<2;pass++) begin
      for(int age=0;age<N;age++) begin
        slot=int'(head_i)+age;
        if(slot>=N) slot-=N;
        if(waiting_i[slot] && (pass!=0 || !prefer_ready_i || ready_i[slot]) &&
           !active_o[slot] && used<int'(limit_i)) begin
          active_o[slot]=1;
          used++;
        end
      end
    end
  end
endmodule
