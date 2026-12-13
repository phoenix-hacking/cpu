`timescale 1ns/1ps
module cpu18_arch_tb;
  import cpu05_pkg::*;
  import cpu18_pkg::*;
  bit clk,rst_n,restart,intr;
  always #5 clk=~clk;
  localparam logic [31:0] WFI=32'h10500073,FENCE=32'h0330000f;
  logic [31:0] rom[1024];
  logic [20:0] index[8];
  logic [63:0] bus[8];
  logic [23:0] irq[8];
  logic [7:0] fault;
  flow_t flow[8];
  retire_t [7:0] trace[8];
  pmu_t pmu;
  logic [15:0] halted,commit_ok;
  logic idle,can_restart,restarted;
  int cycles,seed,peer,mode,layout,family,exception,ip,finished,irqs,scs,lrs,attempts,post;
  int fetched,overwritten,loads;
  logic [15:0] schedule_ready;
  int order[16],acount[16];
  logic [63:0] observed[16][4];
  bit interrupted,was_reset;
  logic [31:0] tickets;
  logic [15:0] done;
  for(genvar i=0;i<8;i++) begin: port
    assign irq[i]=(i==0 && intr) ? 24'h80 : 0;
    assign bus[i]={rom[{index[i][8:0],1'b1}],rom[{index[i][8:0],1'b0}]};
    assign flow[i]='{'1,{8{(cycles+seed+i)%6!=1}},(cycles+i)%5!=0,(cycles+i)%3!=0};
    assign schedule_ready[2*i+:2]={(cycles+seed+i)%7!=1,(cycles+seed+i)%11!=2};
  end
  always_comb begin
    commit_ok=schedule_ready;
    if(family==5) begin
      if(fetched==0) commit_ok[peer]=0;
      else if(overwritten==0 || cycles<overwritten+10) commit_ok[0]=0;
    end
  end
  cpu18_system dut(.clk_i(clk),.rst_ni(rst_n),.epoch_i(16'd18),.hash_i(seed[0]),
    .restart_i(restart),.restart_ready_o(can_restart),.restarted_o(restarted),
    .satp_o(),.scratch_o(),.time_i(64'(cycles)),.irq_i(irq),.commit_ready_i(commit_ok),
    .rom_word_o(index),.rom_data_i(bus),.flow_i(flow),.halted_o(halted),.trace_o(trace),
    .idle_o(idle),.pmu_o(pmu),.fault_o(fault));

  function automatic logic [31:0] addi(int d,a,k);
    return {12'(k),5'(a),3'd0,5'(d),7'h13};
  endfunction
  function automatic logic [31:0] atom(int fn,d,a,b,ord);
    return {5'(fn),2'(ord),5'(b),5'(a),3'd3,5'(d),7'h2f};
  endfunction
  function automatic logic [31:0] store(int off);
    return {7'(off>>5),5'd4,5'd10,3'd3,5'(off),7'h23};
  endfunction
  task automatic emit(logic [31:0] word);
    rom[ip]=word;ip++;
  endtask
  task automatic poll(int off);
    emit({12'(off),5'd10,3'd3,5'd8,7'h03});
    emit(32'hfe040ee3);
  endtask
  task automatic program_rom();
    for(int i=0;i<1024;i++) rom[i]=WFI;
    ip=0;
    emit(32'h00001517); // a0 = coherent page
    emit(32'hf14020f3); // x1 = mhartid
    emit(32'h00709113); // x2 = hart * 128
    emit(32'h00000197);
    emit(32'h002181b3);
    emit(32'h07418067); // jump to base + 128 + 128 * hart
    rom[900]=32'h30200073;
    for(int h=0;h<16;h++) begin
      ip=32*(h+1);
      emit(addi(4,0,1));
      if(family==4) emit(atom(0,11,10,4,3));
      else if(h==0 || h==peer) begin
        emit(addi(5,10,8*layout));
        if(family==5) begin
          if(h==0) emit(32'h00053583); // ld x11,0(a0)
          else begin
            if(mode==2) emit(FENCE);
            emit(atom(1,11,5,4,mode==0 ? 2 : mode==1 ? 1 : 0));
          end
        end else if(family<3) begin
          // SB, LB and MP use atomic swap to publish 1 and atomic add
          // of zero to read. Every operation returns the old value.
          int first,second;
          first=h==0 ? 10 : 5;second=h==0 ? 5 : 10;
          emit(family==0 || (family==2 && h==0) ? atom(1,11,first,4,mode==0 ? 2 : 0) :
                                                 atom(0,11,first,0,mode==0 ? 2 : 0));
          if(mode==2) emit(FENCE);
          emit(family==1 || (family==2 && h==0) ? atom(1,12,second,4,mode==1 ? 1 : 0) :
                                                 atom(0,12,second,0,mode==1 ? 1 : 0));
        end else if(h==0) begin
          emit(addi(7,10,-496));emit(32'h30539073); // mtvec
          emit(addi(7,0,128));emit(32'h30439073);   // mie.MTIE
          emit(32'h30046073);                       // mstatus.MIE
          emit(atom(2,11,10,0,mode==0 ? 2 : 0));
          emit(FENCE);emit(store(128));emit(FENCE);poll(144);
          if(mode==2) emit(FENCE);
          emit(atom(3,12,10,4,mode==1 ? 1 : 0));
          emit(atom(2,13,10,0,2));emit(atom(3,14,10,4,1));
        end else begin
          poll(128);emit(FENCE);emit(atom(1,11,5,4,3));emit(FENCE);emit(store(144));
        end
      end
      emit(WFI);
    end
  endtask
  task automatic observe(int h,retire_t r);
    if(r.order!=64'(order[h]) || done[h] || r.privilege!=PRIV_M)
      $fatal(1,"W18_ORDER h=%0d pc=%h order=%0d",h,r.pc,r.order);
    order[h]++;
    if(r.trap) begin
      if(!intr || h!=0 || r.cause!=64'h8000000000000007 || !r.interrupt_taken || irqs!=0)
        $fatal(1,"W18_TRAP h=%0d pc=%h cause=%h",h,r.pc,r.cause);
      irqs++;interrupted=1;
    end else begin
      if(r.insn!=rom[r.pc[11:2]]) $fatal(1,"W18_CODE");
      if(family==5 && h==0 && r.insn==32'h00053583) begin
        if(r.rd_data!=64'(layout==0) || !r.mem_valid || r.mem_write || overwritten==0)
          $fatal(1,"W18_REPLAY_VALUE peer=%0d layout=%0d value=%h",peer,layout,r.rd_data);
        loads++;
      end
      if(r.insn==WFI) begin done[h]=1;finished++;end
      if(r.insn[6:0]==7'h2f) begin
        if(!r.mem_valid || !r.rd_write || acount[h]>=4) $fatal(1,"W18_EFFECT");
        if(r.insn[31:27]==2) lrs++;
        else if(r.insn[31:27]==3) begin
          scs++;
          if(r.rd_data>1 || r.mem_write!=(r.rd_data==0) || (r.rd_data==1 && r.mem_mask!=0))
            $fatal(1,"W18_SC_EFFECT");
        end else if(!r.mem_write || r.mem_rdata!=r.rd_data) $fatal(1,"W18_AMO_EFFECT");
        observed[h][acount[h]]=r.rd_data;acount[h]++;
        if(family==4) begin
          if(r.rd_data>=32 || tickets[r.rd_data[4:0]]) $fatal(1,"W18_RESET_DUP");
          tickets[r.rd_data[4:0]]=1;attempts++;
          if(was_reset) post++;
        end
      end
    end
  endtask
  always @(posedge clk) if(rst_n) begin
    if(family==5) begin
      if(dut.send[0] && dut.take[0] && !dut.demands[0].hart && dut.demands[0].op==GETS &&
         dut.demands[0].addr==0) fetched++;
      if(dut.snoop) overwritten=cycles;
    end
    if(restarted) begin
      if(was_reset || !idle) $fatal(1,"W18_EARLY_RESTART");
      for(int i=0;i<16;i++) begin order[i]=0;acount[i]=0;end
      done=0;finished=0;was_reset=1;
    end
    for(int i=0;i<8;i++) for(int l=0;l<8;l++) if(trace[i][l].valid) observe(2*i+l/4,trace[i][l]);
    if(|fault || cycles>4000) $fatal(1,"W18_ARCH_TIMEOUT family=%d peer=%d done=%h irq=%d lr=%d sc=%d quiet=%h",
      family,peer,done,irqs,lrs,scs,dut.quiet);
  end
  // Enumerate all six global memory orders preserving A0<A1 and B0<B1.
  // This finite set has four RMWs and either aq, rl or FENCE at each
  // program-order edge. No other order is legal for these tests.
  function automatic bit allowed();
    bit ok;
    ok=0;
    for(int schedule=0;schedule<16;schedule++) if($countones(schedule)==2) begin
      int pos[2],value[2];
      bit legal;
      pos[0]=0;pos[1]=0;value[0]=0;value[1]=0;legal=1;
      for(int i=0;i<4;i++) begin
        int who,addr,step;
        who=int'(schedule[i]);step=pos[who];addr=layout==0 ? 0 : who^step;
        if(observed[who==0 ? 0 : peer][step]!=64'(value[addr])) legal=0;
        if((family==0 && step==0) || (family==1 && step==1) || (family==2 && who==0)) value[addr]=1;
        pos[who]++;
      end
      ok|=legal;
    end
    return ok;
  endfunction
  task automatic trial();
    int quiet;
    bit asked;
    fetched=0;overwritten=0;loads=0;quiet=0;asked=0;rst_n=0;restart=0;intr=0;was_reset=0;interrupted=0;
    cycles=0;finished=0;scs=0;lrs=0;irqs=0;attempts=0;post=0;tickets=0;done=0;
    for(int i=0;i<16;i++) begin order[i]=0;acount[i]=0;end
    program_rom();repeat(5) @(negedge clk);rst_n=1;
    while(quiet<6) begin
      @(negedge clk);cycles++;restart=0;
      intr=family==3 && exception==1 && lrs==1 && !interrupted;
      if(family==4 && !asked && |dut.busy && can_restart) begin restart=1;asked=1;end
      if(&halted && idle && (family!=4 || was_reset)) quiet++;else quiet=0;
    end
    if(done!='1 || finished!=16) $fatal(1,"W18_DRAIN");
    if(family==5) begin
      if(loads!=1 || fetched!=(layout<2 ? 2 : 1) || acount[peer]!=1 || observed[peer][0]!=0)
        $fatal(1,"W18_REPLAY_COUNT peer=%0d layout=%0d loads=%0d fetched=%0d",peer,layout,loads,fetched);
      $display("W18_REPLAY peer=%0d mode=%0d layout=%0d fetches=%0d retired=%0d cycles=%0d",peer,mode,layout,fetched,loads,cycles);
    end else if(family<3) begin
      if(acount[0]!=2 || acount[peer]!=2 || !allowed()) $fatal(1,"W18_FORBIDDEN");
      $display("W18_ORDER family=%0d peer=%0d mode=%0d layout=%0d a=%0d%0d b=%0d%0d cycles=%0d",
        family,peer,mode,layout,observed[0][0],observed[0][1],observed[peer][0],observed[peer][1],cycles);
    end else if(family==3) begin
      if(lrs!=2 || scs!=2 || irqs!=exception || acount[peer]!=1 ||
         observed[0][0]!=0 || observed[peer][0]!=0 || observed[0][1]!=64'(layout!=2 || exception!=0) ||
         observed[0][2]!=64'(layout==0 || (layout==2 && exception==0)) || observed[0][3]!=0)
        $fatal(1,"W18_RESERVATION peer=%0d mode=%0d layout=%0d irq=%0d lr=%0d sc=%0d retry_lr=%0d retry_sc=%0d",
               peer,mode,layout,irqs,observed[0][0],observed[0][1],observed[0][2],observed[0][3]);
      $display("W18_LRSC peer=%0d mode=%0d layout=%0d irq=%0d fail=%0d next=0 cycles=%0d",
        peer,mode,layout,irqs,observed[0][1],cycles);
    end else begin
      if(!was_reset || post!=16 || attempts<=16 || pmu.grants!=attempts ||
         tickets!=(32'b1<<attempts)-1 || dut.epoch!=19) $fatal(1,"W18_RESTART_DATA");
      $display("W18_SYSTEM_RESET seed=%0d attempts=%0d post=%0d epoch=%0d cycles=%0d",seed,attempts,post,dut.epoch,cycles);
    end
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=18;
    family=5;
    for(peer=1;peer<=2;peer++) for(mode=0;mode<3;mode++) for(layout=0;layout<3;layout++) trial();
    family=4;trial();
    if(!$test$plusargs("RESET_ONLY")) begin
      for(family=3;family>=0;family--)
        for(peer=1;peer<=2;peer++) for(mode=0;mode<3;mode++)
          for(layout=0;layout<3;layout++) for(exception=0;exception<=(family==3 ? 1 : 0);exception++) trial();
      $display("W18_ARCH_PASS seed=%0d ordered=54 reservations=36 replay=18 restart=1",seed);
    end
    $finish;
  end
endmodule
