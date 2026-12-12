`timescale 1ns/1ps
package cpu08_program_pkg;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  // Instruction bytes are generated here, never by a DUT execution helper.
  /* verilator lint_off DECLFILENAME */
  class scheduling_image extends program_image;
    function new(input int scenario,input bit[31:0] seed=1);
      super.new(scenario<8?scenario:0,seed);
      if(scenario>=8)begin
        memory=new();cursor=base;constants=0;instructions=0;profile=scenario;finish_cause=3;
        emit(32'h00007f17);
        case(scenario)
          8:versions();9:recovery();10:pressure();11:floating_versions();
          12:serial_memory();13:precise_fault();14:compressed_stream();
          default:$fatal(1,"Unknown scheduling fixture");
        endcase
        if(scenario!=13)finish_pc=cursor;
        emit(32'h00100073);
        if(cursor>=base+4096)$fatal(1,"Scheduling fixture exceeds code region");
      end
    endfunction
    function void versions();
      emit(ri(733,0,0,1));emit(ri(7,0,0,2));
      for(int k=0;k<12;k++)begin
        emit(rr(1,2,1,4,10)); // Older divide captures the previous x1.
        emit(ri(k+3,0,0,5));emit(ri(4,5,0,6));
        emit(ri(100+k,0,0,1)); // WAR: must not replace the divide operand.
        emit(ri(23+k,0,0,5)); // WAW: CPU8 stalls; CPU9/10 retain two versions.
        emit(rr(0,5,6,0,7));emit(rr(0,7,10,0,11));
      end
    endfunction
    function void recovery();
      literal(29,data_base);emit(ri(7,0,0,1));emit(ri(100,0,0,2));
      for(int k=0;k<6;k++)begin
        emit(rr(1,2,1,4,10)); // Produces zero after genuine long execution.
        emit(ref_branch(28,10,0)); // Taken after the divide; skip six younger instructions.
        emit(rr(1,2,1,0,12));emit(ri(99,0,0,13));emit(ss(0,13,29,3));
        emit(ri(88,0,0,14));emit(ri(77,0,0,15));emit(ri(66,0,0,16));
        emit(ri(k+1,0,0,17));emit(ri(0,29,3,18,3));
      end
      // Same static branch, distinct dynamic instances exercise predictor identity.
      emit(ri(9,0,0,20));emit(ri(-1,20,0,20));emit(ref_branch(-4,20,1));
    endfunction
    function void pressure();
      emit(ri(997,0,0,1));emit(ri(3,0,0,2));
      for(int k=0;k<8;k++)begin
        emit(rr(1,2,1,5,3));
        for(int n=0;n<20;n++)emit(ri(k*20+n,0,0,5+n%5));
        emit(rr(0,5,3,0,12));
      end
    endfunction
    function void floating_versions();
      enable_fp();literal(1,64'h3ff0000000000000);literal(2,64'hc000000000000000);
      for(int k=0;k<12;k++)begin
        emit(rr('h79,0,1,0,0,'h53)); // FMV.D.X f0,x1; f0 is writable.
        emit(rr('h11,0,0,0,5,'h53)); // FSGNJ.D f5,f0,f0.
        emit(rr('h79,0,2,0,0,'h53));
        emit(rr('h71,0,5,0,3,'h53));
        emit(rr('h11,0,5,1,5,'h53));
        emit(rr('h71,0,5,0,4,'h53));
        emit(rr('h71,0,0,0,5,'h53)); // Integer x5 and FP f5 are separate namespaces.
      end
      emit(csr('h003,0,2,6));
    endfunction
    function void serial_memory();
      literal(29,data_base);emit(ri(733,0,0,1));emit(ri(7,0,0,2));
      for(int k=0;k<16;k++)begin
        emit(rr(1,2,1,4,10));emit(ss(k*16,10,29,3));
        emit(ri(k*16,29,3,11,3));
        for(int n=0;n<6;n++)emit(ri(n+k,0,0,15+n));
        emit(rr(0,10,11,0,12));
      end
      emit(32'h0000000f);emit(32'h0000100f);
    endfunction
    function void precise_fault();
      literal(29,data_base);emit(ri(733,0,0,1));emit(ri(7,0,0,2));
      emit(rr(1,2,1,4,10));finish_pc=cursor;finish_cause=4;
      emit(ri(1,29,3,11,3)); // Older misaligned load protects younger ready ALUs/store.
      emit(ri(123,0,0,12));emit(ri(456,0,0,13));emit(ss(0,13,29,3));
    endfunction
    function void compressed_stream();
      emit(ri(733,0,0,1));emit(ri(7,0,0,2));
      for(int n=0;n<48;n++)begin
        half(16'h0001); // C.NOP causes alternating 32-bit fetch-word straddles.
        emit(ri(n,0,0,5+n%12));
        if(n%8==0)emit(rr(1,2,1,4,20));
      end
    endfunction
  endclass
endpackage
