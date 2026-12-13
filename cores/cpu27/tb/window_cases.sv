`timescale 1ns/1ps
// Directed hardware races. All checks sample the public admission,
// promotion, completion, lifetime and architectural interfaces.
module window_cases #(parameter bit H=0);
  import cpu27_pkg::*;
  localparam int N=256,P=264;
  bit clk,rst_n,enable,grant,take;
  bit [15:0] epoch;
  config_t cfg;
  logic [3:0] count,accepted;
  uop_t u[8];
  id_t ids[8],tid;
  control_t ctl;
  result_t wb[8];
  logic [7:0] ack,stale;
  issue_t issue[8];
  retire_t ret[8];
  logic trap;
  stats_t stats;
  logic [N-1:0] active,promo,live,ready;
  logic [P-1:0] avail;
  logic [63:0] arch[32];
  int mutation,depth;
  cpu27_window #(.N(N),.HART(H)) dut(
    .clk,.rst_n,.enable_i(enable),.grant_i(grant),.commit_i(take),
    .epoch_i(epoch),.cfg_i(cfg),.count_i(count),.dispatch_i(u),
    .accepted_o(accepted),.rename_o(ids),.ctrl_i(ctl),.wb_i(wb),
    .wb_accept_o(ack),.stale_o(stale),.issue_o(issue),.retire_o(ret),
    .trap_o(trap),.trap_id_o(tid),.stats_o(stats),.active_o(active),
    .promote_o(promo),.live_o(live),.ready_o(ready),.free_o(avail),
    .arch_o(arch),.mutant_i(3'(mutation)));
  task automatic edge27();
    #1;clk=1;#1;clk=0;#1;
  endtask
  task automatic clear_ports();
    count=0;ctl='0;
    for(int l=0;l<8;l++) begin u[l]='0;wb[l]='0;end
  endtask
  task automatic fresh(int iq);
    clear_ports();grant=0;take=0;enable=1;epoch++;rst_n=0;
    cfg='{10'(depth),10'(iq),10'(depth+8),1,1,1,1};
    edge27();rst_n=1;
  endtask
  task automatic send(input int n);
    count=4'(n);#1;
    if(int'(accepted)!=n) $fatal(1,"admission %d %d",n,accepted);
    edge27();clear_ports();
  endtask
  task automatic wakeup();
    id_t root;
    fresh(1);
    u[0].rd=1;u[1].rs[0]=1;
    send(2);grant=1;#1;root=issue[0].id;edge27();
    wb[0]='{1,1,0,root,64'habc};#1;
    if(!ack[0] || !promo[1] || !issue[0].valid || issue[0].src[0]!=64'habc)
      $fatal(1,"MON_WAKE");
  endtask
  task automatic identity();
    id_t old_id;
    fresh(1);u[0].rd=1;send(1);grant=1;#1;old_id=issue[0].id;edge27();
    old_id.gen++;
    wb[0]='{1,1,0,old_id,64'h123};#1;
    if(!stale[0] || ack[0]) $fatal(1,"MON_GENERATION");
  endtask
  task automatic lifetime(int kind,int copies,int recover_now,int overwrite);
    id_t root,barrier;
    fresh(8);cfg.prefer_ready=0;
    u[0].rd=1;
    for(int c=1;c<=copies;c++) begin
      case(kind)
        0: begin u[c].op=BEQ;u[c].hold_check=1;end
        1: begin u[c].op=LD;u[c].hold_check=1;u[c].rs[0]=1;end
        2: u[c].rs[0]=1;
        3: begin u[c].op=VEC;u[c].rs[0]=1;end
        default: ;
      endcase
    end
    if(overwrite!=0) u[copies+1].rd=1;
    count=4'(copies+2);#1;root=ids[0];barrier=ids[1];
    edge27();clear_ports();grant=1;edge27();grant=0;
    if(kind!=4) wb[0]='{1,1,0,root,64'h55};
    #1;
    if(avail[root.p] || (kind==0 && stats.branch_refs!=1) ||
       (kind==1 && stats.replay_refs!=1) || (kind==2 && stats.consumer_refs!=1) ||
       (kind==3 && stats.vector_refs!=1) || (kind==4 && stats.producer_refs==0))
      $fatal(1,"MON_LIFETIME");
    edge27();clear_ports();grant=1;
    if(recover_now!=0) case(kind)
      0: begin ctl.branch=1;ctl.branch_id=barrier;end
      1: begin ctl.replay=1;ctl.replay_id=barrier;end
      default: ctl.irq=1;
    endcase
    #1;
    if(recover_now!=0 && kind<2 && avail[root.p]) $fatal(1,"recovered map");
    if(recover_now==0 && kind==2) begin
      for(int k=0;k<copies;k++) if(!issue[k].valid || issue[k].src[0]!=85) $fatal(1,"last read");
      if(avail[root.p]!=1'(overwrite)) $fatal(1,"last-use ledger");
    end
    if(recover_now==0 && kind==3 && avail[root.p]) $fatal(1,"vector owner");
    edge27();clear_ports();#1;
    if(recover_now!=0 && kind<2) begin
      grant=0;u[0].rs[0]=1;send(1);grant=1;#1;
      if(!issue[0].valid || issue[0].src[0]!=85) $fatal(1,"map restore");
    end
  endtask

  // Leave one live instruction four slots before the end of the ring,
  // advancing the head without assuming any implementation token order.
  task automatic position_head(input bit block_first);
    int todo;
    id_t t[8];
    fresh(8);todo=depth-4;
    while(todo>0) begin
      int chunk;
      chunk=todo>8 ? 8 : todo;
      if(todo<=8) u[chunk].rd=1;
      send(chunk+int'(todo<=8));
      if(todo>8) begin
        grant=1;#1;
        for(int k=0;k<8;k++) t[k]=issue[k].id;
        count=4;edge27();count=0;grant=0;take=1;
        for(int k=0;k<8;k++) wb[k]='{1,1,0,t[k],0};
        edge27();clear_ports();take=0;
        // The four residual entries form the start of the next group.
        todo-=8;
        while(todo>4) begin
          count=4;edge27();count=0;grant=1;#1;
          for(int k=0;k<8;k++) t[k]=issue[k].id;
          count=4;edge27();count=0;grant=0;take=1;
          for(int k=0;k<8;k++) wb[k]='{1,1,0,t[k],0};
          edge27();clear_ports();take=0;todo-=8;
        end
        u[0].rd=1;u[0].hold_check=block_first;send(1);
      end
      grant=1;#1;
      for(int k=0;k<4;k++) t[k]=issue[k].id;
      edge27();take=1;grant=0;
      for(int k=0;k<4;k++) wb[k]='{1,1,0,t[k],0};
      edge27();clear_ports();take=0;todo=0;
    end
    #1;if(int'(stats.head)!=depth-4 || stats.used!=1) $fatal(1,"ring positioning");
  endtask
  task automatic prefix_case(int stop,int unvalidated,int wrap);
    id_t names[8];
    int start;
    start=wrap!=0 ? depth-4 : 0;
    if(wrap!=0) begin
      // Hold all eight names at the boundary. The sentinel is already
      // issued, so use its returned identity from the admission ledger.
      position_head(unvalidated!=0 && stop==0);
      names[0]='{H,epoch,32'(start),9'(start),0,1};
      for(int l=1;l<8;l++) begin
        u[l-1].rd=5'(l+1);u[l-1].hold_check=unvalidated!=0 && l==stop;
      end
      count=7;#1;
      for(int l=1;l<8;l++) names[l]=ids[l-1];
    end else begin
      fresh(8);
      for(int l=0;l<8;l++) begin
        u[l].rd=5'(l+1);u[l].hold_check=unvalidated!=0 && l==stop;
      end
      count=8;#1;
      for(int l=0;l<8;l++) names[l]=ids[l];
    end
    edge27();clear_ports();grant=1;edge27();grant=0;take=1;
    for(int l=0;l<8;l++) wb[l]='{1,1,unvalidated==0 && l==stop,names[l],64'(l+1)};
    #1;
    if(ack!='1) $fatal(1,"writeback prefix %h",ack);
    for(int l=0;l<8;l++) if(ret[l].valid!=(l<stop) || (l<stop && ret[l].id!=names[l]))
      $fatal(1,"MON_AGE");
    if(trap!=(stop<8 && unvalidated==0) || (trap && trap_id_bad(names[stop],tid)))
      $fatal(1,"precise trap");
    edge27();clear_ports();#1;
    for(int k=0;k<8;k++) if(arch[k+1]!=(k<stop ? 64'(k+1) : 0)) $fatal(1,"committed snapshot");
    if(unvalidated!=0 && stop<8) begin
      ctl.validate=1;ctl.check_id=names[stop];#1;
      if(!ret[0].valid || ret[0].id!=names[stop]) $fatal(1,"validation wake");
    end
  endtask
  function automatic bit trap_id_bad(id_t wanted,seen);return wanted!=seen;endfunction

  task automatic races(int mask,int order,int location);
    id_t names[8];
    int br,ld,cut,target;
    br=order==0 ? 1 : 3;ld=4-br;target=2;
    fresh(location==0 ? 8 : 1);cfg.prefer_ready=0;
    u[br].op=BEQ;u[br].hold_check=1;
    u[ld].op=LD;u[ld].hold_check=1;
    u[0].rd=5;u[2].rs[0]=5;u[4].rs[1]=5;
    count=6;#1;
    for(int i=0;i<6;i++) names[i]=ids[i];
    edge27();clear_ports();grant=1;edge27();grant=0;
    // Bit 0 enables selection, bit 1 completion, then branch/replay/IRQ.
    grant=1'(mask);
    if(mask[1]) wb[0]='{1,1,0,names[0],64'hdead};
    ctl.branch=mask[2];ctl.branch_id=names[br];
    ctl.replay=mask[3];ctl.replay_id=names[ld];ctl.irq=mask[4];
    cut=6;
    if(mask[2]) cut=br+1;
    if(mask[3] && ld<cut) cut=ld;
    if(mask[4]) cut=0;
    #1;
    if(int'(stats.killed)!=6-cut || ack[0]!=(mask[1] && cut>0)) $fatal(1,"cut priority");
    for(int l=0;l<8;l++) if(issue[l].valid && int'(issue[l].id.seq)>=cut) $fatal(1,"squashed");
    if(target>=cut && (active[target] || promo[target] || ready[target])) $fatal(1,"resurrection");
    if(target<cut && mask[1] && !ready[target]) $fatal(1,"surviving dep");
    edge27();clear_ports();#1;
    if(int'(stats.used)!=cut) $fatal(1,"recovery population");
    for(int k=0;k<6;k++) if(live[k]!=(k<cut)) $fatal(1,"live range");
  endtask
  task automatic vector_cut(int source,int levels,int loc,int progress);
    id_t names[8];
    int root,vec,cut;
    fresh(8);root=levels;vec=loc==0 ? 0 : levels+1;
    for(int i=1;i<root;i++) begin u[i].op=BEQ;u[i].hold_check=1;end
    u[vec].op=VEC;u[vec].rd=3;
    u[root].op=source==0 ? BEQ : LD;u[root].hold_check=1;
    u[6].rs[0]=3;
    count=8;#1;for(int i=0;i<8;i++) names[i]=ids[i];
    edge27();clear_ports();grant=1;edge27();
    if(progress!=0) begin
      wb[0]='{1,0,0,names[vec],1};edge27();clear_ports();
      #1;if(stats.partial!=1) $fatal(1,"vstart");
    end
    ctl.branch=source==0;ctl.branch_id=names[root];
    ctl.replay=source!=0;ctl.replay_id=names[root];cut=root+int'(source==0);
    wb[0]='{1,1,0,names[vec],42};#1;
    if(ack[0]!=(vec<cut) || stale[0]!=(vec>=cut) || int'(stats.killed)!=8-cut)
      $fatal(1,"vector cut");
    edge27();clear_ports();#1;
    if(stats.partial!=0 || live[6]) $fatal(1,"vector survivor");
  endtask
  task automatic fill(int prefer,int pressure,int delay_cycles);
    id_t root;
    int serviced,expected;
    fresh(pressure==0 ? 8 : 2);cfg.prefer_ready=1'(prefer);
    for(int i=0;i<depth;i+=8) begin
      for(int k=0;k<8;k++) begin
        if(k+i==0) begin u[k].rd=1;u[k].op=LD;end
        else if((i+k)%2==1) u[k].rs[1]=1;
      end
      send(8);
    end
    count=1;#1;
    if(accepted!=0 || int'(stats.used)!=depth) $fatal(1,"quota");
    count=0;grant=1;#1;root=issue[0].id;
    serviced=0;
    for(int t=0;t<depth+delay_cycles+2;t++) begin
      if(t==delay_cycles) wb[0]='{1,1,0,root,5};
      #1;
      for(int k=0;k<8;k++) if(issue[k].valid) begin
        expected=int'(issue[k].id.seq);
        if(expected%2==1 && (t<delay_cycles || issue[k].src[1]!=5)) $fatal(1,"fanout");
        serviced++;
      end
      edge27();clear_ports();
      if(serviced==depth) break;
    end
    if(serviced!=depth) $fatal(1,"starvation");
  endtask
  task automatic reset_case(int fill_level,int phase,int toggle);
    id_t old_id;
    fresh(2);u[0].rd=1;u[1].rs[0]=1;
    send(fill_level==0 ? 2 : 8);
    grant=1;#1;old_id=issue[0].id;edge27();
    if(phase!=0) edge27();
    if(toggle!=0) begin
      cfg.early=0;cfg.indexed=0;cfg.hierarchical=0;count=1;#1;
      if(!stats.locked || accepted!=0) $fatal(1,"live config");
    end
    rst_n=0;wb[0]='{1,1,0,old_id,9};#1;
    if(ack!=0 || promo!=0 || accepted!=0) $fatal(1,"reset pulse");
    edge27();clear_ports();epoch++;rst_n=1;grant=0;
    u[0].rd=1;send(1);grant=1;edge27();
    wb[0]='{1,1,0,old_id,10};#1;
    if(!stale[0] || ack[0] || stats.locked || arch[1]!=0) $fatal(1,"epoch");
  endtask
  task automatic wraps();
    id_t first,t;
    fresh(1);cfg.prfs=1;take=1;
    for(int k=0;k<34;k++) begin
      u[0].rd=1;grant=1;send(1);#1;
      t=issue[0].id;
      if(k==0) first=t;
      if(int'(t.gen)!=(k+1)%16) $fatal(1,"generation progression");
      edge27();
      wb[0]='{1,1,0,t,64'(k)};
      if(k>0) wb[1]='{1,1,0,first,77};
      #1;if(!ack[0] || (k>0 && !stale[1])) $fatal(1,"delayed result");
      edge27();clear_ports();
    end
  endtask
  task automatic banks(int sources,int fan,int reverse);
    id_t tag[17];
    int served;
    fresh(8);
    // Allocate three versions on one bank, mixed with independent ports.
    for(int batch_id=0;batch_id<3;batch_id++) begin
      int width;
      width=batch_id<2 ? 8 : 1;
      for(int i=0;i<width;i++) u[i].rd=5'(8*batch_id+i+1);
      count=4'(width);#1;
      for(int i=0;i<width;i++) tag[8*batch_id+i]=ids[i];
      edge27();clear_ports();grant=1;#1;
      for(int i=0;i<width;i++) if(!issue[i].valid || issue[i].id!=tag[8*batch_id+i])
        $fatal(1,"issue port");
      edge27();grant=0;
    end
    for(int j=0;j<fan;j++) begin
      u[j].op=VEC;
      for(int i=0;i<sources;i++) u[j].rs[i]=5'(1+8*i);
    end
    send(fan);
    for(int i=0;i<3;i++) begin
      int p;
      p=reverse!=0 ? 2-i : i;
      wb[i]='{1,1,0,tag[p*8],64'(p+44)};
    end
    for(int i=0;i<3;i++) begin
      #1;
      if(ack!=(8'h1<<i) || stale!=0) $fatal(1,"bank replay");
      edge27();wb[i]='0;
    end
    grant=1;served=0;
    for(int t=0;t<20 && served<fan;t++) begin
      #1;
      for(int l=0;l<8;l++) if(issue[l].valid) begin
        if(int'(issue[l].id.seq)!=17+served) $fatal(1,"fanout age");
        for(int s=0;s<sources;s++) if(issue[l].src[s]!=64'(44+s)) $fatal(1,"mixed source");
        served++;
      end
      edge27();
    end
    if(served!=fan) $fatal(1,"bank gather deadlock");
  endtask
  initial begin
    if(!$value$plusargs("DEPTH=%d",depth)) depth=N;
    if(!$value$plusargs("MUT=%d",mutation)) mutation=0;
    wakeup();identity();lifetime(0,1,0,1);prefix_case(8,0,1);
    if(mutation!=0) $fatal(1,"MUTANT_SURVIVED");
    for(int m=0;m<32;m++) if($countones(m) inside {2,3})
      for(int order=0;order<2;order++) for(int where=0;where<2;where++) races(m,order,where);
    $display("CROSS races=80");
    for(int a=0;a<2;a++) for(int b=0;b<2;b++) for(int i=0;i<=8;i++) prefix_case(i,a,b);
    $display("CROSS prefixes=36");
    for(int a=0;a<2;a++) for(int b=0;b<2;b++) for(int t=1;t<=9;t+=8) fill(a,b,t);
    $display("CROSS service=8");
    for(int k=0;k<5;k++) for(int c=1;c<=2;c++) for(int a=0;a<2;a++) for(int b=0;b<2;b++) lifetime(k,c,a,b);
    $display("CROSS ownership=40");
    for(int a=0;a<2;a++) for(int b=1;b<=3;b++) for(int c=0;c<2;c++) for(int e=0;e<2;e++) vector_cut(a,b,c,e);
    $display("CROSS vector=24");
    wraps();
    if(depth>=32) begin
      for(int i=1;i<=3;i++) for(int f=1;f<=8;f+=7) for(int r=0;r<2;r++) banks(i,f,r);
      $display("CROSS banks=12");
    end
    for(int a=0;a<2;a++) for(int b=0;b<2;b++) for(int c=0;c<2;c++) reset_case(a,b,c);
    $display("CROSS resets=8");
    $display("CASES_PASS hart=%0d depth=%0d",H,depth);
    $finish;
  end
endmodule
