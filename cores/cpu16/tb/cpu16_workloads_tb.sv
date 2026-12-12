`timescale 1ns/1ps
// Small executable RV64 programs. All loops, pointer updates and length
// decisions execute on CPU16. The checker uses the original input arrays.
module cpu16_workloads_tb #(parameter int WIDTH=4, VLEN=256, LANES=2);
  `include "tb/cpu16_program.svh"
  localparam int SAXPY=0, PAIRS=1, INDEXED=2, REDUCTION=3, FILTER=4, REVERSE=5, SCALAR=6;
  localparam int A='h1ff0, B='h2ff8, OUT='h3ff4, META='h5000;
  localparam logic [31:0] GUARD=32'hbadd_cafe;
  int kernel, n, loop_pc, branch_pc, end_pc, expected_pc;
  int iterations, remaining, length, writes, wanted_writes, records, cases, total_cycles;
  int stream_addr[128];
  logic [31:0] stream_word[128], image[128];
  bit done;
  assign irq=0;
  assign inject=0;

  function automatic logic [31:0] regop(int rd, lhs, rhs, bit subtract=0);
    return {1'b0,subtract,5'd0,5'(rhs),5'(lhs),3'd0,5'(rd),7'h33};
  endfunction
  function automatic logic [31:0] slli(int rd, rs, shift);
    return {12'(shift),5'(rs),3'd1,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] bnez(int rs, delta);
    return {delta[12],delta[10:5],5'd0,5'(rs),3'd1,delta[4:1],delta[11],7'h63};
  endfunction
  function automatic logic [31:0] vset(int rd, rs);
    return {12'd16,5'(rs),3'd7,5'(rd),7'h57}; // e32,m1,tu,mu
  endfunction
  function automatic logic [31:0] arith(int op, vd, vs2, vs1, form=0);
    return {6'(op),1'b1,5'(vs2),5'(vs1),3'(form),5'(vd),7'h57};
  endfunction
  // Exact encoding for the small signed integers used by SAXPY. No
  // simulator floating-point conversions or DUT arithmetic are involved.
  function automatic logic [31:0] single_bits(int x);
    int top;
    logic [31:0] mag, norm;
    if (x==0) return 0;
    mag=x<0 ? -x : x;
    top=0;
    for (int i=0;i<23;i++) if (mag[i]) top=i;
    norm=mag<<(23-top);
    return {x[31],8'(127+top),norm[22:0]};
  endfunction
  function automatic logic [31:0] sample(int i);
    return (32'h8f312bcd*(i+3)) ^ (seed*32'h23da4157) ^ (i<<19);
  endfunction
  function automatic bit selected(int i);
    // Include an entirely empty output chunk between populated chunks.
    return (i/8)%3!=1 && ((i*7+3)%11)<6;
  endfunction
  task automatic put(int p,logic [31:0] value);
    mem[p/8][8*(p%8)+:32]=value;
  endtask
  task automatic expect_store(int index, logic [31:0] value);
    stream_addr[wanted_writes]=OUT+4*index;
    stream_word[wanted_writes]=value;
    image[index]=value;
    wanted_writes++;
  endtask
  task automatic prepare_data();
    int position;
    logic [31:0] sum;
    position=0;
    wanted_writes=0;
    sum=9;
    for (int j=0;j<128;j++) begin
      image[j]=GUARD;
      put(OUT+4*j,GUARD);
    end
    mem['h300/8]=64'h2200; // FS and VS Initial
    mem['h308/8]=BASE+64'(A)+(kernel==REVERSE ? 4*(64'(n)-1) : 0);
    mem['h310/8]=BASE+64'(B);
    mem['h318/8]=BASE+64'(OUT);
    mem['h320/8]=BASE+64'(META);
    mem['h328/8]=64'h40000000; // binary32 factor 2
    mem['h330/8]=9;
    for (int j=0;j<8;j++) begin
      mem[(META+16*j)/8]=0;
      mem[(META+16*j+8)/8]=0;
    end
    for (int i=0;i<n;i++) begin
      int x,y,j;
      logic [31:0] left,right;
      left=sample(i);
      right=sample(i+101);
      x=(i*7+3)%29-14;
      y=(i*13+1)%31-15;
      j=(i*5+1)%n;
      case (kernel)
        SAXPY: begin
          put(A+4*i,single_bits(x)); put(B+4*i,single_bits(y));
          expect_store(i,single_bits(2*x+y));
        end
        PAIRS: begin
          put(A+8*i,left); put(A+8*i+4,right);
          expect_store(2*i,left+right); expect_store(2*i+1,left-right);
        end
        INDEXED: begin
          put(A+4*i,left); put(B+4*i,4*j);
          expect_store(j%4,sample(j)^32'h5a);
        end
        REDUCTION,SCALAR: begin
          put(A+4*i,left);
          sum+=left;
        end
        FILTER: begin
          put(A+4*i,left);
          if (selected(i)) begin
            mem[(META+16*(i/8))/8][i%8]=1;
            mem[(META+16*(i/8)+8)/8]++;
            expect_store(position,left);
            position++;
          end
        end
        REVERSE: begin
          put(A+4*i,left); put(B,32'hffffff83);
          expect_store(i,sample(n-1-i)-125);
        end
        default: $fatal(1,"CPU16_KERNEL_UNKNOWN");
      endcase
    end
    if (kernel inside {REDUCTION,SCALAR}) expect_store(0,sum);
  endtask

  task automatic program_image();
    pc=0;
    emit(32'h0000_0517); // auipc x10,0
    emit(ld(1,10,'h300)); emit(csr('h300,0,1));
    emit(ld(11,10,'h308)); emit(ld(12,10,'h310)); emit(ld(13,10,'h318));
    emit(addi(4,0,n)); // remaining
    case (kernel)
      SAXPY: emit({12'h328,5'd10,3'd2,5'd5,7'h07}); // flw f5
      INDEXED: emit(addi(7,0,'h5a));
      FILTER: emit(ld(14,10,'h320));
      REVERSE: begin emit(addi(7,0,-4)); emit(addi(8,0,0)); end
      REDUCTION: begin
        emit(addi(15,10,'h330)); emit(vseti(1)); emit(vmem(0,9,15));
      end
      SCALAR: emit(addi(9,0,9));
      default: ;
    endcase
    loop_pc=pc;
    if (kernel==SCALAR) begin
      emit({12'd0,5'd11,3'd6,5'd5,7'h03}); // lwu x5,0(x11)
      emit(regop(9,9,5)); emit(addi(11,11,4)); emit(addi(4,4,-1));
    end else begin
      emit(vset(5,4)); // vl returned in x5 drives all pointer updates
      emit(slli(6,5,kernel==PAIRS ? 3 : 2));
      case (kernel)
        SAXPY: begin
          emit(vmem(0,8,11)); emit(vmem(0,9,12));
          emit(arith('h2c,9,8,5,5)); // vfmacc.vf
          emit(vmem(1,9,13)); emit(regop(12,12,6));
        end
        PAIRS: begin
          emit(vmem(0,8,11,1,6,0,0,1)); // vlseg2e32
          emit(arith(0,10,8,9)); emit(arith(2,11,8,9));
          emit(vmem(1,10,13,1,6,0,0,1)); // vsseg2e32
        end
        INDEXED: begin
          emit(vmem(0,8,12));
          emit(vmem(0,9,11,1,6,8,1)); // vluxei32
          emit(arith('h0b,9,9,7,4)); emit(arith(9,8,8,12,3)); // destination offset &= 12
          emit(vmem(1,9,13,1,6,8,3)); // vsoxei32 with collisions
          emit(regop(12,12,6));
        end
        REDUCTION: begin
          emit(vmem(0,8,11)); emit(arith(0,9,8,9,2)); // vredsum.vs, carry v9[0]
        end
        FILTER: begin
          emit(vmem(0,8,11)); emit(vmem(0,0,14,1,0,11));
          emit(arith('h17,9,8,0,2)); // vcompress.vm
          emit(ld(20,14,8)); emit(vset(21,20)); // supplied chunk population
          emit(vmem(1,9,13)); emit(slli(22,21,2)); emit(regop(13,13,22));
          emit(addi(14,14,16));
        end
        REVERSE: begin
          emit(vmem(0,8,11,1,6,7,2)); emit(vmem(0,9,12,1,6,8,2));
          emit(arith(0,10,8,9)); emit(vmem(1,10,13));
        end
        default: $fatal(1,"CPU16_KERNEL_UNKNOWN");
      endcase
      if (kernel!=INDEXED) emit(regop(11,11,6,kernel==REVERSE));
      if (kernel inside {SAXPY,PAIRS,REVERSE}) emit(regop(13,13,6));
      emit(regop(4,4,5,1));
    end
    branch_pc=pc;
    emit(bnez(4,loop_pc-branch_pc));
    if (kernel==REDUCTION) begin emit(vseti(1)); emit(vmem(1,9,13)); end
    if (kernel==SCALAR) emit({7'd0,5'd9,5'd13,3'd2,5'd0,7'h23}); // sw
    if (kernel==SAXPY) emit(csr(1,23,0,2));
    end_pc=pc;
    emit(WFI);
  endtask

  task automatic observe(retire_t r);
    check_pc(r,expected_pc);
    if (r.trap || r.fflags!=0)
      $fatal(1,"CPU16_KERNEL_TRAP kernel=%0d pc=%x cause=%0d flags=%h",kernel,r.pc,r.cause,r.fflags);
    if (expected_pc==loop_pc) begin
      length=kernel==SCALAR ? 1 : (remaining>8 ? 8 : remaining);
      if (kernel!=SCALAR) check_rd(r,64'(length));
      iterations++;
    end
    if (r.insn==vset(21,20)) begin
      int count;
      count=0;
      for (int i=0;i<length;i++) if (selected(n-remaining+i)) count++;
      check_rd(r,64'(count));
    end
    if (r.insn==csr(1,23,0,2)) check_rd(r,0);
    if (expected_pc==end_pc) done=1;
    if (expected_pc==branch_pc) begin
      remaining-=length;
      expected_pc=remaining==0 ? branch_pc+4 : loop_pc;
    end else expected_pc+=4;
    records++;
  endtask
  always @(posedge clk) if (rst_n) begin
    if (accepted && req.kind==MEM_WRITE) begin
      if (writes>=wanted_writes || addr!==stream_addr[writes] || req.size!=2 ||
          req.wstrb!==(8'h0f<<addr[2:0]) || req.wdata[32*addr[2]+:32]!==stream_word[writes])
        $fatal(1,"CPU16_KERNEL_WRITE k=%0d n=%0d i=%0d addr=%h want=%h data=%h want=%h",
               kernel,n,writes,addr,stream_addr[writes],req.wdata,stream_word[writes]);
      writes++;
    end
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe(trace[l]);
  end
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    for (int k=0;k<7;k++) for (int size=0;size<3;size++) begin
      kernel=k;
      n=size==0 ? 1 : size==1 ? 8 : 19;
      prepare_data(); program_image();
      done=0; expected_pc=0; records=0; iterations=0; remaining=n; writes=0;
      repeat (5) @(negedge clk);
      rst_n=1;
      do @(negedge clk); while (!done);
      if (writes!=wanted_writes || remaining!=0 || iterations!=(kernel==SCALAR ? n : (n+7)/8))
        $fatal(1,"CPU16_KERNEL_COUNT");
      for (int j=0;j<128;j++) if (mem[(OUT+4*j)/8][8*((OUT+4*j)%8)+:32]!==image[j])
        $fatal(1,"CPU16_KERNEL_IMAGE kernel=%0d index=%0d",kernel,j);
      $display("CPU16_WORKLOAD_CELL width=%0d kernel=%0d n=%0d loops=%0d stores=%0d records=%0d requests=%0d cycles=%0d",
               WIDTH,kernel,n,iterations,writes,records,requests,cycles);
      total_cycles+=cycles; cases++;
      rst_n=0;
      @(negedge clk);
    end
    $display("CPU16_WORKLOAD_PASS width=%0d seed=%0d cases=%0d cycles=%0d",WIDTH,seed,cases,total_cycles);
    $finish;
  end
endmodule
