`timescale 1ns/1ps
// An Sv39 user data stream crosses a page at each possible fault index.
// The machine handler snapshots v8 before repair so a later successful
// retry cannot conceal a lost prefix or a speculative suffix.
module cpu16_restart_tb #(parameter int WIDTH=4, VLEN=256, LANES=2);
  `include "tb/cpu16_program.svh"
  localparam int PAGE=0, PERMISSION=1, PROTECTION=2, BUS=3;
  int kind, target, first_va, bad_page, leaf, expected_pc, fault_pc, end_pc;
  int events, repairs, retries, snapshots, results, transfers, traps, rejects;
  int total_cycles, cases, total_ops, total_retries;
  bit store, masked, suppress, done;
  logic [7:0] active;
  logic [63:0] cause;
  assign irq=0;

  function automatic int physical(int i);
    int va;
    va=first_va+4*i;
    return va<'h1000 ? 'h4000+va : 'h6000+(va-'h1000);
  endfunction
  function automatic logic [31:0] old_word(int i);
    return 32'hb0b0_1234 ^ (i*32'h10001001);
  endfunction
  function automatic logic [31:0] source_word(int i);
    return 32'h05ef_43ac ^ (i*32'h08040201);
  endfunction
  function automatic logic [31:0] word_at(int p);
    return mem[p/8][8*(p%8)+:32];
  endfunction
  function automatic int prefix_count(int limit);
    int count;
    count=0;
    for (int i=0;i<limit;i++) if (active[i]) count++;
    return count;
  endfunction
  assign inject=kind==BUS && !req.instruction && addr==physical(target) && retries==0;

  task automatic prepare();
    int denied;
    logic [63:0] good_leaf;
    // A fault on element zero denies the first page, with the page
    // boundary midway through the vector. All other cases deny page 1.
    first_va=target==0 ? 'hff0 : 'h1000-4*target;
    bad_page=target==0 ? 0 : 1;
    leaf='h3000+8*bad_page;
    denied=bad_page==0 ? 'h4000 : 'h6000;
    active=masked ? (target[0] ? 8'haa : 8'h55) : 8'hff;
    if (suppress) active=~active;
    cause=(kind==PAGE || kind==PERMISSION ? 64'd13 : 64'd5)+(store ? 2 : 0);
    mem['h1000/8]=((BASE+'h2000)>>2)|1;
    mem['h2000/8]=((BASE+'h3000)>>2)|1;
    mem['h3000/8]=((BASE+'h4000)>>2)|'hd7;
    mem['h3008/8]=((BASE+'h6000)>>2)|'hd7;
    mem['h3010/8]=((BASE+'h7000)>>2)|'hd7;
    good_leaf=mem[leaf/8];
    if (kind==PAGE) mem[leaf/8]=0;
    if (kind==PERMISSION) mem[leaf/8]=good_leaf & ~64'h10; // user denied
    mem['h300/8]=64'h8000_0000_0008_0001;
    mem['h308/8]=64'h20200;
    mem['h310/8]=BASE+64'(leaf);
    mem['h318/8]=good_leaf;
    mem['h320/8]=(BASE+64'(denied))>>2;
    mem['h328/8]=(BASE+64'(denied)+'h1000)>>2;
    mem['h330/8]=kind==PROTECTION ? 64'h0f080f : 64'h0f0f0f;
    mem['h338/8]=64'h0f0f0f;
    mem['h340/8]=BASE+'h7100;
    mem['h7080/8]=64'(active);
    for (int i=0;i<8;i++) begin
      int p;
      p=physical(i);
      mem[p/8][8*(p%8)+:32]=store ? old_word(i) : source_word(i);
      mem[('h7000+4*i)/8][32*(i%2)+:32]=store ? source_word(i) : old_word(i);
      mem[('h7040+4*i)/8]='1;
      mem[('h7100+4*i)/8]='1;
    end
    pc=0;
    emit(32'h0000_0517); // auipc x10,0
    emit(addi(1,10,'h200)); emit(csr('h305,0,1));
    emit(ld(1,10,'h320)); emit(csr('h3b0,0,1));
    emit(ld(1,10,'h328)); emit(csr('h3b1,0,1));
    emit(addi(1,0,-1)); emit(csr('h3b2,0,1));
    emit(ld(1,10,'h330)); emit(csr('h3a0,0,1));
    emit(ld(2,10,'h300)); emit(ld(3,10,'h308));
    emit(ld(14,10,'h310)); emit(ld(15,10,'h318));
    emit(ld(16,10,'h338)); emit(ld(17,10,'h340));
    emit(csr('h180,0,2)); emit(csr('h300,0,3));
    emit(32'h0000_15b7); emit(addi(11,11,first_va-'h1000)); // x11 = test VA
    emit(32'h0000_2637); // x12 = safe user page
    emit(addi(13,12,64)); emit(addi(18,12,128));
    emit(vseti(8));
    emit(vmem(0,8,12));
    emit(vmem(0,0,18,1,0,11)); // vlm.v v0
    fault_pc=pc; emit(vmem(store,8,11,!masked));
    emit(csr('h008,21,0,2)); // check successful vstart reset before any store
    emit(vmem(1,8,13));
    end_pc=pc; emit(WFI);

    pc='h200;
    emit(csr('h008,20,0,2)); emit(csr('h341,22,0,2));
    emit(csr('h342,23,0,2)); emit(csr('h343,24,0,2));
    emit(csr('h008,0,0)); emit(vmem(1,8,17)); // full pre-repair image
    emit(csr('h008,0,20));
    emit({7'd0,5'd15,5'd14,3'd3,5'd0,7'h23}); // sd x15,0(x14)
    emit(csr('h3a0,0,16));
    emit(32'h12000073); emit(MRET);
    events=0; repairs=0; retries=0; snapshots=0; results=0;
    transfers=0; traps=0; rejects=0; expected_pc=0; done=0;
  endtask

  task automatic observe_bus();
    int i;
    if (req.instruction) return;
    if (addr>='h4000 && addr<'h7000) begin
      // The next successful element must be in increasing active order.
      i=0;
      for (int k=0;k<8;k++) if (active[k] && prefix_count(k)==transfers) i=k;
      if (transfers>=prefix_count(8) || addr!=physical(i) || req.size!=2 ||
          req.kind!=(store ? MEM_WRITE : MEM_READ)) $fatal(1,"CPU16_RESTART_ORDER %x index=%0d",addr,i);
      if (store && (req.wstrb!=(8'h0f<<addr[2:0]) ||
                    req.wdata[32*addr[2]+:32]!==source_word(i))) $fatal(1,"CPU16_RESTART_DATA");
      if (inject) rejects++;
      else begin
        if (!suppress && i>=target && retries!=1) $fatal(1,"CPU16_RESTART_EARLY");
        transfers++;
      end
    end else if (req.kind==MEM_WRITE) begin
      if (addr==leaf && req.size==3 && req.wstrb=='1 && traps==1 && snapshots==8) repairs++;
      else if (addr=='h7100+4*snapshots && traps==1 && retries==0 && snapshots<8) snapshots++;
      else if (addr=='h7040+4*results && events==1 && results<8) results++;
      else $fatal(1,"CPU16_RESTART_WRITE %x",addr);
    end
  endtask

  task automatic check_image(bit partial);
    for (int i=0;i<8;i++) begin
      bit complete;
      logic [31:0] wanted;
      complete=active[i] && (!partial || i<target);
      wanted=complete ? source_word(i) : old_word(i);
      if (word_at(physical(i))!==(store ? wanted : source_word(i)))
        $fatal(1,"CPU16_RESTART_MEMORY partial=%b index=%0d",partial,i);
      if (word_at((partial ? 'h7100 : 'h7040)+4*i)!==(store ? source_word(i) : wanted))
        $fatal(1,"CPU16_RESTART_VRF partial=%b index=%0d",partial,i);
    end
  endtask

  task automatic observe_retire(retire_t r,int lane);
    check_pc(r,expected_pc);
    if (r.trap) begin
      if (suppress || lane!=0 || r.rd_write || traps!=0 || expected_pc!=fault_pc ||
          r.cause!==cause || r.tval!==64'(first_va+4*target) ||
          transfers!=prefix_count(target) || rejects!=int'(kind==BUS))
        $fatal(1,"CPU16_RESTART_PRECISE pc=%x cause=%0d va=%x prefix=%0d",r.pc,r.cause,r.tval,transfers);
      traps++;
      expected_pc='h200;
    end else begin
      if (expected_pc==fault_pc) begin
        if (retries!=int'(!suppress) || transfers!=prefix_count(8)) $fatal(1,"CPU16_RESTART_COUNT");
        events++;
      end
      case (r.insn)
        csr('h008,20,0,2): check_rd(r,64'(target));
        csr('h341,22,0,2): check_rd(r,BASE+64'(fault_pc));
        csr('h342,23,0,2): check_rd(r,cause);
        csr('h343,24,0,2): check_rd(r,64'(first_va+4*target));
        csr('h008,21,0,2): check_rd(r,0);
        default: ;
      endcase
      if (r.insn==MRET) begin
        if (traps!=1 || snapshots!=8 || repairs!=1 || retries!=0) $fatal(1,"CPU16_RESTART_HANDLER");
        check_image(1);
        retries++;
        expected_pc=fault_pc;
      end else begin
        if (expected_pc==end_pc) done=1;
        expected_pc+=4;
      end
    end
  endtask

  always @(posedge clk) if (rst_n) begin
    if (accepted) observe_bus();
    for (int l=0;l<WIDTH;l++) if (trace[l].valid) observe_retire(trace[l],l);
  end

  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=42;
    for (int k=0;k<5;k++) for (int s=0;s<2;s++) for (int m=0;m<2;m++)
      for (int t=0;t<8;t++) if (k!=4 || m!=0) begin
        kind=k==4 ? BUS : k; suppress=k==4; store=s[0]; masked=m[0]; target=t;
        prepare();
        repeat (5) @(negedge clk);
        rst_n=1;
        do @(negedge clk); while (!done);
        if (events!=1 || results!=8 || traps!=int'(!suppress) || retries!=traps ||
            rejects!=int'(kind==BUS && !suppress) || stalled==0) $fatal(1,"CPU16_RESTART_INCOMPLETE");
        check_image(0);
        $display("CPU16_RESTART_CELL width=%0d kind=%0d store=%0d masked=%0d target=%0d traps=%0d transfers=%0d",
                 WIDTH,k,s,m,t,traps,transfers);
        cases++; total_cycles+=cycles; total_ops+=transfers; total_retries+=retries;
        rst_n=0;
        @(negedge clk);
      end
    $display("CPU16_RESTART_PASS width=%0d seed=%0d cases=%0d restarts=%0d transfers=%0d cycles=%0d",
             WIDTH,seed,cases,total_retries,total_ops,total_cycles);
    $finish;
  end
endmodule
