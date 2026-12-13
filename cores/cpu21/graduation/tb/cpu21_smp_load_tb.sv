`timescale 1ns/1ps
module cpu21_smp_load_tb;
  import cpu05_pkg::*;
  import cpu21_smp_net_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  localparam logic [63:0] BASE=64'h80000000,DATA=64'h80001000;
  logic [31:0] rom[1024];
  logic [20:0] word_index[16];
  logic [63:0] bus[16];
  retire_t [7:0] trace[16];
  logic [31:0] halted,commit_ok,identities,tickets;
  logic [15:0] fault;
  logic idle;
  int seed,cycles,done,retired_reads,stores,steps,quiet;
  int pos[32],count[32],polls[32],accepted,received,totals[16];
  logic [63:0] loaded[32];
  enable_t flow[16];
  mask_t sent[16],delivered[16];
  msg_t [3:0] requests[16],receipts[16];
  msg_t live[header_t];
  // Every load profile retires the same 128 fenced AMOs. The only
  // changes are destination immediates and the retirement opportunity.
  int pattern,gap,turn,rotations,mesh_peak,occupancy,backlog,full,hop_count,expect_hops;
  int service[16],longest[16],started[16],delays[$],edges[16][4],maxq;
  logic [127:0] seen[16];
  logic restart,available,rotated;
  logic [15:0] epoch;
  tap_t [4:0] taps[16];
  counts_t [4:0] levels[16];
  function automatic int destination(int tile,op);
    case(pattern)
      1: return (tile+op*5+3)%16;
      2: return 0;
      3: return 4*(tile%4)+tile/4;
      default: return tile^1;
    endcase
  endfunction
  function automatic logic [31:0] code(int t,p);
    int home;
    home=destination(t,(p-3)/2);
    if(pattern==0) return rom[p];
    case(p)
      0,1: return rom[p];
      2: return rom[24];
      11: return rom[26];
      3,5,7,9: return {12'(16*home),20'h50693}; // addi x13,x10,16*home
      default: return rom[25]; // amoadd.d.aqrl
    endcase
  endfunction
  function automatic int absdiff(int a,b);
    return a>b ? a-b : b-a;
  endfunction
  for(genvar t=0;t<16;t++) begin: tile
    wire [31:0] pc=32'(word_index[t][8:0])*2;
    assign bus[t]={code(t,pc+1),code(t,pc)};
    assign flow[t]='{{4{(cycles+t+seed)%7!=1}},{16{(cycles+seed+t)%5!=0}}};
    assign commit_ok[t*2+:2]=pattern==0 ? {(cycles+t+seed)%11!=0,(cycles+t)%7!=2} :
      {(cycles+seed+17*(2*t+1))%gap==0,(cycles+seed+17*2*t)%gap==0};
  end
  assign restart=turn!=0 && rotations==0 && cycles>=turn && available;
  wire [31:0] cycle=cycles;
  `include "graduation/tb/dram.svh"
  cpu21_smp_platform #(.LARGE(1)) dut(.cfg_i(cfg),.cmd_o(cmd),.rd_data_i(rd_data),.status_o(status),
    .accepted_o(req),.completed_o(rsp),.issue_o(issue),.complete_o(complete),.adaptive_i(1'b1),.pmu_o(),.restart_i(restart),.trained_i('1),.restart_ready_o(available),.restarted_o(rotated),.epoch_o(epoch),
    .irq_valid_i('0),.irq_ready_o(),.irq_dest_i('0),.irq_mask_i('0),
    .satp_o(),.scratch_o(),.taps_o(taps),.level_o(levels),
    .clk_i(clk),.rst_ni(rst_n),.time_i(64'(cycles)),
    .commit_ready_i(commit_ok),.rom_word_o(word_index),.rom_data_i(bus),.enable_i(flow),
    .halted_o(halted),.trace_o(trace),.idle_o(idle),.fault_o(fault),
    .sent_o(sent),.messages_o(requests),.delivered_o(delivered),.receipts_o(receipts));
  task automatic observe(int h,retire_t r);
    int p,next_p;
    logic [63:0] need,peer;
    peer=64'(h)^64'd30;
    p=pos[h]; next_p=p+1; need=0;
    if(r.trap || r.privilege!=PRIV_M || r.order!=64'(count[h]) || p>=27 ||
       r.pc!=BASE+64'(4*p) || r.insn!=rom[p] || r.length!=4 || r.fp_write)
      $fatal(1,"N19_PROGRAM h=%0d pc=%h p=%0d insn=%h cause=%h",h,r.pc,p,r.insn,r.cause);
    case(p)
      0: need=DATA;
      1: begin need=64'(h);identities[h]=1;end
      2: need=64'(8*h);
      3: need=DATA+64'(8*h);
      4: need=64'(101+h);
      5,13,18: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(8*h)+(p==13 ? 768 : 0) ||
           r.mem_wdata!=64'(h+(p==18 ? 201 : 101)) || r.mem_mask!='1) $fatal(1,"N19_STORE");
        stores++;
      end
      7: need=peer;
      8: need=8*peer;
      9: need=DATA+8*peer;
      10,15,21: begin
        if(!r.mem_valid || r.mem_write || r.mem_addr!=DATA+8*peer+(p==15 ? 768 : 0) ||
           (r.rd_data!=101+peer && r.rd_data!=(p==21 ? 201+peer : 0)) ||
           r.rd_data!=r.mem_rdata)
          $fatal(1,"N19_NEIGHBOR h=%0d address=%h value=%h",h,r.mem_addr,r.rd_data);
        need=r.rd_data;loaded[h]=need;retired_reads++;polls[h]++;
      end
      11,16: if(loaded[h]==0) next_p=p-1;
      17: need=64'(201+h);
      20: need=201+peer;
      22: if(loaded[h]!=201+peer) next_p=21;
      23: need=DATA+1536;
      24: need=1;
      25: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+1536 || r.rd_data>=32 ||
           tickets[r.rd_data[4:0]] || r.mem_rdata!=r.rd_data) $fatal(1,"N19_ATOMIC");
        tickets[r.rd_data[4:0]]=1;need=r.rd_data;
      end
      26: begin
        if(loaded[h]!=201+peer || polls[h]<3) $fatal(1,"N19_HANDOFF");
        done++;
      end
      default: ;
    endcase
    if(r.rd_write!=(p inside {0,1,2,3,4,7,8,9,10,15,17,20,21,23,24,25}) ||
       (r.rd_write && (r.rd!=r.insn[11:7] || r.rd_data!=need)) ||
       r.next_pc!=BASE+64'(4*next_p)) $fatal(1,"N19_REGISTER h=%0d p=%0d data=%h want=%h",h,p,r.rd_data,need);
    count[h]++;pos[h]=next_p;steps++;
  endtask
  task automatic pressure(int h,retire_t r);
    int p,home;
    logic [63:0] need;
    p=count[h];home=destination(h/2,(p-3)/2);
    if(r.trap || r.privilege!=PRIV_M || r.order!=64'(p) || p>=12 ||
       r.pc!=BASE+64'(4*p) || r.insn!=code(h/2,p) || r.length!=4 || r.fp_write ||
       r.next_pc!=r.pc+4 || r.rd_write!=(p!=11)) $fatal(1,"S19_PC h=%d p=%d",h,p);
    need=0;
    case(p)
      0: need=DATA;
      1: need=64'(h);
      2: need=1;
      3,5,7,9: need=DATA+64'(home*16);
      11: done++;
      default: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(home*16) ||
           r.rd_data>=(pattern==2 ? 128 : 8) || seen[home][r.rd_data[6:0]] ||
           r.mem_rdata!=r.rd_data) $fatal(1,"S19_TICKET");
        seen[home][r.rd_data[6:0]]=1;
        need=r.rd_data;
      end
    endcase
    if(r.rd_write && (r.rd!=r.insn[11:7] || r.rd_data!=need)) $fatal(1,"S19_RESULT");
    count[h]++;steps++;
  endtask
  task automatic summarize();
    int busy,used,traffic;
    busy=0;used=0;traffic=0;
    for(int t=0;t<16;t++) begin
      if(service[t]!=8 || started[t]!=0 || seen[t]!=(pattern==2 ? (t==0 ? '1 : '0) : 128'hff))
        $fatal(1,"S19_FAIRNESS");
      $display("S19_NODE src=%0d served=%0d worst=%0d w=%0d e=%0d n=%0d s=%0d",
               t,service[t],longest[t],edges[t][0],edges[t][1],edges[t][2],edges[t][3]);
      for(int d=0;d<4;d++) begin
        traffic+=edges[t][d];
        if(edges[t][d]!=0) used++;
        if(edges[t][d]>busy) busy=edges[t][d];
      end
    end
    if(done!=32 || steps!=384 || accepted!=received || live.num()!=0 || delays.size()!=128 ||
       traffic!=expect_hops || hop_count!=traffic || totals[WRITE]!=128 || totals[GRANT]!=128 ||
       totals[DIRTY]!=totals[PROBE] || totals[ACK]!=128 || rotations!=(turn!=0 ? 1 : 0))
      $fatal(1,"S19_ACCOUNTING");
    delays.sort();
    $display("S19_LOAD seed=%0d pattern=%0d gap=%0d cycles=%0d packets=%0d hops=%0d links=%0d busiest=%0d peak=%0d area=%0d full=%0d maxq=%0d p50=%0d p95=%0d p99=%0d max=%0d turns=%0d",
      seed,pattern,gap,cycles,accepted,traffic,used,busy,mesh_peak,occupancy,full,maxq,delays[63],delays[121],delays[126],delays[127],rotations);
    $finish;
  endtask
  always @(posedge clk) if(rst_n) begin
    if(rotated) begin
      if(live.num()!=0 || epoch!=20) $fatal(1,"S19_RETRAIN");
      rotations++;
    end
    for(int t=0;t<16;t++) for(int d=0;d<4;d++) begin
      if(taps[t][d].launch.valid) begin edges[t][d]++;hop_count++;end
      if(levels[t][d][0]==4) full++;
      if(int'(levels[t][d][0])>maxq) maxq=int'(levels[t][d][0]);
    end
    for(int t=0;t<16;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) begin
      if(pattern==0) observe(t*2+l/4,trace[t][l]);
      else pressure(t*2+l/4,trace[t][l]);
    end
    for(int t=0;t<16;t++) for(int c=0;c<4;c++) begin
      msg_t a,b;
      a=requests[t][c];b=receipts[t][c];
      if(sent[t][c]) begin
        if(live.exists(a.hdr) || a.hdr.src!=4'(t)) $fatal(1,"N19_ALIAS");
        if(a.hdr.kind==GRANT) check_grant(a);
        live[a.hdr]=a;accepted++;totals[a.hdr.kind]++;
        if(a.hdr.epoch!=epoch) $fatal(1,"S19_EPOCH");
        expect_hops+=int'(a.hdr.words)*(absdiff(t%4,int'(a.hdr.dst)%4)+absdiff(t/4,int'(a.hdr.dst)/4));
        if(c==0) begin
          if(started[t]!=0) $fatal(1,"S19_ISSUE");
          started[t]=cycles;backlog++;
        end
      end
      if(delivered[t][c]) begin
        if(!live.exists(b.hdr) || live[b.hdr]!=b || int'(b.hdr.dst)!=t) $fatal(1,"N19_MESSAGE");
        live.delete(b.hdr);received++;
        if(b.hdr.kind==GRANT) begin
          int delay;
          delay=cycles-started[t];
          if(started[t]==0 || delay>=8192) $fatal(1,"S19_LATENCY");
          if(delay>longest[t]) longest[t]=delay;
          delays.push_back(delay);service[t]++;backlog--;started[t]=0;
        end
      end
    end
    if(accepted-received!=live.num() || backlog<0 || backlog>16) $fatal(1,"S19_LIVE");
    if(backlog>mesh_peak) mesh_peak=backlog;
    occupancy+=backlog;
    if(|fault || cycles>60000) $fatal(1,"N19_SYSTEM fault=%h cycles=%d done=%d live=%d reads=%d stores=%d",fault,cycles,done,live.num(),retired_reads,stores);
    if(idle && &halted) quiet++; else quiet=0;
    if(quiet==8) check_dram();
    if(quiet==8 && pattern!=0) summarize();
    if(quiet==8 && pattern==0) begin
      if(done!=32 || stores!=96 || retired_reads<96 || identities!='1 || tickets!='1 || live.num()!=0 ||
         accepted!=received || totals[WRITE]!=128 || totals[READ]<96 || totals[DIRTY]<32 ||
         totals[GRANT]!=totals[WRITE]+totals[READ] || totals[ACK]+totals[DIRTY]!=totals[PROBE]+totals[GRANT])
        $fatal(1,"N19_TOPOLOGY reads=%d dirty=%d",totals[READ],totals[DIRTY]);
      $display("N19_SYSTEM seed=%0d tiles=16 harts=32 retired=%0d stores=%0d reads=%0d atomic=32 cycles=%0d sent=%0d delivered=%0d requests=%0d probes=%0d dirty=%0d acks=%0d grants=%0d",
        seed,steps,stores,retired_reads,cycles,accepted,received,totals[READ],totals[PROBE],totals[DIRTY],totals[ACK],totals[GRANT]);
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycles++;
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=19;
    if(!$value$plusargs("PATTERN=%d",pattern)) pattern=0;
    if(!$value$plusargs("GAP=%d",gap)) gap=1;
    if(!$value$plusargs("TURN=%d",turn)) turn=0;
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
