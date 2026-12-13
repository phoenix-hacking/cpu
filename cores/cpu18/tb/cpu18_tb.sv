`timescale 1ns/1ps
module cpu18_tb #(parameter bit USE_UVM=0);
  import cpu18_pkg::*;
  bit clk,rst_n,hashed,finished;
  always #5 clk=~clk;
  logic [15:0] epoch;
  mask_t valid,take,reply,accept,pending,active,retry,busy,exhausted;
  logic snoop;
  logic [19:0] snoop_line;
  mask_t snoop_mask;
  req_t req[8];
  rsp_t rsp[8];
  flow_t flow[8],channel[8];
  wire [7:0] service_permit;
  for(genvar j=0;j<8;j++) begin: flow_control
    always_comb begin
      channel[j]=flow[j];
      if(USE_UVM) channel[j].grant=service_permit[j];
    end
  end
  packet_t replay[8];
  event_t ev[8];
  review_t view[8];
  pmu_t pmu;
  int submitted,completed,rejected,stale,probes,acks,dirty,direct,cycles,max_age;
  int seed,agents,wave,tags,hits,peak,full,peak_queue,held;
  bit smoke;
  cpu18_core dut(.restart_i(1'b0),.reduced_i(1'b0),.clear_i(16'b0),
    .restart_ready_o(),.restarted_o(),.epoch_o(),.clk_i(clk),.rst_ni(rst_n),.hash_i(hashed),.epoch_i(epoch),
    .valid_i(valid),.ready_o(take),.req_i(req),.valid_o(reply),.ready_i(accept),.rsp_o(rsp),
    .flow_i(channel),.replay_i(replay),.event_o(ev),.review_o(view),.pending_o(pending),
    .active_o(active),.retry_o(retry),.busy_o(busy),.exhausted_o(exhausted),
    .snoop_o(snoop),.snoop_line_o(snoop_line),.snoop_mask_o(snoop_mask),.pmu_o(pmu));
  cpu18_monitor monitor(.*);
  always @(posedge clk) if(rst_n) begin
    if(|exhausted || cycles>500000) $fatal(1,"C18_TIMEOUT");
    if($countones(busy)>peak) peak=$countones(busy);
    if($countones(pending)>peak_queue) peak_queue=$countones(pending);
    if($countones(busy)==agents && $countones(pending)==agents) full++;
    if(|(reply & ~accept)) held++;
    for(int h=0;h<8;h++) if(ev[h].grant) begin
      if(snoop && snoop_line!=ev[h].work.target) $fatal(1,"C18_SNOOP_ADDR");
      if(ev[h].work.req.op==GETM && (!snoop || !snoop_mask[ev[h].work.key.src]))
        $fatal(1,"C18_SNOOP_WRITER");
    end
  end

  task automatic tick(); @(negedge clk); endtask
  task automatic boot(bit mode);
    rst_n=0;hashed=mode;epoch=16'(seed+int'(mode));valid=0;accept='1;
    tags=0;peak=0;peak_queue=0;full=0;held=0;hits=0;
    for(int i=0;i<8;i++) begin flow[i]='1;replay[i]='0;req[i]='0;end
    repeat(4) tick();
    rst_n=1;tick();
  endtask
  function automatic int home(int line);
    return (line%8) ^ (hashed ? line/32 : 0);
  endfunction
  function automatic int conflict(int a);
    return a ^ (hashed ? 33 : 32);
  endfunction
  function automatic mask_t byte_set(int i);
    if(i<8) return 8'(1<<i);
    if(i<12) return 8'(3<<(2*(i-8)));
    case(i)
      12:return 8'h0f;
      13:return 8'hf0;
      14:return 8'hff;
      15:return 8'h55;
      default:return 8'haa;
    endcase
  endfunction
  function automatic req_t request(int t,op_t op,int line,int half,mask_t bytes,
                                    bit route,attempt,int stamp);
    req_t q;
    q='0;q.op=op;q.addr={20'(line),half[0],3'b0};q.bytes=bytes;
    q.tag=8'(stamp);q.hart=stamp[0];q.direct=route;q.try_only=attempt;
    q.data=64'hb3c6_821d_f47e_95a0 ^ (64'(seed)*64'h10001) ^ (64'(stamp)*64'h102030405) ^ (64'(t)<<41);
    return q;
  endfunction
  task automatic send(int t,op_t op,int line,int half=0,mask_t bytes='1,
                      bit route=0,attempt=0,int stamp=-1,bit fixed_data=0,
                      logic [63:0] payload=0,int lane=0);
    if(t>=agents) $fatal(1,"C18_SCALE");
    while(pending[t]) tick();
    tags++;
    req[t]=request(t,op,line,half,bytes,route,attempt,stamp<0 ? tags : stamp);
    if(fixed_data) req[t].data=payload;
    req[t].addr[2:0]=3'(lane);
    valid[t]=1;
    tick();
    valid[t]=0;
  endtask
  task automatic drain();
    while(submitted!=completed || |busy || |pending || |reply || |active) tick();
    tick();
    if(probes!=acks || submitted!=completed) $fatal(1,"C18_DRAIN");
  endtask
  task automatic run_one(int t,op_t op,int a,int half=0,mask_t bytes='1,bit route=0);
    send(t,op,a,half,bytes,route);drain();
  endtask
  task automatic hit(int v,n);
    hits++;
    $display("C18_CELL v=%0d n=%0d",v,n);
  endtask
  task automatic summary();
    drain();
    if(dirty<direct || submitted!=completed || completed==0 || pmu.grants+rejected!=completed)
      $fatal(1,"C18_TOTAL");
    $display("C18_PASS seed=%0d agents=%0d hash=%0d wave=%0d cells=%0d accepted=%0d completed=%0d grants=%0d retry=%0d probes=%0d acks=%0d dirty=%0d direct=%0d discarded=%0d blocked=%0d cycles=%0d peak=%0d queued=%0d full=%0d held=%0d max_age=%0d",
      seed,agents,hashed,wave,hits,submitted,completed,pmu.grants,rejected,probes,acks,dirty,direct,
      stale,pmu.blocked,cycles,peak,peak_queue,full,held,max_age);
  endtask

  // Every aligned byte/half/word/doubleword mask and two sparse strobes
  // on each half. Force the initial state, then read, write and cross-read.
  task automatic ownership();
    for(int t=0;t<agents;t++) for(int r=0;r<2;r++) for(int d=0;d<2;d++)
      for(int half=0;half<2;half++) for(int b=0;b<17;b++) begin
        int a,peer,old;
        a=(t+r)%8;peer=(t+1)%agents;
        run_one(t,RECALL,a);
        if(d!=0) run_one(peer,GETM,a,1-half);
        old=dirty;
        run_one(t,GETS,a,half);
        if(dirty!=old+d) $fatal(1,"C18_INITIAL_STATE");
        run_one(t,GETM,a,half,byte_set(b));
        run_one(peer,GETS,a,half,'1,b[0]);
        if(dirty!=old+d+1) $fatal(1,"C18_CROSS_READ");
        hit(1,((((t*2+r)*2+d)*2+half)*17+b));
      end
  endtask
  task automatic forwarding();
    // Five partitions of (owner, requester, home). A current owner's
    // private hit has no forwarding route. Check that case separately.
    for(int k=0;k<8;k++) for(int b=0;b<16;b++) begin
      int a,t,old,prior_forward;
      bit remote;
      remote=k<6;
      a=k<2 ? 2 : k<4 ? 0 : k<6 ? 1 : k==6 ? 0 : 1;
      t=remote ? 1 : 0;
      send(0,GETM,a,b/8,'1,0,0,-1,1,0);drain();
      run_one(0,RECALL,a);
      send(0,GETM,a,b/8,byte_set(b%8),0,0,-1,1,64'ha5a5a5a5a5a5a5a5);drain();
      old=dirty;prior_forward=direct;
      run_one(t,GETS,a,b/8,'1,k[0]);
      if(dirty-old!=int'(remote) || direct-prior_forward!=int'(remote && k[0]))
        $fatal(1,"C18_ROUTE");
      run_one(0,GETM,a,b/8,byte_set(b%8));
      run_one(1,GETM,a,1-b/8,8'h55,!k[0]);
      run_one(2,GETS,a,b/8);
      hit(3,16*k+b);
    end
  endtask
  task automatic mapping();
    for(int a=0;a<256;a++) for(int half=0;half<2;half++) begin
      int t,b;
      t=a%agents;b=conflict(a);
      if(home(a)!=home(b) || a==b) $fatal(1,"C18_MAP_TEST");
      run_one(t,GETM,a,half);
      run_one((t+1)%agents,GETM,b,half);
      for(int b=0;b<8;b++) begin
        send((t+2)%agents,GETS,a,half,byte_set(b),0,0,-1,0,0,b);drain();
      end
      hit(10,(int'(hashed)*256+a)*2+half);
    end
  endtask
  task automatic identity_cross();
    for(int t=0;t<8;t++) for(int r=0;r<2;r++) for(int d=0;d<2;d++) for(int b=0;b<2;b++) begin
      int a;
      a=(t+r)%8;
      run_one(t,RECALL,a);
      if(d==1) run_one((t+1)%8,GETM,a);
      run_one(t,GETM,a,r,b==1 ? 8'hff : 8'h0f,d[0]);
    end
  endtask
  task automatic inject(int h,key_t id,int src,bit data);
    int old;
    old=stale;
    replay[h]='{1'b1,data,id,3'(src),128'hbad0_bad1_bad2_bad3};
    tick();replay[h]='0;
    if(stale!=old+1) $fatal(1,"C18_STALE_NOT_REJECTED");
  endtask
  task automatic compete();
    for(int n=2;n<=3;n++) for(int d=0;d<2;d++) for(int r=0;r<2;r++) begin
      int a,old,ack_base,transfer_base;
      a=3;run_one(0,GETM,a);
      old=rejected;ack_base=acks;transfer_base=dirty;
      flow[a].ack=0;flow[a].data=0;
      send(1,GETS,a,0,'1,d[0]);
      while(!busy[a]) tick();
      for(int i=0;i<n;i++) send((i+2)%agents,GETM,a,0,byte_set(i),1,r[0] && (i+2)%agents!=1);
      repeat(3) tick();
      if(r!=0) begin
        // For three agents the third contender can be the held reader.
        // Retry only when it has an available completion reservation.
        if(rejected-old!=n-int'(n==3 && agents==3)) $fatal(1,"C18_RETRY_COUNT");
        for(int i=0;i<n;i++) if((i+2)%agents!=1)
          send((i+2)%agents,GETM,a,0,byte_set(i),1);
      end
      if($countones(pending)!=n) $fatal(1,"C18_CONTENDERS");
      if(d==0) flow[a].data=1; else flow[a].ack='1;
      repeat(4) tick();
      if(!busy[a] || acks!=ack_base+d || dirty!=transfer_base+1-d) $fatal(1,"C18_SPLIT");
      flow[a]='1;drain();
      hit(2,(n-2)*4+2*d+r);
    end
  endtask

  task automatic eviction_race();
    for(int first=0;first<2;first++) for(int d=0;d<2;d++) for(int load=0;load<2;load++) begin
      int a,b;
      a=4;b=conflict(a);
      run_one(0,RECALL,a);run_one(0,d==1 ? GETM : GETS,a);
      if(load!=0) begin
        flow[5].grant=0;
        send(2,GETS,5);
        while(!busy[5]) tick();
      end
      flow[a].ack=0;flow[a].data=0;
      if(first==0) send(0,d==1 ? PUTM : PUTS,a); else send(1,GETM,a);
      while(!busy[a]) tick();
      if(first==0) send(1,GETM,a); else send(0,d==1 ? PUTM : PUTS,a);
      send(2,GETM,b,1);
      repeat(3) tick();
      if(!busy[a] || int'(busy[5])!=load || !pending[2] || !pending[first==0 ? 1 : 0] ||
         ev[a].waiting!=1 || ev[a].work.need_data!=d[0]) $fatal(1,"C18_EVICTION_RACE");
      flow[5]='1;flow[a]='1;drain();
      run_one(1,GETS,a);
      hit(4,first*4+2*d+load);
    end
  endtask

  task automatic delayed_ack();
    for(int late=0;late<2;late++) for(int dup=0;dup<2;dup++)
      for(int gen=0;gen<2;gen++) for(int withheld=0;withheld<2;withheld++) begin
        int a,old;
        key_t bad;
        a=6;run_one(0,RECALL,a);run_one(0,GETS,a);run_one(1,GETS,a);
        flow[a].ack=8'(1<<dup);
        flow[a].probe=withheld==0 ? 8'hff : 8'(1<<dup);
        flow[a].grant=late[0];old=acks;
        send(2,GETM,a);
        while(acks==old) tick();
        inject(a,ev[a].work.key,dup,0);
        bad=ev[a].work.key;
        if(gen!=0) bad.generation--; else bad.epoch--;
        inject(a,bad,1-dup,0);
        if(withheld!=0) begin
          inject(a,ev[a].work.key,1-dup,0);
          flow[a].probe='1;
        end
        if(late!=0) repeat(9) tick(); else repeat(2) tick();
        if(!busy[a] || acks!=old+1 || ev[a].waiting!=8'(1<<(1-dup))) $fatal(1,"C18_LAST_ACK");
        flow[a].ack='1;
        tick();
        if(late==0) begin
          repeat(5) tick();
          if(!busy[a] || ev[a].waiting!=0) $fatal(1,"C18_ACK_BEFORE_GRANT");
        end
        flow[a]='1;drain();
        hit(5,8*late+4*dup+2*gen+withheld);
      end
  endtask

  task automatic reuse_slot();
    for(int turns=1;turns<=2;turns++) for(int data=0;data<2;data++)
      for(int collision=0;collision<2;collision++) begin
        int a,b;
        key_t expired,current;
        a=2;b=collision!=0 ? conflict(a) : a+8;
        run_one(0,GETM,a);
        send(1,GETM,a,0,'1,1,0,77);
        while(!busy[a]) tick();
        expired=ev[a].work.key;
        drain();
        for(int j=0;j<4*turns-2;j++) run_one(2,GETM,b,j%2);
        run_one(0,GETM,a);
        flow[a].data=0;flow[a].ack=0;
        send(1,GETM,a,0,'1,1,0,77);
        while(!busy[a]) tick();
        current=ev[a].work.key;
        if(current.generation!=expired.generation+16'(turns)) $fatal(1,"C18_GENERATION");
        current.generation=expired.generation;
        if(current!=expired) $fatal(1,"C18_NOT_SAME_ID");
        repeat(2) tick();
        inject(a,expired,0,data[0]);
        repeat(3) tick();
        if(!busy[a] || ev[a].waiting!=1) $fatal(1,"C18_SLOT_REUSE");
        flow[a]='1;drain();
        hit(7,(turns-1)*4+2*data+collision);
      end
  endtask

  // All enabled homes need independent dirty returns while every endpoint
  // is holding both an active transaction and one queued demand.
  task automatic pressure();
    int prior_full,prior_dirty,prior_ack,prior_held;
    mask_t cohort;
    cohort=8'((1<<agents)-1);
    for(int k=0;k<3;k++) for(int same=0;same<2;same++) for(int halt=0;halt<2;halt++) begin
      for(int t=0;t<agents;t++) run_one(k==2 ? t : (t+1)%agents,GETM,t);
      prior_full=full;prior_dirty=dirty;prior_ack=acks;prior_held=held;
      for(int t=0;t<agents;t++) begin
        flow[t]='0;
        req[t]=request(t,k==0 ? GETS : k==1 ? GETM : PUTM,t,1,'1,t[0],0,tags++);
      end
      valid=cohort;tick();valid=0;tick();
      for(int t=0;t<agents;t++)
        req[t]=request(t,GETM,same!=0 ? t : (t+1)%agents+8,0,8'h5a,0,0,tags++);
      valid=cohort;tick();valid=0;
      repeat(3) tick();
      if(busy!=cohort || pending!=cohort || active!=cohort || full==prior_full)
        $fatal(1,"C18_NOT_FULL");
      accept=0;
      for(int h=0;h<agents;h++) begin
        flow[h].probe='1;
        flow[h].data=!halt[0];flow[h].ack={8{halt[0]}};
      end
      repeat(4) tick();
      if(dirty-prior_dirty!=agents*(1-halt) || acks-prior_ack!=agents*halt || busy!=cohort)
        $fatal(1,"C18_RESERVED_CHANNEL");
      for(int h=0;h<agents;h++) flow[h]='1;
      repeat(16) tick();
      if(reply!=cohort || pending!=cohort || busy!=0 || held==prior_held) $fatal(1,"C18_BUFFERED_RETURN");
      accept='1;drain();
      hit(6,k*4+same*2+halt);
    end
  endtask

  task automatic inclusion();
    for(int meta=0;meta<2;meta++) for(int d=0;d<2;d++) for(int stall=0;stall<2;stall++) begin
      int a,old;
      a=7;run_one(0,RECALL,a);
      run_one(0,d==1 ? GETM : GETS,a);
      if(d==0) run_one(1,GETS,a);
      old=probes;
      flow[a]=stall==1 ? '0 : '1;
      send(2,meta==1 ? RECALL : DROP_DATA,a);
      while(!busy[a]) tick();
      if(!ev[a].llc_hit || ev[a].before_state.modified!=d[0]) $fatal(1,"C18_NO_LLC_VICTIM");
      if(stall==1) begin
        repeat(6) tick();
        if(!busy[a] || probes!=old) $fatal(1,"C18_RECALL_HOLD");
      end
      flow[a]='1;drain();
      if(probes-old!=meta*(2-d)) $fatal(1,"C18_INCLUSION");
      // A data-only eviction must still find existing readers or a writer.
      old=probes;
      run_one(2,GETM,a,1);
      if(probes-old!=(1-meta)*(2-d)) $fatal(1,"C18_LOST_TRACKING");
      run_one(1,GETS,a);
      hit(11,4*meta+2*d+stall);
    end
  endtask

  task automatic controls();
    int t;
    t=agents-1;
    run_one(0,GETS,0);
    flow[0].ack=0;
    send(t,GETM,0);
    repeat(6) tick();
    flow[0]='1;drain();
    run_one(1,GETS,0);
    run_one(t,DROP_DATA,0);
    run_one(0,GETM,0,1);
    $display("C18_CONTROL_PASS agents=%0d seed=%0d completed=%0d",agents,seed,completed);
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=18;
    if(!$value$plusargs("AGENTS=%d",agents)) agents=8;
    if(!$value$plusargs("WAVE=%d",wave)) wave=2;
    smoke=$test$plusargs("CONTROL");
    if(!(agents inside {3,8}) || !(wave inside {1,2})) $fatal(1,"C18_MODE");
    boot(0);
    if(USE_UVM) begin
      identity_cross();drain();repeat(3) tick();finished=1;
      repeat(1000) tick();$fatal(1,"C18_UVM_TIMEOUT");
    end else begin
      if(smoke) controls();
      else begin
        ownership();forwarding();mapping();
        if(wave==2) begin
          compete();eviction_race();delayed_ack();reuse_slot();pressure();inclusion();
        end
        summary();
        boot(1);
        mapping();
        if(wave==2) begin compete();eviction_race();delayed_ack();reuse_slot();pressure();inclusion();end
        summary();
      end
      $finish;
    end
  end
endmodule
