`timescale 1ns/1ps
module cpu21_cmd_sched import cpu21_pkg::*; #(
  parameter bit CHANNEL=0
)(
  input logic clk,rst_n,
  input cfg_t cfg_i,
  input entry_t q_i[Q],
  input beat_t beat_i[Q],
  input slots_t older_i[Q],
  output cmd_t cmd_o,
  output slots_t issued_o,
  output logic urgent_o,drain_o,
  output logic [RANKS-1:0] maintenance_o
);
  bank_t banks[NB];
  logic [RANKS-1:0] refresh_ready;
  slots_t present,hits;
  logic [2:0] oldest;
  logic prefer_write;
  logic [2:0] batch;
  logic [3:0] writes,reads;
  logic [NB-1:0] row_wanted;
  logic enabled;
  assign enabled=!CHANNEL || cfg_i.two_channels;
  cpu21_timing_guard guard(.clk,.rst_n,.closed_i(cfg_i.closed_page),.cmd_i(cmd_o),
    .bank_o(banks),.refresh_ready_o(refresh_ready),.maintenance_o(maintenance_o));

  // A row with pending hits must not be precharged while waiting for
  // tRCD or data bus availability. An aged conflict may take ownership.
  always_comb begin
    oldest='0;
    present='0; row_wanted='0; hits='0; writes=0; reads=0;
    for(int i=0;i<Q;i++) begin
      logic [3:0] b;
      b={beat_i[i].loc.rank,beat_i[i].loc.bank};
      if(beat_i[i].active && beat_i[i].loc.channel==CHANNEL) begin
        present[i]=1;
        if(q_i[i].req.write) writes++; else reads++;
        if(banks[b].opened && banks[b].row==beat_i[i].loc.row) begin
          hits[i]=1;
          row_wanted[b]=1;
        end
      end
    end
    for(int i=0;i<Q;i++)
      if(present[i] && !(|(older_i[i] & present))) oldest=3'(i);
    urgent_o=cfg_i.bounded && (|present) && q_i[oldest].age>=8'(AGE);
    prefer_write=writes!=0 && (reads==0 ||
                 (batch<3'(BATCH) && (drain_o || writes>=3)));
  end

  // Policy picks only among legal commands. Once the age limit is
  // reached, even an idle cycle is preferable to restarting the conflict.
  always_comb begin
    logic selected;
    logic [2:0] winner;
    logic [2:0] best;
    selected=0; winner=0; best=0;
    cmd_o='0; issued_o='0;
    for(int r=0;r<RANKS;r++) begin
      if(maintenance_o[r] && refresh_ready[r] && !selected) begin
        cmd_o.op=REF; cmd_o.rank=1'(r); selected=1;
      end
    end
    // Maintenance precharges outrank all page policy work.
    for(int b=0;b<NB;b++) begin
      if(!selected && maintenance_o[b/BANKS] && banks[b].can_pre) begin
        cmd_o.op=PRE; cmd_o.rank=1'(b/BANKS); cmd_o.bank=3'(b); selected=1;
      end
    end
    for(int b=0;b<NB;b++) begin
      if(!selected && banks[b].closing && banks[b].can_pre) begin
        cmd_o.op=PRE; cmd_o.rank=1'(b/BANKS); cmd_o.bank=3'(b); selected=1;
      end
    end
    for(int i=0;i<Q;i++) begin
      logic [3:0] b;
      logic [2:0] score;
      op_t op;
      b={beat_i[i].loc.rank,beat_i[i].loc.bank};
      op=NOP;
      if(present[i] && !maintenance_o[beat_i[i].loc.rank] &&
         (!urgent_o || 3'(i)==oldest)) begin
        if(banks[b].can_act) op=ACT;
        else if(hits[i]) begin
          if(q_i[i].req.write && banks[b].can_write) op=WRITE;
          if(!q_i[i].req.write && banks[b].can_read) op=READ;
        end else if(banks[b].can_pre && (!row_wanted[b] || urgent_o)) op=PRE;
      end
      score={op==READ || op==WRITE,prefer_write==q_i[i].req.write,1'b1};
      if(!selected && op!=NOP && (score>best || (score==best && older_i[winner][i]))) begin
        best=score; winner=3'(i);
        cmd_o=beat_i[i].cmd;
        cmd_o.op=op;
      end
    end
    if(!enabled || !rst_n) cmd_o='0;
    if(cmd_o.op==READ || cmd_o.op==WRITE) issued_o[winner]=1;
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin batch<=0; drain_o<=0; end
    else if(cmd_o.op==READ || writes==0) begin batch<=0; drain_o<=0; end
    else if(cmd_o.op==WRITE) begin
      if(batch<3'(BATCH)) batch<=batch+1'b1;
      drain_o<=batch<3'(BATCH-1);
    end
  end
endmodule
