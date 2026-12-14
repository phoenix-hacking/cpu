`timescale 1ns/1ps
module cpu05_fp_reference_tb;
  import cpu05_fp_reference_pkg::*;
  logic [31:0] insn;
  logic [63:0] a,b,c,x,value;
  logic [2:0] frm;
  logic [4:0] flags;
  logic integer_result,illegal;
  answer_t oracle,external_answer;
  bit[63:0] external_value;bit[4:0] external_flags;bit external_integer,external_illegal;
  int count,corpus_count,matrix_count,random_count;
  bit corrupt;
  bit [63:0] rng;
  cpu05_fp_execute dut(.insn_i(insn),.a_i(a),.b_i(b),.c_i(c),.int_i(x),.frm_i(frm),
    .result_o(value),.flags_o(flags),.int_result_o(integer_result),.illegal_o(illegal));
  function automatic bit [63:0] random_bits();
    rng^=rng<<13;rng^=rng>>7;rng^=rng<<17;return rng;
  endfunction
  task automatic compare(input bit external_check,input string label);
    oracle=reference(insn,a,b,c,x,frm);#1;
    if(external_check&&oracle!==external_answer)
      $fatal(1,"CPU05_B5_ORACLE_EXTERNAL %s i=%h a=%h b=%h c=%h x=%h frm=%d reference=%h/%h/%d/%d expected=%h/%h/%d/%d",
        label,insn,a,b,c,x,frm,oracle.value,oracle.flags,oracle.integer_result,oracle.illegal,
        external_value,external_flags,external_integer,external_illegal);
    if(corrupt&&count==17)oracle.value^=1;
    if({value,flags,integer_result,illegal}!==oracle)
      $fatal(1,"CPU05_B5_FP_REFERENCE %s i=%h a=%h b=%h c=%h x=%h frm=%d actual=%h/%h/%d/%d expected=%h/%h/%d/%d",
        label,insn,a,b,c,x,frm,value,flags,integer_result,illegal,
        oracle.value,oracle.flags,oracle.integer_result,oracle.illegal);
    count++;
  endtask
  initial begin
    int listing,file,n,row,op,mode,d,group_id,subkind;
    string name,line,matrix,key;
    bit[63:0] random_value;
    count=0;corpus_count=0;matrix_count=0;random_count=0;rng=64'h9e3779b97f4a7c15;
    corrupt=$test$plusargs("CORRUPT_REFERENCE");
    listing=$fopen("cores/cpu05/verification/vectors/fp/index.txt","r");
    if(listing==0)$fatal(1,"independent corpus missing");
    while($fscanf(listing,"%s",name)==1)begin
      file=$fopen({"cores/cpu05/verification/vectors/fp/",name},"r");
      if(file==0)$fatal(1,"independent corpus file missing");
      while($fgets(line,file)!=0)begin
        n=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",insn,a,b,c,x,frm,
          external_value,external_flags,external_integer,external_illegal);
        if(n!=10)$fatal(1,"malformed independent corpus");
        external_answer={external_value,external_flags,external_integer,external_illegal};compare(1,name);corpus_count++;
      end
      $fclose(file);
    end
    $fclose(listing);
    $display("B5_FP_EXTERNAL corpus=%0d",corpus_count);
    if($value$plusargs("MATRIX=%s",matrix))begin
      file=$fopen(matrix,"r");if(file==0)$fatal(1,"missing independently derived matrix");
      while($fgets(line,file)!=0)begin
        n=$sscanf(line,"%s %h %h %h %h %h %h %h %h %h %h",key,insn,a,b,c,x,frm,
          external_value,external_flags,external_integer,external_illegal);
        if(n!=11)$fatal(1,"malformed matrix row");
        external_answer={external_value,external_flags,external_integer,external_illegal};compare(1,key);matrix_count++;
        $display("B5_FP_CELL key=%s result=%h flags=%02h",key,value,flags);
      end
      $fclose(file);
    end
    // Fresh raw bit patterns are never looked up in a table. All legal FP
    // operations and all five rounding modes execute arbitrary operands.
    for(row=0;row<5000;row++)begin
      op=row%29;d=(row/29)%2;mode=(row/58)%5;subkind=2;
      case(op)
        0:group_id=0;1:group_id=1;2:group_id=2;3:group_id=3;
        4:begin group_id=11;subkind=0;end
        9,10:begin group_id=5;mode=op-9;end
        11,12,13:begin group_id=20;mode=13-op;end
        14:begin group_id=28;mode=1;subkind=0;end
        15,16,17:begin group_id=4;mode=op-15;end
        18,19,20,21:begin group_id=24;subkind=op-18;end
        22,23,24,25:begin group_id=26;subkind=op-22;end
        26:begin group_id=8;subkind=d!=0?0:1;end
        27:begin group_id=28;mode=0;subkind=0;end
        28:begin group_id=30;mode=0;subkind=0;end
        default:group_id=0;
      endcase
      insn=(32'(group_id)<<27)|(32'(d)<<25)|(32'(subkind)<<20)|(32'(mode)<<12)|32'h53;
      if(op>=5&&op<=8)insn=(32'(d)<<25)|(32'(mode)<<12)|32'(67+4*(op-5));
      random_value=random_bits();a=d!=0?random_value:64'hffffffff00000000|{32'b0,random_value[31:0]};
      random_value=random_bits();b=d!=0?random_value:64'hffffffff00000000|{32'b0,random_value[31:0]};
      random_value=random_bits();c=d!=0?random_value:64'hffffffff00000000|{32'b0,random_value[31:0]};
      x=random_bits();frm=3'(mode);
      compare(0,$sformatf("unrestricted/%0d",row));random_count++;
    end
    if(corpus_count!=17856||random_count!=5000)$fatal(1,"incomplete independent oracle qualification");
    $display("CPU05_B5_FP_PASS corpus=%0d matrix=%0d random=%0d total=%0d",corpus_count,matrix_count,random_count,count);
    $finish;
  end
endmodule
