`timescale 1ns/1ps
// Each hart arbitrates within its own lifetime-token order. Select the
// oldest live redirect before qualifying either durable write port.
module cpu17_redirect #(parameter int ENTRIES=8,PORTS=2)(
  input logic flush_i,retire_flush_i,input logic [63:0] retire_pc_i,
  input logic load_i,value_i,query_i,repair_i,
  input logic [63:0] load_token_i,load_pc_i,value_token_i,value_pc_i,query_token_i,
  input cpu11_pkg::live_t live_i[ENTRIES],
  input cpu08_pkg::result_t offer_i[PORTS],input logic [PORTS-1:0] provisional_i,
  output logic replay_o,from_value_o,output logic [63:0] replay_token_o,replay_pc_o,
  output logic redirect_o,inclusive_o,output logic [63:0] token_o,pc_o,
  output logic [PORTS-1:0] durable_o
);
  // An LSQ violation on a predicted head first goes through its tracker.
  always_comb begin
    replay_o=load_i && !(query_i && load_token_i==query_token_i);
    from_value_o=value_i && (!replay_o || value_token_i<load_token_i);
    replay_token_o=from_value_o ? value_token_i : load_token_i;
    replay_pc_o=from_value_o ? value_pc_i : load_pc_i;
    if(from_value_o) replay_o=1;
  end
  always_comb begin
    redirect_o=0;
    inclusive_o=0;
    token_o=0;
    pc_o=0;
    if(!flush_i) begin
      if(retire_flush_i) begin
        redirect_o=1;
        inclusive_o=1;
        pc_o=retire_pc_i;
      end else begin
        for(int j=0;j<ENTRIES;j++) if(live_i[j].valid && replay_o && !repair_i &&
            live_i[j].token==replay_token_o) begin
          redirect_o=1;
          inclusive_o=1;
          token_o=replay_token_o;
          pc_o=replay_pc_o;
        end
        for(int p=0;p<PORTS;p++) for(int j=0;j<ENTRIES;j++)
          if(provisional_i[p] && !offer_i[p].fault && live_i[j].valid &&
             live_i[j].token==offer_i[p].token && live_i[j].uop.kind==cpu08_pkg::OP_CONTROL &&
             live_i[j].uop.predicted_pc!=offer_i[p].next_pc &&
             (!redirect_o || offer_i[p].token<token_o)) begin
            redirect_o=1;
            inclusive_o=0;
            token_o=offer_i[p].token;
            pc_o=offer_i[p].next_pc;
          end
      end
    end
    for(int p=0;p<PORTS;p++) durable_o[p]=provisional_i[p] &&
      (!redirect_o || offer_i[p].token<token_o || (!inclusive_o && offer_i[p].token==token_o));
  end
endmodule
