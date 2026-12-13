`timescale 1ns/1ps
module cpu25_tb #(parameter int T=8,parameter bit HASH=0,BROADCAST=0);
  import cpu05_pkg::*;
  import cpu22_pkg::*;
  localparam int W=T/4;
  localparam int H=2*T;
  bit clk,rst_n;
  always #5 clk=~clk;
  int cycle,seed,seq,accepted,completed,total,nearby,remote,peak,max_latency;
  int age[T],last_latency,stalled,ack_stalls,dirty_returns,partial_acks,filled;
  int wanted_bytes[4],probe_count[4],migrations;
  logic [T-1:0] v,a,rv,ra,snoop,ack,shoot;
  logic [H-1:0] cancel;
  logic [63:0] address;
  logic [3:0] progress,returns;
  logic manage,restart,remove_node,readonly,ready,done,rejected,stopped,idle,fault;
  logic [11:0] page;
  logic [1:0] dest;
  logic [15:0] generation,ack_gen;
  logic [31:0] moves;
  cpu17_pkg::request_t req[T],issued[T];
  cpu17_pkg::response_t rsp[T],expected[T];
  event_t ev[4];
  counters_t pmu[4];
  logic [6:0] hart;
  logic [1:0] node_id,mem_id;
  logic [5:0] core_id;
  logic [7:0] distance;
  logic [31:0] base,capacity;
  logic present;
  bit [T-1:0] live,committed;
  bit [127:0] model[bit [19:0]];
  bit [T-1:0] sharers[bit [19:0]];
  bit [T-1:0] debt[4];
  bit [3:0] domains_due[4];
  bit [H-1:0] lr;
  bit [26:0] key[H];
  bit [1:0] mc[4096];
  bit ro[4096];
  bit [T-1:0] owes;
  bit [15:0] epoch;
  bit prev_probe[4],invalidating[4];
  line_id_t probed[4];
  logic [3:0] observed_groups[4],notice[4];
  logic [T-1:0] local_steps[4];
  logic invalid[4];
  bit [31:0] rng;
  bit randomize_flow;
  int latencies[$],locks[$],occupancy_peak,occupancy_cycles;
  logic [15:0] resident[4];
  cpu25_pkg::control_t ctl[6];
  cpu25_pkg::health_t health[6];
  cpu25_pkg::tiers_t tiers;
  bit io_clk,pause_io;
  always #7 if(!pause_io) io_clk=~io_clk;
  `include "tb/dram.svh"
  cpu22_topology_rom #(.T(T)) rom(.hart_i(hart),.memory_i(mem_id),.present_o(present),
    .core_o(core_id),.node_o(node_id),.distance_o(distance),.base_o(base),.bytes_o(capacity));
  cpu25_numa #(.T(T),.HASH(HASH),.BROADCAST(BROADCAST)) dut(.clk,.rst_n,.io_clk,.ctl_i(ctl),.health_o(health),.tiers_o(tiers),
    .valid_i(v),.ready_o(a),.request_i(req),.valid_o(rv),.ready_i(ra),.response_o(rsp),
    .clear_i(cancel),.snoop_o(snoop),.address_o(address),.progress_i(progress),.return_i(returns),
    .manage_i(manage),.restart_i(restart),.remove_i(remove_node),.readonly_i(readonly),
    .page_i(page),.dest_i(dest),.manage_ready_o(ready),.done_o(done),.reject_o(rejected),
    .stop_o(stopped),.shoot_o(shoot),.ack_i(ack),.ack_gen_i(ack_gen),.generation_o(generation),
    .moves_o(moves),.cmd_o(cmd),.rd_i(rd),.idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));
  for(genvar d=0;d<4;d++) begin: taps
    assign resident[d]=dut.homes[d].directory.resident;
    assign observed_groups[d]=dut.homes[d].directory.domains[dut.homes[d].directory.slot];
    assign notice[d]=dut.homes[d].directory.notice;
    assign invalid[d]=dut.homes[d].directory.invalidate;
    for(genvar j=0;j<4;j++) begin: local_taps
      wire advance=dut.homes[d].directory.cluster[j].local_directory.step_i;
      wire active=dut.homes[d].directory.cluster[j].local_directory.active;
      assign local_steps[d][j*W+:W]=(advance && active) ?
        dut.homes[d].directory.cluster[j].local_directory.one : '0;
    end
  end
  function automatic int home(int addr);
    return (addr>>22) ^ (HASH ? ((addr/16)%4) : 0);
  endfunction
  function automatic bit [3:0] fold(bit [T-1:0] owners);
    bit [3:0] result;
    result=0;
    for(int i=0;i<T;i++) if(owners[i]) result[i/W]=1;
    return result;
  endfunction
  // Independent byte array and per-hart reservation oracle, indexed by PA.
  // This checker observes the linearization bus before any response stalls.
  task automatic check_event(int d,event_t e);
    int t,h,offset;
    bit [19:0] l;
    bit [127:0] old,next_line;
    bit write_op,failed,denied;
    bit [63:0] result,operand;
    mem_req_t op;
    t=int'(e.pkt.tile);h=t*2+int'(e.pkt.req.owner.hart);
    op=e.pkt.req.payload;l=op.addr[23:4];offset=8*int'(op.addr[3]);
    if(!live[t] || committed[t] || issued[t]!=e.pkt.req || e.pkt.generation!=epoch)
      $fatal(1,"ORACLE_ID");
    if(home(int'(op.addr[23:0]))!=d || int'(e.pkt.home)!=d || int'(e.pkt.src)!=t/W ||
       mc[l[19:8]]!=e.pkt.mc) $fatal(1,"ORACLE_HOME");
    write_op=op.kind==MEM_WRITE || op.kind==MEM_AMO || op.kind==MEM_SC;
    denied=write_op && ro[l[19:8]];
    failed=denied || (op.kind==MEM_SC && (!lr[h] || key[h]!={op.addr[23:0],op.size}));
    if(e.failed!=failed || denied!=e.pkt.denied || e.write!=(write_op && !failed)) $fatal(1,"ORACLE_SC");
    old=model.exists(l) ? model[l] : 0;
    next_line=old;result=old[offset*8+:64];operand=op.wdata;
    if(op.kind==MEM_LR) begin lr[h]=1;key[h]={op.addr[23:0],op.size};end
    if(op.kind==MEM_SC) lr[h]=0;
    if(!failed) begin
      if(e.before_data!==old) $fatal(1,"ORACLE_OLD line=%h got=%h want=%h",l,e.before_data,old);
      if(write_op) begin
        if(e.holders!=0 || e.domains!=0 || sharers[l]!=0) $fatal(1,"ORACLE_EXCLUSIVE");
        if(op.kind==MEM_AMO && op.size==2) begin
          bit [31:0] word_a,word_b,answer;
          word_a=result[32*op.addr[2]+:32];word_b=op.wdata[32*op.addr[2]+:32];
          case(op.amo)
            0:answer=word_a+word_b;
            1:answer=word_b;
            4:answer=word_a^word_b;
            8:answer=word_a|word_b;
            12:answer=word_a&word_b;
            16:answer=$signed(word_a)<$signed(word_b) ? word_a : word_b;
            20:answer=$signed(word_a)>$signed(word_b) ? word_a : word_b;
            24:answer=word_a<word_b ? word_a : word_b;
            28:answer=word_a>word_b ? word_a : word_b;
            default:$fatal(1,"AMO32");
          endcase
          operand={answer,answer};
        end else if(op.kind==MEM_AMO) case(op.amo)
          0:operand=result+op.wdata;
          1:operand=op.wdata;
          4:operand=result^op.wdata;
          8:operand=result|op.wdata;
          12:operand=result&op.wdata;
          16:operand=$signed(result)<$signed(op.wdata) ? result : op.wdata;
          20:operand=$signed(result)>$signed(op.wdata) ? result : op.wdata;
          24:operand=result<op.wdata ? result : op.wdata;
          28:operand=result>op.wdata ? result : op.wdata;
          default:$fatal(1,"AMO");
        endcase
        for(int k=0;k<8;k++) if(op.wstrb[k]) next_line[(offset+k)*8+:8]=operand[k*8+:8];
        for(int k=0;k<H;k++) if(key[k][26:7]==l) lr[k]=0;
      end
      if(e.after_data!==next_line) $fatal(1,"ORACLE_MERGE");
      model[l]=next_line;sharers[l][t]=1;
    end
    if(t/W==int'(mc[l[19:8]])) nearby++;else remote++;
    if(t/W!=d) wanted_bytes[d]+=48+(write_op ? 8 : 0);
    expected[t].owner=issued[t].owner;
    expected[t].payload='{failed ? 64'b0 : result,denied,op.kind==MEM_SC && !failed,issued[t].owner.local_id};
    total++;committed[t]=1;
  endtask
  task automatic check_acks(int d);
    bit [19:0] l;
    bit [3:0] received;
    l=dut.snoop_line[d];received=dut.acks[d];
    if(fold(dut.holders[d])!==observed_groups[d]) $fatal(1,"ORACLE_DOMAIN");
    if(dut.probing[d] && !prev_probe[d]) begin
      if(dut.holders[d]!=sharers[l]) $fatal(1,"ORACLE_COPIES");
      domains_due[d]=dut.debts[d];probed[d]=l;invalidating[d]=invalid[d];
      debt[d]=domains_due[d]==0 ? '0 : sharers[l];
      if(invalid[d] && (fold(debt[d]) & ~domains_due[d])!=0) $fatal(1,"ORACLE_TARGET");
      for(int j=0;j<4;j++) if(domains_due[d][j]) begin
        if(j!=d) wanted_bytes[d]+=16;
        probe_count[d]++;
      end
    end
    if(dut.probing[d]) begin
      if(dut.debts[d]!=domains_due[d] || probed[d]!=l) $fatal(1,"ORACLE_LEDGER");
      if((local_steps[d] & ~debt[d])!=0) $fatal(1,"ORACLE_DUPLICATE");
      if(invalidating[d] && local_steps[d]!=dut.snoops[d]) $fatal(1,"ORACLE_SNOOP");
      if(domains_due[d]!=0 && received==0) ack_stalls++;
      if(received!=0 && received!=domains_due[d]) partial_acks++;
      for(int j=0;j<4;j++) if(received[j]) begin
        if(!domains_due[d][j] || debt[d][W*j+:W]!=0) $fatal(1,"ORACLE_EARLY_ACK");
        if(dut.modified[d][j]) begin
          dirty_returns++;
          if(d!=j) wanted_bytes[d]+=16;
        end
        if(invalidating[d]) sharers[l][W*j+:W]=0;
      end
      debt[d] &= ~local_steps[d];domains_due[d] &= ~received;
    end else if(prev_probe[d] && (domains_due[d]!=0 || debt[d]!=0)) $fatal(1,"ORACLE_RELEASE");
    prev_probe[d]=dut.probing[d];
  endtask
  always @(posedge clk) if(rst_n) begin
    int slots;
    slots=0;
    for(int d=0;d<4;d++) slots+=$countones(resident[d]);
    occupancy_cycles+=slots;
    if(slots>occupancy_peak) occupancy_peak=slots;
    if((fault && !expect_containment) || cycle>5000000) $fatal(1,"FABRIC_TIMEOUT");
    if(generation!=epoch) begin
      if(owes!=0 || !done) $fatal(1,"ORACLE_SHOOTDOWN");
      epoch++;
      if(!restart) begin
        if(mc[page]!=dest) migrations++;
        mc[page]=dest;ro[page]=readonly;
      end
      lr=0;
    end
    if(manage && ready && !remove_node) owes='1;
    if(ack_gen==epoch) owes &= ~(ack & shoot);
    lr &= ~cancel;
    for(int i=0;i<T;i++) begin
      if(v[i] && a[i]) begin
        if(live[i] || stopped) $fatal(1,"ORACLE_ACCEPT");
        live[i]=1;issued[i]=req[i];age[i]=cycle;accepted++;
      end
      if(rv[i] && !ra[i]) stalled++;
      if(live[i] && cycle-age[i]>16000) $fatal(1,"BOUNDED_SERVICE");
      if(rv[i] && ra[i]) begin
        if(!live[i] || !committed[i] || expected[i]!=rsp[i]) $fatal(1,"ORACLE_RESPONSE");
        live[i]=0;committed[i]=0;completed++;last_latency=cycle-age[i];
        if(last_latency>max_latency) max_latency=last_latency;
        latencies.push_back(last_latency);
        if(issued[i].payload.kind==MEM_AMO && issued[i].payload.amo==1 &&
           issued[i].payload.addr[21:12]==48 && int'(mc[issued[i].payload.addr[23:12]])!=i/W)
          locks.push_back(last_latency);
      end
    end
    if($countones(live)>peak) peak=$countones(live);
    if(&live && dut.free_home==0) filled++;
    for(int d=0;d<4;d++) begin
      check_acks(d);
      if(ev[d].valid) check_event(d,ev[d]);
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  task automatic tick();
    @(negedge clk);
    rng=rng^(rng<<13);rng=rng^(rng>>17);rng=rng^(rng<<5);
    if(randomize_flow) begin
      progress=rng[3:0] | (4'd1<<(cycle%4));
      returns=rng[7:4] | (4'd1<<((cycle+1)%4));
      if(cycle%7==0) begin ra='1;progress='1;returns='1;end
      else for(int t=0;t<T;t++) ra[t]=rng[(t+11)%32];
    end
  endtask
  task automatic offer(int t,int addr,mem_kind_t kind,logic [63:0] value=0,
                       int mask=255,int thread_id=0,int amo=0);
    if(!a[t]) $fatal(1,"BUSY_DRIVER");
    seq++;
    req[t].owner='{1'(thread_id),32'd22,64'(seq),16'(seq%4)};
    req[t].payload='{64'h80000000+64'(addr),value,8'(mask),3'd3,kind,5'(amo),1'b0,16'(seq%4)};
    v[t]=1;
  endtask
  task automatic launch();
    tick();v=0;
  endtask
  task automatic drain();
    while(!idle || live!=0) tick();
  endtask
  task automatic op(int t,int addr,mem_kind_t kind,logic [63:0] value=0,
                    int mask=255,int thread_id=0,int amo=0);
    offer(t,addr,kind,value,mask,thread_id,amo);launch();drain();
  endtask
  task automatic barrier(int p,int target,bit warm=0,bit deny=0);
    int prev;
    prev=int'(generation);
    page=12'(p);dest=2'(target);restart=warm;readonly=deny;manage=1;tick();manage=0;
    while(shoot==0) tick();
    if(live!=0 || !stopped) $fatal(1,"MIGRATION_DRAIN");
    ack='1;ack_gen=generation-1'b1;repeat(3) tick();
    if(shoot!='1) $fatal(1,"LATE_ACK");
    ack_gen=generation;ack='1;ack[T-1]=0;repeat(5) tick();
    if(shoot!=(T'(1)<<(T-1)) || int'(generation)!=prev) $fatal(1,"LOST_SHOOTDOWN");
    ack='1;
    while(!done) tick();
    ack=0;tick();restart=0;
    if(int'(generation)!=prev+1 || stopped || moves!=migrations) $fatal(1,"MAP_COMMIT");
  endtask
  `include "tb/package.svh"
  `include "tb/scenarios.svh"
endmodule
