`timescale 1ns/1ps
module cpu18_kernel_tb;
  import cpu05_pkg::*;
  import cpu18_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [63:0] rom[1<<21],bus[8];
  logic [20:0] index[8];
  logic [23:0] irq[8];
  logic [15:0] halted,commit_ready;
  logic [7:0] fault;
  logic idle;
  logic [1:0][63:0] satp[8],scratch[8];
  flow_t flow[8];
  pmu_t pmu;
  retire_t [7:0] trace[8];
  string image;
  int cycle,leader,mode,quiet;
  int records[16],last[16],m[16],s[16],entry[16],visit[16],faults[16],vectors[16];
  logic [63:0] pc[16],start_pc,callin,primary,secondary,arrived,lottery;
  logic [15:0] contestants,tickets,arrivals,returns,done,seen;
  int total;
  for(genvar i=0;i<8;i++) begin: ports
    assign irq[i]='0;
    assign bus[i]=rom[index[i]];
    assign flow[i]='1;
    initial begin
      string folder;
      int map;
      if(!$value$plusargs("DIR=%s",folder) || !$value$plusargs("MAP=%d",map)) $fatal(1,"K18_FILES");
      $readmemh($sformatf("%s/h%0d-%0d.hex",folder,map,i),dut.fabric.homes[i].home.slice.ram);
    end
  end
  assign commit_ready=cycle<700 ? 16'b1<<leader : '1;
  cpu18_system #(.LARGE(1)) dut(.clk_i(clk),.rst_ni(rst_n),.epoch_i(16'd18),.hash_i(mode[0]),
    .restart_i(1'b0),.restart_ready_o(),.restarted_o(),.time_i(64'(cycle)),
    .commit_ready_i(commit_ready),.rom_word_o(index),.rom_data_i(bus),.irq_i(irq),.flow_i(flow),
    .halted_o(halted),.idle_o(idle),.pmu_o(pmu),.trace_o(trace),.fault_o(fault),.satp_o(satp),.scratch_o(scratch));

  task automatic observe(int h,retire_t t);
    logic [63:0] root,mark;
    root=satp[h/2][h%2];mark=scratch[h/2][h%2];
    if(t.order!=64'(records[h]) || done[h] || t.interrupt_taken) $fatal(1,"K18_ORDER h=%d pc=%h",h,t.pc);
    if(t.privilege==PRIV_M) begin
      if(s[h]!=0 || t.pc!=64'h80000000+4*64'(m[h]) || m[h]>=16) $fatal(1,"K18_STUB");
      m[h]++;
    end else if(t.privilege==PRIV_S) begin
      if(m[h]!=16 || (s[h]==0 && t.pc!=64'h80200000)) $fatal(1,"K18_HANDOFF");
      s[h]++;
    end else $fatal(1,"K18_PRIV");
    if(t.trap) begin
      if(t.privilege!=PRIV_S || t.cause!=12 || t.pc[63] || root[63:60]!=8 || faults[h]!=0)
        $fatal(1,"K18_TRAP h=%0d pc=%h cause=%h tval=%h satp=%h",h,t.pc,t.cause,t.tval,root);
      faults[h]++;
    end
    if(t.pc==start_pc || t.pc==callin) begin
      if((t.pc==start_pc)!=(h==leader) || entry[h]!=0 || root[63:60]!=8 || faults[h]!=1)
        $fatal(1,"K18_ENTRY");
      entry[h]=cycle;
      $display("K18_ENTRY h=%0d cycle=%0d pc=%h",h,cycle,t.pc);$fflush();
    end
    if(t.pc==primary || t.pc==secondary) begin
      if((t.pc==primary)!=(h==leader) || entry[h]==0 || visit[h]!=0) $fatal(1,"K18_PROBE");
      visit[h]=cycle;
    end
    if(!t.trap && t.insn[6:0]==7'h2f && t.insn[31:27]==0) begin
      if(t.rd_data>=16 || !t.mem_write || !t.mem_valid) $fatal(1,"K18_ATOMIC");
      if(!contestants[h]) begin
        if(t.mem_addr!=lottery || tickets[t.rd_data[3:0]] || (t.rd_data==0)!=(h==leader))
          $fatal(1,"K18_LOTTERY h=%0d old=%h addr=%h",h,t.rd_data,t.mem_addr);
        contestants[h]=1;tickets[t.rd_data[3:0]]=1;
      end else if(t.mem_addr==arrived) begin
        if(arrivals[h] || returns[t.rd_data[3:0]] || visit[h]==0) $fatal(1,"K18_ARRIVAL");
        arrivals[h]=1;returns[t.rd_data[3:0]]=1;
      end
    end
    if(t.insn[6:0]==7'h57 && !t.trap) vectors[h]++;
    if(mark>=64'he18 && mark<=64'he1a) $fatal(1,"K18_GUEST h=%0d mark=%h",h,mark);
    if(t.insn==32'h10500073) begin
      if(mark!=64'h180+64'(h) || !arrivals[h] || visit[h]==0 || vectors[h]<2 || root[63:60]!=8)
        $fatal(1,"K18_WFI h=%0d mark=%h vectors=%0d",h,mark,vectors[h]);
      done[h]=1;
    end
    if(t.insn[6:0]==7'h73 && t.insn[31:20]==12'hf14 && t.rd_data==64'(h)) seen[h]=1;
    records[h]++;total++;last[h]=cycle;pc[h]=t.pc;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<8;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    for(int h=0;h<16;h++) if(!halted[h] && cycle-last[h]>10000)
      $fatal(1,"K18_STALL hart=%0d pc=%h",h,pc[h]);
    if(|fault || cycle>500000) $fatal(1,"K18_TIMEOUT pc0=%h pc15=%h faults=%h",pc[0],pc[15],fault);
    if(cycle%10000==0) begin
      $display("K18_PROGRESS cycle=%0d p=%h s=%h contestants=%h arrivals=%h done=%h",cycle,pc[leader],pc[leader^1],contestants,arrivals,done);$fflush();
    end
    if(&halted && idle) quiet++; else quiet=0;
    if(quiet==8) begin
      if(!( &done && &seen && &contestants && &tickets && &arrivals && &returns) ||
         pmu.invalidations==0 || pmu.transfers==0 || pmu.retries!=0) $fatal(1,"K18_DRAIN");
      for(int h=0;h<16;h++)
        $display("K18_HART hart=%0d m=%0d s=%0d entry=%0d visit=%0d relocation=%0d vector=%0d stop=%0d",
                 h,m[h],s[h],entry[h],visit[h],faults[h],vectors[h],last[h]);
      $display("K18_PASS leader=%0d hash=%0d cycles=%0d records=%0d grants=%0d transfers=%0d invalidations=%0d user=0",
               leader,mode,cycle,total,pmu.grants,pmu.transfers,pmu.invalidations);
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    if(!$value$plusargs("DIR=%s",image) || !$value$plusargs("LEADER=%d",leader) ||
       !$value$plusargs("MAP=%d",mode) || !$value$plusargs("START=%h",start_pc) ||
       !$value$plusargs("CALLIN=%h",callin) || !$value$plusargs("PRIMARY=%h",primary) ||
       !$value$plusargs("SECONDARY=%h",secondary) || !$value$plusargs("ARRIVED=%h",arrived) ||
       !$value$plusargs("LOTTERY=%h",lottery)) $fatal(1,"K18_ARGS");
    $readmemh({image,"/cpu18.hex"},rom);
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
