`timescale 1ns/1ps
module cpu21_smp_platform_tb;
  import cpu05_pkg::*;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [63:0] rom[1<<21],bus[16];
  logic [20:0] index[16];

  logic [31:0] halted,commit_ready;
  logic [15:0] fault;
  logic idle;
  logic [1:0][63:0] satp[16],scratch[16];
  enable_t flow[16];
  mask_t sent[16],delivered[16];
  msg_t [3:0] packets[16],received[16];
  int grants,transfers,invalidations,walks,tx,rx;
  msg_t live[header_t];
  retire_t [7:0] trace[16];
  string image;
  int cycle,leader,quiet;
  int records[32],last[32],m[32],s[32],entry[32],visit[32],faults[32],vectors[32];
  logic [63:0] pc[32],start_pc,callin,primary,secondary,arrived,lottery;
  logic [31:0] contestants,tickets,arrivals,returns,done,seen;
  int total,unblocked[32];
  bit adaptive,mixed;
  cpu21_mesh_pkg::pmu_t pmu[16];
  `include "graduation/tb/mixed.svh"
  `include "graduation/tb/dram.svh"
  // Hold the secondary retire ports until the leader has published
  // its spin tables. Avoid arbitration dominated by early polling.
  bit staged,retrain;
  logic [15:0] trained,epoch;
  logic restart,restarted,ready;
  int request_at,rotations;
  always @(negedge clk) if(rst_n && retrain) begin
    restart=0;
    if(request_at==0 && ready && active!=0 && wb!=0) begin
      request_at=cycle;restart=1;trained=0;
    end
    if(epoch==20) trained={trained[14:0],1'b1};
    if(restarted) begin
      if(epoch!=20 || trained!='1 || request_at==0) $fatal(1,"G21_RESTART");
      rotations++;
      $display("G21_RETRAIN request=%0d endcycle=%0d epoch=%0d",request_at,cycle,epoch);
    end
  end
  for(genvar i=0;i<16;i++) begin: ports
    assign bus[i]=rom[index[i]];
    assign flow[i]='1;
  end
  always_comb begin
    commit_ready='1;
    if(!mixed) begin
      if(staged) begin
        if(!arrivals[leader]) commit_ready=32'b1<<leader;
        else if(!(&arrivals)) commit_ready=~arrivals;
      end else if(cycle<700) commit_ready=32'b1<<leader;
    end
  end
  cpu21_smp_platform #(.LARGE(1)) dut(.cfg_i(cfg),.cmd_o(cmd),.rd_data_i(rd_data),.status_o(status),.accepted_o(req),
    .completed_o(rsp),.issue_o(issue),.complete_o(complete),.adaptive_i(adaptive),.pmu_o(pmu),.clk_i(clk),.rst_ni(rst_n),.restart_i(restart),.trained_i(trained),
    .restart_ready_o(ready),.restarted_o(restarted),.epoch_o(epoch),.time_i(64'(cycle)),
    .commit_ready_i(commit_ready),.rom_word_o(index),.rom_data_i(bus),.enable_i(flow),
    .irq_valid_i('0),.irq_ready_o(),.irq_dest_i('0),.irq_mask_i('0),.taps_o(),.level_o(),
    .sent_o(sent),.delivered_o(delivered),.messages_o(packets),.receipts_o(received),
    .halted_o(halted),.idle_o(idle),.trace_o(trace),.fault_o(fault),.satp_o(satp),.scratch_o(scratch));

  task automatic observe(int h,retire_t t);
    logic [63:0] root,mark;
    if(mixed) begin check_mixed(h,t);return;end
    root=satp[h/2][h%2];mark=scratch[h/2][h%2];
    if(t.order!=64'(records[h]) || done[h] || t.interrupt_taken) $fatal(1,"K19_ORDER h=%d pc=%h",h,t.pc);
    if(t.privilege==PRIV_M) begin
      if(s[h]!=0 || t.pc!=64'h80000000+4*64'(m[h]) || m[h]>=16) $fatal(1,"K19_STUB");
      m[h]++;
    end else if(t.privilege==PRIV_S) begin
      if(m[h]!=16 || (s[h]==0 && t.pc!=64'h80200000)) $fatal(1,"K19_HANDOFF");
      s[h]++;
    end else $fatal(1,"K19_PRIV");
    if(t.trap) begin
      if(t.privilege!=PRIV_S || t.cause!=12 || t.pc[63] || root[63:60]!=8 || faults[h]!=0)
        $fatal(1,"K19_TRAP h=%0d pc=%h cause=%h tval=%h satp=%h",h,t.pc,t.cause,t.tval,root);
      faults[h]++;
    end
    if(t.pc==start_pc || t.pc==callin) begin
      if((t.pc==start_pc)!=(h==leader) || entry[h]!=0 || root[63:60]!=8 || faults[h]!=1)
        $fatal(1,"K19_ENTRY");
      entry[h]=cycle;
      $display("K19_ENTRY h=%0d cycle=%0d pc=%h",h,cycle,t.pc);$fflush();
    end
    if(t.pc==primary || t.pc==secondary) begin
      if((t.pc==primary)!=(h==leader) || entry[h]==0 || visit[h]!=0) $fatal(1,"K19_PROBE");
      visit[h]=cycle;
    end
    if(!t.trap && t.insn[6:0]==7'h2f && t.insn[31:27]==0) begin
      if(t.rd_data>=32 || !t.mem_write || !t.mem_valid) $fatal(1,"K19_ATOMIC");
      if(!contestants[h]) begin
        if(t.mem_addr!=lottery || tickets[t.rd_data[4:0]] || (t.rd_data==0)!=(h==leader))
          $fatal(1,"K19_LOTTERY h=%0d old=%h addr=%h",h,t.rd_data,t.mem_addr);
        contestants[h]=1;tickets[t.rd_data[4:0]]=1;
      end else if(t.mem_addr==arrived) begin
        if(arrivals[h] || returns[t.rd_data[4:0]] || visit[h]==0) $fatal(1,"K19_ARRIVAL");
        arrivals[h]=1;returns[t.rd_data[4:0]]=1;
      end
    end
    if(t.insn[6:0]==7'h57 && !t.trap) vectors[h]++;
    if(mark>=64'he18 && mark<=64'he1a) $fatal(1,"K19_GUEST h=%0d mark=%h",h,mark);
    if(t.insn==32'h10500073) begin
      if(mark!=64'h180+64'(h) || !arrivals[h] || visit[h]==0 || vectors[h]<2 || root[63:60]!=8)
        $fatal(1,"K19_WFI h=%0d mark=%h vectors=%0d",h,mark,vectors[h]);
      done[h]=1;
    end
    if(t.insn[6:0]==7'h73 && t.insn[31:20]==12'hf14 && t.rd_data==64'(h)) seen[h]=1;
    records[h]++;total++;last[h]=cycle;pc[h]=t.pc;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<16;t++) for(int c=0;c<4;c++) begin
      msg_t a,b;
      a=packets[t][c];b=received[t][c];
      if(sent[t][c]) begin
        if(live.exists(a.hdr) || a.hdr.src!=4'(t)) $fatal(1,"K19_ALIAS");
        live[a.hdr]=a;tx++;
        if(mixed && a.hdr.kind==READ) issued_at[t]=cycle;
        if(mixed && a.hdr.kind==WALK) walk_at[t]=cycle;
        if(a.hdr.kind==GRANT) begin grants++;check_grant(a);end
        if(a.hdr.kind==WALK) walks++;
        if(a.hdr.kind==DIRTY) transfers++;
        if(a.hdr.kind==PROBE && a.data[0][20]) invalidations++;
      end
      if(delivered[t][c]) begin
        if(!live.exists(b.hdr) || live[b.hdr]!=b || int'(b.hdr.dst)!=t) $fatal(1,"K19_MESSAGE");
        live.delete(b.hdr);rx++;
        if(mixed && b.hdr.kind==GRANT) begin
          if(issued_at[t]!=0) begin latency.push_back(cycle-issued_at[t]);issued_at[t]=0;end
          if(walk_at[t]!=0) begin walk_latency.push_back(cycle-walk_at[t]);walk_at[t]=0;end
        end
      end
    end
    for(int t=0;t<16;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    for(int h=0;h<32;h++) begin
      if(halted[h] || !commit_ready[h] || last[h]==cycle) unblocked[h]=0;
      else unblocked[h]++;
      if(unblocked[h]>120000) $fatal(1,"K19_STALL hart=%0d pc=%h",h,pc[h]);
    end
    if(|fault || cycle>1500000) $fatal(1,"K19_TIMEOUT pc0=%h pc31=%h faults=%h",pc[0],pc[31],fault);
    if(cycle%10000==0) begin
      $display("K19_PROGRESS cycle=%0d p=%h s=%h contestants=%h arrivals=%h done=%h",cycle,pc[leader],pc[leader^1],contestants,arrivals,done);$fflush();
    end
    if(&halted && idle) quiet++; else quiet=0;
    if(quiet==8) begin
      int accesses,hits,issued,filled,useful,training,canceled,late,unused;
      for(int i=0;i<16;i++) begin
        accesses+=pmu[i].accesses;hits+=pmu[i].hits;issued+=pmu[i].issued;
        filled+=pmu[i].installed;useful+=pmu[i].useful;training+=pmu[i].trained;
        canceled+=pmu[i].canceled;late+=pmu[i].late;unused+=pmu[i].unused;
        if(pmu[i].issued!=pmu[i].installed+pmu[i].canceled+pmu[i].late) $fatal(1,"G20_DEBT");
      end
      if(tx!=rx || live.num()!=0 || grants!=accesses || walks==0 || hits==0 ||
         (adaptive ? (issued==0 || filled==0 || training==0) : (issued!=0 || training!=0)))
        $fatal(1,"G20_TOTALS grants=%0d accesses=%0d walks=%0d hits=%0d issued=%0d fills=%0d trained=%0d",
               grants,accesses,walks,hits,issued,filled,training);
      $display("G20_BANK adaptive=%0d accesses=%0d hits=%0d issued=%0d fills=%0d useful=%0d trained=%0d canceled=%0d late=%0d unused=%0d",
               adaptive,accesses,hits,issued,filled,useful,training,canceled,late,unused);
      check_dram();
      if(grant_checks!=grants || reads!=accesses-hits || spec!=filled || wb==0 ||
         rotations!=int'(retrain)) $fatal(1,"G21_RECONCILE");
      if(mixed) finish_mixed();
      else begin
      if(!( &done && &seen && &contestants && &tickets && &arrivals && &returns) ||
         invalidations==0 || transfers==0 || walks==0 || tx!=rx || live.num()!=0) $fatal(1,"K19_DRAIN");
      for(int h=0;h<32;h++)
        $display("K19_HART hart=%0d m=%0d s=%0d entry=%0d visit=%0d relocation=%0d vector=%0d stop=%0d",
                 h,m[h],s[h],entry[h],visit[h],faults[h],vectors[h],last[h]);
      $display("K19_PASS leader=%0d cycles=%0d records=%0d grants=%0d transfers=%0d invalidations=%0d walks=%0d packets=%0d user=0",
               leader,cycle,total,grants,transfers,invalidations,walks,tx);
      end
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    mixed=$test$plusargs("MIX");adaptive=!$test$plusargs("BASELINE");
    staged=!$test$plusargs("UNSTAGED");retrain=$test$plusargs("RETRAIN");
    restart=0;trained='1;
    if(mixed) begin
      load_mixed();
      for(int j=0;j<1048576;j++) physical_mem[j]=mixed_line(j%16,j/16);
    end
    else begin
    if(!$value$plusargs("DIR=%s",image) || !$value$plusargs("LEADER=%d",leader) ||
       !$value$plusargs("START=%h",start_pc) ||
       !$value$plusargs("CALLIN=%h",callin) || !$value$plusargs("PRIMARY=%h",primary) ||
       !$value$plusargs("SECONDARY=%h",secondary) || !$value$plusargs("ARRIVED=%h",arrived) ||
       !$value$plusargs("LOTTERY=%h",lottery)) $fatal(1,"K19_ARGS");
    $readmemh({image,"/cpu19.hex"},rom);
    for(int j=0;j<1048576;j++) physical_mem[j]={rom[2*j+1],rom[2*j]};
    end
    for(int j=0;j<1048576;j++) architectural[j]=physical_mem[j];
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
