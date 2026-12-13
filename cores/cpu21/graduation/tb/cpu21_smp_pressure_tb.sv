`timescale 1ns/1ps
// Real directory controllers, an independent serialized memory model
// and one request driver per tile. No responder bypasses the network.
module cpu21_smp_pressure_tb;
  import cpu21_smp_net_pkg::*;
  import cpu05_pkg::*;
  bit clk,rst_n,stress;
  always #5 clk=~clk;
  localparam logic [63:0] BASE=64'h80000000;
  localparam int LIMIT=48;
  enable_t flow[16];
  mask_t tx[16],ready[16],rx[16],allow[16],take[16],bad[16],ones[16];
  msg_t [3:0] outbox[16],inbox[16];
  cpu17_pkg::request_t q[16],saved[16];
  cpu17_pkg::response_t r[16];
  logic [15:0] v,a,rv,ra,fail,quiet,fault,ip,ia,owed,busy;
  logic [23:0] lines[16];
  logic [1:0] clear[16];
  tap_t [4:0] taps[16];
  counts_t [4:0] levels[16];
  logic idle;
  int seed,cycles,issued[16],completed[16],started[16],serial,received,sent,checks,irq_count;
  int hits[8],pending,full,held,evictions,writebacks,acks,maxwait;
  logic [63:0] model[32],expected[16];
  msg_t live[header_t];
  logic [15:0] known;
  int cycle;
  always @(negedge clk) if(rst_n) cycle<=cycle+1;
  `include "graduation/tb/dram.svh"
  logic dram_idle,dram_fault;
  logic [31:0] present,permit,reply;
  cpu21_pkg::req_t requests[32];
  assign present[31:16]=0;
  for(genvar k=16;k<32;k++) assign requests[k]='0;
  cpu21_mesh_arb arb(.clk_i(clk),.rst_ni(rst_n),.cfg_i(cfg),.valid_i(present),.ready_o(permit),
    .requests_i(requests),.reply_o(reply),.completed_o(rsp),.accepted_o(req),.issue_o(issue),.complete_o(complete),
    .cmd_o(cmd),.rd_data_i(rd_data),.status_o(status),.idle_o(dram_idle),.fault_o(dram_fault));
  cpu21_smp_fabric #(.GUARDED(1)) mesh(.clk_i(clk),.rst_ni(rst_n),.enable_i(flow),
    .epoch_i(16'd19),.late_epoch_i('0),.late_src_i('0),.late_dir_i('0),.late_i('0),
    .late_release_i('0),.discarded_o(),.valid_i(tx),.ready_o(ready),.message_i(outbox),
    .reject_o(bad),.reject_ready_i(ones),.rejected_o(),.valid_o(rx),.ready_i(take),
    .message_o(inbox),.taps_o(taps),.level_o(levels),.fault_o(fault),.idle_o(idle));
  for(genvar t=0;t<16;t++) begin: tiles
    mask_t accept;
    logic [20:0] unused;
    logic snoop;
    logic [63:0] addr;
    assign ones[t]='1;
    assign flow[t]='{{4{(cycles+seed+3*t)%7!=2}},{16{(cycles+t+seed)%9!=1}}};
    assign allow[t]={!stress || (cycles+13*t+seed)%157>=98,3'b111};
    assign take[t]=accept & allow[t];
    assign ra[t]=!stress || (cycles+seed+t)%13>3;
    cpu21_mesh_pkg::pmu_t metrics;
    cpu21_smp_full_home #(.LARGE(1)) home(
      .mem_valid_o(present[t]),.mem_ready_i(permit[t]),.mem_req_o(requests[t]),
      .mem_reply_i(reply[t]),.mem_rsp_i(rsp),.adaptive_i(1'b1),.pmu_o(metrics),.clk_i(clk),.rst_ni(rst_n),.epoch_i(16'd19),.rotate_i(1'b0),
      .clear_i(clear[t]),.irq_valid_i(ip[t]),.irq_ready_o(ia[t]),.irq_dest_i(4'd12),
      .irq_mask_i(24'h800080),.irq_o(lines[t]),.node_i(4'(t)),.rx_i(rx[t]&allow[t]),
      .take_o(accept),.in_i(inbox[t]),.tx_o(tx[t]),.ready_i(ready[t]),.out_o(outbox[t]),
      .valid_i(v[t]),.ready_o(a[t]),.request_i(q[t]),.valid_o(rv[t]),.ready_rsp_i(ra[t]),
      .response_o(r[t]),.word_o(unused),.rom_i('0),.snoop_o(snoop),.snoop_addr_o(addr),
      .fault_o(fail[t]),.idle_o(quiet[t]));
    always @(posedge clk) if(rst_n && stress && tx[t][1] && ready[t][1] && home.victim)
      evictions++;
  end
  // First use hand-calculated results, including the untouched word.
  task automatic access(int t,mem_kind_t kind,logic [63:0] addr,val,logic [4:0] fn,
                         logic [7:0] bytes,logic [63:0] want,bit success);
    int then_cycle;
    then_cycle=cycles;
    serial++;
    q[t].owner='{1'b0,32'd19,64'(serial),16'(serial)};
    q[t].payload='{addr,val,bytes,bytes=='1 ? 3'd3 : 3'd2,kind,fn,1'b0,16'(serial)};
    v[t]=1;
    do @(posedge clk); while(!a[t]);
    @(negedge clk);v[t]=0;
    while(!rv[t]) @(negedge clk);
    if(r[t].payload.error || r[t].owner!=q[t].owner || r[t].payload.sc_success!=success ||
       (kind inside {MEM_READ,MEM_LR,MEM_AMO} && r[t].payload.rdata!=want) || cycles-then_cycle>2000)
      $fatal(1,"P19_ATOMIC serial=%0d got=%h want=%h sc=%b",serial,r[t].payload.rdata,want,r[t].payload.sc_success);
    @(negedge clk);
  endtask
  task automatic atomics();
    logic [63:0] x,y,z,addr;
    logic [7:0] bytes;
    logic [4:0] fn;
    for(int lane=0;lane<3;lane++) for(int op=0;op<9;op++) begin
      x=lane==0 ? 64'h800000000000000a : 64'h8000000a8000000a;
      y=lane==2 ? 64'h300000000 : 3;
      bytes=lane==0 ? 8'hff : lane==1 ? 8'h0f : 8'hf0;
      addr=BASE+8192+(lane==2 ? 4 : 0);
      case(op)
        0: begin fn=0;z=x+y;end
        1: begin fn=1;z=y;end
        2: begin fn=4;z=x^y;end
        3: begin fn=8;z=x|y;end
        4: begin fn=12;z=x&y;end
        5: begin fn=16;z=x;end
        6: begin fn=20;z=y;end
        7: begin fn=24;z=y;end
        default: begin fn=28;z=x;end
      endcase
      if(lane==1) z[63:32]=x[63:32];
      if(lane==2) z[31:0]=x[31:0];
      access(1,MEM_WRITE,BASE+8192,x,0,'1,0,0);
      access(15,MEM_AMO,addr,y,fn,bytes,x,0);
      access(6,MEM_READ,BASE+8192,0,0,'1,z,0);
      $display("P19_RMW lane=%0d fn=%0d",lane,fn);
    end
    addr=BASE+8192;
    access(1,MEM_WRITE,addr,5,0,'1,0,0);
    access(1,MEM_LR,addr,0,2,'1,5,0);
    access(1,MEM_SC,addr,7,3,'1,0,1);
    access(1,MEM_SC,addr,9,3,'1,0,0);
    access(1,MEM_LR,addr,0,2,'1,7,0);
    access(2,MEM_WRITE,addr,13,0,'1,0,0);
    access(1,MEM_SC,addr,17,3,'1,0,0);
    access(1,MEM_LR,addr,0,2,'1,13,0);
    access(1,MEM_SC,addr+16,19,3,'1,0,0);
    access(1,MEM_SC,addr,21,3,'1,0,0);
    access(1,MEM_LR,addr,0,2,'1,13,0);
    clear[1]=1;@(negedge clk);clear[1]=0;
    access(1,MEM_SC,addr,23,3,'1,0,0);
    access(1,MEM_LR,addr,0,2,8'h0f,13,0);
    access(1,MEM_SC,addr,29,3,'1,0,0);
    access(1,MEM_LR,addr+4,0,2,8'hf0,13,0);
    access(1,MEM_SC,addr+4,64'h200000000,3,8'hf0,0,1);
    access(2,MEM_READ,addr,0,0,'1,64'h20000000d,0);
    $display("P19_LRSC success=2 failure=6");
  endtask
  always @(posedge clk) if(rst_n) begin
    bit blocked,saturated,active;
    blocked=0;saturated=0;active=|busy;
    cycles++;
    if(dram_fault || |fault || |fail || cycles>200000) $fatal(1,"P19_WATCHDOG cycles=%d fail=%h fault=%h",cycles,fail,fault);
    for(int t=0;t<16;t++) begin
      if(rx[t][3] && !take[t][3] && inbox[t][3].hdr.kind==GRANT) blocked=1;
      for(int d=0;d<4;d++) if(levels[t][d][0]==4) saturated=1;
      if(|bad[t]) $fatal(1,"P19_REJECT");
      if(stress && v[t] && a[t]) begin
        if(owed[t]) $fatal(1,"P19_DUP");
        saved[t]=q[t];issued[t]++;owed[t]=1;started[t]=cycles;
      end
      if(owed[t] && cycles-started[t]>=8192) $fatal(1,"P19_SERVICE t=%d",t);
      if(stress && rv[t] && ra[t]) begin
        if(!owed[t] || !known[t] || r[t].owner!=saved[t].owner || r[t].payload.error ||
           r[t].payload.id!=saved[t].owner.local_id || r[t].payload.rdata!=expected[t])
          $fatal(1,"P19_REFERENCE tile=%0d got=%h expected=%h",t,r[t].payload.rdata,expected[t]);
        if(cycles-started[t]>maxwait) maxwait=cycles-started[t];
        owed[t]=0;known[t]=0;completed[t]++;checks++;
      end
    end
    if(stress && blocked) held++;
    if(stress && saturated) full++;
    if(stress && saturated && active && blocked) pending++;
    for(int t=0;t<16;t++) for(int c=0;c<4;c++) begin
      msg_t m;
      if(tx[t][c] && ready[t][c]) begin
        m=outbox[t][c];
        if(live.exists(m.hdr) || m.hdr.src!=4'(t)) $fatal(1,"P19_ALIAS");
        live[m.hdr]=m;sent++;
        if(m.hdr.kind==GRANT) check_grant(m);
        if(stress && saturated && active && blocked) hits[m.hdr.kind[2:0]]++;
      end
      if(rx[t][c] && take[t][c]) begin
        int owner,index;
        m=inbox[t][c];
        if(!live.exists(m.hdr) || live[m.hdr]!=m || int'(m.hdr.dst)!=t) $fatal(1,"P19_MESSAGE");
        live.delete(m.hdr);received++;
        if(stress && c==0) begin
          owner=int'(m.hdr.src);
          if(!owed[owner] || known[owner] || busy[t]) $fatal(1,"P19_ORDER");
          index=t+16*int'(saved[owner].payload.addr[12]);
          expected[owner]=model[index];known[owner]=1;busy[t]=1;
          if(saved[owner].payload.kind==MEM_WRITE) model[index]=saved[owner].payload.wdata;
          else if(saved[owner].payload.kind==MEM_AMO) model[index]+=saved[owner].payload.wdata;
        end
        if(stress && c==2) begin
          if(m.data[0][22]) begin
            if(!busy[t]) $fatal(1,"P19_RECEIPT");
            busy[t]=0;
          end else if(m.hdr.kind==DIRTY) writebacks++;
          else acks++;
        end
        if(m.hdr.kind==IRQ) irq_count++;
      end
    end
    if(live.num()!=sent-received) $fatal(1,"P19_CONSERVATION");
  end
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=19;
    for(int i=0;i<16;i++) begin clear[i]=0;q[i]='0;end
    repeat(4) @(negedge clk);rst_n=1;
    @(negedge clk);
    atomics();
    while(!idle || !(&quiet)) @(negedge clk);
    stress=1;
    while(checks<16*LIMIT) begin
      for(int t=0;t<16;t++) begin
        int n,home;
        n=issued[t];
        home=t<12 ? 0 : 15;
        v[t]=!owed[t] && n<LIMIT;
        if(v[t]) begin
          q[t].owner='{1'(n),32'd19,64'(n),16'(n)};
          q[t].payload.addr=BASE+64'(int'(home*16+4096*((n/4+t/3)%2)));
          q[t].payload.size=3;q[t].payload.wstrb='1;q[t].payload.id=16'(n);
          q[t].payload.wdata=64'(int'(257*t+n+seed));
          q[t].payload.kind=(n+t)%5<2 ? MEM_READ : ((n+t)%5==2 ? MEM_AMO : MEM_WRITE);
          q[t].payload.amo=(n+t)%5==1 ? 31 : 0;
        end
      end
      ip[9]=cycles%29==0 && ia[9];
      @(negedge clk);
    end
    v=0;ip=0;
    while(!idle || !(&quiet)) @(negedge clk);
    check_dram();
    if(!dram_idle || live.num()!=0 || sent!=received || |owed || |busy || irq_count==0 || lines[12]!=24'h800080 ||
       evictions==0 || acks==0 || writebacks==0) $fatal(1,"P19_DRAIN");
    for(int t=0;t<16;t++) if(completed[t]!=LIMIT) $fatal(1,"P19_STARVED");
    for(int k=0;k<8;k++) $display("P19_CLASS kind=%0d stalled=%0d",k,hits[k]);
    $display("P19_PASS seed=%0d requests=%0d packets=%0d full=%0d stalled=%0d joint=%0d evictions=%0d dirty=%0d clean=%0d irq=%0d worst=%0d cycles=%0d",
      seed,checks,sent,full,held,pending,evictions,writebacks,acks,irq_count,maxwait,cycles);
    for(int k=0;k<8;k++) if(hits[k]==0) $fatal(1,"P19_CROSS kind=%0d",k);
    $finish;
  end
endmodule
