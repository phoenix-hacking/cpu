`timescale 1ns/1ps
// Passive, absolute-address byte and permission model. No implementation
// functions or private hierarchy. Only observed transfers advance state.
module cpu18_monitor(
  input logic clk,rst_n,hashed,input logic [15:0] epoch,
  input logic snoop,input logic [19:0] snoop_line,input logic [7:0] snoop_mask,
  input logic [7:0] valid,take,reply,accept,pending,active,retry,busy,
  input cpu18_pkg::req_t req[8],input cpu18_pkg::rsp_t rsp[8],
  input cpu18_pkg::event_t ev[8],input cpu18_pkg::review_t view[8],
  input cpu18_pkg::packet_t replay[8],input cpu18_pkg::pmu_t pmu,
  output int submitted,completed,rejected,stale,probes,acks,dirty,direct,cycles,max_age
);
  import cpu18_pkg::*;
  line_t truth[256],backing[256];
  mask_t readers[256];
  int writer[256],resident[32],llc[32];
  logic [7:0] last[8];
  bit inspect[8],await_data[8];
  mask_t queued,running,receipts,occupied;
  req_t inbox[8];
  rsp_t receipt[8];
  key_t live[8];
  mask_t sent[8],waiting[8];
  int source[8],victim[8],serial[8],issued[8],age[8];
  bit route[8];
  int publishes,invalidations,blocked;
  bit expect_snoop;

  function automatic int decode(int a);
    return hashed ? ((a%8) ^ (a/32)) : a%8;
  endfunction
  function automatic int slot(int a);
    return 4*decode(a)+(a/8)%4;
  endfunction
  function automatic mask_t bit_for(int t);
    return 8'(1<<t);
  endfunction
  task automatic check_meta(int s,meta_t m);
    int a;
    a=resident[s];
    if(m.valid!=(a>=0)) $fatal(1,"C18_DIRECTORY valid slot=%0d",s);
    if(a>=0) begin
      if(int'(m.line)!=a || m.copies!=readers[a]) $fatal(1,"C18_SHARERS slot=%0d",s);
      if(m.modified!=(writer[a]>=0) || (m.modified && (int'(m.owner)!=writer[a] ||
         m.copies!=bit_for(writer[a])))) $fatal(1,"C18_OWNER slot=%0d",s);
    end
  endtask
  task automatic check_publication(int h,review_t v);
    int a,s,r;
    a=int'(last[h]);s=slot(a);r=resident[s];
    check_meta(s,v.meta);
    if(v.backing!=backing[a] || v.llc_valid!=(llc[s]==a) ||
       (v.llc_valid && v.llc!=backing[a])) $fatal(1,"C18_CLEAN_DATA line=%h",a);
    for(int i=0;i<8;i++) begin
      if(v.l2[i].valid!=(r>=0 && readers[r][i])) $fatal(1,"C18_COPY_SET");
      if(v.l2[i].valid && (int'(v.l2[i].line)!=r || v.l2[i].data!=truth[r] ||
          v.l2[i].dirty!=(writer[r]==i))) $fatal(1,"C18_PRIVATE_BYTES");
    end
  endtask
  task automatic open_line(int h,event_t e);
    int t,a,s,r;
    mask_t want;
    bit get;
    req_t q;
    t=int'(e.work.key.src);q=inbox[t];a=int'(q.addr[11:4]);s=slot(a);r=resident[s];
    if(!queued[t] || occupied[h] || running[t] || receipts[t] || decode(a)!=h || e.work.req!=q ||
       e.work.key.home!=3'(h) || e.work.key.epoch!=epoch || e.work.key.line!=20'(a) ||
       e.work.key.tag!=q.tag || e.work.key.hart!=q.hart ||
       int'({e.work.key.generation,e.work.key.tid})!=serial[h]) $fatal(1,"C18_BIND");
    serial[h]++;
    live[h]=e.work.key; queued[t]=0;running[t]=1;occupied[h]=1;issued[t]=age[t];
    if(e.old_mem!=backing[a] || e.llc_hit!=(llc[s]==a)) $fatal(1,"C18_LOOKUP");
    check_meta(s,e.before_state);
    get=q.op inside {GETS,GETM};
    want=0;victim[h]=a;
    if(r>=0 && r!=a && get) begin want=readers[r];victim[h]=r; end
    else if(r==a) begin
      if(q.op==GETS && writer[a]>=0 && writer[a]!=t) want=readers[a];
      if(q.op==GETM) want=readers[a]&~bit_for(t);
      if(q.op inside {PUTS,PUTM}) want=readers[a]&bit_for(t);
      if(q.op==RECALL) want=readers[a];
    end
    waiting[h]=want;sent[h]=0;
    source[h]=writer[victim[h]];
    await_data[h]=source[h]>=0 && want[source[h]];
    route[h]=await_data[h] && q.direct && get && r==a;
    if(want!=e.work.probes || victim[h]!=int'(e.work.target) ||
       (get && r>=0 && r!=a)!=e.work.replace_line) $fatal(1,"C18_PROBE_SET");
    if(e.work.downgrade!=(q.op==GETS && r==a && await_data[h])) $fatal(1,"C18_DOWNGRADE");
    if(e.work.need_data!=await_data[h] || e.work.direct!=route[h] ||
       (await_data[h] && source[h]!=int'(e.work.source))) $fatal(1,"C18_DIRTY_SOURCE");
  endtask
  task automatic publish(int h,work_t w);
    int a,t,s,r;
    mask_t requester,targets;
    a=int'(w.key.line);t=int'(w.key.src);s=slot(a);r=resident[s];requester=bit_for(t);
    if(waiting[h]!=0 || await_data[h]) $fatal(1,"C18_EARLY_GRANT");
    if(!running[t] || receipts[t]) $fatal(1,"C18_DUPLICATE");
    // An eviction snoops the displaced line. A downgrade preserves
    // read permission. A writer also needs to invalidate its sibling.
    targets=(w.req.op==GETS && r==a) ? 0 : sent[h];
    if(w.req.op==GETM) targets|=requester;
    expect_snoop=|targets;
    if(expect_snoop && (snoop_line!=20'(victim[h]) || snoop_mask!=targets))
      $fatal(1,"C18_SNOOP_RECIPIENTS");
    if(w.req.op inside {GETS,GETM}) begin
      if(r>=0 && r!=a) begin
        backing[r]=truth[r];readers[r]=0;writer[r]=-1;
      end
      resident[s]=a;
      if(w.req.op==GETM) begin
        readers[a]=requester;writer[a]=t;llc[s]=a;
        for(int b=0;b<8;b++) if(w.req.bytes[b])
          truth[a][8*(b+8*int'(w.req.addr[3]))+:8]=w.req.data[8*b+:8];
      end else begin
        readers[a]|=requester;
        if(writer[a]!=t) begin writer[a]=-1;llc[s]=a;backing[a]=truth[a];end
      end
    end else if(r==a) begin
      case(w.req.op)
        PUTS,PUTM: begin
          if(writer[a]==t) begin writer[a]=-1;backing[a]=truth[a];llc[s]=a;end
          readers[a]&=~requester;
        end
        DROP_DATA: llc[s]=-1;
        RECALL: begin
          readers[a]=0;writer[a]=-1;backing[a]=truth[a];llc[s]=-1;resident[s]=-1;
        end
        default: $fatal(1,"C18_UNKNOWN");
      endcase
    end
    receipt[t].sc_success=0;receipt[t].key=w.key;receipt[t].retry=0;
    receipt[t].data=w.req.op inside {GETS,GETM} ? truth[a] : 128'b0;
    receipts[t]=1;running[t]=0;occupied[h]=0;inspect[h]=1;last[h]=8'(a);
    publishes++;
  endtask
  task automatic home_step(int h,event_t e);
    if(inspect[h]!=view[h].valid) $fatal(1,"C18_REVIEW");
    if(inspect[h]) check_publication(h,view[h]);
    inspect[h]=0;
    if(replay[h].valid) begin
      // The negative stream contains duplicates or foreign identities only.
      if(!e.discard || e.ack!=0 || e.got_data) $fatal(1,"C18_REPLAY_ACCEPTED");
      stale++;
    end else if(e.discard) $fatal(1,"C18_FALSE_STALE");
    if(e.start) open_line(h,e);
    if(e.busy) begin
      if(!occupied[h] || e.work.key!=live[h] || e.waiting!=waiting[h]) $fatal(1,"C18_LIFETIME");
      if((e.probe & (~waiting[h] | sent[h]))!=0 || (e.ack & ~(sent[h]&waiting[h]))!=0)
        $fatal(1,"C18_ACK_SOURCE");
      if(e.got_data) begin
        if(!await_data[h] || !sent[h][source[h]] || e.received!=truth[victim[h]] ||
           e.forward!=route[h]) $fatal(1,"C18_DIRTY_BYTES");
        await_data[h]=0;dirty++;direct+=int'(e.forward);
      end
      if(e.grant) publish(h,e.work);
      waiting[h]&=~e.ack;sent[h]|=e.probe;
      probes+=$countones(e.probe);acks+=$countones(e.ack);
      if(!e.work.downgrade) invalidations+=$countones(e.probe);
    end else if(e.grant || e.got_data || |e.probe || |e.ack) $fatal(1,"C18_ORPHAN");
  endtask
  always @(posedge clk) begin
    if(!rst_n) begin
      cycles=0;submitted=0;completed=0;rejected=0;stale=0;probes=0;acks=0;
      dirty=0;direct=0;max_age=0;publishes=0;invalidations=0;blocked=0;
      queued=0;running=0;receipts=0;occupied=0;
      for(int a=0;a<256;a++) begin truth[a]=0;backing[a]=0;writer[a]=-1;readers[a]=0;end
      for(int i=0;i<32;i++) begin resident[i]=-1;llc[i]=-1;end
      for(int i=0;i<8;i++) begin serial[i]=0;inspect[i]=0;issued[i]=0;age[i]=0;end
    end else begin
      if(pending!=queued || active!=running || reply!=receipts || busy!=occupied)
        $fatal(1,"C18_TERMINAL pending=%h/%h active=%h/%h reply=%h/%h",pending,queued,active,running,reply,receipts);
      if(pmu.grants!=publishes || pmu.probes!=probes || pmu.transfers!=dirty ||
         pmu.retries!=rejected || pmu.invalidations!=invalidations || pmu.blocked!=blocked)
        $fatal(1,"C18_COUNTERS");
      for(int i=0;i<8;i++) begin
        if(reply[i]) begin
          if(receipt[i]!=rsp[i]) $fatal(1,"C18_RESPONSE h=%0d got=%h want=%h",i,rsp[i],receipt[i]);
          if(accept[i]) begin
            receipts[i]=0;completed++;
            if(cycles-issued[i]>max_age) max_age=cycles-issued[i];
          end
        end
        if(retry[i]) begin
          if(!queued[i] || !inbox[i].try_only || running[i] || receipts[i]) $fatal(1,"C18_RETRY");
          receipt[i]='0;
          receipt[i].key='{epoch,16'd0,2'd0,3'(decode(int'(inbox[i].addr[11:4]))),3'(i),
                           inbox[i].addr[23:4],inbox[i].tag,inbox[i].hart};
          receipt[i].retry=1;receipts[i]=1;issued[i]=age[i];queued[i]=0;rejected++;
        end
      end
      expect_snoop=0;
      for(int h=0;h<8;h++) home_step(h,ev[h]);
      if(snoop!=expect_snoop) $fatal(1,"C18_SNOOP_VALID");
      blocked+=$countones(queued);
      for(int i=0;i<8;i++) begin
        if(valid[i] && take[i]) begin
          if(queued[i]) $fatal(1,"C18_QUEUE_OVERWRITE");
          inbox[i]=req[i];queued[i]=1;submitted++;age[i]=cycles;
        end
        if((queued[i] && cycles-age[i]>512) || ((running[i] || receipts[i]) && cycles-issued[i]>512))
          $fatal(1,"C18_PROGRESS tile=%0d cycle=%0d",i,cycles);
      end
      if(submitted-completed!=$countones(queued)+$countones(running)+$countones(receipts))
        $fatal(1,"C18_CONSERVATION");
      cycles++;
    end
  end
endmodule
