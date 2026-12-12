`timescale 1ns/1ps
// Shared binary32/binary64 element unit. The exact 106-bit product and the
// addend are aligned at bit 126. Only the smaller term can lose bits. With
// close exponents both terms fit exactly, including deep FMA cancellation.
module cpu16_fp_lane (
  input logic [5:0] fn_i,
  input logic double_i, scalar_i,
  input logic [2:0] frm_i,
  input logic [63:0] vs2_i, vs1_i, vd_i,
  output logic [63:0] data_o,
  output logic [4:0] flags_o
);
  typedef struct packed {
    logic sign, inf, nan, snan, zero;
    logic [52:0] sig;
    int power;
  } operand_t;
  typedef logic [127:0] wide_t;
  typedef struct packed {
    logic [63:0] bits;
    logic [4:0] flags;
  } answer_t;

  function automatic operand_t split(input logic [63:0] raw, input logic d);
    operand_t v;
    int e;
    e = d ? int'(raw[62:52]) : int'(raw[30:23]);
    v.sign = d ? raw[63] : raw[31];
    v.sig = d ? {1'b0,raw[51:0]} : {30'd0,raw[22:0]};
    v.inf = e == (d ? 2047 : 255) && v.sig == 0;
    v.nan = e == (d ? 2047 : 255) && v.sig != 0;
    v.snan = v.nan && !(d ? raw[51] : raw[22]);
    v.zero = e == 0 && v.sig == 0;
    if (e != 0) v.sig[d ? 52 : 23] = 1;
    v.power = (e == 0 ? 1 : e) - (d ? 1075 : 150);
    return v;
  endfunction

  function automatic int msb(input wide_t val);
    int n;
    n = 0;
    for (int i=0; i<128; i++) if (val[i]) n = i;
    return n;
  endfunction

  // Preserve a sticky bit even when the exponent gap exceeds the word.
  function automatic wide_t jam(input wide_t val, input int distance);
    wide_t q;
    q = val >> distance;
    q[0] |= (q << distance) != val;
    return q;
  endfunction

  function automatic answer_t calculate(
      input logic [5:0] fn, input logic d, scalar_src, input logic [2:0] rm,
      input logic [63:0] vs2, vs1, old_vd);
    operand_t x,y,z;
    answer_t r;
    logic ps, zs, sign_bit, invalid, product_inf, round_up, inexact;
    logic [63:0] one, infinity, qnan, rhs, sign_mask, fraction;
    logic [105:0] product;
    wide_t p, a, total;
    logic [56:0] shifted;
    logic tiny, crosses_boundary;
    logic [53:0] q;
    int ep, ea, top, base, exponent, precision, bias, cut, be;
    r = '0;
    one = d ? 64'h3ff0000000000000 : 64'h3f800000;
    infinity = d ? 64'h7ff0000000000000 : 64'h7f800000;
    qnan = d ? 64'h7ff8000000000000 : 64'h7fc00000;
    sign_mask = d ? 64'h8000000000000000 : 64'h80000000;
    rhs = scalar_src && !d && !(&vs1[63:32]) ? qnan : vs1;

    // Express all forms as a signed product plus a signed addend. Fused
    // forms 0x28..2b overwrite a multiplicand, 0x2c..2f the addend.
    x = split(vs2,d);
    y = split(rhs,d);
    z = split(old_vd,d);
    case (fn)
      6'h05,6'h07: begin
        // FMIN/FMAX select a number over a NaN. Flipping the sign
        // bit for positives and complementing negatives orders -0 below +0.
        logic [63:0] a_key, b_key;
        a_key = (x.sign ? ~vs2 : vs2 ^ sign_mask);
        b_key = (y.sign ? ~rhs : rhs ^ sign_mask);
        if (!d) begin
          a_key[63:32] = 0;
          b_key[63:32] = 0;
        end
        r.flags[4] = x.snan || y.snan;
        if (x.nan && y.nan) r.bits = qnan;
        else if (x.nan) r.bits = rhs;
        else if (y.nan) r.bits = vs2;
        else r.bits = ((a_key < b_key) ^ fn[1]) ? vs2 : rhs;
        return r;
      end
      6'h00,6'h01,6'h02,6'h03,6'h27: begin
        y = split(one,d);
        z = split(rhs,d);
        x.sign ^= fn == 6'h27;
        z.sign ^= fn == 6'h02;
      end
      6'h24: begin
        z = '0;
        z.zero = 1;
        z.sign = x.sign ^ y.sign;
      end
      default: begin
        if (!fn[2]) begin
          x = split(old_vd,d);
          z = split(vs2,d);
        end
        x.sign ^= fn[0];
        z.sign ^= fn[1] ^ fn[0];
      end
    endcase
    ps = x.sign ^ y.sign;
    zs = z.sign;
    product_inf = (x.inf || y.inf) && !x.nan && !y.nan;
    invalid = x.snan || y.snan || z.snan || (x.zero && y.inf) ||
              (x.inf && y.zero) || (product_inf && z.inf && ps != zs);
    if (invalid || x.nan || y.nan || z.nan) begin
      r.bits = qnan;
      r.flags[4] = invalid;
      return r;
    end
    if (product_inf || z.inf) begin
      r.bits = infinity | ((product_inf ? ps : zs) ? sign_mask : 0);
      return r;
    end

    product = 106'(x.sig) * 106'(y.sig);
    ep = x.power + y.power + msb(wide_t'(product));
    ea = z.power + msb(wide_t'(z.sig));
    p = wide_t'(product) << (126-msb(wide_t'(product)));
    a = wide_t'(z.sig) << (126-msb(wide_t'(z.sig)));
    base = (ep >= ea || z.zero) && p != 0 ? ep : ea;
    if (ep < base) p = jam(p,base-ep);
    if (ea < base) a = jam(a,base-ea);
    sign_bit = p >= a ? ps : zs;
    if (ps == zs) total = p + a;
    else begin
      total = p >= a ? p-a : a-p;
      if (total == 0) sign_bit = rm == 2;
    end
    r.bits = sign_bit ? sign_mask : 0;
    if (total == 0) return r;

    precision = d ? 53 : 24;
    bias = d ? 1023 : 127;
    top = msb(total);
    exponent = base + top - 126;
    tiny = exponent < 1-bias;
    if (tiny) exponent = 1-bias;
    cut = exponent - base + 126 - (precision-1);
    // Tininess after rounding uses an unbounded exponent (IEEE 754
    // section 7.5). Below the smallest normal, a precision-width ulp
    // at the boundary is HALF a subnormal ulp. Keep the quarter bit
    // separately to distinguish rounding across those two boundaries.
    shifted = 57'(cut >= 3 ? jam(total,cut-3) : total << (3-cut));
    q = shifted[56:3];
    inexact = |shifted[2:0];
    crosses_boundary = 0;
    case (rm)
      0,4: begin
        round_up = shifted[2] && (rm == 4 || (|shifted[1:0]) || q[0]);
        crosses_boundary = shifted[1];
      end
      2,3: begin
        round_up = (sign_bit == (rm == 2)) && inexact;
        crosses_boundary = round_up && (|shifted[1:0]);
      end
      default: round_up = 0;
    endcase
    if (tiny && shifted[2] && crosses_boundary &&
        q == ((54'd1 << (precision-1))-1)) tiny = 0;
    q = q + 54'(round_up);
    if (q[precision]) begin
      q = q >> 1;
      exponent++;
    end
    if (exponent > bias) begin
      r.flags = 5'b00101;
      r.bits |= (rm == 1 || (rm == 2 && !sign_bit) || (rm == 3 && sign_bit))
                ? infinity - 1 : infinity;
      return r;
    end
    be = q[precision-1] ? exponent+bias : 0;
    fraction = 64'(q) & ((64'd1 << (precision-1))-1);
    r.bits |= (64'(be) << (precision-1)) | fraction;
    r.flags[0] = inexact;
    r.flags[1] = inexact && tiny;
    return r;
  endfunction

  assign {data_o,flags_o} = calculate(fn_i,double_i,scalar_i,frm_i,vs2_i,vs1_i,vd_i);
endmodule
