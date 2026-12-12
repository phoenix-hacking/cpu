`timescale 1ns/1ps
package cpu05_program_pkg;
`ifdef CPU_STANDALONE
  localparam string PROGRAM_VECTOR_DIR = "verification/vectors/fp/";
`else
  localparam string PROGRAM_VECTOR_DIR = "cores/cpu09/verification/vectors/fp/";
`endif
  import cpu05_ref_pkg::*;
  function automatic bit[31:0] ri(input int immediate,rs1,funct3,rd,opcode=19);
    return ((32'(immediate)&4095)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|(32'(rd)<<7)|32'(opcode);
  endfunction
  function automatic bit[31:0] rr(input int funct7,rs2,rs1,funct3,rd,opcode=51);
    return (32'(funct7)<<25)|(32'(rs2)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|(32'(rd)<<7)|32'(opcode);
  endfunction
  function automatic bit[31:0] ss(input int immediate,rs2,rs1,funct3);
    return ((32'(immediate)&4064)<<20)|(32'(rs2)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|((32'(immediate)&31)<<7)|32'h23;
  endfunction
  function automatic bit[31:0] csr(input int number,rs1,funct3,rd);
    return (32'(number)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|(32'(rd)<<7)|32'h73;
  endfunction
  function automatic bit[31:0] aa(input int operation,rs2,rs1,width,rd,aqrl=0);
    return (32'(operation)<<27)|(32'(aqrl)<<25)|(32'(rs2)<<20)|(32'(rs1)<<15)|(32'(width)<<12)|(32'(rd)<<7)|32'h2f;
  endfunction
  /* verilator lint_off DECLFILENAME */
  class program_image;
    rv64_memory memory;
    bit[63:0] base,cursor,pool,finish_pc,finish_cause,data_base;
    bit[31:0] random_state;
    int constants,instructions,profile;
    function new(input int scenario,input bit[31:0] seed=1);
      memory=new();base=64'h80000000;cursor=base;pool=base+64'h7000;
      data_base=base+64'h4000;constants=0;instructions=0;profile=scenario;
      random_state=seed==0 ? 1 : seed;finish_cause=3;
      emit(32'h00007f17); // AUIPC x30,7: literal pool pointer.
      case(scenario)
        0:smoke();1:integer_suite();2:atomic_suite();3:compressed_suite();
        4:fp_suite(int'(seed%5));5:csr_suite();6:memory_suite();7:fault_suite(int'(seed%6));
        default:smoke();
      endcase
      if(scenario!=7)finish_pc=cursor;
      emit(32'h00100073);
      if(cursor>=base+4096)$fatal(1,"Program exceeds fixture code region");
    endfunction
    function bit[63:0] random64();
      bit[63:0] value;
      for(int k=0;k<2;k++)begin
        random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
        value[k*32+:32]=random_state;
      end
      return value;
    endfunction
    function void emit(input bit[31:0] instruction);
      memory.write(cursor,{32'b0,instruction},4);cursor+=4;instructions++;
    endfunction
    function void half(input bit[15:0] instruction);
      memory.write(cursor,{48'b0,instruction},2);cursor+=2;instructions++;
    endfunction
    function void literal(input int rd,input bit[63:0] value);
      if(constants>=256)$fatal(1,"Literal pool exceeds signed load offset");
      memory.write(pool+64'(constants*8),value,8);
      emit(ri(constants*8,30,3,rd,3));constants++;
    endfunction
    function void float_literal(input int fd,input bit[63:0] value);
      if(constants>=256)$fatal(1,"FP literal pool exhausted");
      memory.write(pool+64'(constants*8),value,8);
      emit(ri(constants*8,30,3,fd,7));constants++;
    endfunction
    function void enable_fp();literal(31,64'h6000);emit(csr('h300,31,2,0));endfunction
    function void smoke();
      literal(1,64'hfedcba9876543210);literal(2,64'h123456789abcdef0);
      for(int n=0;n<32;n++)emit(rr(0,2,1,n%8,3+n%24));
      literal(29,data_base);emit(ss(0,3,29,3));emit(ri(0,29,3,4,3));
      emit(32'h0000000f);emit(32'h0000100f);
      // Both transfers skip a real illegal instruction; retirement checks PC
      // sequencing as well as the surviving result.
      emit(32'h00000463);emit(32'hffffffff); // BEQ x0,x0,+8.
      emit(32'h0080006f);emit(32'hffffffff); // JAL x0,+8.
      emit(ri(17,4,0,5));
    endfunction
    function void integer_suite();
      bit[63:0] a,b;
      for(int k=0;k<10;k++)begin
        a=random64();b=random64();
        case(k)0:begin a=64'h8000000000000000;b='1;end
          1:begin a=64'h8000000080000000;b=0;end
          2:begin a=64'h7fffffffffffffff;b=63;end
          3:begin a='1;b=32;end
          default:;endcase
        literal(1,a);literal(2,b);
        for(int f3=0;f3<8;f3++)begin emit(rr(0,2,1,f3,3+f3));emit(rr(1,2,1,f3,12+f3));end
        emit(rr(32,2,1,0,20));emit(rr(32,2,1,5,21));
        emit(ri(-1,1,0,22));emit(ri(-2048,1,2,23));emit(ri(-1,1,3,24));
        emit(ri(32,1,1,25));emit(ri(63,1,5,26));emit(ri(1024+63,1,5,27));
        emit(ri(1,1,0,3,'h1b));emit(ri(31,1,1,4,'h1b));emit(ri(1024+31,1,5,5,'h1b));
        emit(rr(0,2,1,0,6,'h3b));emit(rr(32,2,1,0,7,'h3b));
        emit(rr(0,2,1,1,8,'h3b));emit(rr(0,2,1,5,9,'h3b));emit(rr(32,2,1,5,10,'h3b));
        emit(rr(1,2,1,0,11,'h3b));
        for(int f3=4;f3<8;f3++)emit(rr(1,2,1,f3,12+f3,'h3b));
      end
    endfunction
    function void memory_suite();
      literal(29,data_base);literal(1,64'h88776655fedcba98);
      for(int width=0;width<4;width++)begin
        emit(ss(width*8,1,29,width));emit(ri(width*8,29,width,2+width,3));
        if(width<3)emit(ri(width*8,29,width+4,8+width,3));
      end
      for(int n=0;n<48;n++)begin
        literal(1,random64());emit(ss((n%8)*16,1,29,3));emit(ri((n%8)*16,29,3,2,3));
      end
      emit(32'h0000100f);
    endfunction
    function void atomic_suite();
      int operation;
      for(int width=2;width<=3;width++)begin
        literal(29,data_base+64'(width==2 ? 4 : 16));
        literal(2,64'hffffffff80000001);emit(ss(0,2,29,width));
        for(int kind=0;kind<9;kind++)begin
          case(kind)0:operation=0;1:operation=1;2:operation=4;3:operation=8;4:operation=12;
            5:operation=16;6:operation=20;7:operation=24;default:operation=28;endcase
          literal(2,kind%2==0 ? 64'h000000007fffffff : 64'hffffffff80000000);
          emit(aa(operation,2,29,width,3,kind%4));emit(ri(0,29,width,4,3));
        end
        emit(aa(2,0,29,width,5,2));emit(aa(3,2,29,width,6,1));
        emit(aa(3,2,29,width,7,3));
        emit(aa(2,0,29,width,8));emit(ss(0,2,29,width));emit(aa(3,2,29,width,9));
        // Same invalidation granule does not imply matching LR address/width.
        emit(aa(2,0,29,width,10));emit(ri(8,29,0,28));emit(aa(3,2,28,width,11));
        literal(29,data_base+64'(32+width*16));
        emit(aa(2,0,29,width,12));emit(aa(3,2,29,width==2 ? 3 : 2,13));
        emit(aa(2,0,29,width,14));emit(csr('h340,0,2,15));emit(aa(3,2,29,width,16));
        emit(aa(2,0,29,width,17));emit(32'h0000000f);emit(aa(3,2,29,width,18));
      end
    endfunction
    function void compressed_suite();
      enable_fp();literal(2,data_base);literal(8,data_base);literal(9,64'h1234567887654321);
      half(16'h0001);half(16'h0505);half(16'h2505);half(16'h1502);half(16'h9401);
      half(16'h9c25);half(16'h9c05); // ADDW/SUBW compact pair.
      literal(8,data_base);literal(9,64'h0123456789abcdef);
      half(16'he004|(16'd1<<2));half(16'h6004); // SD/LD compact.
      half(16'hf026);half(16'h6582); // SDSP/LDSP.
      float_literal(9,64'h3ff0000000000000);
      half(16'ha004);half(16'h2004); // FSD/FLD compact.
      half(16'hb026);half(16'h2582); // FSDSP/FLDSP.
      half(16'h4505);half(16'h0506);half(16'h8526);half(16'h9526);
      // A 32-bit instruction beginning at byte offset6 straddles a fetch word.
      while(cursor[2:0]!=6)half(16'h0001);
      emit(ri(7,10,0,11));half(16'h0001);
    endfunction
    function void fp_suite(input int round_index);
      int list_fd,fd,n,skip;
      string name,line;
      bit[31:0] instruction;
      bit[63:0] a,b,c,x,expected;
      bit[2:0] rm;
      bit[4:0] flags;
      bit int_result,illegal;
      enable_fp();list_fd=$fopen({PROGRAM_VECTOR_DIR,"index.txt"},"r");
      if(list_fd==0)$fatal(1,"Missing FP instruction corpus");
      while($fscanf(list_fd,"%s",name)==1)begin
        fd=$fopen({PROGRAM_VECTOR_DIR,name},"r");
        if(fd==0)$fatal(1,"Missing FP file");
        if(name=="f32_eq.hex"||name=="f32_le.hex"||name=="f32_lt.hex"||name=="f64_eq.hex"||name=="f64_le.hex"||name=="f64_lt.hex")skip=17+round_index*7;
        else if(name=="f32_mulAdd.hex"||name=="f64_mulAdd.hex")skip=17+round_index*384;
        else skip=17+round_index*96;
        for(int k=0;k<=skip;k++)if($fgets(line,fd)==0)$fatal(1,"Short FP program corpus");
        n=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",instruction,a,b,c,x,rm,expected,flags,int_result,illegal);
        if(n!=10 || illegal)$fatal(1,"Malformed FP instruction corpus");
        $fclose(fd);
        float_literal(1,a);float_literal(2,b);float_literal(3,c);literal(1,x);
        emit(instruction);emit(csr(1,0,2,28));emit(csr(1,0,1,0));
      end
      $fclose(list_fd);
      // Select externally computed flag cases from the pinned corpus instead
      // of relying on one incidental row per operation to reach every flag.
      // Cover binary32/binary64 and the same requested rounding mode. The
      // architectural reference still verifies result bits and accrued CSRs.
      for(int precision=0;precision<2;precision++)begin
        bit [2:0] seen;
        int flag_index;
        seen=0;name=precision==0?"f32_div.hex":"f64_div.hex";
        fd=$fopen({PROGRAM_VECTOR_DIR,name},"r");
        if(fd==0)$fatal(1,"Missing FP flag corpus");
        while($fgets(line,fd)!=0)begin
          n=$sscanf(line,"%h %h %h %h %h %h %h %h %h %h",instruction,a,b,c,x,rm,expected,flags,int_result,illegal);
          if(n!=10 || illegal)$fatal(1,"Malformed FP flag corpus");
          flag_index=flags==5?0:flags==8?1:flags==16?2:-1;
          if(rm==3'(round_index) && flag_index>=0)begin
            if(!seen[flag_index])begin
              float_literal(1,a);float_literal(2,b);float_literal(3,c);literal(1,x);
              emit(instruction);emit(csr(1,0,2,28));emit(csr(1,0,1,0));
              seen[flag_index]=1;
            end
          end
        end
        $fclose(fd);
        if(seen!=3'b111)$fatal(1,"FP flag corpus misses a required rounding/flag case");
      end
      float_literal(1,64'h3ff0000000000000);float_literal(2,64'hbff0000000000000);
      emit(rr('h11,2,1,0,3,'h53));emit(rr('h15,2,1,0,4,'h53));
      emit(rr('h71,0,1,1,5,'h53));emit(rr('h71,0,1,0,6,'h53));
      emit(rr('h79,0,6,0,7,'h53));
    endfunction
    // Extend the UVM CSR program before its terminal EBREAK. Read MIP after
    // every change so an incorrect hidden write cannot be masked by the next.
    function void pending_alias_suite();
      cursor = finish_pc;
      for (int delegated = 0; delegated < 2; delegated++) begin
        emit(csr('h303, delegated * 2, 5, 0)); // CSRRWI mideleg, 0 or SSIP
        emit(csr('h344, 2, 5, 0));
        emit(csr('h144, 0, 5, 5));             // SIP clears only if delegated
        emit(csr('h344, 0, 2, 6));
        for (int op = 1; op <= 3; op++) begin
          for (int bit9 = 0; bit9 < 2; bit9++) begin
            emit(ri(2 + bit9 * 512, 0, 0, 5));
            emit(csr('h344, 5, op, 5));        // rd aliases rs1
            emit(csr('h344, 0, 2, 6));
            emit(csr('h344, 5, op + 4, 7));    // zimm must never contribute bit 9
            emit(csr('h344, 0, 2, 6));
          end
        end
      end
      emit(csr('h344, 0, 5, 0));
      emit(csr('h303, 0, 5, 0));
      finish_pc = cursor;
      emit(32'h00100073);
      if (cursor >= base + 4096) $fatal(1, "CSR program exceeds code region");
    endfunction
    function void csr_suite();
      literal(1,64'h0123456789abcdef);
      for(int form=1;form<=7;form++)if(form!=4)begin
        emit(csr('h340,form>=5 ? 13 : 1,form,2));emit(csr('h340,0,2,3));
      end
      emit(csr('h340,0,1,4));emit(csr('hf14,0,2,5));
      enable_fp();emit(csr(2,3,5,0));emit(csr(3,0,2,6));
      literal(1,31);emit(csr(1,1,1,0));emit(csr(3,0,2,7));
      emit(csr('hc00,0,2,8));emit(csr('hc01,0,2,9));emit(csr('hc02,0,2,10));
    endfunction
    function void fault_suite(input int variant);
      literal(1,data_base);literal(2,random64());
      case(variant)
        0:emit(32'hffffffff);
        1:emit(ri(1,1,3,3,3));
        2:emit(ss(1,2,1,3));
        3:emit(csr('h777,0,2,4));
        4:emit(rr('h01,2,1,0,3,'h53)); // FP disabled.
        default:emit(32'h00000073);
      endcase
      finish_pc=cursor-4;
      case(variant)
        1:finish_cause=4;
        2:finish_cause=6;
        5:finish_cause=11;
        default:finish_cause=2;
      endcase
    endfunction
  endclass
endpackage
