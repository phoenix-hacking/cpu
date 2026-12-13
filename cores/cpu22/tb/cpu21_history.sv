`timescale 1ns/1ps
package cpu21_history;
  import cpu21_pkg::*;
  typedef enum int {OK,STATE,TRCD,TRP,TRAS,TRTP,TWR,TRRD,TFAW,TCCD,
                    TRTW,TWTR,TSWITCH,TRFC,DEADLINE} fault_t;
  // This observer has no access to readiness, policy or the RTL counters.
  // Times are absolute command edges. Rejected commands do not enter history.
  class history;
    int opened[NB],a[NB],p[NB],rd[NB],wr[NB],ref_at[RANKS];
    int activates[RANKS][4],group_act[4],group_cas[4];
    int last_cas,last_read,last_write,last_rank;
    int count[6],switches,hits,uses[NB],max_refresh;
    function new();
      for(int b=0;b<NB;b++) begin
        opened[b]=-1; a[b]=-100; p[b]=-100; rd[b]=-100; wr[b]=-100;
      end
      for(int r=0;r<RANKS;r++) begin
        ref_at[r]=0;
        for(int k=0;k<4;k++) activates[r][k]=-100;
      end
      for(int g=0;g<4;g++) begin group_act[g]=-100; group_cas[g]=-100; end
      last_cas=-100; last_read=-100; last_write=-100; last_rank=-1;
    endfunction
    function fault_t observe(int t,cmd_t c);
      int r,b,g;
      r=int'(c.rank); b=8*r+int'(c.bank); g=2*r+int'(c.bank[0]);
      for(int k=0;k<RANKS;k++)
        if(t-ref_at[k]>REFI || (t-ref_at[k]==REFI && !(c.op==REF && k==r))) return DEADLINE;
      if(c.op!=NOP && ref_at[r]>0 && t-ref_at[r]<RFC) return TRFC;
      case(c.op)
        ACT: begin
          if(opened[b]>=0) return STATE;
          if(t-p[b]<RP) return TRP;
          if(t-activates[r][0]<RRD_S || t-group_act[g]<RRD_L) return TRRD;
          if(t-activates[r][3]<FAW) return TFAW;
          for(int k=3;k>0;k--) activates[r][k]=activates[r][k-1];
          activates[r][0]=t; group_act[g]=t;
          opened[b]=int'(c.row); a[b]=t; uses[b]=0;
        end
        PRE: begin
          if(opened[b]<0) return STATE;
          if(t-a[b]<RAS) return TRAS;
          if(t-rd[b]<RTP) return TRTP;
          if(t-wr[b]<WR) return TWR;
          p[b]=t; opened[b]=-1;
        end
        READ,WRITE: begin
          if(opened[b]!=int'(c.row)) return STATE;
          if(t-a[b]<RCD) return TRCD;
          if(t-last_cas<CCD_S || t-group_cas[g]<CCD_L) return TCCD;
          if(c.op==WRITE && t-last_read<RTW) return TRTW;
          if(c.op==READ && t-last_write<WTR) return TWTR;
          if(last_rank!=r && t-last_cas<SWITCH) return TSWITCH;
          if(uses[b]!=0) hits++;
          uses[b]++;
          if(last_cas>=0 && ((c.op==READ && last_write==last_cas) ||
                             (c.op==WRITE && last_read==last_cas))) switches++;
          if(c.op==READ) begin last_read=t; rd[b]=t; end
          else begin last_write=t; wr[b]=t; end
          group_cas[g]=t; last_rank=r; last_cas=t;
        end
        REF: begin
          for(int k=8*r;k<8*r+8;k++) begin
            if(opened[k]>=0) return STATE;
            if(t-p[k]<RP) return TRP;
          end
          if(t-ref_at[r]>max_refresh) max_refresh=t-ref_at[r];
          ref_at[r]=t;
        end
        NOP: ;
        default: return STATE;
      endcase
      count[c.op]++;
      return OK;
    endfunction
  endclass

  // Reconstruct the byte offset from the pins, independently of addr_map.
  function automatic int unsigned physical(int ch,cmd_t c,cfg_t cfg);
    int line_bit;
    line_bit=cfg.two_channels ? ch ^ (int'(cfg.hashed) & int'(c.row[0])) : int'(c.row[11]);
    return (int'(c.row[10:0])*8192 + int'(c.rank)*4096 +
            int'(c.bank)*512 + (int'(c.col)/2)*32 + line_bit*16 + int'(c.col[0])*8);
  endfunction
endpackage
