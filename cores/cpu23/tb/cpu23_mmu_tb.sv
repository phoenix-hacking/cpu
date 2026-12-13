`timescale 1ns/1ps
module cpu23_mmu_tb #(parameter int N=8);
  import cpu23_pkg::*;
  bit clk,rst_n,flush,valid,take,accepted,denied,returned,error;
  always #5 clk=!clk;
  translation_t request;
  outcome_t result;
  logic ready,done,issue,receive_pte;
  logic [63:0] address,pte;
  logic [31:0] reads,hits,retries;
  cpu23_gstage_mmu #(.ENTRIES(N)) dut(.*);
  int seed,random_state,tests,ticks,successes,vs_faults,g_faults,implicit_faults,races;
  int matrix,identity_cases,broken_vs,level_checks;
  int bad_implicit_beat,small_cost,huge_cost;
  int vs_depth,g_depth,break_vs,break_g,stall_at,at,walks;
  bit [7:0] vf,gf;
  bit [63:0] spa;
  bit [63:0] table_mem[longint unsigned];
  int bins_hit[4][4][3][2][2][2];
  function automatic bit [63:0] branch_to(bit [63:0] base);
    return (base>>2)|1;
  endfunction
  // Sparse memory oracle. VS tables at 0x1000-0x3000 are independently
  // remapped by G to 0x11000-0x13000. Final GPA belongs to a different GiB.
  task automatic tables();
    longint unsigned leaf;
    table_mem.delete();
    table_mem['h4000]=branch_to('h6000);
    table_mem['h6000]=branch_to('h7000);
    for(int l=1;l<=3;l++) begin
      table_mem[64'h7000+8*l]=l==break_vs ? 0 : ((64'h10000+4096*l)>>2)|64'h53;
      leaf=g_depth==0 ? spa : 64'h40000000;
      table_mem[(g_depth==0 ? 64'd0 : 64'h10000)+4096*l]=l==vs_depth ?
            ((leaf>>2)|64'(vf)) : branch_to(4096*(64'(l)+1));
    end
    if(broken_vs!=0) table_mem[64'h10000+4096*broken_vs]=0;
    table_mem['h4008]=g_depth==1 ? (spa>>2)|64'(gf) : branch_to('h8000);
    table_mem['h8000]=g_depth==2 ? (spa>>2)|64'(gf) : branch_to('h9000);
    table_mem['h9000]=(spa>>2)|64'(gf);
    if(break_g!=0) table_mem[break_g==1 ? 'h4008 : break_g==2 ? 'h8000 : 'h9000]=0;
  endtask
  task automatic tick();
    @(negedge clk);
    ticks++;
    if(ticks>5000000) $fatal(1,"global timeout");
  endtask
  task automatic invalidate();
    flush=1;tick();flush=0;
  endtask
  task automatic run(input int fence_step=0);
    int start;
    bit [63:0] addr;
    outcome_t held;
    start=ticks;
    while(!ready) tick();
    valid=1;tick();valid=0;at=0;
    while(!done) begin
      if(ticks-start>500) $fatal(1,"progress");
      if(issue) begin
        addr=address;
        if(!table_mem.exists(addr)) $fatal(1,"bad PTE address %h",addr);
        repeat($urandom_range(2)) begin tick();if(address!=addr || !issue) $fatal(1,"offer changed");end
        accepted=1;tick();accepted=0;at++;pte=at==bad_implicit_beat ? 0 : table_mem[addr];
        if(!receive_pte) $fatal(1,"no read owner");
        repeat($urandom_range(2)) tick();
        if(fence_step!=0 && at==fence_step) begin
          spa=64'hc0000000;tables();races++;
          if(stall_at==0) invalidate();
          else if(stall_at==1) flush=1;
        end
        returned=1;tick();returned=0;flush=0;
        if(at==fence_step && stall_at==2 && fence_step!=0) invalidate();
      end else tick();
    end
    held=result;
    repeat($urandom_range(3)) begin tick();if(!done || held!=result) $fatal(1,"result changed");end
    take=1;tick();take=0;tests++;
  endtask
  function automatic bit permits(bit [7:0] flags,bit second);
    if(!flags[0] || !flags[6] || (flags[2] && !flags[1])) return 0;
    if(second || !request.supervisor) begin if(!flags[4]) return 0;end
    else if(flags[4] && (request.execute || !request.sum)) return 0;
    if(request.store) return flags[7] && flags[2];
    if(request.execute) return flags[3];
    return flags[1] || (flags[3] && (request.host_mxr || (!second && request.mxr)));
  endfunction
  task automatic check_access();
    int cause,kind;
    bit vs_bad,g_bad;
    bit [63:0] expected;
    kind=request.execute ? 0 : request.store ? 2 : 1;
    vs_bad=broken_vs!=0 || (vs_depth!=0 && !permits(vf,0));
    g_bad=g_depth!=0 && (!permits(gf,1) || break_g!=0);
    cause=break_vs!=0 ? 20 : vs_bad ? 12 : g_bad ? 20 : 0;
    if(cause!=0) cause+=kind==2 ? 3 : kind;
    if(int'(result.cause)!=cause) $fatal(1,"permission expected=%d got=%d vs=%d g=%d vf=%h gf=%h",cause,result.cause,vs_depth,g_depth,vf,gf);
    if(cause==0) begin
      expected=(vs_depth==0 && g_depth==0 ? request.va : spa | (request.va & 4095));
      if(result.pa!=expected) $fatal(1,"translation got=%h expected=%h",result.pa,expected);
      successes++;
    end else if(cause>=20) begin
      expected=break_vs!=0 ? 4096*break_vs : 64'h40000000 | (request.va&4095);
      if(result.htval!=expected>>2 || result.htinst!=(break_vs!=0 ? 'h3000 : 0)) $fatal(1,"fault metadata");
      if(break_vs!=0) implicit_faults++;else g_faults++;
    end else begin vs_faults++;if(result.htval!=0 || result.htinst!=0) $fatal(1,"VS metadata");end
    bins_hit[vs_depth][g_depth][kind][request.supervisor][vs_bad][g_bad]++;
  endtask
  task automatic configure_walk();
    request.vsatp=vs_depth==0 ? 0 : 64'h8000100000000001;
    request.hgatp=g_depth==0 ? 0 : 64'h8000200000000004;
    request.va=(vs_depth==0 && g_depth!=0 ? 64'h40000000 : 0) | 64'($urandom_range(4095));
    tables();
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=23;
    random_state=$urandom(seed);repeat(3) tick();rst_n=1;request='0;spa=64'h80000000;
    for(vs_depth=0;vs_depth<=3;vs_depth++) for(g_depth=0;g_depth<=3;g_depth++)
      for(int k=0;k<3;k++) for(int u=0;u<2;u++) for(int trial=0;trial<80;trial++) begin
        invalidate();request.supervisor=1'(u);request.store=k==2;request.execute=k==0;
        request.mxr=1'($urandom);request.host_mxr=1'($urandom);request.sum=1'($urandom);
        vf=trial<4 ? (trial[0] ? 0 : u==1 ? 8'hcf : 8'hdf) : 8'($urandom)|8'h09;
        gf=trial<4 ? (trial[1] ? 0 : 8'hdf) : 8'($urandom)|8'h09;
        configure_walk();run();check_access();
      end
    for(int v=0;v<=3;v++) for(int g=0;g<=3;g++) for(int k=0;k<3;k++) for(int u=0;u<2;u++)
      for(int b=0;b<=(v!=0 ? 1 : 0);b++) for(int c=0;c<=(g!=0 ? 1 : 0);c++)
        begin
          if(bins_hit[v][g][k][u][b][c]==0) $fatal(1,"missing matrix cross");
          matrix++;
        end
    request='0;vf=8'hff;gf=8'hdf;vs_depth=3;g_depth=3;
    for(int k=0;k<3;k++) for(int l=1;l<=3;l++) for(int stage=0;stage<3;stage++) begin
      invalidate();request.store=k==2;request.execute=k==0;
      break_vs=stage==0 ? l : 0;break_g=stage==1 ? l : 0;broken_vs=stage==2 ? l : 0;
      configure_walk();run();check_access();
      if(int'(result.level)!=(stage==0 ? 0 : 3-l)) $fatal(1,"fault level");
      level_checks++;
    end
    // Fault G at the two upper levels on each of the three implicit
    // VS PTE fetches. The intermediate GPAs share those entries, so
    // inject by response ordinal instead of corrupting an earlier fetch.
    break_g=0;broken_vs=0;
    for(int kind=0;kind<3;kind++) for(int step=1;step<=3;step++)
    for(int gstep=1;gstep<=2;gstep++) begin
      invalidate();request.execute=kind==0;request.store=kind==2;break_vs=step;
      bad_implicit_beat=(step-1)*4+gstep;
      configure_walk();run();check_access();
      if(int'(result.level)!=3-gstep || at!=bad_implicit_beat) $fatal(1,"implicit level");
      level_checks++;
    end
    bad_implicit_beat=0;
    break_vs=0;break_g=0;broken_vs=0;request.store=0;request.execute=0;
    for(stall_at=0;stall_at<3;stall_at++) for(int j=1;j<=15;j++) begin
      spa=64'h80000000;invalidate();configure_walk();run(j);check_access();
      run();check_access();if(!result.hit) $fatal(1,"lost fill");
    end
    for(int which=0;which<2;which++) for(int glob=0;glob<2;glob++)
    for(int wrap=0;wrap<2;wrap++) begin
      vf=glob==1 ? 8'hff : 8'hdf;
      spa=64'h80000000;invalidate();configure_walk();request.va=0;
      request.hgatp[57:44]=wrap!=0 ? '1 : '0;request.vsatp[59:44]=wrap!=0 ? '1 : '0;
      run();check_access();run();check_access();if(!result.hit) $fatal(1,"cold identity");
      if(which==0) request.hgatp[57:44]++;
      else request.vsatp[59:44]++;
      spa=64'hc0000000;tables();run();check_access();if(result.hit) $fatal(1,"identity");
      invalidate();request.hgatp[57:44]=wrap!=0 ? '1 : '0;request.vsatp[59:44]=wrap!=0 ? '1 : '0;
      run();check_access();if(result.hit) $fatal(1,"reuse");
      identity_cases++;
    end
    vf=8'hff;
    // Equal cold references. VS and final G mappings at either 4 KiB
    // or 1 GiB. G still translates the VS page-table backing at 4 KiB.
    for(int big=0;big<2;big++) begin
      int start;
      invalidate();vs_depth=big==1 ? 1 : 3;g_depth=vs_depth;
      start=reads;
      for(int n=0;n<16;n++) begin invalidate();configure_walk();run();check_access();end
      if(big==1) huge_cost=reads-start;else small_cost=reads-start;
    end
    if(huge_cost!=80 || small_cost!=240) $fatal(1,"walk amplification");
    vs_depth=3;g_depth=3;configure_walk();
    invalidate();valid=1;tick();valid=0;while(!issue)tick();
    accepted=1;tick();accepted=0;rst_n=0;tick();rst_n=1;tick();
    if(!ready || done || issue || receive_pte) $fatal(1,"reset owner");
    invalidate();configure_walk();walks=ticks;
    for(int n=0;n<64;n++) begin request.va[14:12]=3'(n);table_mem[64'h13000+8*(64'(n)%8)]=64'h100000ff;run();end
    $display("MMU_PASS entries=%0d seed=%0d small_reads=%0d huge_reads=%0d tests=%0d matrix=%0d levels=%0d identities=%0d ok=%0d vs=%0d g=%0d implicit=%0d fence_cases=%0d sweep_cycles=%0d hits=%0d reads=%0d",N,seed,small_cost,huge_cost,tests,matrix,level_checks,identity_cases,successes,vs_faults,g_faults,implicit_faults,races,ticks-walks,hits,reads);
    $finish;
  end
endmodule
