`timescale 1ns/1ps
// Gather a reversed block into logical order, insert both boundary
// samples, and compute a three-tap sum. Each block carries four scalar
// reductions in vector registers. The oracle starts from the original
// integer sequence, independent of the vector scheduling or FP unit.
module cpu16_stencil_tb #(parameter int WIDTH=4, VLEN=256, LANES=2);
  `include "tb/cpu16_program.svh"
  localparam int N=19, DATA='h1000, OUT='h1400, SUMMARY='h1600;
  typedef logic [63:0] word_t;
  localparam word_t GUARD=64'hbadc0ded_f00d1e55;
  word_t golden[128], payload[32], signature;
  int location[32], bytes, enc, fmt, blocks, stores, expected_pc, last_pc;
  int inexact_pc, invalid_pc, masked_pc, flag_pc, issued, reductions;
  bit d, done, bad_neighbor, lose_nv;
  assign irq=0;
  assign inject=0;

  function automatic int sample(int i);
    if (i<0 || i>=N) return 0;
    return ((i*i*7+11*i+int'(seed))%43)-21;
  endfunction
  function automatic word_t bits(int x);
    int top, mag;
    word_t normalized;
    if (x==0) return 0;
    mag=x<0 ? -x : x;
    top=0;
    for (int i=0;i<20;i++) if (mag[i]) top=i;
    normalized=64'(mag)<<((d ? 52 : 23)-top);
    if (d) return {x[31],11'(1023+top),normalized[51:0]};
    return {32'd0,x[31],8'(127+top),normalized[22:0]};
  endfunction
  function automatic logic [31:0] arith(int op, vd, vs2, vs1, form=1, bit vm=1);
    return {6'(op),vm,5'(vs2),5'(vs1),3'(form),5'(vd),7'h57};
  endfunction
  task automatic put(int a, word_t x);
    if (d) mem[a/8]=x;
    else mem[a/8][32*a[2]+:32]=x[31:0];
  endtask
  task automatic expect_word(int slot, a, word_t x);
    payload[slot]=x;
    location[slot]=a;
    if (d) golden[(a-OUT)/8]=x;
    else golden[(a-OUT)/8][32*a[2]+:32]=x[31:0];
  endtask

  task automatic program_image();
    int total, minimum, maximum;
    bytes=d ? 8 : 4;
    enc=d ? 7 : 6;
    fmt=d ? 24 : 16;
    total=0; minimum=1024; maximum=-1024;
    for (int j=0;j<128;j++) begin
      mem[OUT/8+j]=GUARD;
      golden[j]=GUARD;
    end
    mem['h300/8]=64'h2200;
    mem['h308/8]=BASE+64'(DATA);
    pc=0;
    emit(32'h00000517);
    emit(ld(1,10,'h300)); emit(csr('h300,0,1));
    emit(ld(11,10,'h308));
    emit(vseti(1,fmt));
    for (int i=0;i<4;i++) begin
      mem['h1300/8+i]=bits(i==2 ? minimum : i==3 ? maximum : 0);
      emit(addi(12,11,'h300+i*8));
      emit(vmem(0,16+i,12,1,enc));
    end
    blocks=0;
    for (int j=0;j<N;j+=32/bytes) begin
      int n, a, left, right;
      n=N-j<32/bytes ? N-j : 32/bytes;
      for (int i=0;i<n;i++) begin
        int x;
        put(DATA+(j+i)*bytes,bits(sample(j+n-1-i)));
        a='h1100+2*(j+i);
        mem[a/8][16*a[2:1]+:16]=16'(n-1-i);
        x=sample(j+i-1)+sample(j+i)+sample(j+i+1);
        total+=x;
        if (x<minimum) minimum=x;
        if (x>maximum) maximum=x;
        expect_word(j+i,OUT+bytes*(j+i),bits(x));
      end
      left='h200+16*blocks;
      right=left+8;
      mem[(DATA+left)/8]=bits(sample(j-1));
      mem[(DATA+right)/8]=bits(sample(j+n));
      if (bad_neighbor && blocks==1) mem[(DATA+left)/8]=bits(199);
      emit(vseti(n,fmt));
      emit(addi(12,11,j*bytes)); emit(vmem(0,8,12,1,enc));
      emit(addi(12,11,'h100+2*j)); emit(vmem(0,12,12,1,5));
      emit(arith(14,10,8,12,0)); // vrgatherei16.vv
      // Alternate scalar source files. The scalar register numbers differ
      // so a missing dependency cannot be hidden by the other operand.
      emit(ld(9,11,blocks[0] ? right : left));
      emit({12'(blocks[0] ? left : right),5'd11,d ? 3'd3 : 3'd2,5'd5,7'h07});
      emit(arith(14,13,10,blocks[0] ? 5 : 9,blocks[0] ? 5 : 6));
      emit(arith(15,14,10,blocks[0] ? 9 : 5,blocks[0] ? 6 : 5));
      emit(arith(0,13,13,10)); emit(arith(0,13,13,14));
      emit(addi(12,11,'h400+bytes*j)); emit(vmem(1,13,12,1,enc));
      for (int k=0;k<4;k++) emit(arith(1+2*k,16+k,13,16+k));
      blocks++;
    end
    emit(vseti(1,fmt));
    for (int k=0;k<4;k++) begin
      expect_word(N+k,SUMMARY+bytes*k,bits(k==2 ? minimum : k==3 ? maximum : total));
      emit(addi(12,11,'h600+bytes*k)); emit(vmem(1,16+k,12,1,enc));
    end
    // Exercise accrued NX and NV after the exact workload. The predicate
    // hides a signaling NaN on the middle reduction.
    put('h1700,bits(1));
    put('h1700+bytes,d ? 64'h7ff0000000000001 : 64'h7f800001);
    put('h1720,d ? 64'h4360000000000000 : 64'h4c800000);
    mem['h1730/8]=1;
    for (int j='h1700/8;j<='h1730/8;j++) golden[j-OUT/8]=mem[j];
    emit(vseti(1,fmt));
    emit(addi(12,11,'h720)); emit(vmem(0,22,12,1,enc));
    emit(vseti(2,fmt));
    emit(addi(12,11,'h700)); emit(vmem(0,21,12,1,enc));
    emit(addi(12,11,'h730)); emit(vmem(0,0,12,1,0,11));
    inexact_pc=pc; emit(arith(3,23,21,22,1,0));
    masked_pc=pc; emit(arith(5,24,21,22,1,0));
    invalid_pc=pc; emit(arith(5,25,21,22));
    flag_pc=pc; emit(csr(1,27,0,2));
    last_pc=pc; emit(WFI);
    if (pc>'h300) $fatal(1,"CPU16_STENCIL_PROGRAM_SIZE");
  endtask
  task automatic observe(retire_t r);
    logic [4:0] received, wanted;
    check_pc(r,expected_pc);
    received=r.fflags;
    if (lose_nv) received[4]=0;
    wanted=expected_pc==inexact_pc ? 1 : expected_pc==invalid_pc ? 16 : 0;
    if (r.trap || received!==wanted)
      $fatal(1,"CPU16_STENCIL_FLAGS pc=%x flags=%x expected=%x trap=%b cause=%d",r.pc,received,wanted,r.trap,r.cause);
    if (expected_pc==masked_pc && r.fflags!=0) $fatal(1,"CPU16_STENCIL_MASK");
    if (expected_pc==flag_pc) check_rd(r,17);
    if (r.insn[6:0]==7'h57 && r.insn[14:12]==1 && r.insn[26]) reductions++;
    if (expected_pc==last_pc) done=1;
    expected_pc+=4;
    issued++;
  endtask
  always @(posedge clk) if (rst_n) begin
    if (accepted && req.kind==MEM_WRITE) begin
      if (stores>=N+4 || addr!=location[stores] || req.size!=(d ? 3 : 2) ||
          req.wstrb!==(d ? 8'hff : (8'h0f<<addr[2:0])) ||
          (d ? req.wdata : {32'd0,req.wdata[32*addr[2]+:32]})!==payload[stores])
        $fatal(1,"CPU16_STENCIL_WORD index=%0d addr=%h data=%h want=%h",stores,addr,req.wdata,payload[stores]);
      signature=(signature^payload[stores])*64'h100000001b3;
      stores++;
    end
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe(trace[l]);
  end
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    bad_neighbor=$test$plusargs("BAD_NEIGHBOR");
    lose_nv=$test$plusargs("HIDE_NV");
    signature=64'hcbf29ce484222325;
    for (int k=0;k<2;k++) begin
      d=k[0];
      program_image();
      expected_pc=0; done=0; stores=0; issued=0; reductions=0;
      repeat (5) @(negedge clk);
      rst_n=1;
      do @(negedge clk); while (!done);
      if (stores!=N+4 || reductions!=4*blocks+3 || csrs.fcsr[4:0]!=17 ||
          csrs.mstatus[14:13]!=3 || csrs.mstatus[10:9]!=3 || stalled==0)
        $fatal(1,"CPU16_STENCIL_COUNT");
      for (int j=0;j<128;j++) if (mem[OUT/8+j]!==golden[j]) $fatal(1,"CPU16_STENCIL_IMAGE");
      $display("CPU16_STENCIL_CELL width=%0d seed=%0d bits=%0d blocks=%0d stores=%0d reductions=%0d flags=17 records=%0d stalls=%0d cycles=%0d digest=%h",
               WIDTH,seed,bytes*8,blocks,stores,reductions,issued,stalled,cycles,signature);
      rst_n=0;
      @(negedge clk);
    end
    $display("CPU16_STENCIL_PASS width=%0d seed=%0d",WIDTH,seed);
    $finish;
  end
endmodule
