`timescale 1ns/1ps
package backlog3_program_pkg;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  class recovery_image extends program_image;
    bit[63:0] fault_pc, branch_pc, young_fp_pc, young_store_pc, old_store_pc;
    function new(input int scenario,input bit[31:0] seed=1);
      super.new(0,seed);
      memory=new();cursor=base;constants=0;instructions=0;profile=scenario;finish_cause=3;
      emit(32'h00007f17);literal(29,data_base);
      if(scenario==3)begin
        memory.write(data_base,64'h123456789abcdef0,8);
        emit(ri(7,0,0,1));emit(ri(0,29,3,2,3));
      end else begin
        enable_fp();float_literal(1,64'h3ff0000000000000);float_literal(2,64'd0);
        emit(rr(13,2,1,0,3,'h53)); // +1.0 / +0.0 = +infinity, divide-by-zero flag.
        emit(csr('h001,0,2,8)); // Exact committed flag readback before recovery work.
        if(scenario<2)begin
          literal(31,64'h003fffffffffffff);emit(csr('h3b0,31,1,0));
          literal(31,64'h1f);emit(csr('h3a0,31,1,0));
          literal(31,base+64'h800);emit(csr('h341,31,1,0));
          literal(31,64'h6000|(64'(seed)<<11));emit(csr('h300,31,1,0));
          emit(32'h30200073);cursor=base+64'h800;
        end
        emit(ri(997,0,0,1));emit(ri(3,0,0,2));emit(ri(85,0,0,3));
        if(scenario==2)begin old_store_pc=cursor;emit(ss(0,3,29,3));end
        emit(rr(1,2,1,4,10));emit(rr(1,scenario==1?1:2,scenario==1?2:1,4,11));
        if(scenario==0)begin
          fault_pc=cursor;finish_pc=cursor;finish_cause=4;emit(ri(1,29,3,12,3));
        end
        if(scenario==1)begin branch_pc=cursor;emit(ref_branch(24,11,0));end
        young_fp_pc=cursor;emit(rr(13,2,2,0,4,'h53)); // 0/0 would set invalid if committed.
        emit(ri(123,0,0,13));young_store_pc=cursor;emit(ss(8,13,29,3));
        emit(ri(456,0,0,14));emit(ri(789,0,0,15));
        if(scenario==2)for(int i=0;i<48;i++)emit(ri(i,0,0,16+i%12));
      end
      if(scenario!=0)finish_pc=cursor;
      emit(32'h00100073);
    endfunction
  endclass
endpackage
