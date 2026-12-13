`timescale 1ns/1ps
// Two architectural traces plus an independent linearization and transport
// ledger. The only external read service in this profile is instruction ROM.
module cpu17_system_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  localparam int MATRIX=0,ATOMIC=1,PRESSURE=2,SNOOP=3;
  localparam logic [31:0] WFI=32'h10500073;
  bit clk,rst_n,smt;
  always #5 clk=~clk;
  logic [2:0] tuning;
  logic [11:0] irq[2],delay_cycles;
  logic valid,ready,rv,rr,stale,probe,peer,peer_ready;
  logic [6:0] word_index;
  logic [63:0] peer_data,probe_address;
  logic [3:0] depth[2],occupancy;
  logic [1:0] enabled,halted,fetch,admit;
  logic [FU_COUNT-1:0] issued[2];
  request_t req;
  response_t rsp;
  retire_t trace[2][4];
  stats_t stats[2];
  cpu15_runahead_system_pkg::runahead_debug_t ra[2];
  cpu15_runahead_system_pkg::transport_event_t send[2],response[2];
  int cycle,mode,seed,trial,work[2],policy;
  int open_row,row_misses,snoop_reads[2],cuts[2];
  bit bank,rom_busy;
  logic [2:0] witness[2];
  cpu17_core #(.SPECULATE(1),.SHARED(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.smt_enable_i(smt),.solo_hart_i(work[0]<0),.epoch_i(32'(seed)),.switch_i('0),
    .tuning_i(tuning),.irq_i(irq),.time_i(64'(cycle)),.commit_ready_i(2'b11),
    .peer_valid_i(peer),.peer_ready_o(peer_ready),.peer_word_i(word_index),
    .peer_data_i(peer_data),.peer_mask_i('1),.home_delay_i(delay_cycles),
    .probe_o(probe),.probe_addr_o(probe_address),.home_occupancy_o(occupancy),.depth_o(depth),
    .req_valid_o(valid),.req_ready_i(ready),.req_o(req),.rsp_valid_i(rv),.rsp_ready_o(rr),
    .rsp_i(rsp),.stale_o(stale),.retire_o(trace),.enabled_o(enabled),.halted_o(halted),
    .fetch_o(fetch),.mem_grant_o(admit),.issued_o(issued),.stats_o(stats),.runahead_o(ra));
  for(genvar h=0;h<2;h++) begin: monitors
    assign send[h]=dut.hart_state[h].thread_state.runahead_send_o;
    assign response[h]=dut.hart_state[h].thread_state.runahead_response_o;
  end

  logic [63:0] rom[2][128],model[128],expected[2][96];
  logic [31:0] insn[2][96];
  int pc[2],path[2][96],length[2],pos[2],finished[2];
  bit writes[2][96];
  function automatic logic [31:0] addi(int rd,rs,n);
    return {12'(n),5'(rs),3'd0,5'(rd),7'h13};
  endfunction
  function automatic logic [31:0] ld(int rd,rs,n);
    return {12'(n),5'(rs),3'd3,5'(rd),7'h03};
  endfunction
  function automatic logic [31:0] amo(int fn,order_bits,rd,rs,src);
    return {5'(fn),2'(order_bits),5'(src),5'(rs),3'd3,5'(rd),7'h2f};
  endfunction
  task automatic emit(int h,logic [31:0] op,bit wr=0,logic [63:0] value=0,int step=4);
    int n;
    n=length[h]++;
    path[h][n]=pc[h];
    rom[h][pc[h]/8][(pc[h]%8)*8+:32]=op;
    insn[h][n]=op;
    writes[h][n]=wr;
    expected[h][n]=value;
    pc[h]+=step;
  endtask
  task automatic vector_setup(int h,vl);
    emit(h,addi(1,0,1536),1,1536);
    emit(h,32'h30009073);
    emit(h,{2'b11,10'd16,5'(vl),3'd7,5'd14,7'h57},1,64'(vl));
  endtask
  function automatic logic [31:0] vector_mem(bit store,int rs,vd);
    return {7'd1,5'd0,5'(rs),3'd6,5'(vd),store ? 7'h27 : 7'h07};
  endfunction

  task automatic kernel(int h,k);
    int base;
    base=h*32;
    emit(h,32'h00000517,1,BASE);
    emit(h,addi(11,10,1024+8*base),1,SHARED_BASE+64'(base)*8);
    case(k)
      0:begin
        emit(h,addi(4,0,7),1,7);
        for(int j=0;j<6;j++) begin
          emit(h,{7'd1,5'd4,5'd4,3'd0,5'd5,7'h33},1,49);
          emit(h,addi(6,4,j),1,7+64'(j));
          emit(h,addi(7,5,j),1,49+64'(j));
        end
      end
      1:for(int j=0;j<8;j++) begin
        emit(h,addi(4,0,j),1,64'(j));
        emit(h,j%2==0 ? 32'h00420463 : 32'h00421463,0,0,j%2==0 ? 8 : 4);
      end
      2:begin
        vector_setup(h,4);
        emit(h,vector_mem(0,11,8));
        for(int j=0;j<8;j++) emit(h,{6'd0,1'b1,5'd8,5'd1,3'd3,5'd8,7'h57});
        emit(h,addi(12,11,64),1,SHARED_BASE+64'(base)*8+64);
        emit(h,vector_mem(1,12,8));
      end
      3:for(int j=0;j<10;j++) begin
        model[base+j]=SHARED_BASE+(64'(base)+64'(j)+1)*8;
        emit(h,ld(11,11,0),1,model[base+j]);
      end
      4:for(int j=0;j<16;j++) emit(h,ld(12+j,11,8*j),1,model[base+j]);
      5:begin
        // Two independent prefetches behind a real translated head miss.
        emit(h,ld(5,11,0),1,model[base]);
        for(int j=1;j<=4;j++) emit(h,ld(12+j,11,8*j),1,model[base+j]);
        for(int j=0;j<8;j++) emit(h,addi(20+j,5,j),1,model[base]+64'(j));
      end
      6:begin
        // Both harts read the same word. Change it during a miss or
        // after both first loads retire, then require fresh data.
        emit(h,ld(5,10,1024),1,trial==0 ? 144 : 10);
        for(int j=0;j<10;j++) emit(h,addi(6,0,j),1,64'(j));
        emit(h,ld(7,10,1024),1,144);
        emit(h,addi(8,7,5),1,149);
      end
      default:$fatal(1,"CPU17_KERNEL");
    endcase
    emit(h,WFI);
  endtask

  int consumer,prod,gate_pc,lr_cycle;
  bit same_line,contend,inject,vector_store,overlap,intervened,peer_done;
  int first[2],atomic_count[2],atomic_retired[2],sc_count,flag_reads;
  logic [63:0] atomic_old[2][8];
  bit sc_ok[2][8];
  task automatic communication(int h);
    int dest;
    dest=(h==consumer || same_line) ? 0 : 2;
    emit(h,32'h00000517,1,BASE);
    emit(h,addi(11,10,1024+8*dest),1,SHARED_BASE+64'(dest)*8);
    emit(h,addi(12,10,1056),1,SHARED_BASE+32);
    emit(h,addi(13,10,1072),1,SHARED_BASE+48);
    emit(h,addi(15,0,h==consumer ? 55 : 77),1,h==consumer ? 55 : 77);
    emit(h,addi(16,0,1),1,1);
    emit(h,amo(0,3,7,11,16),1);
    if(h==consumer) begin
      emit(h,amo(2,2,8,11,0),1);
      emit(h,amo(3,1,9,11,15),1);
      emit(h,amo(0,2,17,12,0),1);
      emit(h,ld(18,10,same_line ? 1024 : 1040),1,77);
      emit(h,amo(2,2,8,11,0),1);
      emit(h,amo(3,1,9,11,15),1);
      emit(h,amo(3,1,9,11,15),1);
    end else begin
      emit(h,addi(3,0,3),1,3);
      // Leave space for the frontend lookahead that precedes AMO issue.
      for(int j=0;j<6;j++) emit(h,addi(3,0,j),1,64'(j));
      gate_pc=pc[h];
      if(vector_store) begin
        vector_setup(h,1);
        emit(h,vector_mem(0,13,8));
        emit(h,vector_mem(1,11,8));
      end else emit(h,{7'd0,5'd15,5'd11,3'd3,5'd0,7'h23});
      emit(h,amo(1,1,17,12,16),1);
    end
    emit(h,WFI);
  endtask

  logic [63:0] call_addr[256];
  logic [1:0] pressure_mask;
  cpu15_runahead_system_pkg::request_owner_t sent_owner[2][16];
  int starts[256],ends[256],tickets,returns,issued_at[2][16],class_id[2][16];
  bit live[256],external[256];
  response_t wanted[256];
  int nfetch[2],nmem[2],nissue[2][FU_COUNT],dual,probes,stores[2],ret_class[2][3];
  int peak[2],peak_home,max_live,hi[2],simultaneous;
  bit probed_live,late_fill[2],seen_entry[2],seen_restore[2],seen_trigger[2],fill[2];
  bit home_write;
  logic [63:0] home_addr;
  task automatic launch(request_t r);
    int h,t,w;
    logic [63:0] a,oldval,newval;
    mem_req_t x;
    bit ok;
    h=int'(r.owner.hart);t=tickets++;x=r.payload;a=x.addr;
    if(t>=256 || r.owner.ticket!=64'(t) || r.owner.local_id!=x.id ||
       r.owner.epoch!=32'(seed) || !enabled[h]) $fatal(1,"CPU17_SYSTEM_OWNER");
    starts[t]=cycle;
    live[t]=1;
    external[t]=x.instruction;
    wanted[t]='{owner:r.owner,payload:'{id:x.id,default:0}};
    if(x.instruction) begin
      if(a<BASE || a>=SHARED_BASE || x.kind!=MEM_READ) $fatal(1,"CPU17_INSTRUCTION");
      wanted[t].payload.rdata=rom[h][a[9:3]];
      ends[t]=cycle+2;
      if(bank) begin
        if(rom_busy) $fatal(1,"CPU17_BANK_OVERBOOKED");
        rom_busy=1;
        if(open_row!=h) begin
          ends[t]+=18;
          row_misses++;
          open_row=h;
        end
      end
    end else begin
      if(a[63:10]!=SHARED_BASE[63:10]) $fatal(1,"CPU17_DATA_RANGE %x",a);
      w=int'(a[9:3]);oldval=model[w];newval=x.wdata;
      wanted[t].payload.rdata=oldval;
      if(mode==SNOOP) begin
        if(w!=0 || x.kind!=MEM_READ) $fatal(1,"CPU17_SNOOP_ADDRESS");
        snoop_reads[h]++;
      end
      if(mode==ATOMIC && x.kind==MEM_READ && h==consumer && flag_reads!=1)
        $fatal(1,"CPU17_EARLY_PAYLOAD");
      if(x.kind inside {MEM_AMO,MEM_LR,MEM_SC}) begin
        int n;
        n=atomic_count[h]++;
        if(mode!=ATOMIC || x.size!=3 || n>=8) $fatal(1,"CPU17_UNEXPECTED_ATOMIC");
        atomic_old[h][n]=oldval;
        if(n==0) begin
          if(x.kind!=MEM_AMO || x.amo!=0 || x.wdata!=1 || w!=((h==consumer || same_line) ? 0 : 2))
            $fatal(1,"CPU17_ATOMIC_RACE");
          first[h]=t;
          if(first[1-h]>=0 && live[first[1-h]]) overlap=1;
        end
        if(x.kind==MEM_AMO) begin
          if(x.amo==0) newval=oldval+x.wdata;
          else if(x.amo!=1) $fatal(1,"CPU17_AMO_KIND");
          if(h==prod && n==1 && (w!=4 || x.amo!=1 || x.wdata!=1 || stores[h]!=1))
            $fatal(1,"CPU17_EARLY_RELEASE");
          if(h==consumer && n==3) begin
            if(oldval!=1 || w!=4 || x.wdata!=0) $fatal(1,"CPU17_ACQUIRE");
            flag_reads++;
          end
        end
        if(x.kind==MEM_LR && n==1) lr_cycle=cycle;
        if(x.kind==MEM_SC) begin
          // This oracle derives success from the recorded intervention
          // history, independently of the reservation bits in the DUT.
          ok=sc_count==0 ? !(intervened || peer_done) : sc_count==1;
          if(sc_count==0 && (intervened!=same_line || peer_done!=inject))
            $fatal(1,"CPU17_SC_ORDER");
          sc_count++;
          sc_ok[h][n]=ok;
          wanted[t].payload.sc_success=ok;
        end
      end
      if(x.kind==MEM_WRITE) begin
        stores[h]++;
        if(mode==ATOMIC) begin
          if(h!=prod || lr_cycle==0 || w!=(same_line ? 0 : 2) || x.wdata!=77 ||
             x.wstrb!=(vector_store ? 8'h0f : 8'hff)) $fatal(1,"CPU17_PAYLOAD");
          if(w==0) intervened=1;
        end
      end
      home_write=x.kind inside {MEM_WRITE,MEM_AMO} || (x.kind==MEM_SC && ok);
      home_addr={a[63:3],3'd0};
      if(home_write) for(int b=0;b<8;b++) if(x.wstrb[b]) model[w][b*8+:8]=newval[b*8+:8];
    end
  endtask

  task automatic commit(int h,retire_t r);
    int n,j;
    logic [31:0] op;
    logic [63:0] value;
    n=pos[h]++;
    op=insn[h][n];value=expected[h][n];
    if(n>=length[h] || r.trap || r.interrupt_taken || r.privilege!=PRIV_M ||
       r.order!=64'(n) || r.pc!=BASE+64'(path[h][n]) || r.insn!=op || r.length!=4 ||
       r.next_pc!=BASE+64'(n+1==length[h] ? pc[h] : path[h][n+1]))
      $fatal(1,"CPU17_SYSTEM_TRACE h=%0d n=%0d pc=%x instr=%x expected=%x cause=%x",h,n,r.pc,r.insn,op,r.cause);
    if(op[6:0]==7'h2f) begin
      j=atomic_retired[h]++;
      if(j>=atomic_count[h] || !r.mem_valid || r.mem_write!=(op[31:27]==3 ? sc_ok[h][j] : op[31:27]!=2))
        $fatal(1,"CPU17_AMO_COMMIT");
      value=op[31:27]==3 ? 64'(!sc_ok[h][j]) : atomic_old[h][j];
    end
    if(r.rd_write!=writes[h][n] || r.fp_write ||
       (r.rd_write && (r.rd!=op[11:7] || r.rd_data!=value)))
      $fatal(1,"CPU17_SYSTEM_VALUE h=%0d n=%0d rd=%0d value=%x expected=%x",h,n,r.rd,r.rd_data,value);
    if(op==WFI) finished[h]=cycle+1;
  endtask

  bit started,pressure_write[2];
  int next_peer;
  task automatic drive();
    int h;
    ready=started && (!bank || !rom_busy);
    delay_cycles=1;
    h=int'(dut.outbound.owner.hart);
    if(!dut.outbound.payload.instruction) begin
      if(mode==SNOOP) delay_cycles=trial==0 ? 65 : 2;
      if(mode==MATRIX) delay_cycles=work[h]==3 ? 36 : 5;
      if(mode==ATOMIC && atomic_count[h]==0 && contend) delay_cycles=160;
      if(mode==ATOMIC && dut.outbound.payload.kind==MEM_LR && lr_cycle==0) delay_cycles=520;
      if(mode==PRESSURE) begin
        if(!seen_entry[h] && !seen_restore[h]) delay_cycles=410;
        else if(ra[h].active) delay_cycles=180;
        else delay_cycles=4;
      end
    end
    if(!rv) for(int t=0;t<tickets;t++) if(!rv && live[t] && external[t] && cycle>=ends[t]) begin
      bit allow;
      h=int'(wanted[t].owner.hart);
      allow=1;
      if(mode==ATOMIC) begin
        if(!contend && h==consumer && atomic_retired[prod]==0) allow=0;
        if(h==prod && call_addr[t]>=BASE+64'(gate_pc) && lr_cycle==0) allow=0;
      end
      if(allow) begin rv=1;rsp=wanted[t];end
    end
    if(started && !peer) begin
      if(mode==SNOOP && !peer_done && ((trial==0 && snoop_reads[0]>0 && snoop_reads[1]>0) ||
          (trial==1 && pos[0]>=3 && pos[1]>=3))) begin
        peer=1;word_index=0;peer_data=144;
      end
      if(mode==ATOMIC && inject && lr_cycle>0 && !peer_done) begin
        peer=1;word_index=1;peer_data=99;
      end
      if(mode==PRESSURE && |pressure_mask && depth[0]>=3 && depth[1]>=3) begin
        next_peer=pressure_mask[0] ? 0 : 1;
        peer=1;word_index=7'(next_peer*32+1);peer_data=64'(900+next_peer);
      end
    end
  endtask
  bit accepted_ext,accepted_peer;
  int initial_words;
  task automatic sample();
    int t,h,idx;
    home_write=0;
    accepted_ext=rv && rr;
    if(accepted_ext) rom_busy=0;
    accepted_peer=peer && peer_ready;
    if(stale || (valid && !req.payload.instruction)) $fatal(1,"CPU17_UNOWNED_RETURN");
    if(dut.out_valid && dut.out_ready) begin
      call_addr[tickets]=dut.outbound.payload.addr;
      launch(dut.outbound);
    end
    if(accepted_peer) begin
      if(home_write) $fatal(1,"CPU17_TWO_WRITERS");
      home_write=1;home_addr=SHARED_BASE+64'(word_index)*8;
      model[word_index]=peer_data;
      if(started && (mode==ATOMIC || mode==SNOOP)) peer_done=1;
      if(started && mode==PRESSURE) begin
        pressure_mask[next_peer]=0;
        pressure_write[next_peer]=1;
        expected[next_peer][3]=peer_data;
        if(ra[next_peer].active && depth[next_peer]>=3) probed_live=1;
      end
    end
    if(probe!=home_write || (probe && probe_address!=home_addr)) $fatal(1,"CPU17_PROBE_LEDGER");
    if(probe && started) probes++;
    if(dut.in_valid && dut.in_ready) begin
      t=int'(dut.inbound.owner.ticket);
      if(t>=tickets || !live[t] || dut.inbound!==wanted[t]) $fatal(1,"CPU17_RETURN t=%0d got=%x wanted=%x",t,dut.inbound,wanted[t]);
      live[t]=0;returns++;
      ends[t]=cycle;
    end
    if(tickets-returns>max_live) max_live=tickets-returns;
    if(int'(occupancy)>peak_home) peak_home=int'(occupancy);
    if(depth[0]>=3 && depth[1]>=3) simultaneous++;
    if((|issued[0][3:0]) && (|issued[1][3:0])) dual++;
    for(int i=0;i<2;i++) begin
      if(dut.cut[i].valid && dut.cut[i].kind==LOAD_REPLAY) cuts[i]++;
      if(depth[0]>=3 && depth[1]>=3 && occupancy>=6) begin
        for(int j=0;j<4;j++) if(issued_at[i][j]!=0)
          witness[i][class_id[i][j]]=1;
      end
      if(admit[i]) nmem[i]++;
      if(fetch[i]) nfetch[i]++;
      if(int'(depth[i])>peak[i]) peak[i]=int'(depth[i]);
      if(int'(ra[i].adapter_occupancy)>hi[i]) hi[i]=int'(ra[i].adapter_occupancy);
      for(int p=0;p<FU_COUNT;p++) nissue[i][p]+=int'(issued[i][p]);
      if(ra[i].entry) seen_entry[i]=1;
      if(ra[i].restore) seen_restore[i]=1;
      if(ra[i].trigger_return) seen_trigger[i]=1;
      if(ra[i].fill_rejected) late_fill[i]=1;
      if(ra[i].fill_accepted) fill[i]=1;
      if(send[i].valid) begin
        idx=int'(send[i].request.id);
        if(idx>=4 || issued_at[i][idx]!=0 || !admit[i] ||
           send[i].owner.parent.hart!=64'(i)) $fatal(1,"CPU17_ADAPTER_ID");
        issued_at[i][idx]=cycle+1;
        class_id[i][idx]=int'(send[i].class_id);
        sent_owner[i][idx]=send[i].owner;
      end
      if(response[i].valid) begin
        idx=int'(response[i].request.id);
        if(idx>=4 || issued_at[i][idx]==0 || class_id[i][idx]!=int'(response[i].class_id) ||
           sent_owner[i][idx]!=response[i].owner || cycle+1-issued_at[i][idx]>800)
          $fatal(1,"CPU17_ADAPTER_RETURN");
        issued_at[i][idx]=0;
        ret_class[i][class_id[i][idx]]++;
      end
      for(int l=0;l<4;l++) if(trace[i][l].valid) begin
        if(ra[i].barrier || !enabled[i]) $fatal(1,"CPU17_RETIRE_BARRIER");
        commit(i,trace[i][l]);
      end
    end
    if($test$plusargs("TRACE") && (dut.out_valid || dut.in_valid || probe ||
       ra[0].entry || ra[1].entry || ra[0].restore || ra[1].restore))
       $display("BUS c=%0d out=%b h=%b a=%x op=%0d tag=%0d rsp=%b t=%0d probe=%b ra=%0d/%0d depth=%0d/%0d",
         cycle,dut.out_valid,dut.outbound.owner.hart,dut.outbound.payload.addr,dut.outbound.payload.kind,
         dut.outbound.owner.ticket,dut.in_valid,dut.inbound.owner.ticket,probe,ra[0].state,ra[1].state,depth[0],depth[1]);
  endtask
  task automatic run();
    int quiet;
    rst_n=0;rv=0;peer=0;rsp='0;cycle=0;started=0;ready=0;
    open_row=-1;row_misses=0;rom_busy=0;
    tickets=0;returns=0;dual=0;quiet=0;probes=0;peak_home=0;max_live=0;simultaneous=0;
    lr_cycle=0;intervened=0;peer_done=0;overlap=0;sc_count=0;flag_reads=0;probed_live=0;
    pressure_mask=mode==PRESSURE ? 2'(trial) : 0;
    tuning=mode==PRESSURE ? 3'd4 : 3'(policy);
    consumer=int'(trial[4]);prod=1-consumer;
    same_line=trial[3];contend=trial[2];inject=trial[1];vector_store=trial[0];
    smt=work[0]>=0 && work[1]>=0;
    for(int j=0;j<128;j++) model[j]=64'(10+j);
    if(mode==ATOMIC) begin model[4]=0;model[6]=77;end
    for(int i=0;i<2;i++) begin
      irq[i]=0;pos[i]=0;length[i]=0;pc[i]=0;finished[i]=0;stores[i]=0;
      nfetch[i]=0;nmem[i]=0;atomic_count[i]=0;atomic_retired[i]=0;first[i]=-1;
      witness[i]=0;snoop_reads[i]=0;cuts[i]=0;
      peak[i]=0;hi[i]=0;seen_entry[i]=0;seen_trigger[i]=0;seen_restore[i]=0;
      pressure_write[i]=0;late_fill[i]=0;fill[i]=0;
      for(int j=0;j<128;j++) rom[i][j]=0;
      for(int j=0;j<16;j++) issued_at[i][j]=0;
      for(int j=0;j<3;j++) ret_class[i][j]=0;
      for(int p=0;p<FU_COUNT;p++) nissue[i][p]=0;
      if(mode==ATOMIC) communication(i);
      else if(work[i]>=0) kernel(i,work[i]);
    end
    initial_words=mode==ATOMIC ? 8 : 32;
    repeat(3) @(negedge clk);
    rst_n=1;
    // Preload through the peer write port with instruction delivery held.
    for(int j=0;j<initial_words;j++) begin
      word_index=7'(j<16 ? j : j+16);peer_data=model[word_index];peer=1;
      @(posedge clk);
      sample();
      if(!accepted_peer) $fatal(1,"CPU17_INIT");
      @(negedge clk);
    end
    peer=0;started=1;
    forever begin
      drive();
      @(posedge clk);
      sample();
      if((!enabled[0] || finished[0]!=0) && (!enabled[1] || finished[1]!=0) && !(|dut.occupied) && !(|admit) &&
         !dut.out_valid && tickets==returns && !peer) quiet++;
      else quiet=0;
      @(negedge clk);
      if(accepted_ext) rv=0;
      if(accepted_peer) peer=0;
      cycle++;
      if(cycle>3500) $fatal(1,"CPU17_SYSTEM_TIMEOUT n=%0d,%0d t=%0d/%0d lr=%0d ra=%0d/%0d",
          pos[0],pos[1],returns,tickets,lr_cycle,ra[0].state,ra[1].state);
      if(quiet==6) break;
    end
    if(nmem[0]+nmem[1]!=tickets || tickets!=returns || halted!=enabled ||
       enabled!={work[1]>=0,work[0]>=0}) $fatal(1,"CPU17_SYSTEM_DRAIN");
    for(int i=0;i<2;i++) begin
      if(pos[i]!=length[i] || stats[i].retired!=64'(pos[i]) || stats[i].memory!=64'(nmem[i]) ||
        stats[i].fetches!=64'(nfetch[i]) || stats[i].coissue!=64'(dual))
        $fatal(1,"CPU17_COUNTERS");
      for(int p=0;p<FU_COUNT;p++) if(stats[i].issues[p]!=64'(nissue[i][p])) $fatal(1,"CPU17_ISSUE");
      for(int j=0;j<4;j++) if(issued_at[i][j]!=0) $fatal(1,"CPU17_UNDRAINED");
      if(mode==MATRIX && work[i]==2 && (stores[i]!=4 ||
          model[32*i+8]!={32'd8,32'(18+32*i)} || model[32*i+9]!={32'd8,32'(19+32*i)}))
        $fatal(1,"CPU17_VECTOR_OUTPUT");
    end
    if(mode==ATOMIC) begin
      if(overlap!=contend || sc_count!=3 || flag_reads!=1 || stores[prod]!=1 ||
         atomic_count[consumer]!=7 || atomic_count[prod]!=2 || atomic_retired!=atomic_count ||
         model[0]!=55 || model[4]!=1 || (!same_line && model[2]!=77))
        $fatal(1,"CPU17_COMMUNICATION overlap=%b expected=%b",overlap,contend);
      $display("CPU17_CELL V007.h%0d.same%0b.contend%0b.peer%0b.vector%0b 1",consumer,same_line,contend,inject,vector_store);
    end else if(mode==SNOOP) begin
      for(int i=0;i<2;i++) begin
        if(probes!=1 || !peer_done || snoop_reads[i]!=2 || (trial==0 && cuts[i]==0))
          $fatal(1,"CPU17_SNOOP_WITNESS h=%0d reads=%0d cuts=%0d",i,snoop_reads[i],cuts[i]);
        $display("CPU17_CELL V007.snoop.h%0d.after_retire%0d 1",i,trial);
      end
    end else if(mode==PRESSURE) begin
      for(int i=0;i<2;i++) begin
        $display("CPU17_RA trial=%0d h=%0d entries=%0d restores=%0d pseudo=%0d peak=%0d adapter=%0d home=%0d live=%0d together=%0d probes=%0d replies=%0d,%0d,%0d fill=%0d drop=%0d",
          trial,i,ra[i].entry_count,ra[i].restore_count,ra[i].pseudo_count,peak[i],hi[i],peak_home,max_live,simultaneous,
          probes,ret_class[i][0],ret_class[i][1],ret_class[i][2],ra[i].fill_count,ra[i].drop_count);
        if(!seen_entry[i] || !seen_restore[i] || !seen_trigger[i] || ra[i].pseudo_count==0 ||
           ra[i].entry_count!=ra[i].restore_count || ret_class[i][1]==0 || ret_class[i][2]<2 ||
           peak[i]!=4 || hi[i]!=4 || simultaneous==0 || peak_home<6 || max_live!=8 || witness[i]!=7 ||
           (trial[i] && (!pressure_write[i] || !probed_live || !late_fill[i])) ||
           (!trial[i] && trial==0 && !fill[i])) $fatal(1,"CPU17_PRESSURE %b",witness[i]);
        for(int j=0;j<3;j++) $display("CPU17_CELL V010.h%0d.class%0d.peer%0d.full.delayed 1",i,j,trial);
      end
    end else begin
      $write("CPU17_RUN bank=%0b misses=%0d p=%0d a=%0d b=%0d retired=%0d,%0d cycles=%0d,%0d requests=%0d,%0d fetches=%0d,%0d dual=%0d latency=",
             bank,row_misses,policy,work[0],work[1],pos[0],pos[1],finished[0],finished[1],nmem[0],nmem[1],nfetch[0],nfetch[1],dual);
      for(int t=0;t<tickets;t++) $write("%0d/%0d,",wanted[t].owner.hart,ends[t]-starts[t]);
      $display("");
    end
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=17;
    if(!$value$plusargs("MODE=%d",mode)) mode=0;
    if(!$value$plusargs("TRIAL=%d",trial)) trial=0;
    if(!$value$plusargs("POLICY=%d",policy)) policy=0;
    if(!$value$plusargs("A=%d",work[0])) work[0]=0;
    if(!$value$plusargs("B=%d",work[1])) work[1]=-1;
    bank=$test$plusargs("BANK");
    if(mode==SNOOP) begin work[0]=6;work[1]=6;end
    if(mode==PRESSURE) begin work[0]=5;work[1]=5;end
    if(mode==ATOMIC) work[1]=0;
    run();
    $display("CPU17_SYSTEM_PASS mode=%0d seed=%0d",mode,seed);
    $finish;
  end
endmodule
