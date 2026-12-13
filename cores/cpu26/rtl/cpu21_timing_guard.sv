`timescale 1ns/1ps
module cpu21_timing_guard import cpu21_pkg::*; (
  input logic clk,rst_n,closed_i,
  input cmd_t cmd_i,
  output bank_t bank_o[NB],
  output logic [RANKS-1:0] refresh_ready_o,maintenance_o
);
  // Down counters encode the remaining *blocked* cycles, so an edge at
  // t + delay is eligible. Independent timers allow overlapping restrictions.
  logic [3:0] ras[NB],recover[NB],rp[NB],rcd[NB];
  logic [NB-1:0] opened,closing;
  logic [11:0] row[NB];
  logic [3:0] rfc[RANKS],rrd[RANKS],group_rrd[4],group_ccd[4];
  logic [FAW-2:0] window[RANKS];
  logic [7:0] elapsed[RANKS];
  logic [3:0] read_wait,write_wait,rank_wait[RANKS];
  logic [3:0] select_bank;
  logic [1:0] grp;
  logic act,cas,rd,wr;
  function automatic logic [3:0] dec(input logic [3:0] v);
    return v==0 ? 0 : v-1'b1;
  endfunction
  assign select_bank={cmd_i.rank,cmd_i.bank};
  assign grp={cmd_i.rank,cmd_i.bank[0]};
  assign act=cmd_i.op==ACT;
  assign rd=cmd_i.op==READ;
  assign wr=cmd_i.op==WRITE;
  assign cas=rd || wr;

  always_comb begin
    for(int r=0;r<RANKS;r++) begin
      maintenance_o[r]=elapsed[r]>=8'(REFI-LEAD);
      refresh_ready_o[r]=rfc[r]==0;
    end
    for(int b=0;b<NB;b++) begin
      int r,g;
      logic column;
      r=b/BANKS;
      g=2*r+b%2;
      if(opened[b] || rp[b]!=0) refresh_ready_o[r]=0;
      bank_o[b].opened=opened[b];
      bank_o[b].closing=closing[b];
      bank_o[b].row=row[b];
      bank_o[b].can_pre=opened[b] && ras[b]==0 && recover[b]==0;
      bank_o[b].can_act=!opened[b] && rp[b]==0 && rfc[r]==0 &&
                         rrd[r]==0 && group_rrd[g]==0 && $countones(window[r])<4;
      column=opened[b] && !closing[b] && rcd[b]==0 &&
             rank_wait[r]==0 && group_ccd[g]==0;
      bank_o[b].can_read=column && read_wait==0;
      bank_o[b].can_write=column && write_wait==0;
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      opened<='0; closing<='0; read_wait<=0; write_wait<=0;
      for(int b=0;b<NB;b++) begin
        ras[b]<=0; recover[b]<=0; rp[b]<=0; rcd[b]<=0; row[b]<=0;
      end
      for(int g=0;g<4;g++) begin group_rrd[g]<=0; group_ccd[g]<=0; end
      for(int r=0;r<RANKS;r++) begin
        rfc[r]<=0; rrd[r]<=0; window[r]<=0; elapsed[r]<=0; rank_wait[r]<=0;
      end
    end else begin
      read_wait<=cas ? (rd ? 4'(CCD_S-1) : 4'(WTR-1)) : dec(read_wait);
      write_wait<=cas ? (wr ? 4'(CCD_S-1) : 4'(RTW-1)) : dec(write_wait);
      for(int b=0;b<NB;b++) begin
        logic sel;
        sel=select_bank==4'(b);
        ras[b]<=sel && act ? 4'(RAS-1) : dec(ras[b]);
        rcd[b]<=sel && act ? 4'(RCD-1) : dec(rcd[b]);
        rp[b]<=sel && cmd_i.op==PRE ? 4'(RP-1) : dec(rp[b]);
        recover[b]<=sel && cas ? (rd ? 4'(RTP-1) : 4'(WR-1)) : dec(recover[b]);
        if(sel && act) begin opened[b]<=1; row[b]<=cmd_i.row; end
        if(sel && cas && closed_i) closing[b]<=1;
        if(sel && cmd_i.op==PRE) begin opened[b]<=0; closing[b]<=0; end
      end
      for(int g=0;g<4;g++) begin
        group_rrd[g]<=act && grp==2'(g) ? 4'(RRD_L-1) : dec(group_rrd[g]);
        group_ccd[g]<=cas && grp==2'(g) ? 4'(CCD_L-1) : dec(group_ccd[g]);
      end
      for(int r=0;r<RANKS;r++) begin
        logic sel,refresh;
        sel=cmd_i.rank==1'(r);
        refresh=cmd_i.op==REF && sel;
        rrd[r]<=act && sel ? 4'(RRD_S-1) : dec(rrd[r]);
        window[r]<={window[r][FAW-3:0],act && sel};
        rfc[r]<=refresh ? 4'(RFC-1) : dec(rfc[r]);
        elapsed[r]<=refresh ? '0 : elapsed[r]+1'b1;
        rank_wait[r]<=cas && !sel ? 4'(SWITCH-1) : dec(rank_wait[r]);
      end
    end
  end
endmodule
