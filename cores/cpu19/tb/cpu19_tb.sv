`timescale 1ns/1ps
module cpu19_environment #(parameter bit UVM_RUN=0)(
  input bit clk,input logic [15:0] service_i,output bit done,
  output cpu19_pkg::mask_t sent[16],delivered[16],
  output cpu19_pkg::msg_t [3:0] offered[16],returned[16]
);
  import cpu19_pkg::*;
  bit rst_n;
  logic idle;
  logic [15:0] fault;
  enable_t flow[16];
  mask_t inject[16],can_send[16],rejects[16],collect[16],arrived[16],sink[16],allow[16];
  header_t [3:0] bad[16];
  tap_t [4:0] taps[16];
  counts_t [4:0] level[16];
  int seed,mode,cycle,accepted,completed,invalid,errors,transfers,flits,bodies,bytes,serial,latest;
  int hits[4][5][4],simultaneous,stalls,max_held,peak,used[16][4],live_count;
  int bins_seen[16][16][8],latency[16384],sends[16],delivs[16];
  int per_hop[7],hop_count[7];
  int flight[16][4];
  int age[header_t],next_node[header_t][4];
  msg_t live[header_t];
  bit owned[16][5][4],locked[16][5][4],held[16][4],error_due[16][4];
  int source[16][5][4],index_q[16][5][4];
  header_t frame[16][5][4],expected_error[16][4];
  msg_t retained[16][4];
  logic [31:0] randstate;
  for(genvar t=0;t<16;t++) begin: endpoints
    assign sink[t]=allow[t] & {4{!UVM_RUN || service_i[t]}};
    assign sent[t]=inject[t]&can_send[t];
    assign delivered[t]=arrived[t]&sink[t];
  end
  cpu19_core dut(.epoch_i('0),.late_epoch_i('0),.late_src_i('0),.late_dir_i('0),
    .late_i('0),.late_release_i('0),.discarded_o(),.clk_i(clk),.rst_ni(rst_n),.enable_i(flow),
    .valid_i(inject),.ready_o(can_send),.message_i(offered),
    .reject_o(rejects),.reject_ready_i(collect),.rejected_o(bad),
    .valid_o(arrived),.ready_i(sink),.message_o(returned),
    .taps_o(taps),.level_o(level),.fault_o(fault),.idle_o(idle));
  function automatic int vc_for(int k);
    case(k)
      0,1,7:return 0;
      2:return 1;
      3,4:return 2;
      default:return 3;
    endcase
  endfunction
  function automatic int next_rand();
    randstate^=randstate<<13;randstate^=randstate>>17;randstate^=randstate<<5;
    return int'(randstate & 32'h7fffffff);
  endfunction
  function automatic int distance(int s,d);
    int x,y;
    x=s%4-d%4;y=s/4-d/4;
    return (x<0 ? -x : x)+(y<0 ? -y : y);
  endfunction
  function automatic msg_t packet(int s,d,k,w,id);
    msg_t m;
    m='0;
    m.hdr='{4'(s),5'(d),4'(k),2'(id>>1),id[0],16'd19,16'(id>>4),4'(id),16'(id>>2),2'(id),3'(w)};
    for(int j=0;j<4;j++) if(j<w) m.data[j]={8'(s),8'(d),8'(k),8'(j),32'(id^seed)};
    return m;
  endfunction
  task automatic link_check(int t,d);
    int b,x,y,f,expected,neighbor,c,v,count,occ;
    tap_t tap;
    flit_t beat;
    tap=taps[t][d];beat=tap.launch.item;c=int'(beat.vc);
    neighbor=t+(d==0 ? -1 : d==1 ? 1 : d==2 ? -4 : 4);
    for(int i=0;i<4;i++) begin
      if(locked[t][d][i]!=tap.lock[i]) $fatal(1,"N19_TAIL");
      if(d<4) begin
        count=int'(tap.credits[i]);
        occ=0;
        if(neighbor>=0 && neighbor<16 && !(d==0 && t%4==0) && !(d==1 && t%4==3))
          occ=int'(level[neighbor][d^1][i]);
        if(count+occ+int'(tap.returning[i])+int'(flight[t][d]==i)!=4 ||
           (tap.launch.valid && c==i && count==0)) $fatal(1,"N19_CREDIT t=%d d=%d c=%d",t,d,i);
        f=2*int'(tap.launch.valid && c==i)+int'(tap.refund[i]);
        if(occ>max_held) max_held=occ;
        if(neighbor>=0 && neighbor<16 && !(d==0 && t%4==0) && !(d==1 && t%4==3))
          hits[d][count][f]++;
        if(f==3) simultaneous++;
      end
    end
    if(d<4 && flow[t].advance[d]) flight[t][d]=-1;
    if(tap.launch.valid) begin
      b=int'(beat.hdr.dst);v=int'(tap.port);
      x=t%4;y=t/4;
      expected=x>b%4 ? 0 : x<b%4 ? 1 : y>b/4 ? 2 : y<b/4 ? 3 : 4;
      if(d!=expected || (v>=2 && v<4 && d<2) ||
         !live.exists(beat.hdr) || next_node[beat.hdr][beat.idx]!=t) $fatal(1,"N19_ROUTE");
      if(c!=vc_for(int'(beat.hdr.kind))) $fatal(1,"N19_CLASS");
      if(beat.data!=live[beat.hdr].data[beat.idx] || beat.first==owned[t][d][c] ||
         int'(beat.idx)!=index_q[t][d][c] || beat.last!=(int'(beat.idx)+1==int'(beat.hdr.words)) ||
         (owned[t][d][c] && (frame[t][d][c]!=beat.hdr || source[t][d][c]!=v)))
        $fatal(1,"N19_FRAME");
      frame[t][d][c]=beat.hdr;source[t][d][c]=v;
      owned[t][d][c]=!beat.last;locked[t][d][c]=!beat.last || tap.replace_lock[c];
      index_q[t][d][c]=beat.last ? 0 : index_q[t][d][c]+1;
      if(d<4) begin
        if(flight[t][d]!=-1) $fatal(1,"N19_PIPE");
        flight[t][d]=c;next_node[beat.hdr][beat.idx]=neighbor;
        transfers++;used[t][d]++;
      end else begin
        next_node[beat.hdr][beat.idx]=-1;
        flits++;
      end
    end
  endtask
  always @(posedge clk) if(rst_n) begin
    if(|fault || cycle>400000) $fatal(1,"N19_TIMEOUT fault=%h accepted=%0d live=%0d",fault,accepted,live_count);
    for(int t=0;t<16;t++) begin
      for(int d=0;d<5;d++) link_check(t,d);
      for(int c=0;c<4;c++) begin
        msg_t m;
        if(held[t][c] && (!arrived[t][c] || returned[t][c]!=retained[t][c])) $fatal(1,"N19_HELD");
        held[t][c]=arrived[t][c] && !sink[t][c];
        if(held[t][c]) begin retained[t][c]=returned[t][c];stalls++;end
        if(rejects[t][c]!=error_due[t][c] || (rejects[t][c] && bad[t][c]!=expected_error[t][c]))
          $fatal(1,"N19_REJECT");
        if(rejects[t][c] && collect[t][c]) begin errors++;error_due[t][c]=0;end
        if(sent[t][c]) begin
          m=offered[t][c];
          if(int'(m.hdr.src)!=t || int'(m.hdr.dst)>15 || m.hdr.kind>=8 ||
             int'(m.hdr.words)<1 || int'(m.hdr.words)>4 || vc_for(int'(m.hdr.kind))!=c ||
             (m.hdr.words==1 && (|m.data[3:1]))) begin
            invalid++;error_due[t][c]=1;expected_error[t][c]=m.hdr;
          end else begin
            if(live.exists(m.hdr)) $fatal(1,"N19_ALIAS");
            age[m.hdr]=cycle;live[m.hdr]=m;accepted++;live_count++;sends[t]++;
            bodies+=int'(m.hdr.words);bytes+=8*int'(m.hdr.words);
            for(int j=0;j<4;j++) next_node[m.hdr][j]=t;
          end
        end
        if(delivered[t][c]) begin
          int h,w,delay,s;
          m=returned[t][c];s=int'(m.hdr.src);w=int'(m.hdr.words);
          if(int'(m.hdr.dst)!=t || vc_for(int'(m.hdr.kind))!=c || !live.exists(m.hdr) ||
             live[m.hdr]!=m) $fatal(1,"N19_PAYLOAD");
          for(int j=0;j<w;j++) if(next_node[m.hdr][j]!=-1) $fatal(1,"N19_SHORT");
          h=distance(s,t);delay=cycle-age[m.hdr];
          if(delay<=0 || delay>=16384 || (mode==0 && !UVM_RUN && delay!=2*h+w+2))
            $fatal(1,"N19_LATENCY got=%0d h=%0d w=%0d",delay,h,w);
          per_hop[h]+=delay;hop_count[h]++;latency[delay]++;latest=cycle;
          bins_seen[s][t][m.hdr.kind[2:0]]++;delivs[s]++;completed++;live_count--;
          live.delete(m.hdr);age.delete(m.hdr);next_node.delete(m.hdr);
        end
      end
    end
    if(live_count>peak) peak=live_count;
    if(accepted-completed!=live.num() || live.num()!=live_count) $fatal(1,"N19_LEDGER");
  end
  task automatic tick();
    @(negedge clk);cycle++;
  endtask
  task automatic drain();
    int start;
    start=cycle;
    while(!idle || live_count!=0 || invalid!=errors) begin
      tick();
      if(cycle-start>16384) $fatal(1,"N19_DRAIN");
    end
    if(bodies!=flits || accepted!=completed) $fatal(1,"N19_LOSS");
  endtask
  task automatic issue(int t,c,msg_t m);
    inject[t][c]=1;offered[t][c]=m;
    #1;
    while(!can_send[t][c]) tick();
    tick();inject[t][c]=0;
  endtask
  task automatic routes();
    for(int s=0;s<16;s++) for(int d=0;d<16;d++) for(int k=0;k<8;k++) begin
      issue(s,vc_for(k),packet(s,d,k,1+(k%4),serial++));drain();
      if(bins_seen[s][d][k]!=1) $fatal(1,"N19_PAIR");
    end
    for(int h=0;h<7;h++) begin
      if(hop_count[h]==0) $fatal(1,"N19_DISTANCE");
      $display("N19_HOP h=%0d count=%0d cycles=%0d",h,hop_count[h],per_hop[h]);
    end
    $display("N19_ROUTES cells=2048 seed=%0d",seed);
  endtask
  task automatic rejects_and_wrap();
    for(int full=0;full<2;full++) for(int e=0;e<7;e++) begin
      msg_t bad_msg;
      int old;
      old=completed;
      if(full!=0) allow[5][0]=0;
      issue(5,0,packet(5,5,0,4,serial++));
      if(full!=0) begin
        issue(5,0,packet(5,5,0,4,serial++));
        repeat(10) tick();
        if(level[5][4][0]!=4 || !arrived[5][0]) $fatal(1,"N19_BACKPRESSURE");
      end else drain();
      bad_msg=packet(5,5,0,1,serial++);
      case(e)
        0: bad_msg.hdr.dst=16;
        1: bad_msg.hdr.kind=8;
        2: bad_msg.hdr.kind=4;
        3: bad_msg.hdr.src=3;
        4: bad_msg.hdr.words=0;
        5: bad_msg.hdr.words=5;
        6: bad_msg.data[3]=1;
      endcase
      collect[5][0]=0;issue(5,0,bad_msg);repeat(5) tick();
      if(!rejects[5][0] || can_send[5][0]) $fatal(1,"N19_ERROR_HOLD");
      collect[5][0]=1;tick();allow[5][0]=1;
      issue(5,0,packet(5,6,0,1,serial++));drain();
      if(completed-old!=2+full || invalid!=errors) $fatal(1,"N19_ERROR_ADJACENT");
      $display("N19_ERROR full=%0d type=%0d",full,e);
    end
    for(int wraps=1;wraps<=2;wraps++) for(int diff=0;diff<4;diff++) for(int delayed=0;delayed<2;delayed++) begin
      int base;
      msg_t m;
      base=completed;
      if(delayed!=0) allow[15][0]=0;
      for(int n=0;n<=wraps*16;n++) begin
        int s;
        s=(n==wraps*16 && diff[0]) ? 1 : 0;
        m=packet(s,n==0 ? 15 : 2,0,2,n);
        m.hdr.domain=(n==wraps*16 && diff[1]) ? 1 : 0;
        m.data={128'd0,64'h54321,64'h1000};
        issue(s,0,m);
        if(n==0 && delayed==0) drain();
      end
      while(completed<base+wraps*16) tick();
      if(delayed!=0 && (live_count!=1 || !arrived[15][0])) $fatal(1,"N19_REORDER");
      allow[15][0]=1;drain();
      if(completed!=base+wraps*16+1) $fatal(1,"N19_WRAP");
      $display("N19_WRAP wraps=%0d diff=%0d delayed=%0d count=%0d",wraps,diff,delayed,completed-base);
    end
  endtask
  task automatic load(int pattern,gap);
    int begin_at,base,links,startbytes,startflits,issued[16],earliest[16],k,d,c,id,p50,p95,p99,n,sum,high;
    bit remaining;
    int initial_use[16][4],busiest,active_links;
    for(int t=0;t<16;t++) for(int j=0;j<4;j++) initial_use[t][j]=used[t][j];

    id=serial;
    begin_at=cycle;base=accepted;links=transfers;startbytes=bytes;startflits=flits;
    for(int i=0;i<16384;i++) latency[i]=0;
    for(int s=0;s<16;s++) begin issued[s]=0;earliest[s]=cycle;end
    peak=0;
    do begin
      remaining=0;
      for(int s=0;s<16;s++) begin
        if(issued[s]<96 && cycle>=earliest[s] && inject[s]==0) begin
          k=(issued[s]+s)%8;c=vc_for(k);
          case(pattern)
            0:d=next_rand()%16;
            1:d=5;
            2:d=s%4*4+s/4;
            default:d=s/4*4+(s+1)%4;
          endcase
          offered[s][c]=packet(s,d,k,k%4+1,serial++);inject[s][c]=1;
        end
        flow[s].advance=4'(next_rand()|next_rand());
        flow[s].refund=16'(next_rand()|next_rand());
        allow[s]=4'(next_rand()|next_rand());
        if(cycle%11==s%11) begin flow[s]='1;allow[s]='1;end
      end
      #1;
      for(int s=0;s<16;s++) if(|sent[s]) begin issued[s]++;earliest[s]=cycle+gap;end
      tick();
      for(int s=0;s<16;s++) begin
        if(earliest[s]==cycle+gap-1) inject[s]=0;
        if(issued[s]<96) remaining=1;
      end
    end while(remaining);
    for(int s=0;s<16;s++) begin flow[s]='1;allow[s]='1;end
    drain();
    n=completed-base;sum=0;p50=0;p95=0;p99=0;high=0;
    for(int j=1;j<16384;j++) begin
      sum+=latency[j];
      if(latency[j]>0) high=j;
      if(p50==0 && sum*100>=n*50) p50=j;
      if(p95==0 && sum*100>=n*95) p95=j;
      if(p99==0 && sum*100>=n*99) p99=j;
    end
    if(sum!=n || n!=1536 || serial-id!=n || live_count!=0) $fatal(1,"N19_ACCOUNT");
    for(int s=0;s<16;s++) if(sends[s]!=delivs[s]) $fatal(1,"N19_STARVE");
    busiest=0;active_links=0;
    for(int t=0;t<16;t++) for(int j=0;j<4;j++) begin
      int used_now;
      used_now=used[t][j]-initial_use[t][j];
      if(used_now>busiest) busiest=used_now;
      if(used_now!=0) active_links++;
    end
    $display("N19_LOAD pattern=%0d gap=%0d messages=%0d bytes=%0d flits=%0d hops=%0d cycles=%0d peak=%0d p50=%0d p95=%0d p99=%0d max=%0d links=%0d busiest=%0d",
      pattern,gap,n,bytes-startbytes,flits-startflits,transfers-links,cycle-begin_at,peak,p50,p95,p99,high,active_links,busiest);
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=19;
    if(!$value$plusargs("MODE=%d",mode)) mode=0;
    randstate=seed;
    for(int i=0;i<16;i++) begin
      flow[i]='1;inject[i]=0;offered[i]='0;allow[i]='1;collect[i]='1;
      for(int d=0;d<4;d++) flight[i][d]=-1;
    end
    repeat(4) tick();rst_n=1;tick();
    if(mode==0) routes();
    else if(mode==1) begin
      for(int p=0;p<4;p++) begin load(p,64);load(p,16);load(p,4);load(p,1);end
      for(int d=0;d<4;d++) for(int cr=0;cr<=4;cr++) for(int act=0;act<4;act++) begin
        if((cr==4 && act[0]) || (cr==0 && act[1])) continue;
        if(hits[d][cr][act]==0) $fatal(1,"N19_HOLE d=%d credits=%d act=%d",d,cr,act);
        $display("N19_CREDIT d=%0d credits=%0d action=%0d hits=%0d",d,cr,act,hits[d][cr][act]);
      end
      for(int t=0;t<16;t++) for(int d=0;d<4;d++) if(used[t][d]!=0)
        $display("N19_EDGE src=%0d dir=%0d flits=%0d",t,d,used[t][d]);
      if(simultaneous==0 || max_held!=4 || stalls==0) $fatal(1,"N19_PRESSURE");
    end else rejects_and_wrap();
    drain();repeat(3) tick();
    $display("N19_PASS mode=%0d seed=%0d accepted=%0d delivered=%0d errors=%0d flits=%0d hops=%0d simultaneous=%0d occupancy=%0d stalls=%0d cycles=%0d",
      mode,seed,accepted,completed,errors,flits,transfers,simultaneous,max_held,stalls,cycle);
    done=1;
  end
endmodule
module cpu19_tb;
  bit clk,done;
  always #5 clk=~clk;
  cpu19_environment env(.clk,.service_i('1),.done,.sent(),.delivered(),.offered(),.returned());
  initial begin wait(done);$finish;end
endmodule
