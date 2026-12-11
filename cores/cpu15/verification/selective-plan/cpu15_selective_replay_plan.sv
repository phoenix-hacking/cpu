`timescale 1ns/1ps
// Side-effect-free planning component. Does not alter live CPU15 state or
// handle the eventual reissue protocol; false means inclusive replay.
module cpu15_selective_replay_plan #(parameter int N=16)(
  input logic replay_i, root_value_mismatch_only_i, quiescent_i, competing_redirect_i,
  input logic [63:0] root_token_i,
  input logic [N-1:0] valid_i, head_i, pure_integer_i, unsafe_i,
  input logic [N-1:0][63:0] token_i,
  input logic [N-1:0][2:0] source_used_i,
  input logic [N-1:0][2:0][63:0] source_token_i,
  output logic selective_o,
  output logic [N-1:0] replay_mask_o, retain_mask_o
);
  logic [N-1:0] roots;
  logic [N-1:0][N-1:0] dependency;
  logic [N:0][N-1:0] scan;
  logic valid_window;
  logic [N-1:0][2:0] found;
  always_comb begin
    roots='0; dependency='0; scan='0;found='0;
    selective_o=0;replay_mask_o='0;retain_mask_o='0;
    valid_window=replay_i&&root_value_mismatch_only_i&&quiescent_i&&!competing_redirect_i&&root_token_i!=0;
    for(int entry=0;entry<N;entry++)begin
      if(head_i[entry]&&!valid_i[entry]) valid_window=0;
      if(valid_i[entry])begin
        if(token_i[entry]==root_token_i)roots[entry]=1;
        if(token_i[entry]==0||token_i[entry]<root_token_i||unsafe_i[entry])valid_window=0;
        if(token_i[entry]!=root_token_i&&!pure_integer_i[entry])valid_window=0;
        for(int x=entry+1;x<N;x++)
          if(valid_i[x]&&token_i[x]==token_i[entry])valid_window=0;
        for(int operand=0;operand<3;operand++)if(source_used_i[entry][operand])begin
          if(source_token_i[entry][operand]>=root_token_i)begin
            if(source_token_i[entry][operand]>=token_i[entry])valid_window=0;
            for(int x=0;x<N;x++)if(valid_i[x]&&source_token_i[entry][operand]==token_i[x])begin
              found[entry][operand]=1;dependency[entry][x]=1;
            end
            if(!found[entry][operand])valid_window=0;
          end
        end
      end
    end
    scan[0]=roots;
    // The owner graph is acyclic by token age; N expansions suffice even
    // when physical queue indices wrap or are not ordered by token age.
    for(int n=0;n<N;n++)begin
      scan[n+1]=scan[n];
      for(int entry=0;entry<N;entry++)
        if(|(dependency[entry]&scan[n]))scan[n+1][entry]=1;
    end
    selective_o=valid_window&&$onehot(roots)&&roots==head_i;
    replay_mask_o=selective_o?scan[N]:'0;
    retain_mask_o=selective_o?(valid_i&~scan[N]):'0;
  end
endmodule
