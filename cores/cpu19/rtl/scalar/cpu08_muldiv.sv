`timescale 1ns/1ps
// One bit per clock multiplication and restoring division. Result ownership
// survives ordinary squash; the backend drains a stale lifetime token.
module cpu08_muldiv(
  input logic clk_i,rst_ni,
  input cpu08_pkg::issue_t issue_i,
  output logic ready_o,
  output cpu08_pkg::result_t result_o,
  input logic result_ready_i
);
  import cpu08_pkg::*;
  import cpu05_pkg::*;
  logic busy_q,word_q,multiply_q,negative_q,negative_remainder_q;
  logic a_negative_q,b_negative_q;
  logic [2:0] operation_q;
  logic [6:0] remaining_q;
  logic [127:0] product_q,multiplicand_q;
  logic [63:0] multiplier_q,quotient_q,divisor_q,a_q,b_q;
  logic [64:0] remainder_q;
  result_t response_q;
  assign ready_o=!busy_q&&!response_q.valid;
  assign result_o=response_q;
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      busy_q<=0;response_q<='0;word_q<=0;multiply_q<=0;negative_q<=0;negative_remainder_q<=0;
      a_negative_q<=0;b_negative_q<=0;operation_q<=0;remaining_q<=0;
      product_q<=0;multiplicand_q<=0;multiplier_q<=0;quotient_q<=0;divisor_q<=0;remainder_q<=0;a_q<=0;b_q<=0;
    end else begin
      if(response_q.valid&&result_ready_i)response_q.valid<=0;
      if(issue_i.valid&&ready_o)begin
        logic is_word,is_signed,sign_a,sign_b;
        logic [63:0] a,b,magnitude_a,magnitude_b;
        is_word=issue_i.uop.insn[6:0]==7'h3b;
        is_signed=!issue_i.uop.insn[12];
        a=is_word?{32'b0,issue_i.operand[0][31:0]}:issue_i.operand[0];
        b=is_word?{32'b0,issue_i.operand[1][31:0]}:issue_i.operand[1];
        sign_a=is_signed&&(is_word?a[31]:a[63]);sign_b=is_signed&&(is_word?b[31]:b[63]);
        magnitude_a=sign_a?(is_word?{32'b0,(~a[31:0]+32'd1)}:(~a+64'd1)):a;
        magnitude_b=sign_b?(is_word?{32'b0,(~b[31:0]+32'd1)}:(~b+64'd1)):b;
        response_q<='0;response_q.token<=issue_i.token;response_q.next_pc<=issue_i.uop.pc+64'(issue_i.uop.length);
        operation_q<=issue_i.uop.insn[14:12];word_q<=is_word;
        a_q<=a;b_q<=b;a_negative_q<=a[63];b_negative_q<=b[63];
        remaining_q<=is_word?7'd32:7'd64;
        multiply_q<=!issue_i.uop.insn[14];
        product_q<=0;multiplicand_q<={64'b0,a};multiplier_q<=b;
        quotient_q<=magnitude_a;divisor_q<=magnitude_b;remainder_q<=0;
        negative_q<=sign_a^sign_b;negative_remainder_q<=sign_a;
        if(issue_i.uop.insn[31:25]!=1||
            (is_word&&issue_i.uop.insn[14:12] inside {3'd1,3'd2,3'd3}))begin
          response_q.valid<=1;response_q.fault<=1;response_q.cause<=2;response_q.tval<={32'b0,issue_i.uop.raw};
        end else if(issue_i.uop.insn[14]&&b==0)begin
          response_q.valid<=1;
          response_q.value<=issue_i.uop.insn[13]?(is_word?sext32(a[31:0]):a):64'hffff_ffff_ffff_ffff;
        end else busy_q<=1;
      end else if(busy_q)begin
        logic [127:0] sum_product;
        logic [64:0] next_remainder;
        logic [63:0] next_quotient,value,high_product;
        sum_product=product_q+(multiplier_q[0]?multiplicand_q:128'b0);
        next_remainder={remainder_q[63:0],quotient_q[word_q?31:63]};
        next_quotient=quotient_q<<1;
        if(word_q)next_quotient[63:32]=0;
        if(next_remainder>={1'b0,divisor_q})begin
          next_remainder=next_remainder-{1'b0,divisor_q};next_quotient[0]=1;
        end
        value=0;high_product=sum_product[127:64];
        if(multiply_q)begin
          product_q<=sum_product;multiplicand_q<=multiplicand_q<<1;multiplier_q<=multiplier_q>>1;
          case(operation_q)
            0:value=sum_product[63:0];
            1:value=high_product-(a_negative_q?b_q:64'b0)-(b_negative_q?a_q:64'b0);
            2:value=high_product-(a_negative_q?b_q:64'b0);
            default:value=high_product;
          endcase
        end else begin
          quotient_q<=next_quotient;remainder_q<=next_remainder;
          if(operation_q[1])value=negative_remainder_q?(~next_remainder[63:0]+64'd1):next_remainder[63:0];
          else value=negative_q?(~next_quotient+64'd1):next_quotient;
        end
        remaining_q<=remaining_q-1'b1;
        if(remaining_q==1)begin
          busy_q<=0;response_q.valid<=1;response_q.value<=word_q?sext32(value[31:0]):value;
        end
      end
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni) result_o.valid&&!result_ready_i |=> result_o.valid&&$stable(result_o));
`endif
  logic unused_observations;
  assign unused_observations=^{issue_i,remainder_q[64]};
endmodule
