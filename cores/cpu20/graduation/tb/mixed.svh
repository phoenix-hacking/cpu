  // Same virtual address and ASID, 32 independent roots. A large-page
  // read stream crosses into four private pages after each hart's fence.
  localparam logic [63:0] BASE=64'h80000000;
  logic [31:0] instructions[128];
  int load_index[128],ninst;
  int issued_at[16],latency[$],walk_at[16],walk_latency[$],loads[32];
  bit spread;
  function automatic logic [63:0] root_at(int h);
    return BASE+65536+64'(h)*16384;
  endfunction
  function automatic logic [63:0] large_at(int h);
    return BASE+64'h200000*(1+64'(h%4));
  endfunction
  function automatic logic [63:0] small_at(int h);
    return BASE+64'hc00000+64'(h)*16384;
  endfunction
  function automatic logic [63:0] datum(logic [63:0] physical);
    return 64'h2020123400000000 | physical;
  endfunction
  function automatic logic [63:0] mixed_word(logic [63:0] a);
    int h,slot;
    h=int'((a-BASE)>>14)-4;
    slot=int'(a[13:0]);
    if(a>=BASE+64'h200000) return datum(a);
    if(a>=BASE+768 && a<BASE+1792) begin
      h=int'(a[7:3]);
      case(a[11:8])
        3:return 64'h8000f00000000000 | (root_at(h)>>12);
        4:return root_at(h)+4096;
        5:return ((root_at(h)+8192)>>2)|1;
        // The same set of virtual offsets under both policy settings.
        6:return 64'h40000800+16*64'($test$plusargs("SPREAD") ? 64'(h)%16 : 64'(h)%4);
        default:return 0;
      endcase
    end
    if(h>=0 && h<32) begin
      case(slot)
        8:return ((root_at(h)+4096)>>2)|1;
        16:return 64'h200000cf;
        4096:return (large_at(h)>>2)|'hc3;
        8192,8200,8208,8216:return ((small_at(h)+4096*64'((64'(slot)-8192)/8))>>2)|'hc3;
        default:return 0;
      endcase
    end
    return 0;
  endfunction
  function automatic logic [127:0] mixed_line(int home,index);
    logic [63:0] pa;
    pa=BASE+64'(index)*256+64'(home)*16;
    return {mixed_word(pa+8),mixed_word(pa)};
  endfunction
  task automatic emit(logic [31:0] word,int idx=-1);
    instructions[ninst]=word;load_index[ninst]=idx;ninst++;
  endtask
  task automatic load_mixed();
    spread=$test$plusargs("SPREAD");
    emit('h00000a17);emit('hf14020f3);emit('h00309093);emit('h01408333);
    emit('h30033283);emit('h40033403);emit('h50033483);emit('h60033383);
    emit('hfff00313);emit('h3b031073);emit('h00f00313);emit('h3a031073);
    emit('h18029073);emit('h04ca0513);emit('h34151073);emit('h00100593);
    emit('h00b59593);emit('h30059073);emit('h30200073);
    for(int j=0;j<16;j++) emit({12'(256*j-2048),20'h3b603},j);
    emit('h00943023); // SD x9,0(x8)
    emit('h12000073); // SFENCE.VMA
    for(int p=0;p<4;p++) begin
      if(p>0) repeat(4) emit('h40038393); // ADDI x7,x7,1024
      for(int j=0;j<8;j++) emit({12'(256*j-2048),20'h3b683},16+p*8+j);
    end
    emit('h10500073);
    for(int i=0;i<ninst;i+=2) rom[i/2]={instructions[i+1],instructions[i]};
  endtask
  task automatic check_mixed(int h,retire_t t);
    int n,k;
    logic [63:0] pa;
    n=records[h];k=load_index[n];
    if(t.trap || t.interrupt_taken || t.order!=64'(n) || n>=ninst || t.pc!=BASE+4*64'(n) ||
       t.insn!=instructions[n] || t.privilege!=(n<19 ? PRIV_M : PRIV_S)) $fatal(1,"G20_MIX_PC h=%d pc=%x insn=%x trap=%d cause=%x",h,t.pc,t.insn,t.trap,t.cause);
    if(k>=0) begin
      pa=k<16 ? large_at(h)+256*64'(k) : small_at(h)+4096*64'((64'(k)-16)/8)+256*64'(k%8);
      pa+=16*64'(spread ? 64'(h)%16 : 64'(h)%4);
      if(k!=loads[h] || !t.mem_valid || t.mem_write || !t.rd_write || t.mem_addr!=pa ||
         t.rd_data!=datum(pa) || t.mem_rdata!=datum(pa))
        $fatal(1,"G20_MIX_DATA h=%0d k=%0d addr=%h/%h data=%h/%h",h,k,t.mem_addr,pa,t.rd_data,datum(pa));
      loads[h]++;
    end
    if(n==35 && (!t.mem_write || t.mem_addr!=root_at(h)+4096 ||
                  t.mem_wdata!=(((root_at(h)+8192)>>2)|1))) $fatal(1,"G20_MIX_PTE");
    if(n==ninst-1) done[h]=1;
    last[h]=cycle;pc[h]=t.pc;records[h]++;total++;
  endtask
  task automatic finish_mixed();
    int n,w;
    latency.sort();walk_latency.sort();n=latency.size();w=walk_latency.size();
    if(!(&done) || n==0 || w!=walks) $fatal(1,"G20_MIX_END");
    for(int h=0;h<32;h++) begin
      if(loads[h]!=48 || records[h]!=ninst) $fatal(1,"G20_MIX_COUNT");
      $display("G20_HART h=%0d loads=%0d endcycle=%0d",h,loads[h],last[h]);
    end
    $display("G20_MIX spread=%0d adaptive=%0d cycles=%0d records=%0d packets=%0d reads=%0d walks=%0d p50=%0d p95=%0d p99=%0d worst=%0d walk50=%0d walk99=%0d",
      spread,adaptive,cycle,total,tx,n,w,latency[(n-1)/2],latency[(n-1)*95/100],latency[(n-1)*99/100],
      latency[n-1],walk_latency[(w-1)/2],walk_latency[(w-1)*99/100]);
  endtask
