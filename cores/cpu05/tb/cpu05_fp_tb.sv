`timescale 1ns/1ps
module cpu05_fp_tb;
`ifdef CPU_STANDALONE
  localparam string UNIT_VECTOR_DIR = "verification/vectors/fp/";
`else
  localparam string UNIT_VECTOR_DIR = "cores/cpu05/verification/vectors/fp/";
`endif
  logic [31:0] insn;
  logic [63:0] a,b,c,iv,result,expected;
  logic [2:0] frm;
  logic [4:0] flags,expected_flags;
  logic integer_result,illegal,expected_integer,expected_illegal;
  int checks,files,fd,index_fd,fields,corpus_checks,directed_checks;
  string filename,line;
  cpu05_fp_execute dut(.insn_i(insn),.a_i(a),.b_i(b),.c_i(c),.int_i(iv),.frm_i(frm),
    .result_o(result),.flags_o(flags),.int_result_o(integer_result),.illegal_o(illegal));
  task automatic verify(input string label_text);
    #1;
    if(result!==expected || flags!==expected_flags || integer_result!==expected_integer || illegal!==expected_illegal)
      $fatal(1,"FP mismatch %s instruction=%h a=%h b=%h c=%h iv=%h rm=%d got=%h/%h/%b/%b expected=%h/%h/%b/%b",
        label_text,insn,a,b,c,iv,frm,result,flags,integer_result,illegal,
        expected,expected_flags,expected_integer,expected_illegal);
    checks++;
  endtask
  function automatic logic[31:0] encode(input int group_id,fmt,rs2,round_field);
    return (32'(group_id)<<27)|(32'(fmt)<<25)|(32'(rs2)<<20)|(32'(round_field)<<12)|32'h53;
  endfunction
  task automatic directed(input logic[31:0] operation,input logic[63:0] av,bv,ivalue,answer,
                          input logic[4:0] expected_f,input logic int_result,bad,input logic[2:0] round_value=0);
    insn=operation;a=av;b=bv;c=0;iv=ivalue;expected=answer;expected_flags=expected_f;
    expected_integer=int_result;expected_illegal=bad;frm=round_value;
    verify("directed IEEE/RISC-V boundary");directed_checks++;
  endtask
  initial begin
    insn=0;a=0;b=0;c=0;iv=0;frm=0;checks=0;files=0;directed_checks=0;
    index_fd=$fopen({UNIT_VECTOR_DIR,"index.txt"},"r");
    if(index_fd==0) $fatal(1,"missing independent FP vector index");
    while($fscanf(index_fd,"%s",filename)==1) begin
      fd=$fopen({UNIT_VECTOR_DIR,filename},"r");
      if(fd==0) $fatal(1,"missing FP oracle input %s",filename);
      while($fgets(line,fd)!=0) begin
        fields=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",insn,a,b,c,iv,frm,
          expected,expected_flags,expected_integer,expected_illegal);
        if(fields!=10) $fatal(1,"malformed FP vector %s",filename);
        verify(filename);
      end
      $fclose(fd);files++;
    end
    $fclose(index_fd);
    if(checks<17000 || files!=36) $fatal(1,"incomplete independent FP corpus checks=%0d files=%0d",checks,files);
    corpus_checks=checks;
    // Hand-derived semantic cases complement TestFloat arithmetic. Expected
    // values below never call the DUT's unpacking, classify or rounding code.
    directed(encode(0,0,2,0),64'h000000003f800000,64'hffffffff3f800000,0,64'hffffffff7fc00000,0,0,0);
    directed(encode(4,0,2,0),64'hffffffff3f800000,64'hffffffff80000000,0,64'hffffffffbf800000,0,0,0);
    directed(encode(4,0,2,1),64'hffffffff3f800000,64'hffffffff80000000,0,64'hffffffff3f800000,0,0,0);
    directed(encode(4,1,2,2),64'hbff0000000000000,64'h8000000000000000,0,64'h3ff0000000000000,0,0,0);
    directed(encode(5,1,2,0),0,64'h8000000000000000,0,64'h8000000000000000,0,0,0);
    directed(encode(5,1,2,1),0,64'h8000000000000000,0,0,0,0,0);
    directed(encode(5,1,2,0),64'h7ff8000000000001,64'h3ff0000000000000,0,64'h3ff0000000000000,0,0,0);
    directed(encode(5,1,2,1),64'h7ff0000000000001,64'h3ff0000000000000,0,64'h3ff0000000000000,16,0,0);
    directed(encode(20,1,2,2),64'h7ff8000000000001,0,0,0,0,1,0);
    directed(encode(20,1,2,1),64'h7ff8000000000001,0,0,0,16,1,0);
    for(int k=0;k<10;k++)begin
      logic[63:0] value;
      case(k)
        0:value=64'hfff0000000000000;1:value=64'hbff0000000000000;
        2:value=64'h8000000000000001;3:value=64'h8000000000000000;
        4:value=0;5:value=1;6:value=64'h3ff0000000000000;
        7:value=64'h7ff0000000000000;8:value=64'h7ff0000000000001;
        default:value=64'h7ff8000000000000;
      endcase
      directed(encode(28,1,0,1),value,0,0,64'd1<<k,0,1,0);
    end
    directed(encode(28,0,0,1),64'h000000003f800000,0,0,512,0,1,0);
    directed(encode(28,0,0,0),64'h0123456780000001,0,0,64'hffffffff80000001,0,1,0);
    directed(encode(30,0,0,0),0,0,64'h0123456780000001,64'hffffffff80000001,0,0,0);
    directed(encode(28,1,0,0),64'hfedcba9876543210,0,0,64'hfedcba9876543210,0,1,0);
    directed(encode(30,1,0,0),0,0,64'hfedcba9876543210,64'hfedcba9876543210,0,0,0);
    // Half an ULP at 1.0: dynamic RM changes only the rounding decision.
    for(int rm=0;rm<5;rm++)
      directed(encode(0,0,2,7),64'hffffffff3f800000,64'hffffffff33800000,0,
        rm==3||rm==4 ? 64'hffffffff3f800001 : 64'hffffffff3f800000,1,0,0,3'(rm));
    for(int rm=5;rm<=6;rm++)begin
      directed(encode(0,0,2,rm),0,0,0,0,0,0,1);
      directed(encode(0,0,2,7),0,0,0,0,0,0,1,3'(rm));
    end
    $display("CPU05_FP_PASS vectors=%0d files=%0d directed_checks=%0d",corpus_checks,files,directed_checks);
    $finish;
  end
endmodule
