`timescale 1ns/1ps
// Map architectural element semantics to the local scalar exact accumulator.
// This oracle shares no decode, alignment, arithmetic or rounding with the
// bounded-width vector lane. FP32 vector elements must first be NaN-boxed.
package cpu16_fp_reference;
  typedef logic [63:0] word_t;
  function automatic word_t boxed(input word_t x, input bit d);
    return d ? x : {32'hffff_ffff,x[31:0]};
  endfunction
  function automatic cpu05_fp_pkg::result_t reference(
      input int fn, input bit d, input int rm,
      input word_t vs2, rhs, old_vd);
    logic [31:0] raw;
    word_t a,b,c;
    cpu05_fp_pkg::result_t r;
    a=boxed(vs2,d);
    b=rhs;
    c=boxed(old_vd,d);
    raw=0;
    raw[25]=d;
    raw[14:12]=3'(rm);
    raw[6:0]=7'h53;
    case (fn)
      0: raw[31:27]=0;
      2: raw[31:27]=1;
      36: raw[31:27]=2;
      39: begin
        raw[31:27]=1;
        a=rhs;
        b=boxed(vs2,d);
      end
      default: begin
        case (fn)
          40,44: raw[6:0]=7'h43; // FMADD
          41,45: raw[6:0]=7'h4f; // FNMADD
          42,46: raw[6:0]=7'h47; // FMSUB
          43,47: raw[6:0]=7'h4b; // FNMSUB
          default: $fatal(1,"CPU16_FP_UNKNOWN_OPCODE");
        endcase
        if (fn<44) begin
          a=boxed(old_vd,d);
          c=boxed(vs2,d);
        end
      end
    endcase
    r=cpu05_fp_pkg::execute(raw,a,b,c,0,0);
    if (r.illegal || r.integer_result) $fatal(1,"CPU16_FP_ORACLE");
    if (!d) r.value[63:32]=0;
    return r;
  endfunction
endpackage
