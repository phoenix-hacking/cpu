`timescale 1ns/1ps
module cpu20_system_tb;
  import cpu05_pkg::*;
  import cpu20_net_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  localparam logic [63:0] BASE=64'h80000000,DATA=64'h80001000;
  logic [31:0] rom[1024];
  logic [8:0] word_index[16];
  logic [63:0] bus[16];
  retire_t [7:0] trace[16];
  logic [31:0] halted,commit_ok,identities,tickets;
  logic [15:0] fault;
  logic idle;
  cpu20_pkg::pmu_t pmu[16];
  bit adaptive,restarted,restart;
  logic can_restart;
  int reread[32],pointers;
  logic [15:0] suggestions;
  bit [31:0] reread_done;
  int seed,cycles,done,reads,stores,steps,quiet;
  int pos[32],count[32],polls[32],accepted,received,totals[16];
  logic [63:0] loaded[32];
  enable_t flow[16];
  mask_t sent[16],delivered[16];
  msg_t [3:0] requests[16],receipts[16];
  msg_t live[header_t];
  for(genvar t=0;t<16;t++) begin: tile
    assign suggestions[t]=dut.nodes[t].home.pointer_hint.valid;
    assign bus[t]={rom[{word_index[t],1'b1}],rom[{word_index[t],1'b0}]};
    assign flow[t]='{{4{(cycles+t+seed)%7!=1}},{16{(cycles+seed+t)%5!=0}}};
    assign commit_ok[t*2+:2]={(cycles+t+seed)%11!=0,(cycles+t)%7!=2};
  end
  cpu20_system dut(.restart_i(restart),.restart_ready_o(can_restart),.adaptive_i(adaptive),.pmu_o(pmu),.clk_i(clk),.rst_ni(rst_n),.time_i(64'(cycles)),
    .commit_ready_i(commit_ok),.rom_word_o(word_index),.rom_data_i(bus),.enable_i(flow),
    .halted_o(halted),.trace_o(trace),.idle_o(idle),.fault_o(fault),
    .sent_o(sent),.messages_o(requests),.delivered_o(delivered),.receipts_o(receipts));
  task automatic observe(int h,retire_t r);
    int p,next_p;
    logic [63:0] need,peer;
    if(restarted) begin
      p=reread[h];
      if(r.trap || r.order!=64'(p) || r.pc!=BASE+64'(p*4) || p>10 || r.insn!=rom[p])
        $fatal(1,"A20_RESTART_PC hart=%0d pc=%h",h,r.pc);
      if(p==4 && (!r.mem_valid || r.mem_write || r.mem_addr!=DATA+64'(h*8) ||
                    r.mem_rdata!=64'(201+h) || r.rd_data!=64'(201+h))) $fatal(1,"A20_RESTART_DATA");
      need=DATA+64'(h/2)*16+1792;
      if(p==7 && (!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(h*8)+1024 ||
                   r.mem_wdata!=need || r.mem_mask!='1)) $fatal(1,"A20_POINTER_STORE");
      if(p==9 && (!r.mem_valid || r.mem_write || r.mem_addr!=DATA+64'(h*8)+1024 ||
                  r.mem_rdata!=need || r.rd_data!=need)) $fatal(1,"A20_POINTER_LOAD");
      if(p==10) reread_done[h]=1;
      reread[h]++;
      return;
    end
    peer=64'(h)^64'd30;
    p=pos[h]; next_p=p+1; need=0;
    if(r.trap || r.privilege!=PRIV_M || r.order!=64'(count[h]) || p>=27 ||
       r.pc!=BASE+64'(4*p) || r.insn!=rom[p] || r.length!=4 || r.fp_write)
      $fatal(1,"A20_PROGRAM h=%0d pc=%h p=%0d insn=%h cause=%h",h,r.pc,p,r.insn,r.cause);
    case(p)
      0: need=DATA;
      1: begin need=64'(h);identities[h]=1;end
      2: need=64'(8*h);
      3: need=DATA+64'(8*h);
      4: need=64'(101+h);
      5,13,18: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(8*h)+(p==13 ? 768 : 0) ||
           r.mem_wdata!=64'(h+(p==18 ? 201 : 101)) || r.mem_mask!='1) $fatal(1,"A20_STORE");
        stores++;
      end
      7: need=peer;
      8: need=8*peer;
      9: need=DATA+8*peer;
      10,15,21: begin
        if(!r.mem_valid || r.mem_write || r.mem_addr!=DATA+8*peer+(p==15 ? 768 : 0) ||
           (r.rd_data!=101+peer && r.rd_data!=(p==21 ? 201+peer : 0)) ||
           r.rd_data!=r.mem_rdata)
          $fatal(1,"A20_NEIGHBOR h=%0d address=%h value=%h",h,r.mem_addr,r.rd_data);
        need=r.rd_data;loaded[h]=need;reads++;polls[h]++;
      end
      11,16: if(loaded[h]==0) next_p=p-1;
      17: need=64'(201+h);
      20: need=201+peer;
      22: if(loaded[h]!=201+peer) next_p=21;
      23: need=DATA+1536;
      24: need=1;
      25: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+1536 || r.rd_data>=32 ||
           tickets[r.rd_data[4:0]] || r.mem_rdata!=r.rd_data) $fatal(1,"A20_ATOMIC");
        tickets[r.rd_data[4:0]]=1;need=r.rd_data;
      end
      26: begin
        if(loaded[h]!=201+peer || polls[h]<3) $fatal(1,"A20_HANDOFF");
        done++;
      end
      default: ;
    endcase
    if(r.rd_write!=(p inside {0,1,2,3,4,7,8,9,10,15,17,20,21,23,24,25}) ||
       (r.rd_write && (r.rd!=r.insn[11:7] || r.rd_data!=need)) ||
       r.next_pc!=BASE+64'(4*next_p)) $fatal(1,"A20_REGISTER h=%0d p=%0d data=%h want=%h",h,p,r.rd_data,need);
    count[h]++;pos[h]=next_p;steps++;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<16;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    for(int t=0;t<16;t++) for(int c=0;c<4;c++) begin
      msg_t a,b;
      a=requests[t][c];b=receipts[t][c];
      if(sent[t][c]) begin
        if(live.exists(a.hdr) || a.hdr.src!=4'(t)) $fatal(1,"A20_ALIAS");
        live[a.hdr]=a;accepted++;totals[a.hdr.kind]++;
      end
      if(delivered[t][c]) begin
        if(!live.exists(b.hdr) || live[b.hdr]!=b || int'(b.hdr.dst)!=t) $fatal(1,"A20_MESSAGE");
        live.delete(b.hdr);received++;
      end
    end
    if(|fault || cycles>30000) $fatal(1,"A20_SYSTEM fault=%h cycles=%d done=%d live=%d reads=%d stores=%d",fault,cycles,done,live.num(),reads,stores);
    if(idle && &halted) quiet++; else quiet=0;
    if(restarted) pointers+=$countones(suggestions);
    if(restarted && quiet==8) begin
      if(!(&reread_done) || live.num()!=0 || accepted!=received || dut.epoch!=21)
        $fatal(1,"A20_RESTART_DRAIN");
      if((adaptive && pointers!=32) || (!adaptive && pointers!=0)) $fatal(1,"A20_POINTER_COUNT %0d",pointers);
      $display("A20_RESTART seed=%0d adaptive=%0d harts=32 retained=32 epoch=21 pointers=%0d",seed,adaptive,pointers);
      $finish;
    end
    if(!restarted && quiet==8) begin
      int demand,hits,issued,installed,used,writes;
      for(int i=0;i<16;i++) begin
        demand+=pmu[i].accesses;
        hits+=pmu[i].hits;
        issued+=pmu[i].issued;
        installed+=pmu[i].installed;
        used+=pmu[i].useful;
        writes+=pmu[i].writebacks;
        if(pmu[i].issued!=pmu[i].installed+pmu[i].late+pmu[i].canceled) $fatal(1,"A20_MESH_DRAIN");
      end
      if(demand!=totals[GRANT] || adaptive!=(installed!=0)) $fatal(1,"A20_MESH_PMU");
      $display("A20_MESH adaptive=%0d accesses=%0d hits=%0d issued=%0d fills=%0d useful=%0d writebacks=%0d",
        adaptive,demand,hits,issued,installed,used,writes);
      if(done!=32 || stores!=96 || reads<96 || identities!='1 || tickets!='1 || live.num()!=0 ||
         accepted!=received || totals[WRITE]!=128 || totals[READ]<96 || totals[DIRTY]<32 ||
         totals[GRANT]!=totals[WRITE]+totals[READ] || totals[ACK]+totals[DIRTY]!=totals[PROBE]+totals[GRANT])
        $fatal(1,"A20_TOPOLOGY reads=%d dirty=%d",totals[READ],totals[DIRTY]);
      $display("A20_SYSTEM seed=%0d tiles=16 harts=32 retired=%0d stores=%0d reads=%0d atomic=32 cycles=%0d sent=%0d delivered=%0d requests=%0d probes=%0d dirty=%0d acks=%0d grants=%0d",
        seed,steps,stores,reads,cycles,accepted,received,totals[READ],totals[PROBE],totals[DIRTY],totals[ACK],totals[GRANT]);
      if(!$test$plusargs("WARM")) $finish;
    end
  end
  always @(negedge clk) if(rst_n) begin
    cycles++;
    if(restart) begin
      restart=0;
      restarted=1;
      rom[4]=32'h0001b403; // LD x8,0(x3)
      rom[5]=32'hff01f293; // ANDI x5,x3,-16
      rom[6]=32'h70028293; // ADDI x5,x5,1792
      rom[7]=32'h4051b023; // SD x5,1024(x3)
      rom[8]=32'h0330000f; // FENCE RW,RW
      rom[9]=32'h4001b403; // LD x8,1024(x3)
      rom[10]=32'h10500073;
    end else if(quiet==8 && !restarted && $test$plusargs("WARM")) begin
      if(!can_restart) $fatal(1,"A20_RESTART_READY");
      restart=1;
    end
  end
  initial begin
    adaptive=!$test$plusargs("BASELINE");
    if(!$value$plusargs("SEED=%d",seed)) seed=20;
    rom[0]=32'h00001517; // auipc a0,1
    rom[1]=32'hf14020f3; // csrr x1,mhartid
    rom[2]=32'h00309113; // slli x2,x1,3
    rom[3]=32'h002501b3; // add x3,a0,x2
    rom[4]=32'h06508213; // addi x4,x1,101
    rom[5]=32'h0041b023; // sd x4,0(x3)
    rom[6]=32'h0330000f; // fence rw,rw
    rom[7]=32'h01e0c293; // xori x5,x1,30
    rom[8]=32'h00329313; // slli x6,x5,3
    rom[9]=32'h006503b3; // add x7,a0,x6
    rom[10]=32'h0003b403; // ld x8,0(x7)
    rom[11]=32'hfe040ee3; // beq x8,x0,-4
    // Publish receipt on a different line. Wait for our peer before
    // invalidating their shared copy and publishing the second value.
    rom[12]=32'h0330000f; // fence rw,rw
    rom[13]=32'h3041b023; // sd x4,768(x3)
    rom[14]=32'h0330000f; // fence rw,rw
    rom[15]=32'h3003b403; // ld x8,768(x7)
    rom[16]=32'hfe040ee3; // beq x8,x0,-4
    rom[17]=32'h06420493; // addi x9,x4,100
    rom[18]=32'h0091b023; // sd x9,0(x3)
    rom[19]=32'h0330000f; // fence rw,rw
    rom[20]=32'h0c928593; // addi x11,x5,201
    rom[21]=32'h0003b403; // ld x8,0(x7)
    rom[22]=32'hfeb41ee3; // bne x8,x11,-4
    rom[23]=32'h60050693; // addi x13,a0,1536
    rom[24]=32'h00100713; // addi x14,x0,1
    rom[25]=32'h06e6b62f; // amoadd.d.aqrl x12,x14,(x13)
    rom[26]=32'h10500073; // wfi
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
