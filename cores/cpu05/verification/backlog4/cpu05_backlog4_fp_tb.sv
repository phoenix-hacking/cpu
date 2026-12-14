`timescale 1ns/1ps
module cpu05_backlog4_fp_tb;
  logic[31:0] insn;
  logic[63:0] a,b,c,iv,result,expected,observed;
  logic[2:0] frm;
  logic[4:0] flags,expected_flags;
  logic integer_result,illegal;
  int checks=0;
  bit corrupt;
  cpu05_fp_execute dut(.insn_i(insn),.a_i(a),.b_i(b),.c_i(c),.int_i(iv),.frm_i(frm),
    .result_o(result),.flags_o(flags),.int_result_o(integer_result),.illegal_o(illegal));
  // These exact powers of two and adjacent representable numbers are an
  // analytic oracle; no DUT packing, arithmetic or rounding helper is called.
  task automatic rounding_case(input int precision,sign_case,category,rm,dynamic_rm,boxing);
    logic[63:0] one,ulp,half_ulp,quarter_ulp,three_quarter,max_finite,sign_mask,inf,qnan;
    bit increment;
    one=precision==0?64'h3f800000:64'h3ff0000000000000;
    ulp=precision==0?64'h34000000:64'h3cb0000000000000;
    half_ulp=precision==0?64'h33800000:64'h3ca0000000000000;
    quarter_ulp=precision==0?64'h33000000:64'h3c90000000000000;
    three_quarter=precision==0?64'h33c00000:64'h3ca8000000000000;
    max_finite=precision==0?64'h7f7fffff:64'h7fefffffffffffff;
    sign_mask=precision==0?64'h80000000:64'h8000000000000000;
    inf=precision==0?64'h7f800000:64'h7ff0000000000000;
    qnan=precision==0?64'h7fc00000:64'h7ff8000000000000;
    insn=(32'(precision)<<25)|(32'(dynamic_rm!=0?7:rm)<<12)|32'h002081d3;
    a=one;b=half_ulp;expected_flags=1;c=0;iv=0;frm=3'(rm);
    increment=(rm==3&&sign_case==0)||(rm==2&&sign_case!=0)||
      ((rm==0||rm==4)&&(category==4||(category==2)||(category==1&&rm==4)));
    case(category)
      0:begin b=one;expected=precision==0?64'h40000000:64'h4000000000000000;expected_flags=0;end
      1:expected=one+64'(increment);
      2:begin a=one+1;expected=a+64'(increment);end
      3:begin b=quarter_ulp;expected=one+64'(increment);end
      4:begin b=three_quarter;expected=one+64'(increment);end
      5:begin
        insn|=32'h10000000;a=max_finite;b=precision==0?64'h40000000:64'h4000000000000000;
        expected=(rm==0||rm==4||(rm==3&&sign_case==0)||(rm==2&&sign_case!=0))?inf:max_finite;
        expected_flags=5;
      end
      6:begin
        insn|=32'h10000000;a=1;b=precision==0?64'h3f000000:64'h3fe0000000000000;
        expected=64'((rm==4)||(rm==3&&sign_case==0)||(rm==2&&sign_case!=0));expected_flags=3;
      end
      default:$fatal(1,"CPU05_B4_FP_CATEGORY");
    endcase
    if(sign_case!=0)begin a|=sign_mask;if(category<5)b|=sign_mask;expected|=sign_mask;end
    if(precision==0)begin
      a|=64'hffffffff00000000;b|=64'hffffffff00000000;expected|=64'hffffffff00000000;
      if(boxing!=0)begin a[63:32]=32'h12345678;expected=64'hffffffff00000000|qnan;expected_flags=0;end
    end
    #1;observed=result;if(corrupt&&checks==0)observed^=1;
    if(observed!==expected||flags!==expected_flags||integer_result||illegal)
      $fatal(1,"CPU05_B4_FP_ORACLE p=%0d sign=%0d case=%0d rm=%0d dynamic=%0d box=%0d got=%h/%h expected=%h/%h",
        precision,sign_case,category,rm,dynamic_rm,boxing,observed,flags,expected,expected_flags);
    checks++;
    $display("B4_CELL group=rounding key=%0d/%0d/%0d/%0d/%0d/%0d",precision,sign_case,category,rm,dynamic_rm,boxing);
  endtask
  initial begin
    corrupt=$test$plusargs("CORRUPT_FP");
    for(int p=0;p<2;p++)for(int s=0;s<2;s++)for(int k=0;k<7;k++)
      for(int r=0;r<5;r++)for(int d=0;d<2;d++)for(int box=0;box<(p==0?2:1);box++)rounding_case(p,s,k,r,d,box);
    if(checks!=420)$fatal(1,"CPU05_B4_FP_COUNT");
    $display("CPU05_B4_FP_PASS checks=%0d",checks);$finish;
  end
endmodule
