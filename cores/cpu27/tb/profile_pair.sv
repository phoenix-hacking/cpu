`timescale 1ns/1ps
// CPU16's workload images, data generator, flow and store checkers, adapted
// to independent address spaces on CPU17's private-provider port. Each
// endpoint has its own timing, program and expected array. No CPU16 DUT.
module profile_pair;
  logic large_done,compact_done;
  workload_pair #(.COMPACT(0)) wide(large_done);
  workload_pair #(.COMPACT(1)) compact(compact_done);
  initial begin
    wait(large_done && compact_done);
    $finish;
  end
endmodule

module workload_pair #(parameter bit COMPACT=0)(output logic passed);
  import cpu17_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  cpu05_pkg::retire_t [7:0] packed_trace;
  logic valid,ready,rv,rr,stale;
  logic [1:0] take,returning,done,commit_ok,selected;
  cpu05_pkg::retire_t trace[2][4];
  request_t req;
  response_t rsp,reply[2];
  int cycles,seed;
  for(genvar h=0;h<2;h++) for(genvar l=0;l<4;l++)
    assign trace[h][l]=packed_trace[4*h+l];
  cpu21_smp_processor #(.COMPACT(COMPACT)) dut(
    .clk_i(clk),.rst_ni(rst_n),.fetch_enable_i(1'b1),.tile_i(0),.epoch_i(32'd17),
    .irq_i('0),.time_i(64'(cycles)),.commit_ready_i(commit_ok),
    .flush_i(0),.freeze_i(0),.writes_i('0),.snoop_i(0),.snoop_addr_i(0),
    .valid_o(valid),.ready_i(ready),.request_o(req),.valid_i(rv),.ready_o(rr),
    .response_i(rsp),.check_xor_i(0),.fault_o(stale),.trace_o(packed_trace));
  // Both providers must be ready before arbitration, keeping ready independent of the winner.
  assign ready=&take;
  assign rv=|returning;
  assign rsp=reply[returning[1]];
  assign selected={rr && returning[1],rr && !returning[1] && returning[0]};
  for (genvar h=0;h<2;h++) begin: hart
    cpu17_workload #(.H(h)) endpoint(.clk,.rst_n,.valid(valid && ready && req.owner.hart==h),
      .packet(req),.ready(take[h]),.rv(returning[h]),.rr(selected[h]),.reply(reply[h]),
      .commit_ok(commit_ok[h]),.trace(trace[h]),.done(done[h]));
  end
  always @(posedge clk) begin
    if (!rst_n) cycles<=0;
    else begin
      cycles<=cycles+1;
      if (stale || cycles>100000) $fatal(1,"G17_INHERITED_TRANSPORT");
    end
  end
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    for (int k=0;k<7;k++) for (int size=0;size<3;size++) begin
      @(negedge clk);
      hart[0].endpoint.prepare(k,size,seed);
      hart[1].endpoint.prepare((k+3)%7,2-size,seed);
      repeat (5) @(negedge clk);
      rst_n=1;
      do @(negedge clk); while (!(&done));
      hart[0].endpoint.verify();
      hart[1].endpoint.verify();
      rst_n=0;
    end
    $display("G17_INHERITED_PASS seed=%0d pairs=21 compact=%0d",seed,COMPACT);
    passed=1;
  end
endmodule

module cpu17_workload #(parameter int H=0, WIDTH=4)(
  input logic clk,rst_n,valid,rr,
  input cpu17_pkg::request_t packet,
  input cpu05_pkg::retire_t trace[WIDTH],
  output cpu17_pkg::response_t reply,
  output logic ready,rv,commit_ok,done);
  import cpu05_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam logic [31:0] WFI=32'h10500073;
  mem_req_t req;
  mem_rsp_t rsp;
  cpu17_pkg::memory_id_t owner;
  logic pending;
  logic [63:0] mem[4096];
  int unsigned seed,rand_q,cycles,delay_q,pc,requests,stalled;
  wire [31:0] addr=req.addr[31:0]-32'h80000000;
  wire accepted=valid && ready;
  assign req=packet.payload;
  assign reply='{owner,rsp};
  always @(posedge clk) if(accepted) owner<=packet.owner;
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
      $fatal(1,"CPU16_PROGRAM_X%0d pc=%x wanted=%h got=%h",r.rd,r.pc,value,r.rd_data);
  endtask
  task automatic check_pc(retire_t r, int offset);
    if ($test$plusargs("TRACE"))
      $display("pc=%x insn=%x trap=%b cause=%x tval=%x rd=%d data=%x",r.pc,r.insn,
               r.trap,r.cause,r.tval,r.rd,r.rd_data);
    if (r.pc!==BASE+64'(offset) || r.insn!==mem[offset/8][(offset%8)*8+:32])
      $fatal(1,"CPU16_PROGRAM_ORDER wanted=%x got=%x",offset,r.pc);
  endtask
  assign ready=rst_n && !pending && !rv && (|rand_q[1:0]);
  assign commit_ok=|rand_q[4:3];
  // A failed physical write has no effect. Capture response identity at
  // acceptance and hold the payload through response backpressure.
  always @(posedge clk) begin
    if (!rst_n) begin
      rand_q<=(seed^H)|32'h8000_0000;
      cycles<=0; requests<=0; stalled<=0;
      pending<=0; rv<=0; rsp<='0;
    end else begin
      cycles<=cycles+1;
      rand_q<={rand_q[30:0],rand_q[31]^rand_q[21]^rand_q[1]^rand_q[0]};
      if (cycles>100000) $fatal(1,"CPU16_PROGRAM_TIMEOUT");
      if (valid && !ready) stalled<=stalled+1;
      if (rv && rr) rv<=0;
      if (pending) begin
        if (delay_q==0) begin pending<=0;rv<=1;end
        else delay_q<=delay_q-1;
      end
      if (accepted) begin
        if (req.addr<BASE || req.addr>=BASE+'h8000 ||
            !(req.kind inside {MEM_READ,MEM_WRITE})) $fatal(1,"CPU16_PROGRAM_ADDRESS %x",req.addr);
        requests<=requests+1;
        pending<=1;delay_q<=32'(rand_q[7:6]);
        rsp<='{id:req.id,rdata:mem[addr/8],error:0,sc_success:0};
        if (req.kind==MEM_WRITE)
          for(int b=0;b<8;b++) if(req.wstrb[b]) mem[addr/8][8*b+:8]<=req.wdata[8*b+:8];
      end
    end
  end
  localparam int SAXPY=0, PAIRS=1, INDEXED=2, REDUCTION=3, FILTER=4, REVERSE=5, SCALAR=6;
  localparam int A='h1ff0, B='h2ff8, OUT='h3ff4, META='h5000;
  localparam logic [31:0] GUARD=32'hbadd_cafe;
  int kernel, n, loop_pc, branch_pc, end_pc, expected_pc;
  int iterations, remaining, length, writes, wanted_writes, records;
  int stream_addr[128];
  logic [31:0] stream_word[128], image[128];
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
  task automatic prepare(int k,size,s);
    seed=s;
    kernel=k;
    n=size==0 ? 1 : size==1 ? 8 : 19;
    prepare_data(); program_image();
    done=0; expected_pc=0; records=0; iterations=0; remaining=n; writes=0;
  endtask
  task automatic verify();
      if (writes!=wanted_writes || remaining!=0 || iterations!=(kernel==SCALAR ? n : (n+7)/8))
        $fatal(1,"CPU16_KERNEL_COUNT");
      for (int j=0;j<128;j++) if (mem[(OUT+4*j)/8][8*((OUT+4*j)%8)+:32]!==image[j])
        $fatal(1,"CPU16_KERNEL_IMAGE kernel=%0d index=%0d",kernel,j);
      $display("G17_CELL hart=%0d kernel=%0d n=%0d loops=%0d stores=%0d records=%0d requests=%0d cycles=%0d",
               H,kernel,n,iterations,writes,records,requests,cycles);
  endtask
endmodule
