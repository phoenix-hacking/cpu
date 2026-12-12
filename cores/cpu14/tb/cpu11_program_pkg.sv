`timescale 1ns/1ps
package cpu11_program_pkg;
  import cpu05_ref_pkg::*;
  import cpu05_program_pkg::*;
  import cpu08_program_pkg::*;
  // These are architectural instruction bytes. No DUT decoder, forwarding
  // function, prediction table or execution helper generates expected values.
  /* verilator lint_off DECLFILENAME */
  class speculation_image extends scheduling_image;
    function new(input int scenario,input bit[31:0] seed=1);
      super.new(scenario<15?scenario:0,seed);
      if(scenario>=15)begin
        memory=new();cursor=base;constants=0;instructions=0;profile=scenario;finish_cause=3;
        emit(32'h00007f17);
        for(int n=0;n<128;n++)memory.write(data_base+64'(n*8),64'h8877665544332200+64'(n),8);
        case(scenario)
          15:independent_loads();
          16:violating_loads();
          17:byte_forwarding();
          18:split_readiness();
          19:learned_dependence();
          20:ordered_effects();
          21:miss_pressure();
          22:recovery();
          23:precise_fault();
          24:virtual_aliases();
          25:wide_versions();
          26:branch_positions();
          27:wide_straddles();
          28:instruction_lookahead();
          29:wide_fault(int'(seed%4));
          default:$fatal(1,"CPU11 unknown architectural fixture");
        endcase
        if(scenario!=23&&scenario!=29)finish_pc=cursor;
        emit(32'h00100073);
        if(cursor>=base+4096)$fatal(1,"CPU11 fixture exceeds its code page");
      end
    endfunction
    function void address_delay(input int destination=10);
      // Dividing the independently loaded pointer by one delays address
      // readiness while preserving the address. Both operands are architectural.
      emit(rr(1,2,29,5,destination));
    endfunction
    function void setup_memory();
      literal(29,data_base);emit(ri(1,0,0,2));emit(ri(91,0,0,3));
    endfunction
    function void independent_loads();
      setup_memory();
      // Warm unrelated words, then expose loads while an older store's address
      // is being computed. The conservative policy supplies the same result.
      emit(ri(64,29,3,20,3));emit(ri(72,29,3,21,3));
      for(int n=0;n<8;n++)begin
        address_delay();emit(ss(0,3,10,3));
        emit(ri(64,29,3,5,3));emit(ri(72,29,3,6,3));
        emit(rr(0,6,5,0,7));emit(ri(n+1,7,0,8));
      end
    endfunction
    function void violating_loads();
      setup_memory();emit(ri(0,29,3,20,3));
      for(int n=0;n<8;n++)begin
        emit(ri(100+n,0,0,3));address_delay();emit(ss(0,3,10,3));
        emit(ri(0,29,3,5,3));
        // All descendants must be killed on replay, even if already completed.
        emit(ri(1,5,0,6));emit(rr(0,5,6,0,7));emit(ss(32,7,29,3));
      end
    endfunction
    function void byte_forwarding();
      setup_memory();literal(3,64'h44332211);emit(ri('haa,0,0,4));
      for(int n=0;n<8;n++)begin
        // Keep retirement behind long arithmetic so the stores coexist in SQ.
        address_delay();emit(ss(0,3,29,2));emit(ss(1,4,29,0));
        emit(ri(0,29,6,5,3));emit(ri(1,29,4,6,3));
        emit(ss(2,4,29,1));emit(ri(2,29,5,9,3));emit(ri(0,29,3,7,3));
        emit(rr(0,5,7,4,8));
      end
    endfunction
    function void split_readiness();
      setup_memory();
      for(int n=0;n<8;n++)begin
        // Known address, delayed data; matching loads wait while unrelated
        // addresses remain eligible. Then reverse the readiness ordering.
        emit(rr(1,2,3,5,11));emit(ss(0,11,29,3));
        emit(ri(64,29,3,6,3));emit(ri(0,29,3,7,3));
        address_delay();emit(ss(8,3,10,3));
        emit(ri(72,29,3,8,3));emit(ri(8,29,3,9,3));
      end
    endfunction
    function void learned_dependence();
      bit[63:0] loop_pc;
      setup_memory();emit(ri(12,0,0,20));emit(ri(0,29,3,5,3));
      loop_pc=cursor;
      address_delay();emit(ss(0,20,10,3));emit(ri(0,29,3,5,3));
      emit(ri(1,5,0,6));emit(ri(-1,20,0,20));
      emit(ref_branch(int'(loop_pc-cursor),20,1));
      // A second producer at a different PC shares the address. Training and
      // exact disambiguation must survive changing producer relationships.
      emit(ri(8,0,0,20));loop_pc=cursor;
      address_delay();emit(ss(0,3,10,3));emit(ri(0,29,3,7,3));
      emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
    endfunction
    function void ordered_effects();
      setup_memory();literal(28,64'h10000000);
      for(int n=0;n<4;n++)begin
        address_delay();emit(ss(0,3,10,3));emit(ri(64,29,3,5,3));
        emit(32'h0330000f); // FENCE rw,rw.
        emit(aa(0,3,29,3,6,3));
        emit(aa(2,0,29,3,7));emit(aa(3,3,29,3,8));
        emit(ss(0,3,28,3));emit(ri(0,28,3,9,3));
      end
      emit(32'h0000100f);
    endfunction
    function void miss_pressure();
      setup_memory();
      for(int n=0;n<8;n++)begin
        int offset;
        offset=n*64;
        address_delay();
        // Same-word waiters plus unrelated words force merging and exhaustion
        // in the small MSHR configuration without relying on final memory.
        emit(ri(offset,29,4,5,3));emit(ri(offset+1,29,4,6,3));
        emit(ri(offset+2,29,5,7,3));emit(ri(offset+8,29,3,8,3));
        emit(ri(offset+16,29,3,9,3));emit(rr(0,6,5,0,11));
      end
    endfunction
    function void virtual_aliases();
      bit[63:0] root,l1,l0,pte;
      root=base+64'h9000;l1=base+64'ha000;l0=base+64'hb000;
      memory.write(root+8,((l1>>12)<<10)|1,8);
      memory.write(l1,((l0>>12)<<10)|1,8);
      pte=((data_base>>12)<<10)|64'hc7;
      memory.write(l0,pte,8);memory.write(l0+8,pte,8);
      literal(20,64'h40000000);literal(21,64'h40001000);
      literal(22,64'h003fffffffffffff);literal(23,(64'd8<<60)|(root>>12));
      literal(24,64'h20800);emit(ri(1,0,0,2));emit(ri(119,0,0,3));
      emit(csr('h3b0,22,1,0));emit(ri(31,0,0,25));emit(csr('h3a0,25,1,0));
      emit(csr('h180,23,1,0));emit(32'h12000073);emit(csr('h300,24,2,0));
      for(int n=0;n<6;n++)begin
        emit(rr(1,2,20,5,10));emit(ss(0,3,10,3));
        emit(ri(0,21,3,5,3));emit(ri(n+1,5,0,6));
      end
      emit(csr('h300,24,3,0));emit(32'h12000073);
    endfunction
    function void wide_versions();
      setup_memory();
      for(int n=0;n<24;n++)begin
        if(n%4==0)address_delay();
        emit(ri(n,0,0,5));emit(ri(1,5,0,6));
        emit(ri(n+17,0,0,5));emit(rr(0,5,6,0,7));
        emit(ri(n+2,0,0,8));emit(ri(n+3,0,0,9));
        emit(ri(n+4,0,0,11));emit(ri(n+5,0,0,12));
      end
      emit(csr('hb02,0,2,13)); // Independent architectural instret check.
    endfunction
    function void branch_positions();
      emit(ri(8,0,0,20));
      for(int lane=0;lane<4;lane++)begin
        for(int n=0;n<lane;n++)half(16'h0001);
        for(int n=0;n<8;n++)begin
          emit(ri(n+1,0,0,5));emit(32'h00000463);emit(32'hffffffff);
          half(16'h0001);emit(32'h0080006f);emit(32'hffffffff);
          emit(ri(n+3,0,0,6));
        end
      end
    endfunction
    function void wide_straddles();
      for(int pattern=0;pattern<16;pattern++)begin
        half(16'h0001);
        for(int lane=0;lane<4;lane++)begin
          if(((pattern>>lane)&1)!=0)half(16'h0001);
          else emit(ri(pattern*4+lane,0,0,5+lane));
        end
        emit(ri(pattern,0,0,12));
      end
    endfunction
    function void instruction_lookahead();
      bit[63:0] loop_pc;
      emit(ri(4,0,0,20));loop_pc=cursor;
      for(int n=0;n<144;n++)begin
        if(n%7==0)half(16'h0001);
        emit(ri(n,0,0,5+n%15));
      end
      emit(ri(-1,20,0,20));emit(ref_branch(int'(loop_pc-cursor),20,1));
      emit(32'h0000100f);
    endfunction
    function void wide_fault(input int lane);
      setup_memory();address_delay();
      for(int n=0;n<lane;n++)emit(ri(n+1,0,0,5+n));
      finish_pc=cursor;finish_cause=4;emit(ri(1,29,3,12,3));
      for(int n=0;n<8;n++)emit(ri(n+91,0,0,13+n));
      emit(ss(0,3,29,3));
    endfunction
  endclass
endpackage
