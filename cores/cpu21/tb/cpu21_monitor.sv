`timescale 1ns/1ps
module cpu21_monitor import cpu21_pkg::*; import cpu21_history::*; (
  input logic clk,rst_n,
  input cfg_t cfg,
  input logic accept,retire, input req_t req,input rsp_t rsp,
  input cmd_t cmd[CH], output logic [63:0] rd_data[CH],
  input logic restart_fire,restarted, input logic [15:0] epoch,
  input status_t status
);
  history hist[CH];
  // Two distinct stores. The reference applies bytes at request acceptance.
  // The device applies them only to addresses decoded from physical commands.
  bit [7:0] reference[int unsigned],device[int unsigned];
  req_t requests[Q];
  rsp_t expected[Q];
  int progress[Q],arrival[Q],ordinal[Q];
  bit live[Q],stopping;
  int now_cycle,accepted,completed,reordered,split,errors,parallel,max_live;
  int bytes_done,starts,drain_ticks,age_ticks,refreshes,latency[4096];
  int class_count[4],class_latency[4],class_bytes[4];
  int masks[3],beats,occupancy,expected_epoch;
  int start_time,start_bytes,start_beats,start_hits,start_turns,start_cmds,start_reqs;
  int mix_latency[4096],mix_class[4],mix_bytes[4],mix_cycles[4];
  bit in_mix;
  bit [63:0] harts;
  function automatic int lookup(key_t key);
    for(int i=0;i<Q;i++) if(live[i] && requests[i].key==key) return i;
    return -1;
  endfunction

  task automatic admit(req_t x);
    int s,base,n;
    bit invalid;
    s=-1;
    for(int i=0;i<Q;i++) if(!live[i]) s=i;
    if(s<0 || lookup(x.key)>=0 || stopping) $fatal(1,"C21_ACCEPT");
    live[s]=1; requests[s]=x; arrival[s]=now_cycle; ordinal[s]=accepted;
    progress[s]=0; accepted++; harts[x.key.hart]=1;
    expected[s]='0; expected[s].key=x.key;
    base=int'(x.addr)-32'h80000000; n=int'(x.len);
    invalid=x.key.epoch!=16'(expected_epoch) || n<1 || n>16 || base<0 || base>16777216-n;
    expected[s].error=invalid;
    if(invalid) begin errors++; return; end
    if(base%8+n>8) split++;
    for(int k=0;k<n;k++) begin
      if(x.write) begin
        if(x.mask[k]) reference[base+k]=x.data[8*k+:8];
      end else if(reference.exists(base+k)!=0)
        expected[s].data[8*k+:8]=reference[base+k];
    end
  endtask

  task automatic transfer(int c,cmd_t x,output logic [63:0] value);
    int s,base,at_byte,n,offset;
    req_t orig;
    logic [7:0] mask;
    s=lookup(x.key); value=0;
    if(s<0 || expected[s].error) $fatal(1,"C21_COMMAND_KEY");
    orig=requests[s]; base=physical(c,x,cfg);
    at_byte=int'(orig.addr[23:0])+progress[s]; offset=at_byte%8;
    if(base!=at_byte-offset || (x.op==WRITE)!=orig.write ||
       progress[s]>=int'(orig.len) || (cfg.two_channels && x.row[11]))
      $fatal(1,"C21_FRAGMENT");
    n=int'(orig.len)-progress[s];
    if(n>8-offset) n=8-offset;
    mask=0;
    for(int i=0;i<8;i++) begin
      int k;
      k=progress[s]+i-offset;
      if(i>=offset && i<offset+n) mask[i]=orig.mask[k];
      if(orig.write && mask[i]) begin
        if(x.data[8*i+:8]!==orig.data[8*k+:8]) $fatal(1,"C21_WRITE_DATA");
        device[base+i]=x.data[8*i+:8];
      end
      if(device.exists(base+i)!=0) value[8*i+:8]=device[base+i];
    end
    if(orig.write) begin
      if(x.mask!==mask) $fatal(1,"C21_MASK");
      masks[mask==0 ? 0 : mask==255 ? 2 : 1]++;
    end
    progress[s]+=n; beats++;
  endtask

  task automatic complete(rsp_t x);
    int s,age,bytes,kind;
    bit inversion;
    s=lookup(x.key);
    if(s<0) $fatal(1,"C21_RESPONSE_KEY");
    if(x!==expected[s]) $fatal(1,"C21_DATA key=%h actual=%h expected=%h",x.key,x,expected[s]);
    if(!x.error && progress[s]!=int'(requests[s].len)) $fatal(1,"C21_LOST_BEAT");
    inversion=0;
    for(int j=0;j<Q;j++) if(live[j] && ordinal[j]<ordinal[s]) inversion=1;
    if(inversion) reordered++;
    age=now_cycle-arrival[s];
    if(age>=4096) $fatal(1,"C21_LATENCY");
    latency[age]++;
    if(in_mix) mix_latency[age]++;
    bytes=0;
    if(!x.error) for(int k=0;k<int'(requests[s].len);k++)
      if(!requests[s].write || requests[s].mask[k]) bytes++;
    kind=int'(requests[s].key.domain);
    if(in_mix) begin
      mix_class[kind]++; mix_bytes[kind]+=bytes; mix_cycles[kind]+=age;
    end
    class_count[kind]++; class_latency[kind]+=age; class_bytes[kind]+=bytes;
    bytes_done+=bytes;
    live[s]=0; completed++;
  endtask

  always @(posedge clk) begin
    if(!rst_n) begin
      for(int c=0;c<CH;c++) hist[c]=new();
      for(int i=0;i<Q;i++) live[i]=0;
      reference.delete(); device.delete();
      now_cycle=0; accepted=0; completed=0; expected_epoch=0; stopping=0;
    end else begin
      int transfers;
      now_cycle++; transfers=0;
      if(restarted) begin
        if(!stopping || accepted!=completed) $fatal(1,"C21_RESTART");
        expected_epoch++; stopping=0;
      end
      if(epoch!=16'(expected_epoch)) $fatal(1,"C21_EPOCH");
      if(restart_fire) begin stopping=1; starts++; end
      if(accepted-completed!=int'(status.occupied)) $fatal(1,"C21_CONSERVATION");
      if(accepted-completed>max_live) max_live=accepted-completed;
      occupancy+=accepted-completed;
      if(|status.draining) drain_ticks++;
      if(|status.urgent) age_ticks++;
      for(int c=0;c<CH;c++) begin
        logic [63:0] value;
        fault_t fault;
        if(c==1 && !cfg.two_channels) begin
          if(cmd[c].op!=NOP) $fatal(1,"C21_DISABLED");
        end else begin
          fault=hist[c].observe(now_cycle,cmd[c]);
          if(fault!=OK) $fatal(1,"C21_TIMING_%s channel=%0d tick=%0d",fault.name(),c,now_cycle);
          if(cmd[c].op==REF) refreshes++;
          if(cmd[c].op==READ || cmd[c].op==WRITE) begin
            transfer(c,cmd[c],value);
            if(cmd[c].op==READ) rd_data[c]<=value;
            transfers++;
          end
        end
      end
      if(transfers==2) parallel++;
      if(retire) complete(rsp);
      if(accept) admit(req);
      for(int i=0;i<Q;i++) if(live[i] && now_cycle-arrival[i]>2048)
        $fatal(1,"C21_STARVATION");
    end
  end

  function automatic int percentile(int p,bit mixed=0);
    int sum;
    sum=0;
    for(int i=0;i<4096;i++) begin
      sum+=mixed ? mix_latency[i] : latency[i];
      if(100*sum>=(mixed ? completed-start_reqs : completed)*p) return i;
    end
    return -1;
  endfunction
  task automatic start_mix();
    in_mix=1; start_time=now_cycle; start_reqs=completed;
    start_bytes=bytes_done; start_beats=beats;
    for(int c=0;c<CH;c++) begin
      start_hits+=hist[c].hits; start_turns+=hist[c].switches;
      for(int k=1;k<=5;k++) start_cmds+=hist[c].count[k];
    end
  endtask
  task automatic end_mix();
    int commands,hits,turns;
    in_mix=0; commands=-start_cmds; hits=-start_hits; turns=-start_turns;
    for(int c=0;c<CH;c++) begin
      hits+=hist[c].hits; turns+=hist[c].switches;
      for(int k=1;k<=5;k++) commands+=hist[c].count[k];
    end
    for(int d=0;d<4;d++) begin
      if(mix_class[d]!=256 || mix_cycles[d]==0) $fatal(1,"C21_MIX_CLASS");
      $display("C21_TRAFFIC kind=%0d requests=%0d bytes=%0d latency=%0d",d,mix_class[d],mix_bytes[d],mix_cycles[d]);
    end
    if(completed-start_reqs!=1024 || completed!=accepted) $fatal(1,"C21_MIX");
    $display("C21_MIX cycles=%0d bytes=%0d beats=%0d hits=%0d turns=%0d commands=%0d p50=%0d p95=%0d p99=%0d",
      now_cycle-start_time,bytes_done-start_bytes,beats-start_beats,hits,turns,commands,
      percentile(50,1),percentile(95,1),percentile(99,1));
  endtask
  task automatic report();
    int commands,turns,hits;
    commands=0; turns=0; hits=0;
    if(accepted==0 || accepted!=completed || stopping || refreshes==0) $fatal(1,"C21_DRAIN");
    if($countones(harts)!=64 || masks[0]==0 || masks[1]==0 || masks[2]==0)
      $fatal(1,"C21_COVERAGE");
    foreach(reference[i]) if(device[i]!==reference[i]) $fatal(1,"C21_STORE");
    for(int c=0;c<CH;c++) begin
      for(int k=1;k<=5;k++) commands+=hist[c].count[k];
      turns+=hist[c].switches; hits+=hist[c].hits;
    end
    if(commands<beats || beats==0 || hits>beats) $fatal(1,"C21_METRICS");
    $display("C21_COUNTS cycles=%0d accepted=%0d completed=%0d errors=%0d bytes=%0d beats=%0d commands=%0d hits=%0d turns=%0d refresh=%0d",now_cycle,accepted,completed,errors,bytes_done,beats,commands,hits,turns,refreshes);
    $display("C21_PRESSURE full=%0d simultaneous=%0d reordered=%0d split=%0d urgent=%0d drain=%0d occupancy=%0d restarts=%0d p50=%0d p95=%0d p99=%0d",max_live,parallel,reordered,split,age_ticks,drain_ticks,occupancy,starts,percentile(50),percentile(95),percentile(99));
    for(int d=0;d<4;d++) $display("C21_CLASS kind=%0d requests=%0d bytes=%0d latency=%0d",d,class_count[d],class_bytes[d],class_latency[d]);
  endtask
endmodule
