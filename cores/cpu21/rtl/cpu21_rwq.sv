`timescale 1ns/1ps
module cpu21_rwq import cpu21_pkg::*; (
  input logic clk,rst_n,admit_i,
  input cfg_t cfg_i,
  input logic [15:0] epoch_i,
  input logic req_valid_i, input req_t req_i, output logic req_ready_o,
  output logic rsp_valid_o, output rsp_t rsp_o, input logic rsp_ready_i,
  output entry_t q_o[Q], output slots_t older_o[Q],
  output beat_t beat_o[Q], input slots_t issued_i[CH],
  input logic [63:0] rd_data_i[CH],
  output logic [3:0] occupied_o
);
  slots_t live,finished;
  logic [2:0] vacant,head,held;
  logic duplicate,held_valid;
  logic [23:0] addr[Q];
  loc_t loc[Q];
  // At most one outstanding beat per request. A reserved slot stores
  // the return data even if all upstream sinks stop indefinitely.
  for(genvar i=0;i<Q;i++) begin : fragment
    assign addr[i]=q_o[i].req.addr[23:0]+24'(q_o[i].cursor);
    cpu21_addr_map mapper(.addr_i(addr[i]),.two_i(cfg_i.two_channels),
                          .hash_i(cfg_i.hashed),.loc_o(loc[i]));
    always_comb begin
      logic [4:0] left,room;
      logic [127:0] shifted;
      logic [15:0] enables;
      left=q_o[i].req.len-q_o[i].cursor;
      room=5'd8-5'(loc[i].offset);
      shifted=q_o[i].req.data>>(8*q_o[i].cursor);
      enables=q_o[i].req.mask>>q_o[i].cursor;
      beat_o[i]='0;
      beat_o[i].active=q_o[i].valid && !q_o[i].done && !q_o[i].await_read;
      beat_o[i].loc=loc[i];
      beat_o[i].count=left<room ? left[3:0] : room[3:0];
      beat_o[i].cmd.key=q_o[i].req.key;
      beat_o[i].cmd.rank=loc[i].rank;
      beat_o[i].cmd.bank=loc[i].bank;
      beat_o[i].cmd.row=loc[i].row;
      beat_o[i].cmd.col=loc[i].col;
      beat_o[i].cmd.data=shifted[63:0]<<(8*loc[i].offset);
      beat_o[i].cmd.mask=(enables[7:0] & (8'((9'b1<<beat_o[i].count)-1'b1)))<<loc[i].offset;
      // Block every byte of a younger overlapping request until the
      // entire older range has reached memory or been sampled.
      for(int j=0;j<Q;j++) begin
        if(older_o[i][j] && q_o[j].valid && !q_o[j].done &&
           q_o[j].req.addr<q_o[i].req.addr+32'(q_o[i].req.len) &&
           q_o[i].req.addr<q_o[j].req.addr+32'(q_o[j].req.len))
          beat_o[i].active=0;
      end
    end
  end
  always_comb begin
    vacant=0; duplicate=0; head=0;
    for(int i=0;i<Q;i++) begin
      live[i]=q_o[i].valid;
      finished[i]=live[i] && q_o[i].done;
      if(!live[i] && (!cfg_i.half_queue || i<Q/2)) vacant=3'(i);
      if(live[i] && q_o[i].req.key==req_i.key) duplicate=1;
    end
    for(int i=0;i<Q;i++)
      if(finished[i] && !(|(older_o[i]&finished))) head=3'(i);
    occupied_o=4'($countones(live));
    req_ready_o=admit_i && !duplicate && !live[vacant];
    rsp_valid_o=rst_n && held_valid;
    rsp_o=q_o[held].rsp;
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      held_valid<=0; held<=0;
      for(int i=0;i<Q;i++) begin q_o[i]<='0; older_o[i]<='0; end
    end else begin
      if(!held_valid && (|finished)) begin held<=head; held_valid<=1; end
      if(held_valid && rsp_ready_i) held_valid<=0;
      for(int i=0;i<Q;i++) begin
        if(held_valid && rsp_ready_i) begin
          older_o[i][held]<=0;
          if(held==3'(i)) q_o[i].valid<=0;
        end
        if(req_valid_i && req_ready_o && vacant==3'(i)) begin
          q_o[i]<='0;
          q_o[i].valid<=1; q_o[i].req<=req_i;
          q_o[i].rsp.key<=req_i.key;
          q_o[i].rsp.error<=!legal(req_i,epoch_i);
          q_o[i].done<=!legal(req_i,epoch_i);
          older_o[i]<=live & ~(held_valid && rsp_ready_i ? (8'b1<<held) : '0);
        end else if(q_o[i].valid && !q_o[i].done) begin
          if(q_o[i].age!=8'hff) q_o[i].age<=q_o[i].age+1'b1;
          if(q_o[i].await_read || issued_i[0][i] || issued_i[1][i]) begin
            if(!q_o[i].req.write && !q_o[i].await_read) q_o[i].await_read<=1;
            else begin
              logic [4:0] next_byte;
              next_byte=q_o[i].cursor+5'(beat_o[i].count);
              q_o[i].cursor<=next_byte;
              q_o[i].done<=next_byte==q_o[i].req.len;
              if(q_o[i].await_read) begin
                logic [63:0] incoming;
                incoming=rd_data_i[loc[i].channel]>>(8*loc[i].offset);
                for(int k=0;k<8;k++)
                  if(k<int'(beat_o[i].count))
                    q_o[i].rsp.data[8*(int'(q_o[i].cursor)+k)+:8]<=incoming[8*k+:8];
                q_o[i].await_read<=0;
              end
            end
          end
        end
      end
    end
  end
endmodule
