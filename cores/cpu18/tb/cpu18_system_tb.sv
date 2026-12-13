`timescale 1ns/1ps
module cpu18_system_tb;
  import cpu05_pkg::*;
  import cpu18_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  localparam logic [63:0] BASE=64'h80000000,DATA=64'h80001000;
  logic [31:0] rom[1024];
  logic [20:0] word_index[8];
  logic [63:0] bus[8];
  logic [23:0] irq[8];
  flow_t flow[8];
  retire_t [7:0] trace[8];
  pmu_t pmu;
  logic [15:0] halted,commit_ok;
  logic [7:0] fault;
  logic idle;
  int seed,cycles,done,reads,stores,steps,quiet;
  int pos[16],count[16],polls[16];
  logic [63:0] loaded[16];
  logic [15:0] identities;
  for(genvar t=0;t<8;t++) begin: tile
    assign irq[t]=0;
    assign bus[t]={rom[{word_index[t][8:0],1'b1}],rom[{word_index[t][8:0],1'b0}]};
    assign flow[t]='{'1,{8{(cycles+t+seed)%7!=1}},(cycles+t)%5!=0,(cycles+t)%3!=0};
    assign commit_ok[t*2+:2]={(cycles+t+seed)%11!=0,(cycles+t)%7!=2};
  end
  cpu18_system dut(.restart_i(1'b0),.restart_ready_o(),.restarted_o(),.satp_o(),.scratch_o(),.clk_i(clk),.rst_ni(rst_n),.epoch_i(16'd18),.hash_i(seed[0]),.time_i(64'(cycles)),
    .irq_i(irq),.commit_ready_i(commit_ok),.rom_word_o(word_index),.rom_data_i(bus),.flow_i(flow),
    .halted_o(halted),.trace_o(trace),.pmu_o(pmu),.idle_o(idle),.fault_o(fault));

  task automatic observe(int h,retire_t r);
    int p,next_p;
    logic [63:0] need,peer;
    peer=64'(h)^64'd2;
    p=pos[h]; next_p=p+1; need=0;
    if(r.trap || r.privilege!=PRIV_M || r.order!=64'(count[h]) || p>=24 ||
       r.pc!=BASE+64'(4*p) || r.insn!=rom[p] || r.length!=4 || r.fp_write)
      $fatal(1,"C18_PROGRAM h=%0d pc=%h p=%0d insn=%h cause=%h",h,r.pc,p,r.insn,r.cause);
    case(p)
      0: need=DATA;
      1: begin need=64'(h);identities[h]=1;end
      2: need=64'(8*h);
      3: need=DATA+64'(8*h);
      4: need=64'(101+h);
      5,13,18: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(8*h)+(p==13 ? 768 : 0) ||
           r.mem_wdata!=64'(h+(p==18 ? 201 : 101)) || r.mem_mask!='1) $fatal(1,"C18_STORE");
        stores++;
      end
      7: need=peer;
      8: need=8*peer;
      9: need=DATA+8*peer;
      10,15,21: begin
        if(!r.mem_valid || r.mem_write || r.mem_addr!=DATA+8*peer+(p==15 ? 768 : 0) ||
           (r.rd_data!=101+peer && r.rd_data!=(p==21 ? 201+peer : 0)) ||
           r.rd_data!=r.mem_rdata)
          $fatal(1,"C18_NEIGHBOR h=%0d address=%h value=%h",h,r.mem_addr,r.rd_data);
        need=r.rd_data;loaded[h]=need;reads++;polls[h]++;
      end
      11,16: if(loaded[h]==0) next_p=p-1;
      17: need=64'(201+h);
      20: need=201+peer;
      22: if(loaded[h]!=201+peer) next_p=21;
      23: begin
        if(loaded[h]!=201+peer || polls[h]<3) $fatal(1,"C18_HANDOFF");
        done++;
      end
      default: ;
    endcase
    if(r.rd_write!=(p inside {0,1,2,3,4,7,8,9,10,15,17,20,21}) ||
       (r.rd_write && (r.rd!=r.insn[11:7] || r.rd_data!=need)) ||
       r.next_pc!=BASE+64'(4*next_p)) $fatal(1,"C18_REGISTER h=%0d p=%0d data=%h want=%h",h,p,r.rd_data,need);
    count[h]++;pos[h]=next_p;steps++;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<8;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    if(|fault || cycles>15000) $fatal(1,"C18_SYSTEM fault=%b done=%0d reads=%0d stores=%0d",fault,done,reads,stores);
    if(idle && &halted) quiet++; else quiet=0;
    if(quiet==8) begin
      if(done!=16 || stores!=48 || reads<48 || identities!='1 || pmu.grants<96 ||
         pmu.transfers<16 || pmu.invalidations<8 || pmu.retries!=0) $fatal(1,"C18_TOPOLOGY grants=%0d transfers=%0d invalidations=%0d",pmu.grants,pmu.transfers,pmu.invalidations);
      $display("C18_SYSTEM_PASS seed=%0d tiles=8 harts=16 retired=%0d stores=%0d reads=%0d cycles=%0d grants=%0d transfers=%0d invalidations=%0d",
               seed,steps,stores,reads,cycles,pmu.grants,pmu.transfers,pmu.invalidations);
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycles++;
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=18;
    rom[0]=32'h00001517; // auipc a0,1
    rom[1]=32'hf14020f3; // csrr x1,mhartid
    rom[2]=32'h00309113; // slli x2,x1,3
    rom[3]=32'h002501b3; // add x3,a0,x2
    rom[4]=32'h06508213; // addi x4,x1,101
    rom[5]=32'h0041b023; // sd x4,0(x3)
    rom[6]=32'h0330000f; // fence rw,rw
    rom[7]=32'h0020c293; // xori x5,x1,2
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
    rom[23]=32'h10500073; // wfi
    repeat(5) @(negedge clk);
    rst_n=1;
  end
endmodule
