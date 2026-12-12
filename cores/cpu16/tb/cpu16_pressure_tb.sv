`timescale 1ns/1ps
// Two real harts, one additional Sv39 walker and a continuously requesting
// DMA writer share a single physical port. A hart has one ingress slot
// and a dedicated reply slot. Service order defines memory visibility.
module cpu16_pressure_tb;
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam int WIDTH=4, ROUNDS=4, BURST=96;
  localparam logic [31:0] WFI=32'h10500073, FENCE=32'h0ff0000f;
  /* verilator lint_off BLKSEQ */
  bit clk, rst_n;
  always #5 clk=~clk;
  int unsigned cycles, seed, lfsr, period, phase;
  int pc, burst_pc, spin_pc, result_pc, expected_pc[2];
  logic [63:0] mem[4096];
  logic [1:0] valid, ready, rv, rr, queued, pending, snoop, finished;
  logic [63:0] snoop_addr;
  mem_req_t req[2], slots[2], head[2], walk_req;
  mem_rsp_t rsp[2], walk_rsp;
  retire_t trace[2][WIDTH];
  cpu11_pkg::memory_debug_t stats[2];
  cpu14_memory_pkg::capacity_debug_t cap[2];
  logic [3:0] offered, grant, disabled;
  logic [1:0] cursor;
  bit stopped, walk_req_valid, walk_rsp_valid, walk_rsp_ready, translated, fault, walk_idle;
  logic [63:0] translated_pa;
  csr_state_t walker_state;
  int lag[2], age[4], worst[4], service[4], admits[2], replies[2], reply_age[2];
  int bins_hit[8], gap[2], max_gap, scalar_loads, vector_loads, vector_stores, outputs;
  int held_scalar, held_vector, walks, simultaneous, high_water, flag_stores;
  bit announced, break_data, exchange;

  for (genvar h=0;h<2;h++) begin : hosts
    cpu16_ooo #(.WIDTH(WIDTH),.HART_ID(64'(h)),.RESET_PC(BASE+64'(h)*1024),
      .VLEN(256),.LANES(2),.LSQ_ENTRIES(3),.XLATE_DEPTH(1),.MSHRS(1)) dut(
      .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i(64'(cycles)),
      .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
      .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
      .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!pending[h]&&!rv[h]&&!queued[h]),
      .transport_recycle_ack_i(1'b0),.mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
      .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
      .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
      .commit_ready_i(|lfsr[3*h+:3]),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
      .snoop_valid_i(snoop[h]),.snoop_addr_i(snoop_addr),
      .req_valid_o(valid[h]),.req_ready_i(ready[h]),.req_o(req[h]),
      .rsp_valid_i(rv[h]),.rsp_ready_o(rr[h]),.rsp_i(rsp[h]),.retire_o(trace[h]),
      .memory_debug_o(stats[h]),.memory_capacity_o(cap[h])
    );
    assign ready[h]=rst_n && !queued[h] && !pending[h] && !rv[h];
    assign offered[h]=queued[h] || (valid[h] && ready[h]);
    assign head[h]=queued[h] ? slots[h] : req[h];
  end

  // Removing the translation at DONE deliberately keeps the external
  // walker busy. All three PTEs must come back through the shared port.
  always_comb begin
    walker_state='0;
    walker_state.satp=64'h8000_0000_0008_0001;
    walker_state.pmpaddr[0]='1;
    walker_state.pmpcfg[0]=8'h0f;
  end
  assign stopped=&finished;
  cpu05_mmu competing_walk(
    .clk_i(clk),.rst_ni(rst_n),.valid_i(!stopped),.ready_o(walk_idle),
    .va_i(64'h24a0),.store_i(1'b0),.execute_i(1'b0),.privilege_i(PRIV_U),
    .csr_i(walker_state),.sfence_i(translated),.valid_o(translated),.ready_i(1'b1),
    .pa_o(translated_pa),.fault_o(fault),.mem_valid_o(walk_req_valid),
    .mem_ready_i(grant[2]),.mem_req_o(walk_req),.mem_valid_i(walk_rsp_valid),
    .mem_ready_o(walk_rsp_ready),.mem_rsp_i(walk_rsp)
  );
  assign offered[2]=walk_req_valid;
  assign offered[3]=rst_n && !stopped;

  function automatic logic [3:0] pick(logic [3:0] requests, logic [1:0] start);
    logic [3:0] choice;
    choice=0;
    for (int i=0;i<4;i++) if (choice==0 && requests[(int'(start)+i)%4])
      choice[(int'(start)+i)%4]=1;
    return choice;
  endfunction
  // Exchange the harts' positions between runs, keeping client IDs
  // and physical ownership unchanged. Remapping is self-inverse.
  function automatic logic [3:0] remap(logic [3:0] bits, bit swap);
    return swap ? {bits[3:2],bits[0],bits[1]} : bits;
  endfunction
  function automatic int port(int k, bit swap);
    return swap && k<2 ? 1-k : k;
  endfunction
  function automatic logic [3:0] arbitrate(logic [3:0] bits, logic [1:0] start, bit swap);
    return remap(pick(remap(bits,swap),start),swap);
  endfunction
  assign grant=(rst_n && phase==0) ? arbitrate(offered & ~disabled,cursor,exchange) : 0;

  // A waiting client either wins this service opportunity or strictly
  // approaches the head. Check the complete finite arbitration relation.
  task automatic verify_arbiter();
    for (int layout=0;layout<2;layout++) for (int start=0;start<4;start++)
      for (int bits=0;bits<16;bits++) begin
      logic [3:0] winner;
      winner=arbitrate(4'(bits),2'(start),layout[0]);
      if (!$onehot0(winner) || (winner & ~4'(bits))!=0 || (bits!=0 && winner==0))
        $fatal(1,"CPU16_PRESSURE_ONEHOT");
      for (int w=0;w<4;w++) if (winner[w])
        for (int r=0;r<4;r++) if (bits[r] && r!=w)
          if ((port(r,layout[0])-port(w,layout[0])+3)%4 >= (port(r,layout[0])-start+4)%4)
            $fatal(1,"CPU16_PRESSURE_RANK");
    end
  endtask

  function automatic logic [31:0] addi(int rd,rs,imm);
    return {12'(imm),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] ld(int rd,rs,imm);
    return {12'(imm),5'(rs),3'd3,5'(rd),7'h03};
  endfunction
  function automatic logic [31:0] csr(int addr,rs);
    return {12'(addr),5'(rs),3'd1,5'd0,7'h73};
  endfunction
  function automatic logic [31:0] source(int i);
    return 32'h7fff_fff0 ^ (32'h9e37_79b9*i) ^ seed;
  endfunction
  function automatic logic [63:0] scalar_word(int i);
    return 64'h1384_fae1_0000_0943*(64'(i)+1) ^ 64'(seed);
  endfunction
  task automatic emit(logic [31:0] instruction);
    mem[pc/8][8*(pc%8)+:32]=instruction;
    pc+=4;
  endtask
  task automatic setup(int h);
    pc=h*1024;
    mem[pc/8+'h300/8]=64'h8000_0000_0008_0001;
    mem[pc/8+'h308/8]=64'h20200;
    expected_pc[h]=pc;
    emit(32'h0000_0517); // auipc x10,0
    emit(addi(1,0,-1)); emit(csr('h3b0,1));
    emit(addi(1,0,15)); emit(csr('h3a0,1));
    emit(ld(2,10,'h300)); emit(ld(3,10,'h308));
    emit(csr('h180,2)); emit(csr('h300,3));
    emit(32'h0000_15b7); emit(32'h0000_2637); // x11=0x1000, x12=0x2000
  endtask
  task automatic images();
    mem['h1000/8]=((BASE+'h2000)>>2)|1;
    mem['h2000/8]=((BASE+'h3000)>>2)|1;
    mem['h3000/8]=((BASE+'h4000)>>2)|'hd7;
    mem['h3008/8]=((BASE+'h6000)>>2)|'hd7;
    mem['h3010/8]=((BASE+'h7000)>>2)|'hd7;
    mem['h7400/8]=0;
    for (int i=0;i<32;i++) mem['h7200/8+2*i]=scalar_word(i);
    for (int i=0;i<8;i++) begin
      int a;
      a=i<4 ? 'h4ff0+4*i : 'h6000+4*(i-4);
      mem[a/8][32*(i%2)+:32]=source(i);
      mem['h7100/8+i/2]='1;
    end
    setup(0);
    burst_pc=pc;
    for (int i=0;i<BURST;i++) emit(ld(16+i%8,12,512+(i%32)*16));
    spin_pc=pc;
    emit(ld(29,12,1024));
    emit(32'hfe0e_8ee3); // beq x29,x0,-4
    emit(FENCE);
    result_pc=pc;
    for (int i=0;i<4;i++) emit(ld(24+i,12,256+8*i));
    emit(WFI);
    setup(1);
    emit(addi(11,11,-16)); emit(addi(13,12,256));
    emit({2'b11,10'd16,5'd8,3'd7,5'd0,7'h57}); // e32, m1
    for (int r=1;r<=ROUNDS;r++) begin
      emit({7'd1,5'd0,5'd11,3'd6,5'd8,7'h07});
      emit({6'd0,1'b1,5'd8,5'(r),3'd3,5'd9,7'h57});
      emit({7'd1,5'd0,5'd13,3'd6,5'd9,7'h27});
    end
    emit(FENCE); emit(addi(14,0,1));
    emit({7'b0100000,5'd14,5'd12,3'd3,5'd0,7'h23}); // sd x14,1024(x12)
    emit(WFI);
  endtask

  function automatic bit demand(int h, mem_req_t item);
    int a;
    a=item.addr[31:0]-32'h80000000;
    if (item.instruction) return 0;
    if (h==0) return a>='h7200 && a<'h7400;
    return item.size==2 && ((a>='h4ff0 && a<'h6010) || (a>='h7100 && a<'h7120));
  endfunction
  task automatic transact(int h);
    int addr, index;
    mem_req_t item;
    item=head[h];
    addr=item.addr[31:0]-32'h80000000;
    if (item.addr<BASE || item.addr>=BASE+'h8000 || pending[h] || rv[h])
      $fatal(1,"CPU16_PRESSURE_RESERVATION hart=%0d addr=%h",h,item.addr);
    rsp[h]<='{id:item.id,rdata:mem[addr/8],error:0,sc_success:0};
    lag[h]<=int'(lfsr[8+2*h+:2]);
    pending[h]<=1;
    if (item.kind==MEM_WRITE) begin
      if (h!=1) $fatal(1,"CPU16_PRESSURE_WRITER");
      if (addr=='h7400) begin
        if (item.wstrb!='1 || item.wdata!=1 || vector_stores!=8*ROUNDS)
          $fatal(1,"CPU16_PRESSURE_RELEASE");
        flag_stores++;
      end else begin
        index=vector_stores%8;
        if (addr!='h7100+4*index || item.wstrb!==(8'h0f<<addr[2:0]) ||
            item.wdata[32*addr[2]+:32]!==source(index)+vector_stores/8+1)
          $fatal(1,"CPU16_PRESSURE_VECTOR_STORE");
        vector_stores++;
      end
      for (int b=0;b<8;b++) if (item.wstrb[b])
        mem[addr/8][8*b+:8]<=item.wdata[8*b+:8] ^ ((break_data && addr=='h7100) ? 8'h1 : 0);
      snoop[0]<=1; snoop_addr<=item.addr;
    end else if (h==1 && demand(h,item)) begin
      index=vector_loads%8;
      if (addr!=(index<4 ? 'h4ff0+4*index : 'h6000+4*(index-4))) $fatal(1,"CPU16_PRESSURE_VECTOR_LOAD");
      vector_loads++;
    end
  endtask

  task automatic observe(int h,retire_t r);
    int at_pc, j;
    logic [63:0] result;
    at_pc=expected_pc[h];
    if (finished[h] || r.trap || r.pc!==BASE+64'(at_pc) || r.insn!==mem[at_pc/8][8*(at_pc%8)+:32])
      $fatal(1,"CPU16_PRESSURE_RETIRE h=%0d pc=%h expected=%h trap=%0d cause=%0d",h,r.pc,at_pc,r.trap,r.cause);
    expected_pc[h]+=4;
    if (h==0) begin
      if (at_pc>=burst_pc && at_pc<spin_pc) begin
        if (!r.rd_write || r.rd_data!==scalar_word(scalar_loads%32)) $fatal(1,"CPU16_PRESSURE_SCALAR");
        scalar_loads++;
      end
      if (at_pc==spin_pc) begin
        if (!r.rd_write || r.rd_data>1 || (r.rd_data==1 && flag_stores!=1)) $fatal(1,"CPU16_PRESSURE_POLL");
        announced=r.rd_data[0];
      end
      if (at_pc==spin_pc+4 && !announced) expected_pc[h]=spin_pc;
      if (at_pc>=result_pc && at_pc<result_pc+16) begin
        j=(at_pc-result_pc)/4;
        result={source(2*j+1)+ROUNDS,source(2*j)+ROUNDS};
        if (!announced || !r.rd_write || r.rd_data!==result) $fatal(1,"CPU16_PRESSURE_RESULT");
        outputs++;
      end
    end
    if (r.insn==WFI) finished[h]<=1;
    gap[h]=0;
  endtask

  always @(posedge clk) begin
    if (!rst_n) begin
      cycles<=0; cursor<=seed[1:0]; phase<=0; lfsr<=seed|32'h80000000;
      queued<=0; pending<=0; rv<=0; snoop<=0; walk_rsp_valid<=0; finished<=0;
    end else begin
      cycles<=cycles+1;
      phase<=phase==period-1 ? 0 : phase+1;
      lfsr<={lfsr[30:0],lfsr[31]^lfsr[21]^lfsr[1]^lfsr[0]};
      if (cycles>=40000 || !$onehot0(grant)) $fatal(1,"CPU16_PRESSURE_TIMEOUT");
      snoop<=0;
      for (int k=0;k<4;k++) begin
        if (offered[k]) begin
          age[k]++;
          if (age[k]>worst[k]) worst[k]=age[k];
          if (age[k]>4*period) $fatal(1,"CPU16_PRESSURE_STARVED client=%0d",k);
        end else if (age[k]!=0 && !(k==3 && stopped)) $fatal(1,"CPU16_PRESSURE_DROPPED");
        if (grant[k]) begin
          age[k]=0; service[k]++;
          cursor<=2'(port(k,exchange)+1);
        end
      end
      if (translated) begin
        if (fault || translated_pa!==BASE+'h74a0) $fatal(1,"CPU16_PRESSURE_TRANSLATION");
        walks++;
      end
      if (walk_rsp_valid && !walk_rsp_ready) $fatal(1,"CPU16_PRESSURE_PTW_RESPONSE");
      walk_rsp_valid<=grant[2];
      if (grant[2]) begin
        if (walk_req.addr<BASE+'h1000 || walk_req.addr>BASE+'h3010 || walk_req.kind!=MEM_READ)
          $fatal(1,"CPU16_PRESSURE_PTE");
        walk_rsp<='{id:walk_req.id,rdata:mem[walk_req.addr[14:3]],error:0,sc_success:0};
      end
      if (grant[3]) begin
        mem['h7500/8]<=64'(service[3]);
        snoop<='1; snoop_addr<=BASE+'h7500;
      end
      for (int h=0;h<2;h++) begin
        if (offered[h] && demand(h,head[h])) begin
          // Count a competing grant, not simply two asserted valids.
          if (grant[2]) bins_hit[4*h+2*int'(queued[h])]++;
          if (grant[3]) bins_hit[4*h+2*int'(queued[h])+1]++;
          if (h==0 && queued[h]) held_scalar++;
          if (h==1 && queued[h]) held_vector++;
        end
        if (valid[h] && ready[h]) begin
          admits[h]++;
          if (!grant[h]) begin queued[h]<=1; slots[h]<=req[h]; end
        end
        if (grant[h]) begin
          queued[h]<=0;
          transact(h);
        end
        if (pending[h]) begin
          if (lag[h]==0) begin pending[h]<=0; rv[h]<=1; end
          else lag[h]<=lag[h]-1;
        end
        if (rv[h] && rr[h]) begin rv[h]<=0; replies[h]++; end
        if (admits[h]!=replies[h]) begin
          reply_age[h]++;
          if (reply_age[h]>4*period+12) $fatal(1,"CPU16_PRESSURE_RESPONSE hart=%0d",h);
        end else reply_age[h]=0;
        if (!finished[h]) begin
          gap[h]++;
          if (gap[h]>max_gap) max_gap=gap[h];
          if (gap[h]>2048) $fatal(1,"CPU16_PRESSURE_PROGRESS hart=%0d",h);
        end
        for (int l=0;l<WIDTH;l++) if (trace[h][l].valid) observe(h,trace[h][l]);
      end
      if (cap[0].lsq_occupancy==3 && stats[0].mshr_occupancy==1) begin
        high_water++;
        if (offered[1] && demand(1,head[1]) && offered[2] && offered[3]) simultaneous++;
      end
    end
  end

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    disabled=0;
    if ($test$plusargs("STARVE_PROBE")) disabled[3]=1;
    if ($test$plusargs("STARVE_WALK")) disabled[2]=1;
    if ($test$plusargs("STARVE_VECTOR")) disabled[1]=1;
    break_data=$test$plusargs("BAD_RESULT");
    verify_arbiter();
    for (int layout=0;layout<2;layout++) for (int p=1;p<=3;p++) begin
      exchange=layout[0];
      period=p; max_gap=0; scalar_loads=0; vector_loads=0; vector_stores=0; outputs=0;
      held_scalar=0; held_vector=0; walks=0; high_water=0; simultaneous=0; flag_stores=0; announced=0;
      images();
      for (int i=0;i<8;i++) bins_hit[i]=0;
      for (int i=0;i<4;i++) begin age[i]=0; worst[i]=0; service[i]=0; end
      for (int i=0;i<2;i++) begin
        lag[i]=0; gap[i]=0; admits[i]=0; replies[i]=0; reply_age[i]=0;
      end
      repeat (5) @(negedge clk);
      rst_n=1;
      do @(negedge clk); while (!stopped || !walk_idle || walk_rsp_valid || |queued || |pending || |rv || |valid);
      for (int h=0;h<2;h++) if (admits[h]!=replies[h] || replies[h]!=service[h] ||
          cap[h].lsq_occupancy!=0 || cap[h].translation_occupancy!=0 || stats[h].mshr_occupancy!=0)
        $fatal(1,"CPU16_PRESSURE_DRAIN hart=%0d",h);
      if (outputs!=4 || scalar_loads!=BURST || vector_loads!=8*ROUNDS || vector_stores!=8*ROUNDS ||
          flag_stores!=1 || walks==0 || service[2]!=3*walks || mem['h7500/8]!==64'(service[3]) ||
          cap[0].translation_max_occupancy!=1 || high_water==0 || simultaneous==0 || held_scalar==0 || held_vector==0)
        $fatal(1,"CPU16_PRESSURE_COUNTS scalar=%0d vector=%0d stores=%0d walks=%0d pte=%0d full=%0d",
               scalar_loads,vector_loads,vector_stores,walks,service[2],high_water);
      $display("CPU16_PRESSURE_CELL seed=%0d layout=%0d period=%0d cycles=%0d scalar=%0d vector=%0d stores=%0d outputs=%0d walks=%0d probes=%0d high=%0d overlap=%0d gap=%0d",
               seed,layout,period,cycles,scalar_loads,vector_loads,vector_stores,outputs,walks,service[3],high_water,simultaneous,max_gap);
      for (int i=0;i<4;i++)
        $display("CPU16_SERVICE_CELL client=%0d grants=%0d worst=%0d",i,service[i],worst[i]);
      for (int i=0;i<8;i++) $display("CPU16_ARBITRATION_CELL bin=%0d hits=%0d",i,bins_hit[i]);
      $fflush();
      rst_n=0;
      @(negedge clk);
    end
    $display("CPU16_PRESSURE_PASS seed=%0d layouts=2 periods=3 arbitration_states=128",seed);
    $finish;
  end
endmodule
