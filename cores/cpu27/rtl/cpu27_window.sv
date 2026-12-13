`timescale 1ns/1ps
// One quota bank of the two-hart backend. Committed values and ROB results
// are recovery copies. The reclamation ledger never relies on token order.
module cpu27_window import cpu27_pkg::*; #(
  parameter int N=256, P=N+8, parameter bit HART=0
)(
  input logic clk,rst_n,enable_i,grant_i,commit_i,
  input logic [15:0] epoch_i,input config_t cfg_i,
  input logic [3:0] count_i,input uop_t dispatch_i[8],
  output logic [3:0] accepted_o,output id_t rename_o[8],
  input control_t ctrl_i,input result_t wb_i[8],
  output logic [7:0] wb_accept_o,stale_o,
  output issue_t issue_o[8],output retire_t retire_o[8],
  output logic trap_o,output id_t trap_id_o,output stats_t stats_o,
  output logic [N-1:0] active_o,promote_o,live_o,ready_o,
  output logic [P-1:0] free_o,
  output logic [63:0] arch_o[32]
`ifdef CPU27_NEGATIVE
  ,input logic [2:0] mutant_i
`endif
);
  typedef struct packed {
    logic valid,issued,done,checked_ok,fault,partial,owns,active;
    id_t id;
    uop_t uop;
    id_t [2:0] dep;
    logic [2:0] local_src,seen;
    logic [2:0][63:0] value;
    logic [63:0] result;
  } entry_t;
  typedef struct packed {
    id_t owner;
    logic ready;
    logic [63:0] data;
  } physical_t;
  entry_t q[N],wake[N],d[N];
  physical_t prf[P],forwarded[P],next_prf[P];
  logic [63:0] next_arch[32];
  int unsigned head,used,next_head,next_used;
  logic [31:0] serial,next_serial;
  config_t config_q,cfg;
  logic [N-1:0] waiting,choice;
  int kept;
  logic recovery;
  logic [2:0] fault;
`ifdef CPU27_NEGATIVE
  assign fault=mutant_i;
`else
  assign fault=0;
`endif
  function automatic int offset(input int first,age,depth);
    return first+age>=depth ? first+age-depth : first+age;
  endfunction
  // Freeze the geometry and scheduling policy until the last entry drains.
  always_comb begin
    cfg=(used==0) ? cfg_i : config_q;
    if(cfg.depth<8 || int'(cfg.depth)>N) cfg.depth=10'(N);
    if(cfg.iq==0 || cfg.iq>cfg.depth) cfg.iq=cfg.depth;
    if(cfg.prfs==0 || int'(cfg.prfs)>P) cfg.prfs=10'(P);
  end

  // Select the oldest boundary by distance from the circular head. Replay
  // includes its root, branch preserves it. Complete surviving owners only.
  always_comb begin : selective_recover
    int slot,p,bank;
    logic [7:0] banks;
    banks=0;slot=0;p=0;bank=0;
    kept=(!rst_n || ctrl_i.irq) ? 0 : int'(used);
    recovery=!rst_n || ctrl_i.irq;
    for(int a=0;a<N;a++) if(a<int'(used)) begin
      slot=offset(int'(head),a,int'(cfg.depth));
      if(ctrl_i.branch && q[slot].uop.op==BEQ && q[slot].id==ctrl_i.branch_id) begin
        if(kept>a+1) kept=a+1;
        recovery=1;
      end
      if(ctrl_i.replay && q[slot].uop.op==LD && q[slot].id==ctrl_i.replay_id) begin
        if(kept>a) kept=a;
        recovery=1;
      end
    end
    for(int i=0;i<N;i++) begin
      wake[i]=q[i];
      live_o[i]=q[i].valid;
    end
    for(int a=0;a<N;a++) if(a>=kept && a<int'(used)) begin
      slot=offset(int'(head),a,int'(cfg.depth));
      wake[slot]='0;
    end
    for(int i=0;i<P;i++) forwarded[i]=prf[i];
    wb_accept_o=0;stale_o=0;
    for(int l=0;l<8;l++) if(wb_i[l].valid) begin
      slot=int'(wb_i[l].id.slot);
      if(slot>=N || !wake[slot].valid || !wake[slot].issued || wake[slot].done ||
         !same(wake[slot].id,wb_i[l].id,fault==4)) stale_o[l]=1;
      else begin
        p=int'(wake[slot].id.p);
        bank=p%8;
        if(!wake[slot].owns || !banks[bank]) begin
          wb_accept_o[l]=1;
          if(!wb_i[l].last && wake[slot].uop.op==VEC && !wb_i[l].fault)
            wake[slot].partial=1;
          else begin
            wake[slot].done=1;
            wake[slot].partial=0;
            wake[slot].result=wb_i[l].data;
            wake[slot].fault=wb_i[l].fault;
            if(wake[slot].owns) begin
              banks[bank]=1;
              forwarded[p].ready=!wb_i[l].fault;
              forwarded[p].data=wb_i[l].data;
            end
          end
        end
      end
    end
    waiting=0;ready_o=0;
    for(int i=0;i<N;i++) if(wake[i].valid) begin
      if((ctrl_i.validate && wake[i].id==ctrl_i.check_id) ||
         (ctrl_i.branch && wake[i].id==ctrl_i.branch_id && wake[i].uop.op==BEQ))
        wake[i].checked_ok=1;
      if(!wake[i].issued) begin
        waiting[i]=1;ready_o[i]=1;
        for(int s=0;s<3;s++) if(!wake[i].local_src[s]) begin
          p=int'(wake[i].dep[s].p);
          if(cfg.indexed) begin
            // Sticky PRF readiness with a write-through bypass.
            wake[i].seen[s]=forwarded[p].ready && forwarded[p].owner==wake[i].dep[s];
          end else begin
            for(int l=0;l<8;l++)
              if(wb_accept_o[l] && wb_i[l].last && !wb_i[l].fault && wb_i[l].id==wake[i].dep[s])
                wake[i].seen[s]=1;
          end
          if(wake[i].seen[s]) wake[i].value[s]=forwarded[p].data;
          ready_o[i]&=wake[i].seen[s];
        end
      end
    end
  end

  cpu27_promote #(.N(N)) promotions(
    .head_i(head),.limit_i(32'(cfg.iq)),.prefer_ready_i(cfg.prefer_ready),
    .waiting_i(waiting),.ready_i(ready_o),.active_o(choice));

  always_comb begin : issue_and_commit
    int slot,p,rd,limit,lanes,retired,idx,b,chosen;
    int map_slot[32],reads[8],extra[8];
    logic [P-1:0] consumers,mapped,checkpoints,replays,vectors,producers,held,protected_set;
    logic prefix_ok,capacity,collision,eligible,ignore_bypass;
    slot=0;p=0;rd=0;lanes=0;retired=0;idx=0;b=0;chosen=0;
    limit=int'(cfg.depth);
    prefix_ok=1;capacity=1;collision=0;eligible=0;ignore_bypass=0;
    consumers=0;mapped=0;checkpoints=0;replays=0;vectors=0;producers=0;held=0;
    stats_o='0;stats_o.used=10'(used);stats_o.head=9'(head);
    stats_o.locked=used!=0 && cfg_i!=config_q;
    stats_o.exhausted=(&serial);
    stats_o.waiting=10'($countones(waiting));
    stats_o.ready_count=10'($countones(ready_o));
    trap_o=0;trap_id_o='0;
    next_used=kept;next_head=head;next_serial=serial;
    for(int i=0;i<N;i++) d[i]=wake[i];
    for(int i=0;i<P;i++) next_prf[i]=forwarded[i];
    for(int i=0;i<32;i++) begin next_arch[i]=arch_o[i];map_slot[i]=-1;end
    for(int l=0;l<8;l++) begin
      issue_o[l]='0;retire_o[l]='0;rename_o[l]='0;reads[l]=0;extra[l]=0;
    end
    // Commit is an age prefix. A fault can follow a nonempty prefix.
    prefix_ok=commit_i && !recovery && rst_n;
    for(int l=0;l<8;l++) if(prefix_ok && l<kept) begin
      slot=offset(int'(head),l,limit);
      if(fault==3 && int'(head)+l>=limit) slot=int'(head);
      if(!d[slot].valid || !d[slot].done || !d[slot].checked_ok) prefix_ok=0;
      else if(d[slot].fault) begin
        trap_o=1;trap_id_o=d[slot].id;prefix_ok=0;
      end else begin
        retire_o[l]='{1'b1,d[slot].id,d[slot].uop.rd,d[slot].result};
        if(d[slot].uop.rd!=0) next_arch[d[slot].uop.rd]=d[slot].result;
        d[slot]='0;retired++;
      end
    end
    if(trap_o) begin
      for(int i=0;i<N;i++) d[i]='0;
      next_used=0;
    end else next_used=kept-retired;
    next_head=offset(int'(head),retired,limit);
    stats_o.killed=10'(int'(used)-retired-int'(next_used));
    active_o=(trap_o || !rst_n) ? '0 : (cfg.hierarchical ? choice : waiting);
    promote_o='0;
    // Two reads per bank. Select oldest first, reserving ports only after
    // all sources fit. Identical operands multicast from a single read.
    for(int a=0;a<N;a++) if(a<int'(next_used)) begin
      slot=offset(int'(next_head),a,limit);
      d[slot].active=active_o[slot];
      promote_o[slot]=active_o[slot] && !q[slot].active;
      eligible=grant_i && lanes<8 && active_o[slot] && ready_o[slot];
      if(eligible) begin
        collision=0;ignore_bypass=0;
        for(int k=0;k<8;k++) extra[k]=0;
        for(int s=0;s<3;s++) if(!d[slot].local_src[s]) begin
          p=int'(d[slot].dep[s].p);b=p%8;
          if(!prf[p].ready && promote_o[slot] && fault==1) ignore_bypass=1;
          if((s==0 || d[slot].dep[0]!=d[slot].dep[s]) &&
             (s<2 || d[slot].dep[1]!=d[slot].dep[s])) extra[b]++;
        end
        for(int k=0;k<8;k++) if(extra[k]+reads[k]>2) collision=1;
        if(collision && lanes!=0) stats_o.conflicts++;
        // Gather a third same-bank operand into the oldest waiting
        // entry. Its snapshot remains private through replay or issue.
        if(collision && lanes==0 && reads[int'(d[slot].dep[0].p)%8]<2 && !d[slot].local_src[0]) begin
          d[slot].local_src[0]=1;
          reads[int'(d[slot].dep[0].p)%8]++;
        end
        if(!collision && !ignore_bypass) begin
          issue_o[lanes]='{1'b1,d[slot].id,d[slot].uop,d[slot].value};
          d[slot].issued=1;d[slot].active=0;lanes++;
          for(int k=0;k<8;k++) reads[k]+=extra[k];
        end
      end
    end
    stats_o.active=10'($countones(active_o));stats_o.promoted=10'($countones(promote_o));
    // Reconstruct the speculative map and reference classes from live
    // owners, including the exact map visible at every recovery point.
    for(int a=0;a<N;a++) if(a<int'(next_used)) begin
      slot=offset(int'(next_head),a,limit);
      if(d[slot].uop.op==BEQ && !d[slot].checked_ok) stats_o.checkpoints++;
      if(d[slot].uop.op==LD) stats_o.loads++;
      if(d[slot].partial) stats_o.partial++;
      if(!d[slot].checked_ok) for(int k=1;k<32;k++) if(map_slot[k]>=0) begin
        idx=map_slot[k];
        if(d[idx].owns) begin
          if(d[slot].uop.op==BEQ) checkpoints[d[idx].id.p]=1;
          else replays[d[idx].id.p]=1;
        end
      end
      for(int s=0;s<3;s++) if(!d[slot].local_src[s]) begin
        p=int'(d[slot].dep[s].p);
        if(!d[slot].issued) consumers[p]=1;
        if(!d[slot].checked_ok && d[slot].uop.op==LD) replays[p]=1;
        if(d[slot].uop.op==VEC && !d[slot].done) vectors[p]=1;
      end
      rd=int'(d[slot].uop.rd);
      if(rd!=0) begin
        map_slot[rd]=slot;
        if(d[slot].owns) begin
          p=int'(d[slot].id.p);held[p]=1;
          if(!d[slot].done || !d[slot].checked_ok) producers[p]=1;
        end
      end
    end
    for(int k=1;k<32;k++) if(map_slot[k]>=0 && d[map_slot[k]].owns)
      mapped[d[map_slot[k]].id.p]=1;
    protected_set=consumers|mapped|replays|vectors|producers;
    if(fault!=2) protected_set|=checkpoints;
    if(!cfg.early) protected_set|=held;
    stats_o.consumer_refs=10'($countones(consumers));
    stats_o.map_refs=10'($countones(mapped));
    stats_o.branch_refs=10'($countones(checkpoints));
    stats_o.replay_refs=10'($countones(replays));
    stats_o.vector_refs=10'($countones(vectors));
    stats_o.producer_refs=10'($countones(producers));
    for(int i=0;i<N;i++) if(d[i].valid && d[i].owns && !protected_set[d[i].id.p]) begin
      d[i].owns=0;stats_o.released++;
    end
    free_o=~protected_set;
    for(int i=0;i<P;i++) if(i>=int'(cfg.prfs)) free_o[i]=0;
    stats_o.allocated=cfg.prfs-10'($countones(free_o));
    accepted_o=0;
    capacity=rst_n && enable_i && !recovery && !trap_o && !stats_o.locked;
    if(next_used==0 && used!=0) capacity=0;
    if(next_used==0) next_head=0;
    for(int l=0;l<8;l++) if(capacity && l<int'(count_i)) begin
      rd=int'(dispatch_i[l].rd);chosen=-1;
      for(int i=0;i<P;i++) if(free_o[i] && chosen<0) chosen=i;
      if(int'(next_used)>=limit || (rd!=0 && chosen<0) || (&next_serial)) capacity=0;
      else begin
        slot=offset(int'(next_head),int'(next_used),limit);
        d[slot]='0;d[slot].valid=1;d[slot].uop=dispatch_i[l];
        d[slot].checked_ok=!dispatch_i[l].hold_check;
        d[slot].id.hart=HART;d[slot].id.epoch=epoch_i;
        d[slot].id.slot=9'(slot);d[slot].id.seq=next_serial;
        next_serial++;
        for(int s=0;s<3;s++) begin
          idx=map_slot[dispatch_i[l].rs[s]];
          if(idx<0) begin
            d[slot].local_src[s]=1;
            d[slot].value[s]=next_arch[dispatch_i[l].rs[s]];
          end else if(!d[idx].owns) begin
            d[slot].local_src[s]=1;d[slot].value[s]=d[idx].result;
          end else begin
            d[slot].dep[s]=d[idx].id;
            d[slot].seen[s]=next_prf[d[idx].id.p].ready;
          end
        end
        if(rd!=0) begin
          free_o[chosen]=0;map_slot[rd]=slot;
          d[slot].owns=1;d[slot].id.p=9'(chosen);
          d[slot].id.gen=next_prf[chosen].owner.gen+1'b1;
          next_prf[chosen]='{d[slot].id,1'b0,64'b0};
        end
        rename_o[l]=d[slot].id;accepted_o++;next_used++;
      end
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      head<=0;used<=0;serial<=0;config_q<='0;
      for(int i=0;i<N;i++) q[i]<='0;
      for(int i=0;i<P;i++) prf[i]<='0;
      for(int i=0;i<32;i++) arch_o[i]<=0;
    end else begin
      head<=next_head;used<=next_used;serial<=next_serial;config_q<=cfg;
      for(int i=0;i<N;i++) q[i]<=d[i];
      for(int i=0;i<P;i++) prf[i]<=next_prf[i];
      for(int i=0;i<32;i++) arch_o[i]<=next_arch[i];
    end
  end
`ifndef SYNTHESIS
  always @(posedge clk) if(rst_n) begin
    assert(used<=N && int'(used)==$countones(live_o) && arch_o[0]==0);
    assert((promote_o & ~live_o)==0);
    for(int i=0;i<N;i++) if(q[i].valid && q[i].owns)
      assert(prf[q[i].id.p].owner==q[i].id);
  end
`endif
endmodule
