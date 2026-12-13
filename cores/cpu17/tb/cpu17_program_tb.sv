`timescale 1ns/1ps
module cpu17_program_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  localparam logic [63:0] BASE=64'h8000_0000;
  localparam int WIDTH=4;
  bit clk,rst_n,valid,ready,rv,rr,stale,exhausted,smt;
  always #5 clk=~clk;
  logic [1:0] enabled,halted,fetch,admit,commit_ok;
  logic [11:0] irq[2];
  logic [FU_COUNT-1:0] issued[2];
  request_t req;
  response_t rsp;
  retire_t trace[2][WIDTH];
  csr_state_t csr[2];
  stats_t stats[2];
  int unsigned seed,cycle,rng,epoch,block_h;
  cpu17_core #(.SHARED(0),.WIDTH(WIDTH),.TRANSPORT_MAX_TAGS(16)) dut(
    .clk_i(clk),.rst_ni(rst_n),.switch_i('0),.solo_hart_i(1'b0),.tuning_i('0),.peer_valid_i(1'b0),.peer_word_i('0),.peer_data_i('0),.peer_mask_i('0),.home_delay_i('0),.smt_enable_i(smt),.epoch_i(epoch),.irq_i(irq),
    .time_i(64'(cycle)),.commit_ready_i(commit_ok),.req_valid_o(valid),.req_ready_i(ready),
    .req_o(req),.rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.stale_o(stale),
    .exhausted_o(exhausted),.retire_o(trace),.csr_o(csr),.enabled_o(enabled),
    .halted_o(halted),.fetch_o(fetch),.mem_grant_o(admit),.issued_o(issued),.stats_o(stats));

  // Separate instruction images and disjoint data. The reference is an
  // ordered stream of expected architectural events built before reset.
  logic [63:0] mem[2][1024];
  typedef struct packed {
    logic [31:0] insn;
    logic [63:0] pc,next_pc,value;
    logic wr,fp;
  } expected_t;
  expected_t golden[2][256];
  int length[2],pos[2],pc[2],stores[2],nfetch[2],nmem[2],nissue[2][FU_COUNT];
  task automatic emit(int h,logic [31:0] insn,bit wr=0,logic [63:0] value=0,bit fp=0,int step=4);
    mem[h][pc[h]/8][(pc[h]%8)*8+:32]=insn;
    golden[h][length[h]]='{insn,BASE+64'(pc[h]),BASE+64'(pc[h])+64'(step),value,wr,fp};
    pc[h]+=step;
    length[h]++;
  endtask
  function automatic logic [31:0] addi(int rd,rs,imm);
    return {12'(imm),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  task automatic program_image(int h);
    int data_base,vl,amount;
    logic [31:0] single_bits;
    data_base='h400+256*h;
    vl=4-h;
    amount=9+h*5;
    single_bits=h==0 ? 32'h3f800000 : 32'h40000000;
    mem[h][data_base/8]='h6600;
    mem[h][data_base/8+1]={32'b0,single_bits};
    for(int i=0;i<4;i++)
      mem[h][data_base/8+2+i/2][32*(i%2)+:32]=32'(h*100+3*i+1);
    mem[h][data_base/8+4]='1;
    mem[h][data_base/8+5]='1;
    emit(h,32'h00000517,1,BASE); // auipc x10,0
    emit(h,addi(11,10,data_base),1,BASE+64'(data_base));
    emit(h,{12'd0,5'd11,3'd3,5'd1,7'h03},1,64'h6600);
    emit(h,32'h30009073); // csrw mstatus,x1
    emit(h,32'hf14022f3,1,64'(h)); // csrr x5,mhartid
    emit(h,addi(6,0,amount),1,64'(amount));
    emit(h,{7'd1,5'd6,5'd6,3'd0,5'd7,7'h33},1,64'(amount)*64'(amount));
    emit(h,{12'd8,5'd11,3'd2,5'd3,7'h07},1,{32'hffffffff,single_bits},1);
    emit(h,{7'd0,5'd3,5'd3,3'd0,5'd4,7'h53},1,
         {32'hffffffff,single_bits+32'h00800000},1); // fadd.s
    // A taken branch skips two illegal instructions on only one hart.
    if (h==0) emit(h,32'h00000663,0,0,0,12);
    else emit(h,addi(9,0,123),1,123);
    emit(h,addi(12,11,16),1,BASE+64'(data_base)+16);
    emit(h,addi(13,11,32),1,BASE+64'(data_base)+32);
    emit(h,{2'b11,10'd16,5'(vl),3'd7,5'd14,7'h57},1,64'(vl)); // vsetivli e32,m1
    emit(h,{7'd1,5'd0,5'd12,3'd6,5'd8,7'h07}); // vle32.v
    emit(h,{6'd0,1'b1,5'd8,5'(amount),3'd3,5'd9,7'h57}); // vadd.vi
    emit(h,{7'd1,5'd0,5'd13,3'd6,5'd9,7'h27}); // vse32.v
    emit(h,32'hc20027f3,1,64'(vl)); // csrr x15,vl
    if (hot) begin
      // Use a short repeated loop in the private frontends. Repeated iterations
      // have identical PCs and encodings with changing dynamic owners.
      logic [12:0] delta;
      delta=-13'd28;
      emit(h,addi(28,0,20),1,20);
      for(int n=19;n>=0;n--) begin
        for(int i=0;i<6;i++) emit(h,addi(16+i,6,i),1,64'(amount)+64'(i));
        emit(h,addi(28,28,-1),1,64'(n));
        emit(h,{delta[12],delta[10:5],5'd0,5'd28,3'd1,delta[4:1],delta[11],7'h63},
             0,0,0,n!=0 ? -28 : 4);
      end
    end else for(int i=0;i<96;i++) emit(h,addi(16+i%12,6,i),1,64'(amount)+64'(i));
    emit(h,32'h10500073); // WFI
  endtask
  task automatic check_trace(int h,retire_t t);
    expected_t e;
    e=golden[h][pos[h]];
    if($test$plusargs("TRACE"))
      $display("ret %d %d %d pc=%h ins=%h next=%h tr=%b cause=%h x=%b f=%b data=%h",
        cycle,h,pos[h],t.pc,t.insn,t.next_pc,t.trap,t.cause,t.rd_write,t.fp_write,t.rd_data);
    if (pos[h]>=length[h] || t.order!=64'(pos[h]) || t.pc!==e.pc || t.insn!==e.insn ||
        t.next_pc!==e.next_pc || t.trap || t.interrupt_taken || t.privilege!=PRIV_M ||
        t.length!=4 || t.fflags!=0)
      $fatal(1,"CPU17_PREFIX hart=%d idx=%d pc=%h expected=%h cause=%h",h,pos[h],t.pc,e.pc,t.cause);
    if (t.rd_write!=(e.wr && !e.fp) || t.fp_write!=(e.wr && e.fp) ||
        (t.rd_write && (t.rd!=e.insn[11:7] || t.rd_data!==e.value)) ||
        (t.fp_write && (t.fd!=e.insn[11:7] || t.fd_data!==e.value)))
      $fatal(1,"CPU17_DESTINATION h=%d pc=%h expected=%h got=%h",h,t.pc,e.value,t.rd_data);
    pos[h]++;
  endtask

  bit reset_testing,hot,pending[2],blocked,delay_used,old,collision;
  response_t reply[2];
  int due[2],during_fetch,during_issue,during_commit,nstale,coissue,req_count,waits;
  logic [63:0] ticket;
  assign ready=rst_n && (reset_testing || |rng[1:0]);
  assign commit_ok={|rng[6:5],|rng[4:3]};
  task automatic accept_request(int h,request_t r);
    int offset,data_base;
    offset=int'(r.payload.addr-BASE);
    data_base='h400+256*h;
    if (pending[h] || !enabled[h] || r.owner.epoch!=epoch || r.owner.ticket!=ticket ||
        r.owner.local_id!=r.payload.id || r.payload.id!=16'(nmem[h]%16) ||
        !(r.payload.kind inside {MEM_READ,MEM_WRITE}) || offset<0 || offset>=8192)
      $fatal(1,"CPU17_MEMORY_OWNER h=%d addr=%x tag=%d ticket=%d",h,r.payload.addr,r.payload.id,ticket);
    if (pending[1-h] && reply[1-h].owner.local_id==r.owner.local_id) collision=1;
    ticket++;
    nmem[h]++;
    req_count++;
    reply[h]='{owner:r.owner,payload:'{id:r.payload.id,rdata:mem[h][offset/8],error:0,sc_success:0}};
    pending[h]=1;
    due[h]=int'(cycle)+2+int'(rng[10:8]);
    if (!hot && !delay_used && h==block_h && offset==data_base) begin
      due[h]=int'(cycle)+480;
      blocked=1;
      delay_used=1;
    end
    if (r.payload.kind==MEM_WRITE) begin
      logic [63:0] value;
      logic [7:0] mask;
      int index;
      index=stores[h];
      value=64'(h*100+3*index+1+9+h*5) << (32*(index%2));
      mask=8'h0f << (4*(index%2));
      if (index>=4-h || (offset/8)!=(data_base+32+index*4)/8 ||
          r.payload.wstrb!=mask || (r.payload.wdata & (64'hffffffff << (32*(index%2))))!=value)
        $fatal(1,"CPU17_VECTOR_STORE h=%d i=%d addr=%h data=%h",h,index,offset,r.payload.wdata);
      stores[h]++;
      for(int b=0;b<8;b++) if(mask[b]) mem[h][offset/8][b*8+:8]=r.payload.wdata[b*8+:8];
    end
  endtask

  `include "tb/cpu17_reset.svh"

  // Sample on rising edges. Drive responses only at falling edges.
  initial begin
    int done_cycles;
    if (!$value$plusargs("SEED=%d",seed)) seed=17;
    if (!$value$plusargs("BLOCK=%d",block_h)) block_h=0;
    if(block_h>1) $fatal(1,"CPU17_BLOCK_ARGUMENT");
    epoch=seed+1;
    rng=seed|32'h80000000;
    hot=$test$plusargs("HOT");
    smt=!$test$plusargs("SOLO");
    for(int h=0;h<2;h++) begin irq[h]=0;program_image(h);end
    if ($test$plusargs("RESET")) begin
      reset_sweep();
      $finish;
    end
    repeat(4) @(negedge clk);
    rst_n=1;
    forever begin
      @(posedge clk);
      if (enabled!={smt,1'b1} || exhausted || (valid && req.owner.hart && !smt))
        $fatal(1,"CPU17_MODE");
      if (rv && (!rr || stale!=old)) $fatal(1,"CPU17_RESPONSE_MATCH");
      if (rv && old) nstale++;
      if (rv && !old) begin
        if (!pending[rsp.owner.hart] || rsp!==reply[rsp.owner.hart]) $fatal(1,"CPU17_REPLY");
        pending[rsp.owner.hart]=0;
        if (rsp.owner.hart==bit'(block_h)) blocked=0;
      end
      if (valid && ready) accept_request(int'(req.owner.hart),req);
      if (valid && !ready) waits++;
      for (int h=0;h<2;h++) begin
        if (!enabled[h] && (fetch[h] || |issued[h] || admit[h] || |stats[h])) $fatal(1,"CPU17_DISABLED");
        if (fetch[h]) nfetch[h]++;
        for (int p=0;p<FU_COUNT;p++) nissue[h][p]+=int'(issued[h][p]);
        if (blocked && h!=block_h) begin
          during_fetch+=int'(fetch[h]);
          during_issue+=int'(|issued[h]);
        end
        for (int l=0;l<WIDTH;l++) if(trace[h][l].valid) begin
          if (!enabled[h]) $fatal(1,"CPU17_DISABLED_COMMIT");
          check_trace(h,trace[h][l]);
          if (blocked && h!=block_h) during_commit++;
        end
      end
      if ((|issued[0][3:0]) && (|issued[1][3:0])) coissue++;
      if (pos[0]==length[0] && (!smt || pos[1]==length[1]) && !valid &&
          !pending[0] && !pending[1] && !(|admit)) done_cycles++;
      else done_cycles=0;
      if (done_cycles==8) break;
      @(negedge clk);
      cycle++;
      if (cycle>30000) $fatal(1,"CPU17_WATCHDOG pos=%d %d",pos[0],pos[1]);
      rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
      rv=0;
      old=0;
      for(int h=0;h<2;h++) if (!rv && pending[h] && int'(cycle)>=due[h]) begin
        rv=1;
        rsp=reply[h];
      end
      // Corrupt each field independently while the real response is outstanding.
      if (!rv && blocked && nstale<5) begin
        rv=1;
        old=1;
        rsp=reply[block_h];
        rsp.payload.rdata='1;
        case(nstale)
          0:rsp.owner.hart^=1;
          1:rsp.owner.epoch--;
          2:rsp.owner.ticket++;
          3:rsp.owner.local_id++;
          4:rsp.payload.id++;
          default:;
        endcase
      end
    end
    if ($test$plusargs("REQUIRE_COISSUE") && (!smt || coissue==0)) $fatal(1,"CPU17_NO_COISSUE");
    if (!hot && (!delay_used || nstale!=5 || waits==0 ||
        (smt && (!collision || during_fetch==0 || during_issue==0 || during_commit==0))))
      $fatal(1,"CPU17_PROGRESS collision=%b progress=%d/%d/%d",collision,during_fetch,during_issue,during_commit);
    for (int h=0;h<2;h++) if (enabled[h]) begin
      if (stats[h].retired!=64'(pos[h]) || stats[h].fetches!=64'(nfetch[h]) ||
          stats[h].memory!=64'(nmem[h]) || stats[h].coissue!=64'(coissue) ||
          stores[h]!=4-h || !halted[h] || nissue[h][FU_FP]!=1 || nissue[h][FU_MDU]!=1 ||
          (h==1 && mem[h]['h528/8][63:32]!='1))
        $fatal(1,"CPU17_COUNTS h=%d retired=%d mem=%d/%d stores=%d halt=%b",h,stats[h].retired,stats[h].memory,nmem[h],stores[h],halted[h]);
      for (int p=0;p<FU_COUNT;p++) if (stats[h].issues[p]!=64'(nissue[h][p])) $fatal(1,"CPU17_EVENT_SUM");
    end
    $display("CPU17_PROGRAM_PASS seed=%0d smt=%0d block=%0d hot=%0d cycles=%0d retired=%0d,%0d requests=%0d stale=%0d coissue=%0d progress=%0d,%0d,%0d",seed,smt,block_h,hot,cycle,pos[0],pos[1],req_count,nstale,coissue,during_fetch,during_issue,during_commit);
    $finish;
  end
endmodule
