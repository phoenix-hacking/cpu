`timescale 1ns/1ps
module cpu21_system_tb;
  import cpu05_pkg::*;
  import cpu21_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  localparam logic [63:0] BASE=64'h80000000,DATA=64'h80001000;
  logic [31:0] rom[1024];
  logic [8:0] word_index[32];
  logic [63:0] bus[32];
  retire_t [7:0] trace[32];
  logic [63:0] halted,commit_ok;
  logic fault,idle;
  cfg_t cfg;
  cmd_t cmd[CH];
  logic [63:0] data[CH];
  req_t req;
  rsp_t rsp;
  logic accept,reply;
  status_t status;
  int seed,cycles,done,reads,stores,steps,quiet;
  int pos[64],count[64],polls[64];
  logic [63:0] loaded[64];
  logic [63:0] identities;
  for(genvar t=0;t<32;t++) begin: tile
    assign bus[t]={rom[{word_index[t],1'b1}],rom[{word_index[t],1'b0}]};
    assign commit_ok[t*2+:2]={(cycles+t+seed)%11!=0,(cycles+t)%7!=2};
  end
  cpu21_system dut(.clk,.rst_n,.cfg_i(cfg),.time_i(64'(cycles)),.commit_i(commit_ok),
    .word_o(word_index),.rom_i(bus),.halted_o(halted),.trace_o(trace),.idle_o(idle),
    .fault_o(fault),.cmd_o(cmd),.rd_data_i(data),.accept_o(accept),.reply_o(reply),
    .request_o(req),.response_o(rsp),.status_o(status));
  cpu21_monitor memory(.clk,.rst_n,.cfg,.accept,.retire(reply),.req,.rsp,.cmd,
    .rd_data(data),.restart_fire(1'b0),.restarted(1'b0),.epoch(16'b0),.status);

  task automatic observe(int h,retire_t r);
    int p,next_p;
    logic [63:0] need,peer;
    peer=64'(h)^64'd2;
    p=pos[h]; next_p=p+1; need=0;
    if(r.trap || r.privilege!=PRIV_M || r.order!=64'(count[h]) || p>=24 ||
       r.pc!=BASE+64'(4*p) || r.insn!=rom[p] || r.length!=4 || r.fp_write)
      $fatal(1,"C21_PROGRAM h=%0d pc=%h p=%0d insn=%h cause=%h",h,r.pc,p,r.insn,r.cause);
    case(p)
      0: need=DATA;
      1: begin need=64'(h);identities[h]=1;end
      2: need=64'(8*h);
      3: need=DATA+64'(8*h);
      4: need=64'(101+h);
      5,13,18: begin
        if(!r.mem_valid || !r.mem_write || r.mem_addr!=DATA+64'(8*h)+(p==13 ? 768 : 0) ||
           r.mem_wdata!=64'(h+(p==18 ? 201 : 101)) || r.mem_mask!='1) $fatal(1,"C21_STORE");
        stores++;
      end
      7: need=peer;
      8: need=8*peer;
      9: need=DATA+8*peer;
      10,15,21: begin
        if(!r.mem_valid || r.mem_write || r.mem_addr!=DATA+8*peer+(p==15 ? 768 : 0) ||
           (r.rd_data!=101+peer && r.rd_data!=(p==21 ? 201+peer : 0)) ||
           r.rd_data!=r.mem_rdata)
          $fatal(1,"C21_NEIGHBOR h=%0d address=%h value=%h",h,r.mem_addr,r.rd_data);
        need=r.rd_data;loaded[h]=need;reads++;polls[h]++;
      end
      11,16: if(loaded[h]==0) next_p=p-1;
      17: need=64'(201+h);
      20: need=201+peer;
      22: if(loaded[h]!=201+peer) next_p=21;
      23: begin
        if(loaded[h]!=201+peer || polls[h]<3) $fatal(1,"C21_HANDOFF");
        done++;
      end
      default: ;
    endcase
    if(r.rd_write!=(p inside {0,1,2,3,4,7,8,9,10,15,17,20,21}) ||
       (r.rd_write && (r.rd!=r.insn[11:7] || r.rd_data!=need)) ||
       r.next_pc!=BASE+64'(4*next_p)) $fatal(1,"C21_REGISTER h=%0d p=%0d data=%h want=%h",h,p,r.rd_data,need);
    count[h]++;pos[h]=next_p;steps++;
  endtask
  always @(posedge clk) if(rst_n) begin
    for(int t=0;t<32;t++) for(int l=0;l<8;l++) if(trace[t][l].valid) observe(t*2+l/4,trace[t][l]);
    if(|fault || cycles>30000) $fatal(1,"C21_SYSTEM fault=%b done=%0d reads=%0d stores=%0d",fault,done,reads,stores);
    if(idle && &halted) quiet++; else quiet=0;
    if(quiet==8) begin
      if(done!=64 || stores!=192 || reads<192 || identities!='1 || memory.harts!='1 ||
         memory.accepted!=memory.completed || memory.errors!=0 ||
         memory.completed!=stores+reads || memory.refreshes==0 || memory.parallel==0)
        $fatal(1,"C21_TOPOLOGY harts=%h matched=%0d reads=%0d stores=%0d parallel=%0d",
               memory.harts,memory.completed,reads,stores,memory.parallel);
      $display("C21_SYSTEM_PASS seed=%0d tiles=32 harts=64 retired=%0d stores=%0d reads=%0d cycles=%0d completed=%0d parallel=%0d refresh=%0d",
               seed,steps,stores,reads,cycles,memory.completed,memory.parallel,memory.refreshes);
      $finish;
    end
  end
  always @(negedge clk) if(rst_n) cycles++;
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=21;
    cfg='{two_channels:1,hashed:seed[0],closed_page:seed[1],bounded:1,
          half_queue:0,trcd:4,interval:128,banks:8};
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
