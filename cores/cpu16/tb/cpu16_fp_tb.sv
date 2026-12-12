`timescale 1ns/1ps
// All inputs enter by command or memory. Read back four complete elements
// after every operation, including prestart, masked and tail destinations.
module cpu16_fp_tb #(parameter int VLEN=256, LANES=2, WRITE_BANKS=2);
  import cpu16_pkg::*;
  import cpu16_test_pkg::*;
  import cpu16_fp_reference::*;
  localparam int CLASSES=20;
  localparam int FNS[12]='{0,2,36,39,40,41,42,43,44,45,46,47};
  bit clk;
  always #5 clk=~clk;
  cpu16_if bus(clk);
  cpu16_fixture #(.VLEN(VLEN),.LANES(LANES),.WRITE_BANKS(WRITE_BANKS)) fixture(bus);
  word_t tag, digest, random_state;
  int seed, checked, witnesses, controls, active, accrued, boundary;
  logic [CLASSES-1:0] hits[2][12][2][5][2];
  completion_t retired;
  always @(posedge clk) if (bus.done_valid && bus.done_ready) retired <= bus.done;

  function automatic word_t next_word();
    random_state ^= random_state << 13;
    random_state ^= random_state >> 7;
    random_state ^= random_state << 17;
    return random_state;
  endfunction

  function automatic word_t readback(int addr, int bytes);
    word_t value;
    value=0;
    for (int j=0;j<bytes;j++) value[8*j+:8]=bus.backing[addr+j];
    return value;
  endfunction

  task automatic put(int addr, int bytes, word_t value);
    for (int j=0;j<bytes;j++) bus.backing[addr+j]=value[8*j+:8];
  endtask

  // Special cases outside the class matrix cover illegal rounding modes,
  // all-inactive bodies, scalar boxing and destructive register aliasing.
  task automatic trial(bit d, int opnum, bit vf, int rm, bit masked, int kind);
    int fn, bytes, count, start, vd, w;
    bit illegal, enabled;
    word_t one, half, half_ulp, signbit, inf, snan, qnan, width_bits;
    word_t x, y, z, scalar, expected[4], actual, arg, addend;
    logic [4:0] flags;
    logic [31:0] inst;
    step_t item;
    cpu05_fp_pkg::result_t result;
    fn=FNS[opnum];
    bytes=d ? 8 : 4;
    w=d ? 7 : 6;
    signbit=d ? 64'h8000000000000000 : 64'h80000000;
    width_bits=d ? '1 : 64'hffffffff;
    one=d ? 64'h3ff0000000000000 : 64'h3f800000;
    half=d ? 64'h3fe0000000000000 : 64'h3f000000;
    half_ulp=d ? 64'h3ca0000000000000 : 64'h33800000;
    inf=d ? 64'h7ff0000000000000 : 64'h7f800000;
    snan=inf+17;
    qnan=inf+(d ? 64'h8000000000000 : 64'h400000)+53;
    x=one;
    y=one;
    z=one;
    case(kind)
      0: x=0;
      1: begin x=signbit; y=signbit; z=signbit; end
      2: begin x=1; y=half; z=0; end  // halfway to the smallest subnormal
      3: begin x=(d ? 64'h10000000000000 : 64'h800000)-1; y=1; end
      4: begin x=d ? 64'h10000000000000 : 64'h800000; y=one-1; z=0; end
      5: begin x=inf-1; y=inf-1; z=inf-1; end
      6: begin x=signbit|(inf-1); y=one+(one-half); z=one; end
      7: x=inf;
      8: begin x=inf|signbit; y=inf; z=inf; end
      9: x=qnan|signbit;
      10: x=snan;
      11: begin x=0; y=inf; z=qnan; end
      12: begin x=one; y=half_ulp; z=half_ulp; end
      13: begin x=one+1; y=half_ulp; end
      14: begin x=signbit|one; y=half_ulp|signbit; end
      15: begin x=one; y=signbit|one; end
      16: begin x=one+1; y=one-2; z=one|signbit; end
      17: begin x=1; y=signbit|1; z=signbit|1; end
      18: begin x=one; y=snan; z=qnan; end
      19: begin x=one; y=qnan; z=snan; end
      20: begin x=next_word()&width_bits; y=next_word()&width_bits; z=next_word()&width_bits; end
      21,22,23: begin x=snan; z=one; end
      24: begin x=one; y=one; end
      25: begin x=one+1; y=one-2; end
      26: begin x=snan; y=one; end
      27,28: begin
        x=1;
        y=kind==27 ? (d ? 64'h3fe8000000000000 : 64'h3f400000)
                   : (d ? 64'h3fe4000000000000 : 64'h3f200000);
        z=(d ? 64'h10000000000000 : 64'h800000)-1;
      end
      default: $fatal(1,"CPU16_FP_UNKNOWN_CASE");
    endcase
    scalar=(kind==24) ? y : boxed(y,d);
    count=kind==21 ? 0 : 3;
    start=kind==22 ? 3 : 1;
    vd=kind==25 ? 8 : 12;
    illegal=rm>4;
    flags=0;
    put(0,1,kind==23 ? 0 : 2);
    for (int i=0;i<4;i++) begin
      arg=i==1 ? x : snan;
      addend=i==1 ? z : one+word_t'(i);
      put(64+bytes*i,bytes,arg);
      put(128+bytes*i,bytes,y);
      put(192+bytes*i,bytes,addend);
      put(256+bytes*i,bytes,~arg);
      expected[i]=vd==8 ? arg : addend;
      enabled=!illegal && i>=start && i<count && (!masked || (i==1 && kind!=23));
      if (enabled) begin
        result=cpu16_fp_reference::reference(fn,d,rm,arg,vf ? scalar : boxed(y,d),expected[i]);
        expected[i]=result.value;
        flags |= result.flags;
        active++;
      end
    end
    for (int step=0;step<10;step++) begin
      item='0;
      item.pattern=6;
      case (step)
        0,5,8: inst={2'b11,10'(d ? 25 : 17),5'(step==5 ? count : 4),3'd7,5'd1,7'h57};
        1: inst={7'd1,5'd11,5'd1,3'd0,5'd0,7'h07}; // vlm.v v0
        2,3,4: begin
          item.cmd.rs1=64'(step-1)*64;
          inst={7'd1,5'd0,5'd1,3'(w),5'(4+step*2),7'h07};
        end
        6: inst={12'h008,5'(start),3'd5,5'd0,7'h73};
        7: begin
          inst={6'(fn),!masked,5'd8,5'(vf ? 5 : 10),3'(vf ? 5 : 1),5'(vd),7'h57};
          item.cmd.rs1=scalar;
          item.cmd.frm=3'(rm);
        end
        default: begin
          item.cmd.rs1=256;
          inst={7'd1,5'd0,5'd1,3'(w),5'(vd),7'h27};
        end
      endcase
      tag++;
      item.cmd.epoch=1;
      item.cmd.tag=tag;
      item.cmd.pc=tag*4;
      item.cmd.insn=inst;
      bus.execute(item);
      if (retired.tag!==tag || retired.epoch!=1 || retired.pc!=tag*4 ||
          retired.trap!==(step==7 && illegal) || (retired.trap &&
          (retired.cause!=2 || retired.tval!=64'(inst)))) $fatal(1,"CPU16_FP_OWNER step=%d insn=%h",step,inst);
      if (retired.fflags!==(step==7 ? flags : 0))
        $fatal(1,"CPU16_FP_FLAGS fn=%h d=%b vf=%b rm=%d masked=%b case=%d got=%h want=%h",
               fn,d,vf,rm,masked,kind,retired.fflags,flags);
      // Independent constants for a rounded normal with and without UF.
      if (step==7 && masked && rm==0 &&
          ((kind==4 && fn==36 && !vf) || kind==27 || kind==28)) begin
        if (retired.fflags!==(kind==27 ? 5'h01 : 5'h03)) $fatal(1,"CPU16_FP_TININESS");
        boundary++;
      end
      if (step==7 && (bus.vstart!=(illegal ? start : 0) || bus.vl!=count || retired.rd!=0))
        $fatal(1,"CPU16_FP_CONTEXT");
    end
    for (int i=0;i<4;i++) begin
      actual=readback(256+bytes*i,bytes);
      if (actual!==expected[i])
        $fatal(1,"CPU16_FP_DATA fn=%h d=%b vf=%b rm=%d masked=%b case=%d lane=%d x=%h y=%h z=%h got=%h want=%h",
               fn,d,vf,rm,masked,kind,i,x,y,z,actual,expected[i]);
      digest=(digest^actual)*64'h100000001b3;
    end
    digest=(digest^64'(flags))*64'h100000001b3;
    if (masked && rm==0 && ((kind==4 && fn==36 && !vf) || kind==27 || kind==28) &&
        readback(256+bytes,bytes)!==(d ? 64'h10000000000000 : 64'h800000))
      $fatal(1,"CPU16_FP_MIN_NORMAL");
    if (kind==16 && fn==44 && rm==0) begin
      // (1+ulp)*(1-ulp) - 1 is exactly -ulp^2. Two roundings give zero.
      if (readback(256+bytes,bytes)!==(d ? 64'hb970000000000000 : 64'ha8800000))
        $fatal(1,"CPU16_FP_NOT_FUSED");
      witnesses++;
    end
    if (kind<CLASSES) hits[d][opnum][vf][rm][masked][kind]=1;
    if (kind>20) controls++;
    checked++;
    accrued |= int'(flags);
  endtask

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=1;
    random_state=64'h9e3779b97f4a7c15 ^ 64'(seed);
    digest=64'hcbf29ce484222325;
    bus.seed=seed;
    bus.vlen=VLEN;
    bus.initialize();
    for (int d=0;d<2;d++) begin
      for (int op=0;op<12;op++) for (int vf=0;vf<2;vf++) begin
        if (op==3 && !vf) continue;
        for (int rm=0;rm<5;rm++) for (int masked=0;masked<2;masked++) begin
          for (int k=0;k<CLASSES+4;k++) trial(d,op,vf,rm,masked,k<CLASSES ? k : 20);
          if (!(&hits[d][op][vf][rm][masked])) $fatal(1,"CPU16_FP_CROSS");
          $display("CPU16_FP_CELL sew=%0d fn=%0d vf=%0d rm=%0d masked=%0d hits=%05h",
                   32<<d,FNS[op],vf,rm,masked,hits[d][op][vf][rm][masked]);
        end
        if (op==8 && !vf) for (int k=27;k<=28;k++) trial(d,op,vf,0,1,k);
        for (int k=21;k<=25;k++) if (k!=24 || (vf && !d)) trial(d,op,vf,0,1,k);
        for (int rm=5;rm<=7;rm++) trial(d,op,vf,rm,0,26);
      end
    end
    if (witnesses!=8 || accrued!=23 || boundary!=6) $fatal(1,"CPU16_FP_BINS");
    $display("CPU16_FP_PASS vlen=%0d lanes=%0d banks=%0d seed=%0d checks=%0d elements=%0d controls=%0d fused=%0d boundary=%0d flags=%h digest=%016h",
             VLEN,LANES,WRITE_BANKS,seed,checked,active,controls,witnesses,boundary,accrued[4:0],digest);
    $finish;
  end
endmodule
