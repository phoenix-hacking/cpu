`timescale 1ns/1ps
// Two supervisor execution streams alternate through a machine scheduler.
// No vector state is initialized through an internal connection. Each
// context changes v8 on resumption, so restoring its boot image is wrong.
module cpu16_context_tb #(parameter int WIDTH=4, VLEN=256, LANES=2);
  `include "tb/cpu16_program.svh"
  localparam int TIMER=0, EXCEPTION=1, YIELD=2;
  localparam int FIRST=WIDTH==4 ? 0 : 1;
  localparam logic [31:0] INCREMENT={6'd0,1'b1,5'd8,5'd1,3'd3,5'd8,7'h57};
  logic [63:0] expected[2][128];
  int saved_vs[2];
  int expected_pc, step, owner, writes, traps, changes, checks, end_pc;
  int switch_pc[9];
  bit wake, done;
  assign inject=0;
  assign irq=wake ? 12'h080 : 0;

  function automatic int slot(int id);
    return 'h3000+id*'h1000;
  endfunction
  function automatic int handler(int i);
    return 'h400+256*i;
  endfunction
  function automatic int resume_pc(int i);
    return 'h1000+128*i;
  endfunction
  function automatic int outgoing_vs(int i);
    case (i/3)
      0: return 2; // clean
      1: return 3; // dirty
      default: return 0; // off
    endcase
  endfunction
  function automatic logic [63:0] header(int id, index);
    case (index)
      0: return 64'h880 | (64'(saved_vs[id])<<9); // MPP=S, MPIE, VS
      1: return id==0 ? 6 : 13; // vl
      2: return id==0 ? 16 : 8; // e32 or e16, LMUL=1
      3: return id==0 ? 3 : 5; // vstart
      default: return id==0 ? 5 : 2; // vxrm and vxsat
    endcase
  endfunction
  function automatic logic [31:0] sd(int rs, base, offset);
    return {offset[11:5],5'(rs),5'(base),3'd3,offset[4:0],7'h23};
  endfunction
  task automatic restore(int id, i);
    emit(ld(11,10,'h200+id*8));
    emit(ld(12,10,'h220+i*8)); emit(csr('h341,0,12));
    emit(ld(13,10,'h280+i*8)); emit(csr('h305,0,13));
    emit(addi(14,11,64));
    for (int j=0;j<4;j++) begin
      emit(vmem(0,j*8,14,1,7,8,0,7)); // vl8re64.v
      emit(addi(14,14,256));
    end
    for (int j=0;j<5;j++) emit(ld(16+j,11,8*j));
    emit({7'b1000000,5'd18,5'd17,3'd7,5'd0,7'h57}); // vsetvl x0,x17,x18
    emit(csr('h00f,0,20)); emit(csr('h008,0,19));
    emit(csr('h300,0,16)); emit(MRET);
  endtask
  task automatic save_image(int id);
    emit(ld(11,10,'h200+id*8));
    emit(csr('h300,16,0,2));
    emit(csr('h300,0,2,2)); // enable VS even for a disabled outgoing owner
    emit(csr('hc20,17,0,2)); emit(csr('hc21,18,0,2));
    emit(csr('h008,19,0,2)); emit(csr('h00f,20,0,2));
    for (int j=0;j<5;j++) emit(sd(16+j,11,8*j));
    emit(csr('h008,0,0)); emit({12'd27,5'd0,3'd7,5'd21,7'h57}); // VLMAX e64,m8
    emit(addi(14,11,64));
    for (int j=0;j<4;j++) begin
      emit(vmem(1,j*8,14,1,7)); emit(addi(14,14,256));
    end
  endtask

  task automatic prepare();
    for (int id=0;id<2;id++) begin
      saved_vs[id]=id==0 ? 2 : 3;
      mem[('h200+id*8)/8]=BASE+64'(slot(id));
      for (int j=0;j<5;j++) mem[slot(id)/8+j]=header(id,j);
      for (int j=0;j<128;j++) begin
        expected[id][j]=(id==0 ? 64'h1234_231a_1f53_9f75 : 64'ha8e1_7bf2_9132_ad56)
                         ^ (64'h0182_4041_0203_0507*64'(j));
        mem[slot(id)/8+8+j]=expected[id][j];
      end
    end
    pc=0;
    emit(32'h0000_0517); // auipc x10,0
    emit(addi(1,0,-1)); emit(csr('h3b0,0,1));
    emit(addi(1,0,15)); emit(csr('h3a0,0,1));
    emit(addi(1,0,128)); emit(csr('h304,0,1)); // MTIE
    emit(addi(2,0,512)); emit(csr('h300,0,2));
    restore(FIRST,0);
    for (int i=0;i<9;i++) begin
      int id;
      id=FIRST^(i%2);
      mem[('h220+i*8)/8]=BASE+64'(resume_pc(i));
      mem[('h280+i*8)/8]=BASE+64'(handler(i));
      pc=resume_pc(i);
      emit(csr('h100,15,0,2)); // sstatus must reflect the restored VS
      emit(csr('h100,0,2,2));
      emit(csr('hc20,17,0,2)); emit(csr('hc21,18,0,2));
      emit(csr('h008,19,0,2)); emit(csr('h00f,20,0,2));
      emit(INCREMENT); // starts at the restored nonzero vstart
      emit(csr('h008,22,0,2)); emit(csr('h008,0,19));
      emit(addi(3,0,outgoing_vs(i)<<9)); emit(csr('h100,0,3));
      switch_pc[i]=pc;
      case (i%3)
        TIMER: emit(WFI);
        EXCEPTION: emit(outgoing_vs(i)==0 ? csr('h008,23,0,2) : 32'h00100073);
        YIELD: emit(32'h00000073); // supervisor ECALL
      endcase
      pc=handler(i);
      save_image(id);
      if (i<8) restore(1-id,i+1);
      else begin end_pc=pc; emit(WFI); end
      if (pc>handler(i+1)) $fatal(1,"CPU16_CONTEXT_IMAGE_SIZE");
    end
  endtask

  task automatic advance_reference();
    // Only elements in [vstart,vl) of v8 change on each visit.
    if (owner==0) begin
      for (int j=3;j<6;j++) expected[0][32+j/2][32*(j%2)+:32]+=32'd1;
    end else begin
      for (int j=5;j<13;j++) expected[1][32+j/4][16*(j%4)+:16]+=16'd1;
    end
    changes++;
  endtask
  task automatic check_store();
    int p, index;
    logic [63:0] wanted;
    index=writes%133;
    p=slot(owner)+(index<5 ? 8*index : 64+8*(index-5));
    wanted=index<5 ? header(owner,index) : expected[owner][index-5];
    if (addr!==p || req.wstrb!='1 || req.size!=3 || traps!=step+1)
      $fatal(1,"CPU16_CONTEXT_STORE step=%0d addr=%x wanted=%x",step,addr,p);
    if (index==0) begin
      if (req.wdata[12:11]!=PRIV_S || req.wdata[10:9]!==wanted[10:9])
        $fatal(1,"CPU16_CONTEXT_MSTATUS %h",req.wdata);
    end else if (req.wdata!==wanted)
      $fatal(1,"CPU16_CONTEXT_CONTENT step=%0d index=%0d wanted=%h got=%h",step,index,wanted,req.wdata);
    writes++;
    if (index==132)
      $display("CPU16_CONTEXT_CELL width=%0d step=%0d owner=%0d vs=%0d event=%0d start=%0d words=128",
               WIDTH,step,owner,saved_vs[owner],step%3,header(owner,3));
  endtask
  task automatic observe(retire_t r);
    bit supervisor;
    supervisor=expected_pc>='h1000;
    if (r.privilege!==(supervisor ? PRIV_S : PRIV_M)) $fatal(1,"CPU16_CONTEXT_PRIVILEGE pc=%h",r.pc);
    if (!r.interrupt_taken) check_pc(r,expected_pc);
    if (r.trap) begin
      logic [63:0] cause;
      cause=step%3==TIMER ? 64'h8000_0000_0000_0007 :
            step%3==YIELD ? 9 : outgoing_vs(step)==0 ? 2 : 3;
      if (r.cause!==cause || r.interrupt_taken!==(step%3==TIMER) ||
          r.pc!==BASE+64'(expected_pc) || expected_pc!=switch_pc[step]+(step%3==TIMER ? 4 : 0) ||
          csrs.mepc!==r.pc || csrs.mcause!==cause || csrs.mstatus[10:9]!==2'(outgoing_vs(step)) ||
          r.rd_write || traps!=step || changes!=step+1)
        $fatal(1,"CPU16_CONTEXT_TRAP step=%0d pc=%h cause=%h mepc=%h vs=%0d",step,r.pc,r.cause,csrs.mepc,csrs.mstatus[10:9]);
      saved_vs[owner]=outgoing_vs(step);
      wake<=0;
      traps++;
      expected_pc=handler(step);
    end else if (r.insn==MRET) begin
      if (writes!=133*traps || checks!=6*traps) $fatal(1,"CPU16_CONTEXT_EARLY");
      step=traps;
      owner=FIRST^(step%2);
      expected_pc=resume_pc(step);
    end else begin
      if (supervisor) begin
        case (r.insn)
          csr('h100,15,0,2): begin
            if (!r.rd_write || r.rd_data[10:9]!==2'(saved_vs[owner])) $fatal(1,"CPU16_CONTEXT_RESTORE_VS");
            checks++;
          end
          csr('hc20,17,0,2): begin check_rd(r,header(owner,1)); checks++; end
          csr('hc21,18,0,2): begin check_rd(r,header(owner,2)); checks++; end
          csr('h008,19,0,2): begin check_rd(r,header(owner,3)); checks++; end
          csr('h00f,20,0,2): begin check_rd(r,header(owner,4)); checks++; end
          INCREMENT: advance_reference();
          csr('h008,22,0,2): begin check_rd(r,0); checks++; end
          WFI: wake<=1;
          default: ;
        endcase
      end
      if (expected_pc==end_pc) done=1;
      expected_pc+=4;
    end
  endtask

  always @(posedge clk) if (rst_n) begin
    if (accepted && req.kind==MEM_WRITE) check_store();
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe(trace[l]);
  end
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    owner=FIRST;
    prepare();
    repeat (5) @(negedge clk);
    rst_n=1;
    do @(negedge clk); while (!done);
    if (writes!=9*133 || checks!=9*6 || changes!=9 || traps!=9) $fatal(1,"CPU16_CONTEXT_COUNT");
    for (int id=0;id<2;id++) for (int j=0;j<128;j++)
      if (mem[slot(id)/8+8+j]!==expected[id][j]) $fatal(1,"CPU16_CONTEXT_MEMORY");
    $display("CPU16_CONTEXT_PASS width=%0d seed=%0d traps=%0d saves=%0d restores=%0d checks=%0d cycles=%0d",
             WIDTH,seed,traps,writes/133,changes,checks,cycles);
    $finish;
  end
endmodule
