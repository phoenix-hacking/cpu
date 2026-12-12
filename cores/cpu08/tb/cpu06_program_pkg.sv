`timescale 1ns/1ps
package cpu06_program_pkg;
  import cpu05_ref_pkg::*;
  localparam bit [63:0] BASE=64'h8000_0000;
  localparam bit [63:0] ROOT_TABLE=BASE+64'h4000,LEVEL1=BASE+64'h5000,LEVEL0=BASE+64'h6000;
  localparam bit [63:0] RECORD=BASE+64'h7000,USER_CODE=BASE+64'h8000;
  localparam bit [63:0] OLD_DATA=BASE+64'ha000,NEW_DATA=BASE+64'hb000;
  localparam bit [63:0] USER_VA=64'h4000_0000,DATA_VA=64'h4000_1000;
  localparam bit [63:0] S_COMMON=BASE+64'h200,HART0=BASE+64'h300,HART1=BASE+64'h500;
  localparam bit [63:0] HART1_AFTER=BASE+64'h580,M_VECTOR=BASE+64'h800,S_VECTOR=BASE+64'h900;
  localparam bit [63:0] FINISH0=BASE+64'ha00,FINISH1=BASE+64'ha40;
  function automatic bit [31:0] i_type(input int imm,rs1,funct3,rd,input bit [6:0] opcode=7'h13);
    return ((32'(imm)&4095)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|(32'(rd)<<7)|{25'b0,opcode};
  endfunction
  function automatic bit [31:0] r_type(input int rs2,rs1,rd);
    return (32'(rs2)<<20)|(32'(rs1)<<15)|(32'(rd)<<7)|32'h33;
  endfunction
  function automatic bit [31:0] s_type(input int imm,rs2,rs1,input int funct3=3);
    return ((32'(imm)&32'hfe0)<<20)|(32'(rs2)<<20)|(32'(rs1)<<15)|
           (32'(funct3)<<12)|((32'(imm)&31)<<7)|32'h23;
  endfunction
  function automatic bit [31:0] b_type(input int delta,rs1,rs2,funct3);
    bit [31:0] k;k=32'(delta);
    return ((k&32'h1000)<<19)|((k&32'h7e0)<<20)|(32'(rs2)<<20)|
           (32'(rs1)<<15)|(32'(funct3)<<12)|((k&30)<<7)|((k&32'h800)>>4)|32'h63;
  endfunction
  function automatic bit [31:0] csr(input int number,rs1,rd,input int funct3=1);
    return (32'(number)<<20)|(32'(rs1)<<15)|(32'(funct3)<<12)|(32'(rd)<<7)|32'h73;
  endfunction
  task automatic emit(input rv64_memory memory,ref bit [63:0] pc,input bit [31:0] instruction);
    memory.write(pc,{32'b0,instruction},4);pc+=4;
  endtask
  task automatic li(input rv64_memory memory,ref bit [63:0] pc,input int rd,value);
    int high,low;
    high=(value+2048)>>>12;low=value-(high<<12);
    emit(memory,pc,(32'(high)<<12)|(32'(rd)<<7)|32'h37);
    emit(memory,pc,i_type(low,rd,0,rd));
  endtask
  task automatic pointer(input rv64_memory memory,ref bit [63:0] pc,input int rd,offset);
    li(memory,pc,rd,offset);emit(memory,pc,r_type(20,rd,rd));
  endtask
  task automatic launch_user(input rv64_memory memory,ref bit [63:0] pc,input bit [63:0] resume_pc);
    pointer(memory,pc,25,int'(resume_pc-BASE));
    li(memory,pc,24,int'(USER_VA));emit(memory,pc,csr('h141,24,0));
    emit(memory,pc,i_type(256,0,0,5));emit(memory,pc,csr('h100,5,0,3));
    emit(memory,pc,32'h10200073);
  endtask
  // All instructions execute on the DUT. The host only supplies reset memory.
  // Hart1 first observes the old user mapping/code. Hart0 then updates both,
  // orders the stores and requests a remote SFENCE.VMA/FENCE.I through MSIP.
  // The machine handler acknowledges only after executing both fences.
  task automatic load_image(input rv64_memory memory,input int iterations=16);
    bit [63:0] pc,loop_pc;
    memory.bytes.delete();memory.errors.delete();
    memory.write(ROOT_TABLE,64'hc7); // supervisor device identity superpage
    memory.write(ROOT_TABLE+8,((LEVEL1>>12)<<10)|1);
    memory.write(ROOT_TABLE+16,((BASE>>12)<<10)|64'hcf);
    memory.write(LEVEL1,((LEVEL0>>12)<<10)|1);
    memory.write(LEVEL0,((USER_CODE>>12)<<10)|64'h5b);
    memory.write(LEVEL0+8,((OLD_DATA>>12)<<10)|64'hd7);
    memory.write(OLD_DATA,11);memory.write(NEW_DATA,99);
    pc=BASE;
    emit(memory,pc,csr('hf14,0,11,2));
    emit(memory,pc,(20<<7)|32'h17);emit(memory,pc,i_type(-4,20,0,20));
    pointer(memory,pc,21,'h7000);
    emit(memory,pc,i_type(-1,0,0,5));emit(memory,pc,csr('h3b0,5,0));
    emit(memory,pc,i_type(31,0,0,5));emit(memory,pc,csr('h3a0,5,0));
    pointer(memory,pc,5,'h800);emit(memory,pc,csr('h305,5,0));
    pointer(memory,pc,5,'h900);emit(memory,pc,csr('h105,5,0));
    emit(memory,pc,i_type(256,0,0,5));emit(memory,pc,csr('h302,5,0));
    emit(memory,pc,i_type(8,0,0,5));emit(memory,pc,csr('h304,5,0));
    li(memory,pc,5,'h40880);emit(memory,pc,csr('h300,5,0)); // SUM, MPP=S, MPIE
    li(memory,pc,5,int'(ROOT_TABLE>>12));
    emit(memory,pc,i_type(1,0,0,6));emit(memory,pc,i_type(63,6,1,6));
    emit(memory,pc,(6<<20)|(5<<15)|(6<<12)|(5<<7)|32'h33);
    emit(memory,pc,csr('h180,5,0));
    pointer(memory,pc,5,'h200);emit(memory,pc,csr('h341,5,0));emit(memory,pc,32'h30200073);
    if(pc>=S_COMMON)$fatal(1,"CPU06 boot image section overlap");
    pc=S_COMMON;
    emit(memory,pc,i_type(iterations,0,0,5));emit(memory,pc,i_type(1,0,0,6));loop_pc=pc;
    emit(memory,pc,(6<<20)|(21<<15)|(3<<12)|(7<<7)|32'h2f); // AMOADD.D
    emit(memory,pc,i_type(-1,5,0,5));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,1));
    emit(memory,pc,b_type(int'(HART1-pc),11,0,1));emit(memory,pc,ref_jump(int'(HART0-pc),0));
    pc=HART0;loop_pc=pc;
    emit(memory,pc,i_type(8,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    pointer(memory,pc,24,'h6008);li(memory,pc,5,int'(((NEW_DATA>>12)<<10)|64'hd7));
    emit(memory,pc,s_type(0,5,24));
    pointer(memory,pc,24,'h8000);li(memory,pc,5,int'(i_type(9,0,0,10)));
    emit(memory,pc,s_type(0,5,24,2));
    emit(memory,pc,32'h0330000f);emit(memory,pc,32'h12000073);emit(memory,pc,32'h0000100f);
    li(memory,pc,24,'h02000000);emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(4,5,24,2));
    loop_pc=pc;emit(memory,pc,i_type(16,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    launch_user(memory,pc,FINISH0);
    if(pc>=HART1)$fatal(1,"CPU06 hart0 image section overlap");
    pc=HART1;launch_user(memory,pc,HART1_AFTER);
    pc=HART1_AFTER;emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(8,5,21));
    loop_pc=pc;emit(memory,pc,i_type(16,21,3,5,7'h03));emit(memory,pc,b_type(int'(loop_pc-pc),5,0,0));
    launch_user(memory,pc,FINISH1);
    pc=M_VECTOR;
    li(memory,pc,28,'h02000000);emit(memory,pc,i_type(2,11,1,29));
    emit(memory,pc,r_type(29,28,28));emit(memory,pc,s_type(0,0,28,2));
    emit(memory,pc,32'h12000073);emit(memory,pc,32'h0000100f);
    emit(memory,pc,i_type(1,0,0,28));emit(memory,pc,s_type(16,28,21));emit(memory,pc,32'h30200073);
    pc=S_VECTOR;
    emit(memory,pc,i_type(256,0,0,28));emit(memory,pc,csr('h100,28,0,2));
    emit(memory,pc,csr('h141,25,0));emit(memory,pc,32'h10200073);
    pc=FINISH0;emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(24,5,21));
    emit(memory,pc,32'h10500073);emit(memory,pc,ref_jump(-4,0));
    pc=FINISH1;emit(memory,pc,i_type(1,0,0,5));emit(memory,pc,s_type(32,5,21));
    emit(memory,pc,32'h10500073);emit(memory,pc,ref_jump(-4,0));
    pc=USER_CODE;emit(memory,pc,i_type(7,0,0,10));
    li(memory,pc,13,int'(DATA_VA));emit(memory,pc,i_type(0,13,3,12,7'h03));
    emit(memory,pc,i_type(4,11,1,14));emit(memory,pc,r_type(14,13,13));
    emit(memory,pc,s_type(256,10,13));emit(memory,pc,s_type(264,12,13));emit(memory,pc,32'h00000073);
  endtask
endpackage
