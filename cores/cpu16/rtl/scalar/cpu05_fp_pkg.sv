`timescale 1ns/1ps
// Educational exact accumulator: deliberately favors inspectable semantics over
// area/timing. No real/shortreal, DPI, or host floating-point operations.
package cpu05_fp_pkg;
  localparam int FP_BITS=4352;
  localparam int FP_POINT=2200;
  typedef logic [FP_BITS-1:0] big_t;
  typedef struct packed {
    logic sign, zero, inf, nan, snan, subnormal;
    int exponent;
    logic [63:0] significand, raw;
  } number_t;
  typedef struct packed {
    logic [63:0] value;
    logic [4:0] flags;
    logic integer_result, illegal;
  } result_t;

  function automatic logic [63:0] canonical_nan(input logic is_double);
    return is_double ? 64'h7ff8000000000000 : 64'hffffffff7fc00000;
  endfunction
  function automatic logic [63:0] infinity(input logic sign_bit,is_double);
    return is_double ? {sign_bit,11'h7ff,52'b0} : {32'hffffffff,sign_bit,8'hff,23'b0};
  endfunction
  function automatic logic [63:0] zero_bits(input logic sign_bit,is_double);
    return is_double ? {sign_bit,63'b0} : {32'hffffffff,sign_bit,31'b0};
  endfunction
  function automatic number_t unpack(input logic [63:0] bits_i,input logic is_double);
    number_t n;
    logic [63:0] bits;
    int ex;
    n='0;
    bits=(!is_double && bits_i[63:32]!=32'hffffffff) ? canonical_nan(0) : bits_i;
    n.raw=bits;
    if(is_double) begin
      ex=int'(bits[62:52]); n.sign=bits[63];
      n.significand={12'b0,bits[51:0]};
      n.inf=(ex==2047 && bits[51:0]==0);
      n.nan=(ex==2047 && bits[51:0]!=0);
      n.snan=n.nan && !bits[51];
      n.zero=(ex==0 && bits[51:0]==0);
      n.subnormal=(ex==0 && bits[51:0]!=0);
      n.exponent=(ex==0) ? -1074 : ex-1023-52;
      if(ex!=0 && ex!=2047) n.significand[52]=1;
    end else begin
      ex=int'(bits[30:23]); n.sign=bits[31];
      n.significand={41'b0,bits[22:0]};
      n.inf=(ex==255 && bits[22:0]==0);
      n.nan=(ex==255 && bits[22:0]!=0);
      n.snan=n.nan && !bits[22];
      n.zero=(ex==0 && bits[22:0]==0);
      n.subnormal=(ex==0 && bits[22:0]!=0);
      n.exponent=(ex==0) ? -149 : ex-127-23;
      if(ex!=0 && ex!=255) n.significand[23]=1;
    end
    return n;
  endfunction
  // Only finite significand/exponent fields enter this helper.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic big_t magnitude(input number_t n);
  /* verilator lint_on UNUSEDSIGNAL */
    return big_t'(n.significand) << (n.exponent+FP_POINT);
  endfunction
  function automatic logic increment(input logic [2:0] rm,input logic sign_bit,
                                      guard_bit,sticky_bit,odd_bit);
    case(rm)
      0:return guard_bit && (sticky_bit || odd_bit);
      1:return 0;
      2:return sign_bit && (guard_bit || sticky_bit);
      3:return !sign_bit && (guard_bit || sticky_bit);
      4:return guard_bit;
      default:return 0;
    endcase
  endfunction
  function automatic result_t round_float(input big_t mag,input logic sign_bit,
                                           is_double,input logic [2:0] rm,
                                           input logic residual);
    result_t r;
    int top,precision,bias,emin,emax,ex,cut,encoded_ex;
    logic guard_bit,sticky_bit,inexact,tiny,lower;
    logic [64:0] unrestricted;
    logic [64:0] q;
    r='0; r.value=zero_bits(sign_bit,is_double);
    precision=is_double?53:24; bias=is_double?1023:127;
    emin=is_double?-1022:-126; emax=is_double?1023:127;
    top=-1;
    for(int i=0;i<FP_BITS;i++) if(mag[i]) top=i;
    if(top<0 && !residual) return r;
    ex=top-FP_POINT;
    cut=top-(precision-1);
    if(cut<FP_POINT+emin-(precision-1)) cut=FP_POINT+emin-(precision-1);
    q=65'(mag >> cut);
    guard_bit=(cut>0) ? mag[cut-1] : 1'b0;
    sticky_bit=residual;
    for(int i=0;i<FP_BITS;i++) if(i<cut-1) sticky_bit |= mag[i];
    inexact=guard_bit || sticky_bit;
    // Test the rounded magnitude at full precision with an unbounded
    // exponent. One binade below emin is the only possible carry into
    // normal range. The delivered subnormal uses a separate rounding.
    tiny=ex<emin;
    if(ex==emin-1) begin
      lower=residual;
      for(int i=0;i<FP_BITS;i++) if(i<cut-2) lower |= mag[i];
      unrestricted=65'(mag>>(cut-1))+
          65'(increment(rm,sign_bit,mag[cut-2],lower,guard_bit));
      tiny=!unrestricted[precision];
    end
    q=q+65'(increment(rm,sign_bit,guard_bit,sticky_bit,q[0]));
    if(ex<emin) ex=emin;
    if(q[precision]) begin q=q>>1; ex++; end
    if(ex>emax) begin
      r.flags=5'b00101;
      if(rm==0 || rm==4 || (rm==2 && sign_bit) || (rm==3 && !sign_bit))
        r.value=infinity(sign_bit,is_double);
      else r.value=is_double ? {sign_bit,11'h7fe,52'hfffffffffffff} :
                                {32'hffffffff,sign_bit,8'hfe,23'h7fffff};
      return r;
    end
    encoded_ex=q[precision-1] ? ex+bias : 0;
    if(is_double) r.value={sign_bit,11'(encoded_ex),q[51:0]};
    else r.value={32'hffffffff,sign_bit,8'(encoded_ex),q[22:0]};
    r.flags[0]=inexact;
    r.flags[1]=inexact && tiny;
    return r;
  endfunction
  function automatic big_t add_magnitudes(input big_t a,b,input logic sa,sb,
                                          input logic [2:0] rm,output logic sr);
    if(sa==sb) begin sr=sa; return a+b; end
    if(a>b) begin sr=sa; return a-b; end
    if(b>a) begin sr=sb; return b-a; end
    sr=(rm==2); return '0;
  endfunction
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic logic less_than(input number_t a,b);
  /* verilator lint_on UNUSEDSIGNAL */
    logic [63:0] aa,bb;
    if(a.zero && b.zero) return 0;
    if(a.sign!=b.sign) return a.sign;
    aa=a.raw & 64'h7fffffffffffffff;
    bb=b.raw & 64'h7fffffffffffffff;
    return a.sign ? aa>bb : aa<bb;
  endfunction
  function automatic logic [95:0] integer_sqrt(input logic [191:0] n,
                                              output logic residual);
    logic [95:0] root;
    logic [193:0] remainder_value,trial;
    root=0; remainder_value=0;
    for(int i=95;i>=0;i--) begin
      remainder_value=(remainder_value<<2) | 194'(n[i*2+:2]);
      trial=(194'(root)<<2) | 194'd1;
      root=root<<1;
      if(remainder_value>=trial) begin remainder_value-=trial; root[0]=1; end
    end
    residual=(remainder_value!=0);
    return root;
  endfunction
  function automatic result_t fp_to_int(input number_t a,input logic [1:0] kind,
                                         input logic [2:0] rm);
    result_t r;
    big_t mag,whole,limit;
    logic guard_bit,sticky_bit,invalid;
    logic [63:0] v;
    int width;
    r='0; r.integer_result=1;
    width=kind[1]?64:32;
    mag=magnitude(a);
    whole=mag>>FP_POINT;
    guard_bit=mag[FP_POINT-1]; sticky_bit=|mag[FP_POINT-2:0];
    whole+=big_t'(increment(rm,a.sign,guard_bit,sticky_bit,whole[0]));
    if(kind[0]) limit=(big_t'(1)<<width)-1;
    else limit=(big_t'(1)<<(width-1))-(a.sign?big_t'(0):big_t'(1));
    invalid=a.nan || a.inf || whole>limit || (kind[0] && a.sign && whole!=0);
    if(invalid) begin
      r.flags[4]=1;
      if(kind[0]) v=(a.sign && !a.nan) ? 64'b0 : (width==64 ? 64'hffffffffffffffff:64'h00000000ffffffff);
      else if(a.sign && !a.nan) v=width==64?64'h8000000000000000:64'h0000000080000000;
      else v=width==64?64'h7fffffffffffffff:64'h000000007fffffff;
    end else begin
      v=64'(whole);
      if(a.sign) v=-v;
      r.flags[0]=guard_bit || sticky_bit;
    end
    if(width==32) v={{32{v[31]}},v[31:0]};
    r.value=v;
    return r;
  endfunction

  // Register-number fields are decoded by the core, before operand delivery.
  /* verilator lint_off UNUSEDSIGNAL */
  function automatic result_t execute(input logic [31:0] insn,
      input logic [63:0] av,bv,cv,iv,input logic [2:0] frm);
  /* verilator lint_on UNUSEDSIGNAL */
    result_t r;
    number_t a,b,c;
    logic d,sa,sb,sc,sr,residual;
    logic [2:0] rm;
    logic [4:0] group_id;
    logic [6:0] op;
    logic [63:0] v;
    logic [127:0] product;
    logic [191:0] numerator,quotient;
    logic [95:0] square_root;
    big_t ma,mc,m;
    int shift_amount;
    r='0; ma='0; mc='0; m='0; product=0;
    numerator=0; quotient=0; square_root=0; residual=0; sr=0;
    op=insn[6:0]; d=insn[25]; group_id=insn[31:27];
    rm=insn[14:12]==7 ? frm : insn[14:12];
    if(insn[26]) begin r.illegal=1; return r; end
    a=unpack(av,d); b=unpack(bv,d); c=unpack(cv,d);
    sa=a.sign; sb=b.sign; sc=c.sign;
    if(op==7'h43 || op==7'h47 || op==7'h4b || op==7'h4f) begin
      if(rm>4) begin r.illegal=1; return r; end
      sa=a.sign^b.sign^(op==7'h4b || op==7'h4f);
      sc=c.sign^(op==7'h47 || op==7'h4f);
      if((a.inf && b.zero)||(b.inf && a.zero)) begin
        r.value=canonical_nan(d); r.flags[4]=1; return r;
      end
      if(a.nan || b.nan || c.nan) begin
        r.value=canonical_nan(d); r.flags[4]=a.snan||b.snan||c.snan; return r;
      end
      if((a.inf||b.inf)&&c.inf&&sa!=sc) begin r.value=canonical_nan(d); r.flags[4]=1; return r; end
      if(a.inf||b.inf) begin r.value=infinity(sa,d); return r; end
      if(c.inf) begin r.value=infinity(sc,d); return r; end
      product=128'(a.significand)*128'(b.significand);
      ma=big_t'(product)<<(a.exponent+b.exponent+FP_POINT);
      mc=magnitude(c);
      m=add_magnitudes(ma,mc,sa,sc,rm,sr);
      return round_float(m,sr,d,rm,0);
    end
    if(op!=7'h53) begin r.illegal=1; return r; end
    case(group_id)
      5'b00100:begin // sign injection preserves payload, no exception flags
        case(insn[14:12])
          0:sr=b.sign; 1:sr=!b.sign; 2:sr=a.sign^b.sign;
          default:begin r.illegal=1; return r; end
        endcase
        r.value=d?{sr,a.raw[62:0]}:{32'hffffffff,sr,a.raw[30:0]}; return r;
      end
      5'b00101:begin // FMIN/FMAX, signaling NaN raises NV even with numeric result
        if(insn[14:12]>1) begin r.illegal=1; return r; end
        r.flags[4]=a.snan||b.snan;
        if(a.nan && b.nan) r.value=canonical_nan(d);
        else if(a.nan) r.value=b.raw;
        else if(b.nan) r.value=a.raw;
        else if(a.zero && b.zero) r.value=zero_bits(insn[12]?(a.sign&&b.sign):(a.sign||b.sign),d);
        else r.value=(less_than(a,b)^insn[12])?a.raw:b.raw;
        return r;
      end
      5'b10100:begin
        r.integer_result=1;
        if(insn[14:12]>2) begin r.illegal=1; return r; end
        if(a.nan||b.nan) r.flags[4]=(insn[14:12]!=2)||a.snan||b.snan;
        else case(insn[14:12])
          0:r.value=64'(less_than(a,b) || a.raw==b.raw || (a.zero&&b.zero));
          1:r.value=64'(less_than(a,b));
          2:r.value=64'(a.raw==b.raw || (a.zero&&b.zero));
          default:;
        endcase
        return r;
      end
      5'b11100:begin
        r.integer_result=1;
        if(insn[24:20]!=0 || insn[14:12]>1) begin r.illegal=1; return r; end
        if(insn[14:12]==0) r.value=d?av:{{32{av[31]}},av[31:0]}; // raw move bypasses boxing check
        else if(a.nan) r.value=a.snan?64'h100:64'h200;
        else if(a.inf) r.value=a.sign?64'h1:64'h80;
        else if(a.zero) r.value=a.sign?64'h8:64'h10;
        else if(a.subnormal) r.value=a.sign?64'h4:64'h20;
        else r.value=a.sign?64'h2:64'h40;
        return r;
      end
      5'b11110:begin
        if(insn[24:20]!=0 || insn[14:12]!=0) begin r.illegal=1; return r; end
        r.value=d?iv:{32'hffffffff,iv[31:0]}; return r;
      end
      default:;
    endcase
    if(rm>4) begin r.illegal=1; return r; end
    if(group_id==5'b11000) begin
      if(insn[24:22]!=0) begin r.illegal=1; return r; end
      return fp_to_int(a,insn[21:20],rm);
    end
    if(group_id==5'b11010) begin
      if(insn[24:22]!=0) begin r.illegal=1; return r; end
      v=iv;
      if(!insn[21]) v=insn[20]?{32'b0,iv[31:0]}:{{32{iv[31]}},iv[31:0]};
      sr=!insn[20] && v[63];
      if(sr) v=-v;
      return round_float(big_t'(v)<<FP_POINT,sr,d,rm,0);
    end
    if(group_id==5'b01000) begin
      if(insn[24:20]!=(d?5'd0:5'd1)) begin r.illegal=1; return r; end
      a=unpack(av,!d);
      if(a.nan) begin r.value=canonical_nan(d); r.flags[4]=a.snan; return r; end
      if(a.inf) begin r.value=infinity(a.sign,d); return r; end
      return round_float(magnitude(a),a.sign,d,rm,0);
    end
    if(group_id!=0 && group_id!=1 && group_id!=2 && group_id!=3 && group_id!=11) begin
      r.illegal=1; return r;
    end
    if(group_id==11 && insn[24:20]!=0) begin r.illegal=1; return r; end
    if(a.nan || (group_id!=11 && b.nan)) begin
      r.value=canonical_nan(d); r.flags[4]=a.snan || (group_id!=11 && b.snan); return r;
    end
    case(group_id)
      0,1:begin
        sb=b.sign^(group_id==1);
        if(a.inf && b.inf && a.sign!=sb) begin r.value=canonical_nan(d); r.flags[4]=1; return r; end
        if(a.inf) begin r.value=infinity(a.sign,d); return r; end
        if(b.inf) begin r.value=infinity(sb,d); return r; end
        m=add_magnitudes(magnitude(a),magnitude(b),a.sign,sb,rm,sr);
      end
      2:begin
        sr=a.sign^b.sign;
        if((a.inf&&b.zero)||(b.inf&&a.zero)) begin r.value=canonical_nan(d); r.flags[4]=1; return r; end
        if(a.inf||b.inf) begin r.value=infinity(sr,d); return r; end
        product=128'(a.significand)*128'(b.significand);
        m=big_t'(product)<<(a.exponent+b.exponent+FP_POINT);
      end
      3:begin
        sr=a.sign^b.sign;
        if((a.inf&&b.inf)||(a.zero&&b.zero)) begin r.value=canonical_nan(d); r.flags[4]=1; return r; end
        if(a.inf) begin r.value=infinity(sr,d); return r; end
        if(b.inf||a.zero) begin r.value=zero_bits(sr,d); return r; end
        if(b.zero) begin r.value=infinity(sr,d); r.flags[3]=1; return r; end
        numerator=192'(a.significand)<<120;
        quotient=numerator/192'(b.significand);
        residual=(numerator%192'(b.significand))!=0;
        shift_amount=a.exponent-b.exponent-120+FP_POINT;
        m=big_t'(quotient)<<shift_amount;
      end
      11:begin
        if(a.sign&&!a.zero) begin r.value=canonical_nan(d); r.flags[4]=1; return r; end
        if(a.inf) begin r.value=infinity(0,d); return r; end
        if(a.zero) begin r.value=zero_bits(a.sign,d); return r; end
        numerator=192'(a.significand);
        shift_amount=a.exponent;
        if((shift_amount&1)!=0) begin numerator=numerator<<1; shift_amount--; end
        square_root=integer_sqrt(numerator<<120,residual);
        m=big_t'(square_root)<<(shift_amount/2-60+FP_POINT);
        sr=0;
      end
      default:;
    endcase
    return round_float(m,sr,d,rm,residual);
  endfunction
endpackage
