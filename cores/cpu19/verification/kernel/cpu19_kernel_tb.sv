`timescale 1ns/1ps
module cpu19_kernel_tb;
  import cpu05_pkg::*;
  import cpu19_pkg::*;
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
  int total;
  for(genvar i=0;i<16;i++) begin: ports
    assign bus[i]=rom[index[i]];
    assign flow[i]='1;
    initial begin
      string folder;
      if(!$value$plusargs("DIR=%s",folder)) $fatal(1,"K19_FILES");
      $readmemh($sformatf("%s/h%0d.hex",folder,i),dut.nodes[i].home.backing);
    end
  end
  assign commit_ready=cycle<700 ? 32'b1<<leader : '1;
  cpu19_system #(.LARGE(1)) dut(.clk_i(clk),.rst_ni(rst_n),.restart_i(1'b0),.trained_i('1),
    .restart_ready_o(),.restarted_o(),.epoch_o(),.time_i(64'(cycle)),
    .commit_ready_i(commit_ready),.rom_word_o(index),.rom_data_i(bus),.enable_i(flow),
    .irq_valid_i('0),.irq_ready_o(),.irq_dest_i('0),.irq_mask_i('0),.taps_o(),.level_o(),
    .sent_o(sent),.delivered_o(delivered),.messages_o(packets),.receipts_o(received),
    .halted_o(halted),.idle_o(idle),.trace_o(trace),.fault_o(fault),.satp_o(satp),.scratch_o(scratch));

  task automatic observe(int h,retire_t t);
    logic [63:0] root,mark;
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
        if(a.hdr.kind==GRANT) grants++;
        if(a.hdr.kind==WALK) walks++;
        if(a.hdr.kind==DIRTY) transfers++;
        if(a.hdr.kind==PROBE && a.data[0][20]) invalidations++;
      end
      if(delivered[t][c]) begin
        if(!live.exists(b.hdr) || live[b.hdr]!=b || int'(b.hdr.dst)!=t) $fatal(1,"K19_MESSAGE");
        live.delete(b.hdr);rx++;
      end
    end
    for(int t=0;t<16;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    for(int h=0;h<32;h++) if(!halted[h] && cycle-last[h]>30000)
      $fatal(1,"K19_STALL hart=%0d pc=%h",h,pc[h]);
    if(|fault || cycle>800000) $fatal(1,"K19_TIMEOUT pc0=%h pc31=%h faults=%h",pc[0],pc[31],fault);
    if(cycle%10000==0) begin
      $display("K19_PROGRESS cycle=%0d p=%h s=%h contestants=%h arrivals=%h done=%h",cycle,pc[leader],pc[leader^1],contestants,arrivals,done);$fflush();
    end
    if(&halted && idle) quiet++; else quiet=0;
    if(quiet==8) begin
      if(!( &done && &seen && &contestants && &tickets && &arrivals && &returns) ||
         invalidations==0 || transfers==0 || walks==0 || tx!=rx || live.num()!=0) $fatal(1,"K19_DRAIN");
      for(int h=0;h<32;h++)
        $display("K19_HART hart=%0d m=%0d s=%0d entry=%0d visit=%0d relocation=%0d vector=%0d stop=%0d",
                 h,m[h],s[h],entry[h],visit[h],faults[h],vectors[h],last[h]);
      $display("K19_PASS leader=%0d cycles=%0d records=%0d grants=%0d transfers=%0d invalidations=%0d walks=%0d packets=%0d user=0",
               leader,cycle,total,grants,transfers,invalidations,walks,tx);
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    if(!$value$plusargs("DIR=%s",image) || !$value$plusargs("LEADER=%d",leader) ||
       !$value$plusargs("START=%h",start_pc) ||
       !$value$plusargs("CALLIN=%h",callin) || !$value$plusargs("PRIMARY=%h",primary) ||
       !$value$plusargs("SECONDARY=%h",secondary) || !$value$plusargs("ARRIVED=%h",arrived) ||
       !$value$plusargs("LOTTERY=%h",lottery)) $fatal(1,"K19_ARGS");
    $readmemh({image,"/cpu19.hex"},rom);
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
