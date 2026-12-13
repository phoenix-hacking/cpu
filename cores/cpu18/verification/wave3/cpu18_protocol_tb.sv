`timescale 1ns/1ps
module cpu18_protocol_tb;
  import cpu18_pkg::*;
  bit clk,rst_n,hashed,small_mode,restart;
  always #5 clk=~clk;
  logic [15:0] clear,epoch,initial_epoch;
  logic can_restart,restarted,snoop;
  logic [19:0] snoop_line;
  mask_t valid,take,reply,accept,pending,active,retry,busy,exhausted,snoop_mask;
  req_t req[8];
  rsp_t rsp[8],received[8];
  flow_t flow[8];
  packet_t replay[8];
  event_t ev[8];
  review_t view[8];
  pmu_t pmu;
  int cycle,issued,finished,granted,transfers,acks,discarded,peak;
  int age[8],worst,latency[512],starts[8],nmiss;
  bit waiting[8];
  req_t offered[8];
  key_t identity[8];
  cpu18_core dut(.clk_i(clk),.rst_ni(rst_n),.hash_i(hashed),.epoch_i(initial_epoch),
    .restart_i(restart),.reduced_i(small_mode),.clear_i(clear),.restart_ready_o(can_restart),
    .restarted_o(restarted),.epoch_o(epoch),.valid_i(valid),.ready_o(take),.req_i(req),
    .valid_o(reply),.ready_i(accept),.rsp_o(rsp),.flow_i(flow),.replay_i(replay),
    .event_o(ev),.review_o(view),.pending_o(pending),.active_o(active),.retry_o(retry),
    .busy_o(busy),.exhausted_o(exhausted),.snoop_o(snoop),.snoop_line_o(snoop_line),
    .snoop_mask_o(snoop_mask),.pmu_o(pmu));
  always @(posedge clk) begin
    if(!rst_n) begin
      cycle=0;issued=0;finished=0;granted=0;transfers=0;acks=0;discarded=0;peak=0;worst=0;nmiss=0;
      for(int t=0;t<8;t++) begin waiting[t]=0;starts[t]=0;end
    end else begin
      cycle++;
      if(cycle>100000 || |retry || |exhausted) $fatal(1,"W18_LIMIT");
      if($countones(busy)>peak) peak=$countones(busy);
      if((restart && can_restart || restarted) && |take) $fatal(1,"W18_ADMISSION");
      if(restarted && (issued!=finished || |(reply|busy|active|pending))) $fatal(1,"W18_RESET_PENDING");
      for(int h=0;h<8;h++) begin
        if(ev[h].start) begin
          int t;
          t=int'(ev[h].work.key.src);
          if(!waiting[t] || ev[h].work.key.epoch!=epoch || ev[h].work.key.tag!=offered[t].tag ||
             ev[h].work.key.hart!=offered[t].hart || ev[h].work.key.line!=offered[t].addr[23:4] ||
             int'({ev[h].work.key.generation,ev[h].work.key.tid})!=starts[h]) $fatal(1,"W18_BIND");
          starts[h]++;identity[t]=ev[h].work.key;
          if(!ev[h].before_state.valid || ev[h].before_state.line!=ev[h].work.key.line ||
             !ev[h].before_state.copies[t]) nmiss++;
        end
        if(restarted) starts[h]=0;
        if(ev[h].grant) begin
          if(ev[h].waiting!=0 || ev[h].work.key!=identity[ev[h].work.key.src]) $fatal(1,"W18_GRANT");
          granted++;
        end
        if(ev[h].discard) discarded++;
        if(ev[h].got_data) transfers++;
        acks+=$countones(ev[h].ack);
        if(reply[h] && accept[h]) begin
          int delay;
          delay=cycle-age[h];
          if(!waiting[h] || rsp[h].key!=identity[h] || rsp[h].retry || delay>512)
            $fatal(1,"W18_RECEIPT");
          if(delay>worst) worst=delay;
          if(finished<512) latency[finished]=delay;
          received[h]=rsp[h];waiting[h]=0;finished++;
        end
        if(valid[h] && take[h]) begin
          if(waiting[h]) $fatal(1,"W18_EXTRA");
          age[h]=cycle;waiting[h]=1;offered[h]=req[h];issued++;
        end
        if(waiting[h] && cycle-age[h]>512) $fatal(1,"W18_PROGRESS");
      end
    end
  end
  task automatic tick(); @(negedge clk); endtask
  task automatic cold(int map,cap=0,start=18);
    rst_n=0;hashed=map[0];small_mode=cap[0];initial_epoch=16'(start);restart=0;
    valid=0;accept='1;clear=0;
    for(int i=0;i<8;i++) begin req[i]='0;replay[i]='0;flow[i]='1;end
    repeat(3) tick();rst_n=1;tick();
  endtask
  function automatic req_t op(int addr,int f,logic [63:0] data=0,int width=8);
    req_t q;
    q='0;q.addr=24'(addr);q.data=data;q.hart=0;
    q.bytes=width==8 ? 8'hff : ((addr%8)==0 ? 8'h0f : 8'hf0);
    q.op=f==-2 || f==2 ? GETS : GETM;
    q.atomic=f>=0;q.funct=5'(f);q.direct=addr[3];
    return q;
  endfunction
  task automatic send(int h,req_t q);
    int t;
    t=h/2;
    if(!take[t]) $fatal(1,"W18_NOT_READY");
    req[t]=q;req[t].hart=h[0];req[t].tag=8'(h);
    valid[t]=1;tick();valid[t]=0;
  endtask
  task automatic drain();
    do tick();while(finished!=issued);
    if(pmu.grants!=issued || issued!=granted || pmu.probes!=acks || pmu.transfers!=transfers)
      $fatal(1,"W18_COUNTS");
  endtask
  task automatic transact(int h,req_t q);
    send(h,q);drain();
  endtask
  task automatic check_read(int h,int addr,logic [63:0] data);
    transact(h,op(addr,-2));
    if(received[h/2].data[addr[3]*64+:64]!=data) $fatal(1,"W18_VALUE h=%0d addr=%h",h,addr);
  endtask

  task automatic resets();
    int cases;
    cases=0;
    for(int map=0;map<2;map++) for(int dirty=0;dirty<2;dirty++)
      for(int phase=0;phase<7;phase++) for(int late=0;late<3;late++) begin
        key_t expired;
        int before_ack,before_data;
        if(phase==3 && dirty==0) continue; // no dirty beat on a clean eviction
        cold(map);
        transact(0,op(0,dirty!=0 ? -1 : -2,64'hcafe));
        flow[0]='0;accept=0;
        send(2,op(8,-1,64'h5555));
        if(phase>0) tick();
        if(phase>1) begin
          flow[0].probe='1;
          flow[0].ack={8{phase!=2}};flow[0].data=phase!=3;
          repeat(3) tick();
        end
        if(phase>=5) begin flow[0]='1;tick();end
        if(phase==6) begin accept='1;tick();end
        case(phase)
          0:if(!pending[1]) $fatal(1,"W18_QUEUE");
          1:if(!busy[0] || acks!=0 || ev[0].waiting!=1) $fatal(1,"W18_PROBE");
          2:if(!busy[0] || acks!=0 || transfers!=dirty) $fatal(1,"W18_ACK");
          3:if(!busy[0] || acks!=1 || transfers!=0) $fatal(1,"W18_DATA");
          4:if(!busy[0] || acks!=1 || transfers!=dirty) $fatal(1,"W18_GRANT_HOLD");
          5:if(!reply[1]) $fatal(1,"W18_REPLY");
          6:if(finished!=2) $fatal(1,"W18_IDLE");
        endcase
        if(!can_restart) $fatal(1,"W18_NOT_ARMED");
        restart=1;valid[3]=1;tick();restart=0;
        if(phase<6) begin
          repeat(4) begin
            if(can_restart || restarted || |take || epoch!=18) $fatal(1,"W18_EARLY");
            tick();
          end
        end
        valid=0;accept='1;flow[0]='1;
        while(!restarted) tick();
        if(issued!=2 || finished!=2 || epoch!=19 || received[1].data!={64'h5555,dirty!=0 ? 64'hcafe : 64'b0})
          $fatal(1,"W18_LOST");
        expired=received[1].key;
        tick();
        // Restore the original owner and reuse the same source, slot and
        // serial. The epoch is the only remaining identity difference.
        transact(0,op(0,-1,64'h3210));
        if(received[0].data[127:64]!=64'h5555) $fatal(1,"W18_RETAIN");
        flow[0].ack=0;flow[0].data=0;
        send(2,op(8,-1,64'h6666));repeat(3) tick();
        if(ev[0].work.key.epoch==expired.epoch) $fatal(1,"W18_EPOCH");
        expired.epoch=19;
        if(ev[0].work.key!=expired) $fatal(1,"W18_REUSE");
        expired.epoch=18;
        before_ack=acks;before_data=transfers;
        if(late!=0) begin
          replay[0]='{1'b1,late==2,expired,3'd0,128'hdead};tick();replay[0]='0;
          if(discarded!=1 || acks!=before_ack || transfers!=before_data) $fatal(1,"W18_STALE");
        end
        flow[0]='1;drain();
        if(received[1].data!={64'h6666,64'h3210}) $fatal(1,"W18_CORRUPT");
        // A second reset must preserve a modified line but clear LR.
        transact(3,op(0,2));restart=1;tick();restart=0;
        while(!restarted) tick();
        tick();transact(3,op(0,3,64'hbad));
        if(received[1].sc_success || epoch!=20) $fatal(1,"W18_RESET_SC");
        check_read(14,0,64'h3210);check_read(15,8,64'h6666);
        $display("W18_RESET map=%0d dirty=%0d phase=%0d late=%0d accepted=%0d completed=%0d",map,dirty,phase,late,issued,finished);
        cases++;
      end
    cold(0,0,65534);
    restart=1;tick();restart=0;while(!restarted) tick();
    tick();restart=1;repeat(8) tick();
    if(epoch!=65535 || can_restart || restarted) $fatal(1,"W18_WRAP");
    $display("W18_RESET_PASS cases=%0d",cases);
  endtask

  // Independent bit-vector oracle. Signed comparisons bias the sign bit.
  function automatic logic [63:0] answer(logic [63:0] prior,operand,int offset,fn,n);
    logic [63:0] a,b,mask,sign,v;
    mask=n==4 ? 64'hffffffff : '1;
    sign=n==4 ? 64'h80000000 : 64'h8000000000000000;
    a=(prior>>(8*offset))&mask;b=(operand>>(8*offset))&mask;
    case(fn)
      0:v=a+b;
      1:v=b;
      4:v=a^b;
      8:v=a|b;
      12:v=a&b;
      16:v=(a^sign)<(b^sign) ? a : b;
      20:v=(a^sign)>(b^sign) ? a : b;
      24:v=a<b ? a : b;
      28:v=a>b ? a : b;
      default:v='0;
    endcase
    return (prior & ~(mask<<(8*offset))) | ((v&mask)<<(8*offset));
  endfunction

  task automatic atomics();
    int functions[9],cases;
    functions='{0,1,4,8,12,16,20,24,28};cases=0;
    for(int map=0;map<2;map++) begin
      cold(map);
      for(int h=0;h<16;h++) for(int j=0;j<9;j++) for(int pos=0;pos<3;pos++)
        for(int half=0;half<2;half++) for(int sign=0;sign<2;sign++) begin
          int base,offset,n;
          logic [63:0] a,b,v;
          base=16*(h*8+j)+8*half;offset=pos==1 ? 4 : 0;n=pos==2 ? 8 : 4;
          a=sign==0 ? 64'h8000000180000003 : 64'h7ffffffe7ffffffc;
          b=sign==0 ? 64'h7fffffff7fffffff : 64'h8001000280010002;
          v=answer(a,b,offset,functions[j],n);
          transact(h^2,op(base,-1,a));
          transact(h,op(base+offset,functions[j],b,n));
          if(received[h/2].data[64*half+:64]!=a) $fatal(1,"W18_OLD");
          check_read(h^1,base,v);
          cases++;
        end
      for(int p=1;p<=2;p++) for(int layout=0;layout<3;layout++)
        for(int action=0;action<5;action++) for(int sz=0;sz<3;sz++) begin
          int offset,width,prior_discard;
          bit expect_sc;
          offset=sz==1 ? 4 : 0;width=sz==2 ? 8 : 4;
          transact(0,op(0,-1,0));
          transact(0,op(offset,2,0,width));
          transact(p,op(8*layout,-1,1));
          if(action==1) begin clear=1;tick();clear=0;end
          if(action==2) transact(0,op(48,2));
          prior_discard=discarded;
          flow[0].grant=0;
          send(0,op(offset,3,64'hbb000000aa,width));
          repeat(2) tick();
          if(action>=3) begin
            key_t old;
            old=ev[0].work.key;old.generation--;
            replay[0]='{1'b1,action==4,old,3'd1,128'hbad};
            tick();replay[0]='0;
            if(discarded!=prior_discard+1) $fatal(1,"W18_SC_REPLAY");
          end
          flow[0].grant=1;drain();
          expect_sc=layout==2 && (action==0 || action>=3);
          if(received[0].sc_success!=expect_sc) $fatal(1,"W18_SC_RESULT");
          transact(0,op(offset,3,64'hdeaddead,width));
          if(received[0].sc_success) $fatal(1,"W18_SC_CONSUME");
          check_read(6,0,expect_sc ? (sz==0 ? 64'haa : sz==1 ? 64'hbb00000000 : 64'hbb000000aa) :
                                 (layout==0 ? 64'd1 : 64'd0));
          $display("W18_RES map=%0d peer=%0d layout=%0d action=%0d size=%0d success=%0d",map,p,layout,action,sz,expect_sc);
        end
      for(int j=0;j<3;j++) begin
        transact(0,op(0,2,0,4));
        transact(j==2 ? 1 : 0,op(j==1 ? 4 : 0,3,64'ha,j==0 ? 8 : 4));
        if(received[0].sc_success) $fatal(1,"W18_MISMATCH");
      end
      if(issued!=finished || acks!=pmu.probes) $fatal(1,"W18_ATOMIC_COUNT");
      $display("W18_ATOM map=%0d ops=%0d issued=%0d probes=%0d transfers=%0d stale=%0d",map,cases,issued,acks,transfers,discarded);
    end
    $display("W18_ATOM_PASS cases=%0d reservation=180 mismatch=6",cases);
  endtask
  // Fixed useful work. Restrict the issuers, never the return path.
  task automatic measure(int map,cap,width,kind);
    int position[8],locks,cycles,ordered,rank,p99,misses;
    logic [7:0] seen;
    cold(map,cap);
    locks=0;cycles=cycle;
    for(int round=0;round<32;round++) begin
      int winner;
      winner=-1;seen=0;
      for(int t=0;t<8;t++) begin
        int addr;
        case(kind)
          0:addr=16*(t+8*(round%4)+32*(t/2));
          1:addr=16*(8*(round%4));
          3:addr=4*t;
          default:addr=0;
        endcase
        position[t]=addr;
        req[t]=op(addr,kind==1 ? -2 : kind==4 ? 1 : 0,addr[2] ? 64'h100000000 : 64'd1,kind==3 ? 4 : 8);
        req[t].tag=8'(round);req[t].hart=round[0];
      end
      for(int i=0;i<8;i+=width) begin
        for(int k=0;k<width;k++) valid[(round+i+k)%8]=1;
        if((valid & take)!=valid) $fatal(1,"W18_NOT_ACCEPTED");
        tick();valid=0;drain();
      end
      for(int t=0;t<8;t++) begin
        logic [63:0] old;
        old=received[t].data[64*position[t][3]+:64];
        case(kind)
          0:if(old!=64'(round/4)) $fatal(1,"W18_PRIVATE");
          1:if(old!=0) $fatal(1,"W18_SHARED");
          2:begin
            if(old/8!=64'(round) || seen[old[2:0]]) $fatal(1,"W18_MIGRATE");
            seen[old[2:0]]=1;
          end
          3:if(old[32*position[t][2]+:32]!=round) $fatal(1,"W18_FALSE_SHARING");
          4:begin
            if(old>1 || (old==0 && winner!=-1)) $fatal(1,"W18_LOCK");
            if(old==0) winner=t;
          end
        endcase
      end
      if(kind==4) begin
        if(winner<0) $fatal(1,"W18_LOCK_STARVED");
        transact(2*winner,op(0,1,0));
        if(received[winner].data[63:0]!=1) $fatal(1,"W18_UNLOCK");
        locks++;
      end
    end
    cycles=cycle-cycles;
    misses=nmiss;rank=(finished*99+99)/100;
    ordered=0;p99=0;
    for(int n=1;n<=worst;n++) begin
      for(int j=0;j<finished;j++) if(latency[j]==n) ordered++;
      if(ordered>=rank && p99==0) p99=n;
    end
    if(issued!=256+locks || finished!=issued || ordered!=finished || p99==0 ||
       peak>width || (kind==0 && width==8 && map==0 && peak!=8)) $fatal(1,"W18_MEASUREMENT");
    $display("W18_MEASURE map=%0d slots=%0d window=%0d workload=%0d useful=%0d cycles=%0d requests=%0d misses=%0d probes=%0d dirty=%0d invalidations=%0d blocked=%0d peak=%0d p99=%0d worst=%0d",
      map,cap!=0 ? 16 : 32,width,kind,kind==4 ? locks : 256,cycles,issued,misses,acks,transfers,pmu.invalidations,pmu.blocked,peak,p99,worst);
  endtask
  initial begin
    resets();
    atomics();
    for(int map=0;map<2;map++) for(int cap=0;cap<2;cap++)
      for(int w=1;w<=8;w*=8) for(int k=0;k<5;k++) measure(map,cap,w,k);
    $display("W18_PROTOCOL_PASS experiments=40");
    $finish;
  end
endmodule
