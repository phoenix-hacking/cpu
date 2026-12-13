`timescale 1ns/1ps
module cpu17_control_tb;
  import cpu05_pkg::*;
  import cpu17_pkg::*;
  localparam logic [63:0] BASE=64'h80000000;
  localparam logic [31:0] WFI=32'h10500073,MRET=32'h30200073;
  bit clk,rst_n,smt,valid,rv,rr,stale,ready,done,reject,draining;
  always #5 clk=~clk;
  switch_t change;
  logic [11:0] irq[2];
  logic [1:0] enabled,halted,waiting,busy,commit;
  logic [1:0][15:0] domains;
  logic [31:0] epoch,generation;
  logic [15:0] vl[2],vstart[2];
  retire_t trace[2][4];
  csr_state_t csr[2];
  stats_t stats[2];
  counts_t counts[2];
  cpu07_pkg::predictor_debug_t predictor[2];
  request_t req;
  response_t rsp,held;
  int ticks,seed;
  bit pair_mode,hold_data,parked;
  assign commit=pair_mode && !(&waiting) ? ~waiting : 2'b11;
  cpu17_core #(.SHARED(0),.SPECULATE(1)) dut(.clk_i(clk),.rst_ni(rst_n),.solo_hart_i(1'b0),.tuning_i('0),.peer_valid_i(1'b0),.peer_word_i('0),.peer_data_i('0),.peer_mask_i('0),.home_delay_i('0),.smt_enable_i(smt),
    .epoch_i(generation),.switch_i(change),.switch_ready_o(ready),.switch_done_o(done),
    .switch_reject_o(reject),.draining_o(draining),.domain_o(domains),.epoch_o(epoch),
    .irq_i(irq),.time_i(64'(ticks)),.commit_ready_i(commit),.req_valid_o(valid),
    .req_ready_i(1'b1),.req_o(req),.rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),
    .stale_o(stale),.retire_o(trace),.csr_o(csr),.enabled_o(enabled),.halted_o(halted),
    .stats_o(stats),.trap_wait_o(waiting),.vector_busy_o(busy),.vstart_o(vstart),
    .vl_o(vl),.counts_o(counts),.predictor_o(predictor));

  logic [63:0] mem[2][256];
  int pc[2],age[2];
  logic [1:0] vectors,interrupts,saw_vector;
  function automatic logic [31:0] addi(int d,a,v);
    return {12'(v),5'(a),3'd0,5'(d),7'h13};
  endfunction
  function automatic logic [31:0] csrw(int num,a);
    return {12'(num),5'(a),3'd1,5'd0,7'h73};
  endfunction
  task automatic emit(int h,logic [31:0] word);
    mem[h][pc[h]/8][32*((pc[h]/4)%2)+:32]=word;
    pc[h]+=4;
  endtask
  task automatic reset(bit on);
    rst_n=0;smt=on;generation+=2;change='0;rv=0;parked=0;hold_data=0;ticks=0;
    vectors=0;interrupts=0;saw_vector=0;
    for(int h=0;h<2;h++) begin
      irq[h]=0;pc[h]=0;age[h]=0;
      for(int i=0;i<256;i++) mem[h][i]={2{32'h00000013}};
    end
    repeat(4) @(negedge clk);
    rst_n=1;
  endtask
  // The sampled request receives a response on the next edge. Park one
  // selected transaction to test the drain barrier with a live old owner.
  task automatic step();
    response_t next_reply;
    bit send;
    send=0;
    @(posedge clk);
    if(rv && (!rr || stale)) $fatal(1,"CPU17_CONTROL_RESPONSE");
    if(valid) begin
      int h,addr;
      h=int'(req.owner.hart);
      addr=int'(req.payload.addr-BASE);
      if(!enabled[h] || req.owner.epoch!=epoch || addr<0 || addr>=2048 ||
         req.payload.kind!=MEM_READ) $fatal(1,"CPU17_CONTROL_MEMORY h=%d addr=%h",h,addr);
      next_reply='{owner:req.owner,payload:'{id:req.payload.id,rdata:mem[h][addr/8],default:'0}};
      if(pair_mode && addr>='h500 && addr<'h510) begin
        if(!busy[h] || !vectors[h]) $fatal(1,"CPU17_VECTOR_SCOPE");
        saw_vector[h]=1;
        next_reply.payload.error=!interrupts[h] && addr=='h508;
      end
      if(!pair_mode && h==0 && addr=='h500 && hold_data) begin
        if(parked) $fatal(1,"CPU17_DOUBLE_PARK");
        held=next_reply;parked=1;
      end else send=1;
    end
    if(!send && parked && !hold_data) begin next_reply=held;send=1;parked=0;end
    @(negedge clk);
    rv=send;
    rsp=next_reply;
    ticks++;
    if(ticks>1800) $fatal(1,"CPU17_CONTROL_TIMEOUT age=%d,%d waiting=%b drain=%b",age[0],age[1],waiting,draining);
    if(enabled[0] && !enabled[1] && (stats[1]!='0 || counts[1]!='0 || trace[1][0].valid))
      $fatal(1,"CPU17_DISABLED_ACTIVITY");
  endtask

  task automatic trap_pair(int mode0,mode1,int combination,int vec);
    int terminal[2],start[2],expected_age[2],mode[2],cursor[2];
    bit [1:0] trapped;
    pair_mode=1;
    reset(1);
    trapped=0;
    mode[0]=mode0;mode[1]=mode1;
    vectors=2'(vec);interrupts=2'(combination);
    for(int h=0;h<2;h++) begin
      start[h]='h100+h*64;
      cursor[h]=0;
      mem[h]['h400/8]=64'h2280 | (64'(mode[h])<<11);
      emit(h,32'h00000517);
      emit(h,addi(1,0,-1));emit(h,csrw('h3b0,1));
      emit(h,addi(1,0,31));emit(h,csrw('h3a0,1));
      emit(h,addi(1,10,'h300+64*h));emit(h,csrw('h305,1));
      emit(h,addi(8,10,'h500));
      emit(h,addi(1,0,h==0 ? 128 : -2048));emit(h,csrw('h304,1));
      emit(h,addi(1,10,start[h]));emit(h,csrw('h341,1));
      emit(h,{12'h400,5'd10,3'd3,5'd1,7'h03});emit(h,csrw('h300,1));
      for(int i=0;i<6*h;i++) emit(h,addi(14,0,i+1));
      emit(h,MRET);
      expected_age[h]=pc[h]/4;
      pc[h]=start[h];
      if(vectors[h]) begin
        emit(h,{2'b11,10'd16,5'd4,3'd7,5'd0,7'h57});
        emit(h,{7'd1,5'd0,5'd8,3'd6,5'd8,7'h07});
        expected_age[h]+=interrupts[h] ? 2 : 1;
      end
      terminal[h]=pc[h]-((vectors[h] && !interrupts[h]) ? 4 : 0);
      if(!interrupts[h] && !vectors[h]) emit(h,32'h00000073);
    end
    while(!(&trapped)) begin
      step();
      for(int h=0;h<2;h++) begin
        for(int l=0;l<4;l++) if(trace[h][l].valid) begin
          retire_t r;
          logic [63:0] cause,tval;
          r=trace[h][l];
          if($test$plusargs("TRACE")) $display("tick=%d h=%d age=%d pc=%x i=%h tr=%b c=%h priv=%b",ticks,h,age[h],r.pc,r.insn,r.trap,r.cause,r.privilege);
          if(r.pc!=BASE+64'(cursor[h]) || r.order!=64'(age[h]) ||
             r.privilege!=(cursor[h]>=start[h] ? 2'(mode[h]) : PRIV_M))
            $fatal(1,"CPU17_TRAP_PREFIX h=%d age=%d pc=%h expected=%h",h,age[h],r.pc,cursor[h]);
          if(!r.trap) begin
            if(r.insn!=mem[h][cursor[h]/8][32*((cursor[h]/4)%2)+:32])
              $fatal(1,"CPU17_TRAP_INSTRUCTION");
            cursor[h]=r.insn==MRET ? start[h] : cursor[h]+4;
            if(r.next_pc!=BASE+64'(cursor[h])) $fatal(1,"CPU17_NEXT_PC");
            age[h]++;
            if(r.insn==MRET && interrupts[h] && !vectors[h]) irq[h]=h==0 ? 12'h080 : 12'h800;
          end else begin
            cause=interrupts[h] ? 64'h8000000000000000+(h==0 ? 7 : 11) :
                  vectors[h] ? 5 : 8+64'(mode[h]);
            tval=vectors[h] && !interrupts[h] ? BASE+'h508 : 0;
            if(l!=0 || trapped[h] || age[h]!=expected_age[h] || cursor[h]!=terminal[h] ||
               r.cause!=cause || r.tval!=tval || r.interrupt_taken!=interrupts[h] ||
               r.next_pc!=BASE+'h300+64'(h)*64 || r.rd_write || r.fp_write ||
               csr[h].mcause!=cause || csr[h].mtval!=tval || csr[h].mepc!=r.pc ||
               csr[h].privilege!=PRIV_M || csr[h].mstatus[12:11]!=2'(mode[h]) ||
               csr[h].mstatus[10:9]!=(vectors[h] ? 3 : 1) ||
               csr[h].mstatus[3] || !csr[h].mstatus[7] || csr[h].minstret!=64'(age[h]) ||
               vstart[h]!=(vectors[h] && !interrupts[h] ? 2 : 0) || vl[h]!=(vectors[h] ? 4 : 0))
              $fatal(1,"CPU17_PRECISE h=%d pos=%d/%d pc=%h cause=%h/%h tval=%h status=%h instret=%d vl=%d start=%d",
                h,age[h],expected_age[h],r.pc,r.cause,cause,r.tval,csr[h].mstatus,csr[h].minstret,vl[h],vstart[h]);
            trapped[h]=1;
          end
        end
        if(saw_vector[h] && interrupts[h]) irq[h]=h==0 ? 12'h080 : 12'h800;
      end
      if(trapped!=0 && trapped!=3) $fatal(1,"CPU17_TRAP_NOT_SIMULTANEOUS");
    end
    if(age[0]==age[1] || saw_vector!=vectors) $fatal(1,"CPU17_TRAP_WITNESS");
    $display("CPU17_CELL V002.events%0d.priv%0d%0d.vector%0d 1",combination,mode0,mode1,vec);
  endtask

  `include "tb/cpu17_switch.svh"
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=17;
    generation=32'(seed);
    if($test$plusargs("SWITCH")) switch_sweep();
    else begin
      int group_id;
      if(!$value$plusargs("GROUP=%d",group_id)) group_id=-1;
      for(int i=0;i<4;i++) if(group_id==-1 || group_id==i) for(int v=0;v<4;v++)
        for(int a=0;a<4;a++) if(a!=2) for(int b=0;b<4;b++) if(b!=2) trap_pair(a,b,i,v);
      if(group_id < -1 || group_id>3) $fatal(1,"CPU17_GROUP");
      $display("CPU17_TRAPS_PASS seed=%0d group=%0d pairs=%0d",seed,group_id,group_id==-1 ? 144 : 36);
    end
    $finish;
  end
endmodule
