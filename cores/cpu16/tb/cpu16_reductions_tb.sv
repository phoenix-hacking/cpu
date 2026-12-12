`timescale 1ns/1ps
// The oracle uses a scalar exact accumulator for FP and snapshots of logical
// arrays for permutations. Only the command, completion and memory pins are visible.
module cpu16_reductions_tb #(parameter int VLEN=256, LANES=4, WRITE_BANKS=1);
  import cpu16_pkg::*;
  typedef logic [63:0] word_t;
  localparam int G16=0, IUP=1, IDOWN=2, FUP=3, FDOWN=4, USUM=5, OSUM=6, FMIN=7, FMAX=8;
  bit clk, rst_n, offer, ready, valid, accept, req_valid, rsp_valid, rsp_ready, stale;
  always #5 clk=~clk;
  command_t cmd;
  completion_t done;
  request_t req;
  response_t rsp;
  word_t typ;
  logic [15:0] vl, vstart;
  cpu16_core #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(offer),.cmd_ready_o(ready),.cmd_i(cmd),
    .done_valid_o(valid),.done_ready_i(accept),.done_o(done),.req_valid_o(req_valid),
    .req_ready_i(1'b1),.req_o(req),.rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(rsp),
    .stale_o(stale),.vtype_o(typ),.vl_o(vl),.vstart_o(vstart)
  );
  word_t operands[4][16], observed[16], expected[16], rng, digest, scalar, limit;
  logic [4:0] flags;
  logic [15:0] mask;
  int fmt, length, count, first, size, op, vd, rm, pattern, variant, seed, requests, memsize;
  int trials, traps, flag_trials, nv, nx, oflow, empty, controls, groups;
  bit bad_index, reordered, lose_flags, wrong_end, bad_box;
  logic [99:0] hits;

  function automatic word_t random_word();
    rng^=rng<<13; rng^=rng>>7; rng^=rng<<17;
    return rng;
  endfunction
  function automatic word_t boxed(word_t value);
    return size==2 ? {32'hffff_ffff,value[31:0]} : value;
  endfunction
  function automatic word_t number(int slot);
    bit d;
    d=size==3;
    case (slot)
      0: return 0;
      1: return d ? 64'h8000000000000000 : 64'h80000000; // -0
      2: return d ? 64'h3ff0000000000000 : 64'h3f800000;
      3: return d ? 64'h4360000000000000 : 64'h4c800000; // 2^55 or 2^26
      4: return d ? 64'hc360000000000000 : 64'hcc800000;
      5: return d ? 64'h7ff0000000000001 : 64'h7f800001;
      6: return d ? 64'h7ff8000000000011 : 64'h7fc00011;
      7: return d ? 64'h7ff0000000000000 : 64'h7f800000;
      8: return d ? 64'hfff0000000000000 : 64'hff800000;
      9: return d ? 64'h7fefffffffffffff : 64'h7f7fffff;
      default: return 1; // smallest positive subnormal
    endcase
  endfunction
  function automatic logic [31:0] encode(int kind, dest, src, arg, bit vm);
    logic [5:0] fn;
    logic [2:0] form;
    form=1;
    case (kind)
      G16:   begin fn=14; form=0; end
      IUP:   begin fn=14; form=6; end
      IDOWN: begin fn=15; form=6; end
      FUP:   begin fn=14; form=5; end
      FDOWN: begin fn=15; form=5; end
      USUM: fn=1;
      OSUM: fn=3;
      FMIN: fn=5;
      default: fn=7;
    endcase
    return {fn,vm,5'(src),5'(arg),form,5'(dest),7'h57};
  endfunction

  // Independently round every active operation. The chosen implementation
  // for the unordered sum also promises an increasing-index left fold.
  task automatic fold();
    word_t acc;
    logic [31:0] raw;
    cpu05_fp_pkg::result_t step;
    acc=operands[2][0];
    raw={op>=FMIN ? 5'd5 : 5'd0,1'b0,size==3,5'd2,5'd1,
         op>=FMIN ? 3'(op==FMAX) : 3'(rm),5'd3,7'h53};
    for (int i=0;i<length;i++) if (mask[i]) begin
      step=cpu05_fp_pkg::execute(raw,boxed(acc),boxed(operands[1][i]),0,0,0);
      if (step.illegal || step.integer_result) $fatal(1,"CPU16_FOLD_ORACLE");
      acc=step.value & limit;
      flags|=step.flags;
    end
    if (length!=0) expected[0]=acc;
  endtask

  task automatic prepare();
    word_t inserted;
    flags=0;
    limit='1>>(64-(8<<size));
    first=op<USUM && variant==4 ? length/2 : 0;
    case (pattern)
      0: mask='1;
      1: mask=0;
      2: mask=16'haaaa;
      default: mask=16'(random_word());
    endcase
    operands[0][0]=64'(mask[7:0]);
    operands[0][1]=64'(mask[15:8]);
    scalar=random_word();
    if (op inside {FUP,FDOWN}) begin
      scalar=boxed(number(variant+1));
      if (size==2 && variant==3) scalar=64'h123400003f800000;
    end
    for (int i=0;i<count;i++) begin
      for (int a=1;a<4;a++) operands[a][i]=random_word() & limit;
      if (op==G16) case (variant)
        0: operands[2][i]=64'(count)-1-64'(i);
        1: operands[2][i]=(64'(i)+5)%64'(count);
        2: operands[2][i]=64'h100+64'(i);
        3: operands[2][i]=i%2==0 ? 64'hffff : 64'(count);
        default: operands[2][i]=random_word()%64'(count+1);
      endcase
      if (op>=USUM) case (variant)
        0: begin // single-precision or double-precision cancellation after an inexact sum
          operands[2][0]=number(3);
          operands[1][i]=i==1 ? number(4) : number(2);
        end
        1: begin
          operands[2][0]=number(1);
          operands[1][i]=number(i<2 ? i : 10);
        end
        2: begin
          operands[2][0]=number(5);
          operands[1][i]=number(i==0 ? 6 : 2);
        end
        3: begin
          operands[2][0]=number(9);
          operands[1][i]=number(i==0 ? 9 : i==1 ? 8 : i==2 ? 7 : i==4 ? 5 : 1);
        end
        default: ;
      endcase
    end
    for (int i=0;i<count;i++) expected[i]=operands[vd/8][i] & limit;
    inserted=scalar & limit;
    if ((op inside {FUP,FDOWN}) && size==2 && scalar[63:32]!='1) inserted=64'h7fc00000;
    if (op>=USUM) fold();
    else if (!(vd==8 && (op inside {IUP,FUP,G16})) && !(vd==16 && op==G16))
      for (int i=first;i<length;i++) if (mask[i]) begin
        case (op)
          G16: expected[i]=operands[2][i]<64'(count) ? operands[1][operands[2][i][3:0]] : 0;
          IUP,FUP: expected[i]=i==0 ? inserted : operands[1][i-1];
          default: expected[i]=i==length-1 ? inserted : operands[1][i+1];
        endcase
      end
  endtask
  always @(posedge clk) begin
    rsp_valid <= req_valid;
    if (offer && ready) requests<=0;
    if (req_valid) begin
      word_t data;
      if (requests>=16 || req.id.tag!=cmd.tag || req.id.epoch!=cmd.epoch || req.id.field!=0 ||
          req.id.element!=16'(requests) || req.write!=(cmd.insn[6:0]==7'h27) ||
          req.size!=2'(memsize) || req.addr!=cmd.rs1+(64'(requests)<<memsize))
        $fatal(1,"CPU16_FOLD_TRANSFER");
      data=operands[cmd.rs1[9:8]][requests];
      if (bad_index && op==G16 && cmd.rs1=='h200) data&=64'hff;
      if (reordered && op==OSUM && length>=2 && mask[1:0]==3 && cmd.rs1=='h100 && requests<2)
        data=operands[1][1-requests];
      rsp<='{id:req.id,data:data,default:'0};
      if (req.write) observed[requests]<=req.data;
      requests<=requests+1;
    end
    if (rsp_valid && (!rsp_ready || stale)) $fatal(1,"CPU16_FOLD_REPLY");
  end

  task automatic issue(logic [31:0] insn, word_t arg, int n=0, bit trap=0, logic [4:0] want=0, int stall=0);
    completion_t snapshot;
    logic [4:0] seen;
    if (!ready) $fatal(1,"CPU16_FOLD_READY");
    cmd.insn=insn;
    cmd.rs1=arg;
    cmd.tag++;
    cmd.pc=cmd.tag*4;
    offer=1;
    @(negedge clk);
    offer=0;
    while (!valid) @(negedge clk);
    if (done.tag!=cmd.tag || done.epoch!=cmd.epoch || done.pc!=cmd.pc || requests!=n ||
        done.trap!=trap || (trap && (done.cause!=2 || done.tval!=64'(cmd.insn))))
      $fatal(1,"CPU16_FOLD_COMPLETION insn=%h trap=%b wanted=%b vl=%0d vtype=%h",insn,done.trap,trap,vl,typ);
    seen=done.fflags;
    if (lose_flags) seen[4]=0;
    if (seen!==want) $fatal(1,"CPU16_FOLD_FLAGS op=%0d rm=%0d vl=%0d seen=%b wanted=%b",op,rm,vl,seen,want);
    snapshot=done;
    repeat (stall) begin
      @(negedge clk);
      if (!valid || req_valid || done!==snapshot) $fatal(1,"CPU16_FOLD_HOLD");
    end
    accept=1;
    @(negedge clk);
    accept=0;
  endtask
  task automatic configure(int n, t);
    issue({2'b11,10'(t),5'(n),3'd7,5'd2,7'h57},0);
    if (vl!=16'(n) || typ!=64'(t) || vstart!=0) $fatal(1,"CPU16_FOLD_CONFIG");
  endtask
  task automatic memory(bit store, int regno, sz);
    logic [2:0] width;
    memsize=sz;
    width=sz==0 ? 0 : 3'(sz+4);
    issue({7'd1,5'(regno==0 ? 11 : 0),5'd1,width,5'(regno),store ? 7'h27 : 7'h07},
          64'(regno)*32,regno==0 ? count/8 : count);
  endtask

  task automatic run_case(int position);
    bit trap;
    word_t delivered;
    trap=(vd==8 && (op inside {G16,IUP,FUP})) || (vd==16 && op==G16);
    prepare();
    configure(count,fmt);
    memory(0,0,0);
    memory(0,8,size);
    memory(0,16,op==G16 && !trap ? 1 : size);
    if (vd==24) memory(0,24,size);
    configure(length,fmt);
    if (first>0) issue(32'h00809073,64'(first));
    cmd.frm=3'(rm);
    delivered=scalar;
    if (bad_box && op==FUP && size==2) delivered=boxed(scalar);
    issue(encode(op,vd,8,16,pattern==0),delivered,0,trap,flags,1+(position%3));
    if (vl!=16'(length) || typ!=64'(fmt) || vstart!=(trap ? 16'(first) : 0)) $fatal(1,"CPU16_FOLD_CSR");
    configure(count,fmt);
    memory(1,vd,size);
    if (wrong_end && op==IDOWN && length>0) observed[length-1]^=1;
    for (int i=0;i<count;i++) begin
      if (observed[i]!==expected[i])
        $fatal(1,"CPU16_FOLD_DATA op=%0d len=%0d size=%0d vd=%0d i=%0d rm=%0d variant=%0d pattern=%0d got=%h expected=%h",
               op,length,size,vd,i,rm,variant,pattern,observed[i],expected[i]);
      digest=(digest^observed[i])*64'h100000001b3;
    end
    digest=(digest^64'(flags))*64'h100000001b3;
    if (trap) traps++;
    if (flags!=0) flag_trials++;
    if (flags[4]) nv++;
    if (flags[2]) oflow++;
    if (flags[0]) nx++;
    if (op>=USUM && length!=0 && pattern==1) empty++;
    if (hits[position]) $fatal(1,"CPU16_FOLD_DUPLICATE");
    hits[position]=1;
    trials++;
  endtask

  task automatic reserved_tests();
    // An e8/m8 data group would need sixteen index registers.
    configure(4,3);
    issue(encode(G16,24,8,16,1),0,0,1); controls++;
    // e8/m2 requires a four-register index group. Check alignment,
    // partial overlap, and same register read at two incompatible widths.
    configure(4,1);
    issue(encode(G16,24,8,18,1),0,0,1); controls++;
    issue(encode(G16,18,8,16,1),0,0,1); controls++;
    issue(encode(G16,24,8,8,1),0,0,1); controls++;
    for (int k=FUP;k<=FMAX;k++) begin
      configure(4,8);
      issue(encode(k,24,8,16,1),0,0,1); controls++;
      configure(4,16);
      for (int mode=5;mode<=7;mode++) begin
        cmd.frm=3'(mode);
        issue(encode(k,24,8,16,1),0,0,1); controls++;
      end
      cmd.frm=0;
      if (k>=USUM) begin
        issue(32'h00809073,1);
        issue(encode(k,24,8,16,1),0,0,1); controls++;
        if (vstart!=1) $fatal(1,"CPU16_FOLD_RESTART");
      end
    end
  endtask

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    bad_index=$test$plusargs("INDEX8");
    lose_flags=$test$plusargs("NO_NV");
    reordered=$test$plusargs("SWAP_ORDER");
    wrong_end=$test$plusargs("BAD_END");
    bad_box=$test$plusargs("IGNORE_BOX");
    cmd='0; cmd.epoch=1;
    rng=64'h123456789abcd000|64'(seed);
    digest=64'hcbf29ce484222325;
    repeat (4) @(negedge clk);
    rst_n=1;
    @(negedge clk);
    reserved_tests();
    for (int span=0;span<2;span++) for (int sz=0;sz<4;sz++) for (int k=0;k<=FMAX;k++) begin
      if (k>=FUP && sz<2) continue;
      count=8<<span;
      size=sz; op=k;
      fmt=(size<<3)|((size+span-(VLEN==128 ? 1 : 2))&7);
      for (int mode=0;mode<(k>=USUM ? 5 : 1);mode++) for (int dest=0;dest<3;dest++) begin
        if (k>=IUP && k<=FDOWN && dest==2) continue;
        rm=mode;
        vd=dest==0 ? 24 : dest==1 ? 8 : 16;
        hits=0;
        for (int m=0;m<4;m++) for (int v=0;v<5;v++) for (int t=0;t<5;t++) begin
          pattern=m; variant=v;
          case (t)
            0: length=0;
            1: length=1;
            2: length=count/2;
            3: length=count-1;
            default: length=count;
          endcase
          run_case((m*5+v)*5+t);
        end
        groups++;
        $display("CPU16_FOLD_CELL max=%0d sew=%0d op=%0d rm=%0d dest=%0d hits=%h",count,8<<size,op,rm,dest,hits);
        $fflush();
      end
    end
    $display("CPU16_FOLD_PASS vlen=%0d lanes=%0d banks=%0d seed=%0d groups=%0d trials=%0d traps=%0d reserved=%0d flagged=%0d nv=%0d nx=%0d of=%0d masked=%0d digest=%h",
             VLEN,LANES,WRITE_BANKS,seed,groups,trials,traps,controls,flag_trials,nv,nx,oflow,empty,digest);
    $finish;
  end
  initial begin
    repeat (10000000) @(posedge clk);
    $fatal(1,"CPU16_FOLD_TIMEOUT");
  end
endmodule
