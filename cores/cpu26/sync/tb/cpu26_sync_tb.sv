`timescale 1ns/1ps
module cpu26_sync_tb #(parameter int T=4);
  import cpu05_pkg::*;
  localparam int H=2*T;
  bit clk,rst_n,move_test,request_move,issued,moved;
  bit paired,hs_entry,hs_launch;
  bit [31:0] monitor_code[59];
  int prior_records,host_at,launch_at,host_returns;
  bit guest;bit [H-1:0] g_fault,sbi,linux_entry;int groots;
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
  cpu25_pkg::control_t ctl[6];
  cpu25_pkg::health_t health[6];
  cpu25_pkg::tiers_t tiers;
  bit io_clk;
  always #7 io_clk=~io_clk;
  bit retry;
  cpu26_pkg::debug_req_t debug_port;
  logic boot,scratch_ce,scratch_ue;
  logic [3:0] corrected,poison;
  logic [63:0] log_word;
  int repairs,tensor_repairs;
  always_comb begin
    debug_port='0;
    debug_port.verified=rst_n && cycle>=4;
    debug_port.auth=retry;debug_port.test_enable=retry;
  end
  always @(posedge clk) if(rst_n) begin
    if(!boot && (grants!=0 || total!=0)) $fatal(1,"boot gate");
    if(|corrected) repairs++;
    if(scratch_ce) tensor_repairs++;
    if(|poison || scratch_ue) $fatal(1,"unexpected poison");
  end
  initial retry=$test$plusargs("RETRY");
  always @(negedge clk) begin
    for(int i=0;i<6;i++) begin
      ctl[i]='0;
      ctl[i].flip=retry && health[i].frames==0;
    end
  end
  task automatic check_links();
    int crc,resent,delivered;
    crc=0;resent=0;delivered=0;
    for(int i=0;i<6;i++) begin
      crc+=health[i].crc_errors;resent+=health[i].resent;delivered+=health[i].delivered;
      if(!health[i].empty || health[i].poison || health[i].admitted!=health[i].delivered ||
          health[i].acks!=health[i].delivered+health[i].duplicate) $fatal(1,"link drain %d",i);
    end
    if(delivered==0 || (retry && (crc==0 || resent<crc)) || (!retry && crc!=0))
      $fatal(1,"retry coverage %d %d",crc,resent);
    $display("LINK_PASS delivered=%0d crc=%0d resent=%0d",delivered,crc,resent);
  endtask
  `include "sync/tb/dram.svh"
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
  `include "sync/tb/driver.svh"
  cpu26_sync #(.T(T),.HASH(T!=4)) dut(.clk,.rst_n,
    .debug_i(debug_port),.injection_i('0),.boot_o(boot),.valid_i(0),.req_i('0),
    .principal_i(3),.assigned_device_i('h23),.link_xor_i(0),.retry_limit_i(0),
    .ready_i(1),.reader_i(0),.clear_i(0),.bank_i(1),.log_o(log_word),.period_i(0),
    .code_xor_i(repairs==0 ? 72'h4 : 0),.parity_xor_i(0),.test_home_i(0),.test_hart_i(0),
    .check_xor_i(0),.corrected_o(corrected),.poison_o(poison),
    .scratch_xor_i(72'h1),.scratch_ce_o(scratch_ce),.scratch_ue_o(scratch_ue),
    .io_clk,.ctl_i(ctl),.health_o(health),.tiers_o(tiers),.time_i(64'(cycle)),.commit_i(commit),
    .cfg_write,.offset,.wdata,.cfg_ready,.dma_valid,.dma_ready,.dma,.dma_done,.dma_take,.response,
    .commands,.fences,.walk_reads,.pins(0),.aw(0),.addr(0),.av(0),.file_id(1),.sel,.wr,
    .claim,.value,.rebind,.owner(24'h23),.epoch,.topei,.irq(files),
    .step_i('1),.sleep_i(0),.src_i(0),.dst_i(0),.migrate_i(0),.allowed_i(0),.restored_i(0),
    .required_i('0),.saved_i('0),.task_irq_i(0),.submit_i(submit),.command_i(job),
    .ready_o(can_submit),.map_valid_i(map_valid),.map_i(mapping),.map_ready_o(map_ready),
    .map_generation_o(map_gen),.pause_i(0),.abort_i(0),.reset_i(0),.irq_enable_i(1),
    .consume_i(consume),.complete_o(complete),.completion_o(result),.matrix_reject,
    .reads_o(reads),.writes_o(writes),.macs_o(macs),.msi(0),.dest(0),.did(0),.version(0),.identity(0),
    .guest_file('{default:0}),.irq_i(irq),.index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),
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
      if(paired && h==0 && !hs_launch) begin
        if(r.trap && (r.cause!=12 || r.pc[63])) $fatal(1,"HS kernel fault %h %h %h",r.pc,r.cause,r.tval);
        if(r.pc==start_pc) begin
          if(hs_entry || r.privilege!=PRIV_S || satp[0][0][63:60]!=8) $fatal(1,"HS entry");
          hs_entry=1;host_at=cycle;
          $display("HOST_KERNEL cycle=%0d pc=%h",cycle,r.pc);$fflush();
        end
        if(r.pc==primary && !hs_entry) $fatal(1,"premature launch");
        if(r.insn==32'h10200073 && r.pc[63:12]==52'hffffffff801c0) begin
          if(!hs_entry) $fatal(1,"launch before host");
          hs_launch=1;launch_at=cycle;prior_records=records[h]+1;
        end
        records[h]++;total++;pc[h]=r.pc;
        if(r.insn==32'h10500073 || cycle>900000) $fatal(1,"host parked %h",r.pc);
        return;
      end
      if(paired && h==0 && r.insn==32'h10200073 && r.pc[63:12]==52'hffffffff801c0)
        host_returns++;
      if(guest && !linux_entry[h] && r.pc!=64'h80200000) begin
        if($test$plusargs("TRACE") && h==leader) $display("BOOT pc=%h insn=%h val=%h cause=%h trap=%d",r.pc,r.insn,r.rd_data,r.cause,r.trap);
        if(r.trap) begin
          if(r.cause==21 && !g_fault[h] && r.tval==(paired ? 64'h80a00000 : 64'h40000000)) g_fault[h]=1;
          else if(r.cause==10 && g_fault[h] && !sbi[h]) sbi[h]=1;
          else $fatal(1,"unexpected guest exit h=%d cause=%d pc=%h tval=%h",h,r.cause,r.pc,r.tval);
        end
        if(records[h]-(h==0 ? prior_records : 0)>120 || r.insn==32'h10500073) $fatal(1,"HS boot did not return");
        records[h]++;total++;pc[h]=r.pc;
        return;
      end
      if(guest && !linux_entry[h] && (!sbi[h] || !g_fault[h])) $fatal(1,"missing guest exits");
      linux_entry[h]=1;
      if(!guest && records[h]<16) begin
        if(r.privilege!=PRIV_M || r.pc!=64'h80000000+4*64'(records[h])) $fatal(1,"STUB");
      end else if(r.privilege!=PRIV_S || (records[h]==16 && r.pc!=64'h80200000)) $fatal(1,"PRIV");
      if(driver && h==leader && call_seen && !r.trap && r.pc==64'hffffffff801c0024)
        exit_cost=cycle-request_at;
      if(r.trap) begin
        if(driver && h==leader && !call_seen && r.cause==10 && r.pc==64'hffffffff801c0020) begin
          request_at=cycle;call_seen=1;
        end else begin
        if(r.cause!=12 || faults[h]!=0 || r.pc[63] || satp[h/2][h%2][63:60]!=8)
          $fatal(1,"TRAP hart=%0d pc=%h cause=%h tval=%h",h,r.pc,r.cause,r.tval);
        faults[h]++;
        end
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
      if(p.req.payload.kind==MEM_READ && p.req.payload.amo==31) begin
        walks++;
        if(p.req.payload.addr==64'h80004010) groots++;
      end
      if(driver && ev[d].write && p.req.payload.addr==(paired ? 64'h80bf0000 : 64'h80014000)) begin
        if(doorbell || !call_seen || ev[d].after_data[63:0]!='h23) $fatal(1,"SBI doorbell");
        submit_at=cycle;doorbell=1;
      end
      if(driver && ev[d].write && p.req.payload.addr==64'h803d0020) begin
        if(confirmed || !doorbell || fences!=1 || ev[d].after_data[63:0]!='h23) $fatal(1,"guest confirm");
        confirmed=1;
      end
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
      if(guest && (groots==0 || !(&sbi) || !(&g_fault))) $fatal(1,"VS evidence");
      if(paired) begin
        if(!hs_entry || !hs_launch || host_returns!=3 || launch_at<=host_at ||
           entries[0]<=launch_at || !g_fault[0]) $fatal(1,"missing HS/VS boundary");
        $display("PAIRED_PASS HS=%0d launch=%0d VS=%0d returns=%0d denied=%0d",
                  host_at,launch_at,entries[0],host_returns,$countones(g_fault));
      end
      if(driver) begin
        if(!matrix_checked || !confirmed || !call_seen || commands!=2 || fences!=1 || walk_reads!=6 ||
           exit_cost<=0 || complete_at<=submit_at) $fatal(1,"missing Linux device path");
        $display("DRIVER_PASS sbi_cycles=%0d transfer_cycles=%0d pte=%0d commands=%0d",exit_cost,complete_at-submit_at,walk_reads,commands);
      end
      if(repairs!=int'(retry) || tensor_repairs!=int'(retry && driver) ||
         (retry && log_word[7:5]!=cpu26_pkg::CORRECTED)) $fatal(1,"recovery counters");
      $display("RAS_PASS directory=%0d scratch=%0d",repairs,tensor_repairs);
      check_links();
      $display("CPU23_BOOT guest=%d g_root_reads=%0d guest_faults=%0d sbi=%0d",guest,groots,$countones(g_fault),$countones(sbi));
      $display("SYSTEM_PASS tiles=%0d leader=%0d cycles=%0d records=%0d grants=%0d local=%0d remote=%0d forwards=%0d columns=%0d refresh=%0d walks=%0d placements=%0d",
               T,leader,cycle,total,grants,nearby,remote,fwd,columns,refresh,walks,$countones(loads));
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  initial begin
    move_test=$test$plusargs("MOVE");
    if(T==4) begin
      if(!$value$plusargs("DIR=%s",image) || !$value$plusargs("LEADER=%d",leader) ||
         !$value$plusargs("START=%h",start_pc) || !$value$plusargs("CALLIN=%h",callin) ||
         !$value$plusargs("PRIMARY=%h",primary) || !$value$plusargs("SECONDARY=%h",secondary) ||
         !$value$plusargs("LOTTERY=%h",lottery) || !$value$plusargs("ARRIVED=%h",arrived))
        $fatal(1,"ARGS");
      $readmemh({image,"/cpu22.hex"},rom);
      guest=$test$plusargs("VS");
      if(guest) begin
        $readmemh("sync/kernel/entry.hex",rom);
        // GPA 0x80000000 -> SPA 0x80000000. A/D/U/X/W/R/V.
        rom['h802]=64'h200000df;
      end
      paired=$test$plusargs("PAIRED");
      driver=$test$plusargs("DRIVER");
      if(paired) begin
        if(!guest || !driver || leader!=0) $fatal(1,"paired options");
        // The host Linux copy has its own data, BSS, page tables and
        // stack. The guest cannot translate the host 2 MiB window.
        for(int k=0;k<262144;k++) rom['h140000+k]=rom['h40000+k];
        $readmemh("sync/kernel/paired.hex",rom);
        $readmemh("sync/kernel/host.hex",monitor_code);
        rom['h15c0b1][31:0]=monitor_code[0];
        for(int k=0;k<29;k++) rom['h178000+k]={monitor_code[2*k+2],monitor_code[2*k+1]};
        rom['h802]=64'h20006001;
        for(int k=1;k<=7;k++) if(k!=5)
          rom['h3000+k]=64'h200000df+(64'(k)<<19);
        rom['h3000]=64'h20006401;
        rom['h3200]=64'h2000005b;
        for(int k=256;k<280;k++) rom['h3200+k]=64'h200000df+(64'(k)<<10);
      end
      if(driver) begin
        if(!guest || primary!=64'hffffffff800e0588 || rom['h5c0b1][31:0]!=32'he8da7175)
          $fatal(1,"driver ABI");
        $readmemh("sync/kernel/driver.hex",overlay);
        rom['h5c0b1][31:0]=overlay[0];
        for(int i=0;i<16;i++) rom['h78000+i]={overlay[2*i+2],overlay[2*i+1]};
        rom['h1000+35*4]=1;rom['h1001+35*4]=64'h800020000008000c;
        rom['h1800]='h20004001;rom['h2000]='h20004401;
        rom['h2200]='h200f40df; // single 4 KiB buffer, 803d0000
        rom['h7a008]=64'hfeedface76543210;
        rom['h2400]='h81;rom['h2402]=64'h0000234500003402;
        rom['h2403]=64'h200f4004;
      end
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
