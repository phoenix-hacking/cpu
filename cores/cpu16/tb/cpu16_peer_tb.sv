`timescale 1ns/1ps
// One host and one external agent share a single physical memory. The
// external agent wins one slot per contended access. It can also change
// an in-flight scalar word after a read has captured the old value.
module cpu16_peer_tb #(parameter int WIDTH=4);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam logic [63:0] OLD=64'hcafe_0001_abcd_9876, FRESH=64'hf00d_7213_d918_324a;
  localparam int UNIT=0, POS=1, NEG=2, ZERO=3, UINDEX=4, UALIAS=5,
                 OINDEX=6, OALIAS=7, POS_ALIAS=8, NEG_ALIAS=9;
  /* verilator lint_off BLKSEQ */
  bit clk, rst_n, valid, ready, rv, rr, commit_ok, pending, held, done;
  always #5 clk=~clk;
  mem_req_t req, held_req;
  mem_rsp_t rsp;
  retire_t trace[WIDTH];
  csr_state_t csrs;
  cpu14_memory_pkg::capacity_debug_t capacity;
  cpu11_pkg::memory_debug_t stats;
  cpu11_pkg::memory_event_t replay;
  logic [63:0] mem[4096], golden[4096], snoop_addr;
  logic [31:0] expected_data[4][2];
  int va[4], expected_addr[8], element[8], field_no[8];
  int shape, fields, stride, center, pointer, count, expected_pc, end_pc, replay_pc;
  int loads, stores, dumps, probes, checks, walks, steals, returns, scalar_reads;
  int cases, total_cycles, total_words, pressure_cases, total_walks, total_probes;
  int max_gap, gap, delay_q, max_delay;
  int unsigned seed, rand_q, cycles, pc;
  bit masked, page, pressure, replace_scalar, observe_write, snoop, drop_probe, corrupt, stale_read;
  bit seen_lsq, seen_xlate, seen_miss, drained, replayed;
  logic [7:0] mask;
  int last_write;
  wire [31:0] addr=req.addr[31:0]-32'h80000000;
  wire accepted=valid && ready;
  wire data_word=!req.instruction && addr>='h4f00 && addr<'h6100 && req.size==2;
  wire walk=!req.instruction && addr>='h1000 && addr<'h4000;
  wire competing=data_word || walk;
  wire peer=rst_n && valid && !pending && !rv && !held && competing;
  assign ready=rst_n && !pending && !rv && !peer && (held || |rand_q[2:0]);
  assign commit_ok=|rand_q[5:4];
  assign snoop=(peer && (walk || req.kind==MEM_READ)) || (replace_scalar && !drop_probe);
  assign snoop_addr=replace_scalar ? BASE+'h7200 : walk ? BASE+'h7400 : req.addr;

  cpu16_ooo #(.WIDTH(WIDTH),.VLEN(256),.LANES(2),.LSQ_ENTRIES(3),.XLATE_DEPTH(1),.MSHRS(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.irq_i('0),.time_i(64'(cycles)),
    .fusion_enable_i(1'b0),.opcache_enable_i(1'b1),.single_step_i(1'b0),
    .predictive_enable_i(1'b0),.value_prediction_enable_i(1'b1),.runahead_enable_i(1'b1),
    .quiesce_i(1'b0),.warm_reset_i(1'b0),.external_coherent_idle_i(!pending&&!rv),
    .transport_recycle_ack_i(1'b0),.mode_i(2'd0),.steering_i(1'b0),.writeback_enable_i(1'b1),
    .read_port_limit_i(2'd2),.write_port_limit_i(2'd2),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(8'd2),.prediction_enable_i(1'b0),.gshare_i(1'b1),
    .commit_ready_i(commit_ok),.memory_policy_i(cpu11_pkg::MEM_CONSERVATIVE),
    .memory_capacity_o(capacity),.memory_debug_o(stats),.memory_replay_o(replay),
    .snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),.req_valid_o(valid),.req_ready_i(ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.retire_o(trace),.csr_state_o(csrs)
  );
  function automatic logic [31:0] addi(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] ld(int rd, rs, imm);
    return {12'(imm),5'(rs),3'd3,5'(rd),7'h03};
  endfunction
  function automatic logic [31:0] csr(int addr, rd, rs, op=1);
    return {12'(addr),5'(rs),3'(op),5'(rd),7'h73};
  endfunction
  task automatic emit(logic [31:0] instruction);
    mem[pc/8][(pc%8)*8+:32]=instruction;
    pc+=4;
  endtask

  function automatic logic [31:0] vmem(bit store, int regno, base, bit vm=1,
                                       int width=6, op=0, mode=0, nf=0);
    return {3'(nf),1'b0,2'(mode),vm,5'(op),5'(base),3'(width),5'(regno),store ? 7'h27 : 7'h07};
  endfunction
  function automatic logic [31:0] vseti(int length, vtype=16);
    return {2'b11,10'(vtype),5'(length),3'd7,5'd0,7'h57};
  endfunction
  task automatic check_rd(retire_t r, logic [63:0] value);
    if (!r.rd_write || r.rd!==r.insn[11:7] || r.rd_data!==value)
      $fatal(1,"CPU16_PEER_X%0d pc=%x wanted=%h got=%h",r.rd,r.pc,value,r.rd_data);
  endtask
  task automatic check_pc(retire_t r, int offset);
    if ($test$plusargs("TRACE"))
      $display("pc=%x insn=%x trap=%b cause=%x tval=%x rd=%d data=%x",r.pc,r.insn,
               r.trap,r.cause,r.tval,r.rd,r.rd_data);
    if (r.pc!==BASE+64'(offset) || r.insn!==mem[offset/8][(offset%8)*8+:32])
      $fatal(1,"CPU16_PEER_ORDER wanted=%x got=%x",offset,r.pc);
  endtask
  function automatic int pa(int v);
    return v<'h1000 ? 'h4000+v : 'h6000+(v-'h1000);
  endfunction
  function automatic logic [31:0] publication(int n);
    return 32'h81bf_2357 ^ (32'h3141_6587*(n+1)) ^ (shape<<18);
  endfunction
  function automatic logic [63:0] background(int i);
    return 64'h5a51_1030_cd12_0027 ^ (64'(i)*64'h1000_0e03_0801_0405);
  endfunction

  // One-word offset from the boundary ensures that a two-field transfer
  // splits within a segment. Indexed aliases repeat the first address.
  task automatic prepare();
    int mode, operand, step, low;
    bit crosses, aliases;
    mask=masked ? 8'h0b : 8'h0f;
    center=page ? 'h1000 : 'hfc0;
    low=center-4;
    step=4*fields;
    stride=step;
    mode=0;
    operand=0;
    case (shape)
      POS: stride=step+4;
      NEG: stride=-(step+4);
      ZERO: stride=0;
      POS_ALIAS: stride=4;
      NEG_ALIAS: stride=-4;
      default: ;
    endcase
    if (shape inside {UINDEX,UALIAS,OINDEX,OALIAS}) begin
      mode=shape<OINDEX ? 1 : 3;
      operand=24;
    end else if (shape!=UNIT) begin
      mode=2;
      operand=14;
    end
    pointer=stride<0 ? low-3*stride : low;
    count=0;
    aliases=0;
    crosses=0;
    for (int i=0;i<4;i++) begin
      int index;
      case (i)
        0: index=2;
        1: index=0;
        2: index=3;
        default: index=1;
      endcase
      if (shape inside {UALIAS,OALIAS}) index=i%3;
      mem['h7000/8+i/2][32*(i%2)+:32]=index*step;
      va[i]=mode[0] ? low+index*step : pointer+i*stride;
      for (int f=0;f<fields;f++) begin
        expected_data[i][f]=0;
        if (mask[i]) begin
          int p;
          p=pa(va[i]+4*f);
          if (va[i]+4*f>=center) crosses=1;
          for (int j=0;j<count;j++) if (expected_addr[j]==p) aliases=1;
          expected_addr[count]=p;
          element[count]=i;
          field_no[count]=f;
          count++;
        end
      end
    end
    if (aliases!=(shape inside {ZERO,UALIAS,OALIAS,POS_ALIAS,NEG_ALIAS}) ||
        crosses!=(shape!=ZERO || fields!=1)) $fatal(1,"CPU16_PEER_GEOMETRY");
    mem['h1000/8]=((BASE+'h2000)>>2)|1;
    mem['h2000/8]=((BASE+'h3000)>>2)|1;
    mem['h3000/8]=((BASE+'h4000)>>2)|'hd7;
    mem['h3008/8]=((BASE+'h6000)>>2)|'hd7;
    mem['h3010/8]=((BASE+'h7000)>>2)|'hd7;
    mem['h300/8]=64'h8000_0000_0008_0001;
    mem['h308/8]=64'h20200;
    mem['h7080/8]=64'(mask);
    for (int i=0;i<8;i++) mem['h7200/8+2*i]=i==0 ? OLD : background(i);
    for (int i='h4f00/8;i<'h6100/8;i++) begin
      mem[i]=background(i);
      golden[i]=background(i);
    end
    pc=0;
    emit(32'h0000_0517);
    emit(addi(1,0,-1)); emit(csr('h3b0,0,1));
    emit(addi(1,0,15)); emit(csr('h3a0,0,1));
    emit(ld(2,10,'h300)); emit(ld(3,10,'h308));
    emit(csr('h180,0,2)); emit(csr('h300,0,3));
    emit(32'h0000_15b7); // x11 = 0x1000
    emit(32'h0000_2637); // x12 = 0x2000
    emit(addi(13,12,128)); emit(addi(14,0,stride));
    emit(addi(15,12,256)); emit(addi(16,11,center-'h1000));
    emit(addi(11,11,pointer-'h1000));
    replay_pc=pc;
    if (pressure) begin
      for (int i=0;i<8;i++) emit(ld(20+i,12,512+i*16));
      emit(addi(28,20,1)); // depends on the replayed scalar load
    end
    emit(vseti(4));
    if (masked) emit(vmem(0,0,13,1,0,11)); // vlm.v
    if (mode[0]) emit(vmem(0,24,12));
    emit(vmem(0,8,11,!masked,6,operand,mode,fields-1));
    emit(vmem(1,8,11,!masked,6,operand,mode,fields-1));
    emit(ld(17,16,-8)); emit(ld(18,16,0));
    emit(vmem(1,8,15,1,6,0,0,fields-1)); // include inactive elements
    emit(csr('h008,19,0,2));
    end_pc=pc; emit(32'h10500073);
    expected_pc=0; done=0; loads=0; stores=0; dumps=0; probes=0; walks=0;
    checks=0; steals=0; returns=0; scalar_reads=0;
    seen_lsq=0; seen_xlate=0; seen_miss=0; replayed=0; drained=0; gap=0; max_gap=0;
  endtask

  task automatic compete();
    if (walk) begin
      walks++;
      // A disjoint DMA write contends for the same provider as each PTE.
      mem['h7400/8]<=64'(walks);
    end else if (req.kind==MEM_READ) begin
      logic [31:0] value;
      if (loads>=count || addr!=expected_addr[loads] || stores!=0)
        $fatal(1,"CPU16_PEER_LOAD slot=%0d addr=%h",loads,addr);
      value=publication(loads);
      mem[addr/8][32*addr[2]+:32]<=value;
      golden[addr/8][32*addr[2]+:32]=value;
      expected_data[element[loads]][field_no[loads]]=value;
      probes++;
    end else begin
      // The peer observes the pre-store value and samples again after
      // acceptance. Include the adjacent word in both comparisons.
      if (stores>=count || loads!=count || addr!=expected_addr[stores] ||
          mem[addr/8]!==golden[addr/8]) $fatal(1,"CPU16_PEER_BEFORE");
    end
    steals++;
  endtask
  task automatic accept_request();
    bit collision;
    logic [63:0] supplied;
    collision=pressure && addr=='h7200 && scalar_reads==0;
    supplied=mem[addr/8];
    if (addr=='h7200) scalar_reads++;
    if (collision) begin
      if (supplied!==OLD) $fatal(1,"CPU16_PEER_SETUP");
      replace_scalar<=1;
    end
    if (req.addr<BASE || req.addr>=BASE+'h8000 || !(req.kind inside {MEM_READ,MEM_WRITE}))
      $fatal(1,"CPU16_PEER_ADDRESS %h",req.addr);
    if (data_word && req.kind==MEM_READ) begin
      if (!held || supplied!==golden[addr/8]) $fatal(1,"CPU16_PEER_VISIBILITY");
      if (stale_read && loads==0) supplied=0;
      loads++;
    end
    if (req.kind==MEM_WRITE) begin
      logic [31:0] value, wanted;
      value=req.wdata[32*addr[2]+:32];
      if (req.wstrb!==(8'h0f<<addr[2:0]) || req.size!=2)
        $fatal(1,"CPU16_PEER_STROBE");
      if (data_word) begin
        wanted=expected_data[element[stores]][field_no[stores]];
        if (!held || value!==wanted)
          $fatal(1,"CPU16_PEER_PAYLOAD slot=%0d data=%h expected=%h",stores,value,wanted);
        golden[addr/8][32*addr[2]+:32]=wanted;
        observe_write<=1; last_write<=addr;
        stores++;
      end else begin
        if (addr!='h7100+4*dumps || dumps>=fields*4 || stores!=count ||
            value!==expected_data[dumps/fields][dumps%fields]) $fatal(1,"CPU16_PEER_DUMP");
        dumps++;
      end
      for (int b=0;b<8;b++) if (req.wstrb[b])
        mem[addr/8][8*b+:8]<=req.wdata[8*b+:8] ^ ((corrupt && data_word) ? 8'd1 : 8'd0);
    end
    rsp<='{id:req.id,rdata:supplied,error:0,sc_success:0};
    pending<=1; delay_q<=collision ? max_delay : int'(rand_q[9:8]);
  endtask

  // Requests held for the peer must keep their address, tag and payload.
  always @(posedge clk) begin
    if (!rst_n) begin
      cycles<=0; rand_q<=seed|32'h80000000;
      pending<=0; rv<=0; held<=0; replace_scalar<=0; observe_write<=0; rsp<='0;
    end else begin
      cycles<=cycles+1;
      rand_q<={rand_q[30:0],rand_q[31]^rand_q[21]^rand_q[1]^rand_q[0]};
      if (cycles>5000 || gap>512) $fatal(1,"CPU16_PEER_PROGRESS pc=%h gap=%0d",expected_pc,gap);
      if (held && (!accepted || req!==held_req)) $fatal(1,"CPU16_PEER_UNSTABLE");
      if (peer) begin
        held<=1; held_req<=req;
        compete();
      end
      if (replace_scalar) begin
        mem['h7200/8]<=FRESH;
        replace_scalar<=0;
      end
      if (observe_write) begin
        if (mem[last_write/8]!==golden[last_write/8]) $fatal(1,"CPU16_PEER_AFTER");
        checks++; observe_write<=0;
      end
      if (rv && rr) begin rv<=0; returns++; end
      if (pending) begin
        if (delay_q==0) begin pending<=0; rv<=1; end
        else delay_q<=delay_q-1;
      end
      if (accepted) begin
        held<=0;
        accept_request();
      end
    end
  end

  task automatic retire_one(retire_t r);
    check_pc(r,expected_pc);
    if (r.trap) $fatal(1,"CPU16_PEER_TRAP pc=%h cause=%h tval=%h",r.pc,r.cause,r.tval);
    if (pressure && expected_pc>=replay_pc && expected_pc<replay_pc+32) begin
      int i;
      i=(expected_pc-replay_pc)/4;
      if (i==0 && r.rd_data!==FRESH) $fatal(1,"CPU16_PEER_STALE_SCALAR data=%h",r.rd_data);
      check_rd(r,i==0 ? FRESH : background(i));
    end
    if (r.insn==addi(28,20,1)) check_rd(r,FRESH+1);
    if (r.insn==ld(17,16,-8)) check_rd(r,golden[pa(center-8)/8]);
    if (r.insn==ld(18,16,0)) check_rd(r,golden[pa(center)/8]);
    if (r.insn==csr('h008,19,0,2)) check_rd(r,0);
    if (expected_pc==end_pc) done=1;
    expected_pc+=4;
    gap=0;
  endtask
  always @(posedge clk) if (rst_n) begin
    seen_lsq|=capacity.lsq_occupancy==3;
    seen_xlate|=capacity.translation_occupancy==1;
    seen_miss|=stats.mshr_occupancy==1;
    if (replay.valid) begin
      if (!pressure || replay.pc!=BASE+64'(replay_pc) || replayed || replay.related_token!=0)
        $fatal(1,"CPU16_PEER_REPLAY pc=%h",replay.pc);
      replayed=1;
    end
    if (seen_lsq && seen_xlate && seen_miss && capacity.lsq_occupancy==0 &&
        capacity.translation_occupancy==0 && stats.mshr_occupancy==0) drained=1;
    gap++;
    if (gap>max_gap) max_gap=gap;
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) retire_one(trace[l]);
  end

  task automatic run_case();
    prepare();
    repeat (5) @(negedge clk);
    rst_n=1;
    do @(negedge clk); while (!done);
    if (loads!=count || stores!=count || dumps!=4*fields || checks!=count ||
        probes!=count || walks==0 || steals!=2*count+walks || returns<=steals)
      $fatal(1,"CPU16_PEER_COUNT expected=%0d actual=%0d/%0d",count,loads,stores);
    for (int i='h4f00/8;i<'h6100/8;i++)
      if (mem[i]!==golden[i]) $fatal(1,"CPU16_PEER_FINAL");
    if (pressure) begin
      if (!replayed || stats.snoop_replays!=1 || scalar_reads!=2 || !drained)
        $fatal(1,"CPU16_PEER_PRESSURE replays=%0d reads=%0d lsq=%b xlate=%b miss=%b drained=%b",
               stats.snoop_replays,scalar_reads,seen_lsq,seen_xlate,seen_miss,drained);
      pressure_cases++;
    end
    $display("CPU16_PEER_CELL shape=%0d fields=%0d mask=%0d page=%0d delay=%0d words=%0d walks=%0d snoop_replays=%0d drained=%0d gap=%0d cycles=%0d",
             shape,fields,masked,page,max_delay,count,walks,stats.snoop_replays,drained,max_gap,cycles);
    $fflush();
    cases++; total_cycles+=cycles; total_words+=count; total_walks+=walks; total_probes+=probes;
    rst_n=0;
    @(negedge clk);
  endtask
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    drop_probe=$test$plusargs("DROP_PROBE");
    corrupt=$test$plusargs("CORRUPT_STORE");
    stale_read=$test$plusargs("STALE_READ");
    pressure=1; shape=UNIT; fields=2; page=1; masked=0;
    for (int d=0;d<3;d++) begin
      max_delay=8<<d;
      run_case();
    end
    pressure=0; max_delay=0;
    for (int k=0;k<10;k++) for (int nf=1;nf<=2;nf++) for (int m=0;m<2;m++)
      for (int p=0;p<2;p++) begin
        // One-word zero stride cannot span a boundary. A one-field
        // stride of one word cannot partially overlap its neighbor.
        if ((nf==1 && k>=POS_ALIAS) || (nf==1 && k==ZERO && p==1)) continue;
        shape=k; fields=nf; masked=m[0]; page=p[0];
        run_case();
      end
    $display("CPU16_PEER_PASS width=%0d seed=%0d cases=%0d pressure=%0d words=%0d probes=%0d walks=%0d cycles=%0d",
             WIDTH,seed,cases,pressure_cases,total_words,total_probes,total_walks,total_cycles);
    $finish;
  end
endmodule
