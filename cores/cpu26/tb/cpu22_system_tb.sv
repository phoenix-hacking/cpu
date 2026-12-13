`timescale 1ns/1ps
module cpu22_system_tb #(parameter int T=4);
  import cpu05_pkg::*;
  localparam int H=2*T;
  bit clk,rst_n,move_test,request_move,issued,moved;
  int before_move,after_move;
  always @(negedge clk) if(rst_n && move_test) begin
    request_move=!issued && grants>=16 && ready;
    if(request_move) begin
      issued=1;
      if(&halted || grants>=3*H) $fatal(1,"MOVE_TOO_LATE");
    end
    if(rejected) $fatal(1,"MOVE_REJECTED");
    if(finished) begin
      if(!issued || moved || moves!=1 || generation!=1 || ram[3][128]==0 ||
         ram[3][128]>64'(H)) $fatal(1,"BAD_MOVE");
      moved=1;
    end
  end
  always #5 clk=~clk;
  int cycle,leader,quiet,total,grants,walks,local_count,remote_count;
  int records[H],faults[H],entries[H],vectors[H];
  logic [63:0] pc[H],start_pc,callin,primary,secondary,lottery,arrived;
  logic [H-1:0] seen,entered,visited,contestants,tickets,arrivals,returns,done,halted,commit;
  bit [23:0] stores,loads;
  bit [63:0] rom[1<<21];
  logic [63:0] bus[T];
  logic [20:0] index[T];
  logic [23:0] irq[T];
  logic [1:0][63:0] satp[T],scratch[T];
  retire_t [7:0] trace[T];
  cpu22_pkg::event_t ev[4];
  cpu22_pkg::counters_t pmu[4];
  logic idle,fault,ready,finished,rejected;
  logic [15:0] generation;
  logic [31:0] moves;
  string image;
  `include "tb/dram.svh"
  for(genvar t=0;t<T;t++) begin: ports
    assign bus[t]=rom[index[t]];
    assign irq[t]='0;
  end
  always_comb begin
    commit='1;
    if(T==4) begin
      if(!arrivals[leader]) commit=H'(1)<<leader;
      else if(!(&arrivals)) commit=~arrivals;
    end
  end
  logic [3:0] corrected,poison;
  int repairs;
  bit inject;
  always @(posedge clk) if(rst_n && |corrected) repairs++;
`ifdef CPU26_PLATFORM
  cpu26_pkg::debug_req_t debug_port;
  logic [63:0] log_word;
  logic [T-1:0] stopped_tiles;
  logic [3:0] alerts;
  logic boot;
  int stage_fault,when_fault;
  wire hit_check=stage_fault!=0 && cycle==when_fault;
  initial begin
    void'($value$plusargs("CHECK=%d",stage_fault));
    void'($value$plusargs("AT=%d",when_fault));
  end
  always_comb begin
    debug_port='0;
    debug_port.verified=rst_n && cycle>=4;
    debug_port.auth=inject || stage_fault!=0;
    debug_port.test_enable=debug_port.auth;
  end
  always @(posedge clk) if(rst_n) begin
    if(!boot && (grants!=0 || total!=0)) $fatal(1,"BOOT_HOLD");
    if(stage_fault!=0 && cycle>=when_fault) begin
      if(!fault || !stopped_tiles[0] || !alerts[0]) $fatal(1,"FAULT_MISSED");
      for(int i=0;i<4;i++) if(trace[0][i].valid) $fatal(1,"BAD_COMMIT");
      if(cycle==when_fault+3) begin
        $display("CORE_STOP_PASS site=%0d cycle=%0d retired_before=%0d",stage_fault,when_fault,records[0]);
        $finish;
      end
    end
  end
  cpu26_core #(.T(T),.HASH(T!=4)) dut(.clk,.rst_n,
    .debug_i(debug_port),.injection_i('0),.boot_o(boot),.halt_o(),.allowed_o(),.locked_o(),.busy_o(),
    .bist_done_o(),.fail_o(),.debug_data_o(),.valid_i(0),.ready_o(),.req_i('0),.principal_i(0),
    .assigned_device_i(0),.link_xor_i(0),.retry_limit_i(0),.valid_o(),.ready_i(0),.rsp_o(),
    .reader_i(0),.clear_i(0),.bank_i(1),.log_o(log_word),.irq_o(alerts),.period_i(4),
    .pending_o(),.scans_o(),.repairs_o(),.drops_o(),.injection_cycle_o(),
    .code_xor_i(inject && repairs==0 ? 72'h4 : 0),.parity_xor_i(0),.test_home_i(0),.test_hart_i(0),
    .check_xor_i(hit_check ? (4'b1 << (stage_fault-1)) : 0),.corrected_o(corrected),.poison_o(poison),
    .core_stop_o(stopped_tiles),.time_i(64'(cycle)),.commit_i(commit),
`else
  cpu26_compute #(.T(T),.HASH(T!=4)) dut(.clk,.rst_n,
    .code_xor_i(inject && repairs==0 ? 72'h4 : 0),.parity_xor_i(0),.test_home_i(0),
    .test_hart_i(0),.check_xor_i(0),.corrected_o(corrected),.poison_o(poison),.error_line_o(),.core_stop_o(),.time_i(64'(cycle)),.commit_i(commit),
`endif
    .irq_i(irq),.index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),
    .trace_o(trace),.satp_o(satp),.scratch_o(scratch),.manage_i(request_move),.restart_i(1'b0),
    .remove_i(1'b0),.readonly_i(1'b0),.page_i('0),.dest_i(2'd3),.manage_ready_o(ready),
    .done_o(finished),.reject_o(rejected),.generation_o(generation),.moves_o(moves),
    .idle_o(idle),.fault_o(fault),.event_o(ev),.pmu_o(pmu));

  task automatic observe(int h,retire_t r);
    logic [63:0] mark;
    mark=scratch[h/2][h%2];
    if(r.order!=64'(records[h]) || done[h] || r.interrupt_taken) $fatal(1,"ORDER hart=%0d",h);
    if(r.insn==32'hf1402573 && r.rd_data==64'(h)) seen[h]=1;
    if(T!=4) begin
      if(r.trap || r.pc!=64'h80000000+64'(4*records[h]) || r.privilege!=PRIV_M)
        $fatal(1,"SCALE_PC h=%0d pc=%h",h,r.pc);
      case(records[h])
        4: begin
          if(r.insn!=32'h0662b5af || r.rd_data>=64'(H) || tickets[int'(r.rd_data)]) $fatal(1,"SCALE_AMO");
          tickets[int'(r.rd_data)]=1;
        end
        7: if(!r.mem_write || r.mem_addr!=64'h80000410+16*64'(h) || r.mem_wdata!=64'(h))
             $fatal(1,"SCALE_STORE");
        9: if(!r.rd_write || r.rd_data!=64'(h)) $fatal(1,"SCALE_LOAD");
        10: begin if(r.insn!=32'h10500073) $fatal(1,"SCALE_WFI");done[h]=1;end
        default: ;
      endcase
    end else begin
      if(mark>=64'he18 && mark<=64'he23) $fatal(1,"GUEST hart=%0d mark=%h",h,mark);
      if(records[h]<16) begin
        if(r.privilege!=PRIV_M || r.pc!=64'h80000000+4*64'(records[h])) $fatal(1,"STUB");
      end else if(r.privilege!=PRIV_S || (records[h]==16 && r.pc!=64'h80200000)) $fatal(1,"PRIV");
      if(r.trap) begin
        if(r.cause!=12 || faults[h]!=0 || r.pc[63] || satp[h/2][h%2][63:60]!=8)
          $fatal(1,"TRAP hart=%0d pc=%h cause=%h tval=%h",h,r.pc,r.cause,r.tval);
        faults[h]++;
      end
      if(r.pc==start_pc || r.pc==callin) begin
        if((r.pc==start_pc)!=(h==leader) || entered[h] || faults[h]!=1) $fatal(1,"ENTRY");
        entered[h]=1;entries[h]=cycle;
        $display("K22_ENTRY h=%0d cycle=%0d pc=%h",h,cycle,r.pc);$fflush();
      end
      if(r.pc==primary || r.pc==secondary) begin
        if((r.pc==primary)!=(h==leader) || !entered[h] || visited[h]) $fatal(1,"PROBE");
        visited[h]=1;
      end
      if(r.insn[6:0]==7'h2f && r.insn[31:27]==0 && !r.trap) begin
        if(!contestants[h]) begin
          if(r.mem_addr!=lottery || r.rd_data>=8 || tickets[int'(r.rd_data)] ||
             (r.rd_data==0)!=(h==leader)) $fatal(1,"LOTTERY");
          contestants[h]=1;tickets[int'(r.rd_data)]=1;
        end else if(r.mem_addr==arrived) begin
          if(!visited[h] || r.rd_data>=8 || arrivals[h] || returns[int'(r.rd_data)]) $fatal(1,"ARRIVAL");
          arrivals[h]=1;returns[int'(r.rd_data)]=1;
        end
      end
      if(r.insn[6:0]==7'h57 && !r.trap) vectors[h]++;
      if(r.insn==32'h10500073) begin
        if(mark!=64'h180+64'(h) || !arrivals[h] || vectors[h]<2 || satp[h/2][h%2][63:60]!=8)
          $fatal(1,"WFI h=%0d mark=%h",h,mark);
        done[h]=1;
      end
    end
    records[h]++;total++;pc[h]=r.pc;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<T;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(2*t+l/4,trace[t][l]);
    for(int d=0;d<4;d++) if(ev[d].valid) begin
      cpu22_pkg::packet_t p;
      int h,slot,n;
      p=ev[d].pkt;grants++;
      if(p.req.payload.kind==MEM_READ && p.req.payload.amo==31) walks++;
      if(p.home!=2'(d) || p.src!=2'(int'(p.tile)/(T/4))) $fatal(1,"ROUTE");
      if(move_test) begin
        if(p.req.payload.addr[23:12]!=0 || p.mc!=(moved ? 3 : 0) ||
           p.generation!=16'(moved)) $fatal(1,"STALE_ROUTE");
        if(moved) after_move++;else before_move++;
      end
      if(p.src==p.mc) local_count++;else remote_count++;
      if(T==4 && p.req.payload.addr[21:12]>=256 && p.req.payload.addr[21:12]<280) begin
        slot=int'(p.req.payload.addr[21:12])-256;
        h=2*int'(p.tile)+int'(p.req.owner.hart);
        n=slot<8 ? h/2 : (slot<16 ? (h/2+1)%4 : h%4);
        if(slot%8!=h || p.mc!=2'(n) || d!=n || p.req.payload.addr[11:0]!=0) $fatal(1,"PLACEMENT");
        if(ev[d].write) begin
          if(stores[slot] || ev[d].after_data[63:0]!=64'h2200+64'(slot)) $fatal(1,"PLACE_WRITE");
          stores[slot]=1;
        end else begin
          if(!stores[slot] || ev[d].before_data[63:0]!=64'h2200+64'(slot)) $fatal(1,"PLACE_READ");
          loads[slot]=1;
        end
      end
    end
    if(T!=4 && cycle%500==0) begin
      $display("SCALE_PROGRESS cycles=%0d records=%0d grants=%0d parked=%0d",cycle,total,grants,$countones(done));
      $fflush();
    end
`ifdef CPU26_PLATFORM
    if(stage_fault==0)
`endif
    if(fault || (T!=4 && cycle>(move_test ? 50000 : 8000)) || cycle>3000000) $fatal(1,"TIMEOUT pc=%h halted=%h fault=%b",pc[leader],halted,fault);
    if(cycle%50000==0) begin $display("K22_PROGRESS %0d pc=%h done=%h",cycle,pc[leader],done);$fflush();end
    if(&halted && idle) quiet++;else quiet=0;
    if(quiet==8) begin
      int fwd,nearby,remote;
      fwd=0;nearby=0;remote=0;
      for(int d=0;d<4;d++) begin
        fwd+=pmu[d].forwarded;nearby+=pmu[d].nearby;remote+=pmu[d].remote;
        if(T==4 && hits[d]==0) $fatal(1,"UNUSED_NODE");
      end
      if(!(&seen && &done && &tickets) || remote!=remote_count || nearby!=local_count ||
         refresh==0 || columns==0 || fwd==0) $fatal(1,"DRAIN seen=%h done=%h tickets=%h",seen,done,tickets);
      if(T==4 && (!(&visited && &returns && &stores && &loads) || walks==0)) $fatal(1,"LINUX_DRAIN");
      if(T!=4 && (total!=11*H || grants!=3*H)) $fatal(1,"SCALE_COUNT");
      if(move_test) begin
        if(!moved || before_move<16 || after_move==0) $fatal(1,"MOVE_COVERAGE");
        $display("MOVE_PASS tiles=%0d pre=%0d post=%0d generation=%0d moves=%0d",T,before_move,after_move,generation,moves);
      end
`ifdef CPU26_PLATFORM
      if(stage_fault!=0 || alerts[0]!=inject || log_word[0]!=inject ||
        (inject && log_word[7:5]!=cpu26_pkg::CORRECTED)) $fatal(1,"MACHINE_LOG");
`endif
      if(repairs!=int'(inject) || |poison) $fatal(1,"INJECTION_COUNT");
      $display("CPU26_RECOVERY corrected=%0d",repairs);
      $display("SYSTEM_PASS tiles=%0d leader=%0d cycles=%0d records=%0d grants=%0d local=%0d remote=%0d forwards=%0d columns=%0d refresh=%0d walks=%0d placements=%0d",
               T,leader,cycle,total,grants,nearby,remote,fwd,columns,refresh,walks,$countones(loads));
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    inject=$test$plusargs("CORRECT");
    move_test=$test$plusargs("MOVE");
    if(T==4) begin
      if(!$value$plusargs("DIR=%s",image) || !$value$plusargs("LEADER=%d",leader) ||
         !$value$plusargs("START=%h",start_pc) || !$value$plusargs("CALLIN=%h",callin) ||
         !$value$plusargs("PRIMARY=%h",primary) || !$value$plusargs("SECONDARY=%h",secondary) ||
         !$value$plusargs("LOTTERY=%h",lottery) || !$value$plusargs("ARRIVED=%h",arrived))
        $fatal(1,"ARGS");
      $readmemh({image,"/cpu22.hex"},rom);
      for(int i=0;i<2097152;i++) ram[i>>19][i]=rom[i];
    end else begin
      rom[0]=64'h00000297_f1402573;rom[1]=64'h00100313_3fc28293;
      rom[2]=64'h00451393_0662b5af;rom[3]=64'h00a3b823_005383b3;
      rom[4]=64'h0103b603_0330000f;rom[5]=64'h10500073;
    end
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
