`timescale 1ns/1ps
/* verilator lint_off SYNCASYNCNET */
module cpu03_backlog2_cache_tb #(parameter bit RO=0);
  import cpu03_pkg::*;
  logic clk=0,rst=0; always #5 clk=!clk;
  logic qv=0,qr,qw=0,qc=1,rv,rr=0,re;
  logic [31:0] qa=0,qd=0,rd; logic [3:0] qm=0;
  logic mv=0,mr,mi=1,mrv,mrr=0,mre; logic [31:0] mea;
  logic bv,br=0,bw,sv=0,sr,se=0; logic [31:0] ba,bd,sd=0; logic [3:0] bm;
  cache_debug_t dbg;
  cpu03_cache #(.LINES(2),.READ_ONLY(RO)) dut(.clk_i(clk),.rst_ni(rst),
    .req_valid_i(qv),.req_ready_o(qr),.req_addr_i(qa),.req_write_i(qw),.req_wdata_i(qd),.req_wstrb_i(qm),.req_cacheable_i(qc),
    .rsp_valid_o(rv),.rsp_ready_i(rr),.rsp_rdata_o(rd),.rsp_error_o(re),
    .maint_valid_i(mv),.maint_ready_o(mr),.maint_invalidate_i(mi),.maint_rsp_valid_o(mrv),.maint_rsp_ready_i(mrr),.maint_rsp_error_o(mre),.maint_error_addr_o(mea),
    .bus_req_valid_o(bv),.bus_req_ready_i(br),.bus_req_addr_o(ba),.bus_req_write_o(bw),.bus_req_wdata_o(bd),.bus_req_wstrb_o(bm),
    .bus_rsp_valid_i(sv),.bus_rsp_ready_o(sr),.bus_rsp_rdata_i(sd),.bus_rsp_error_i(se),.debug_o(dbg));
  byte unsigned backing[8192],arch[8192];
  int writes=0,reads=0,responses=0,demands=0,cells=0,ticks=0;
  int wa=0,wr=0,ra=0,rdly=0,hold=0;
  bit fault=0,fault_write=0; int fault_addr=0;
  logic [31:0] own_addr; bit own_write,own_cached; logic [31:0] own_data; logic [3:0] own_mask;
  always @(posedge clk) if(rst) ticks<=ticks+1;
  function automatic logic [31:0] word(input int a,input bit architectural=0);
    logic [31:0] v;
    for(int i=0;i<4;i++) v[8*i+:8]=architectural ? arch[a+i] : backing[a+i];
    return v;
  endfunction
  task automatic tick; @(negedge clk); #1; endtask
  task automatic reset(input int duration=1,input bit fresh=1);
    rst=0;qv=0;rr=0;br=0;sv=0;se=0;mv=0;mrr=0;fault=0;
    repeat(duration) tick();
    if(fresh)foreach(backing[i])begin backing[i]=8'(i^(i>>4)^8'ha7);arch[i]=backing[i];end
    else foreach(arch[i])arch[i]=backing[i];
    writes=0;reads=0;responses=0;demands=0;
    rst=1;#1;
    if(!qr || bv || rv || mrv || sr || dut.valid_q!=0 || dut.dirty_q!=0) $fatal(1,"CACHE_RESET");
  endtask
  task automatic issue(input bit write,input int addr,input logic [31:0] data=0,input logic [3:0] mask=0,input bit cached=1);
    if(!qr) $fatal(1,"CACHE_ADMISSION");
    qv=1;qw=write;qa=32'(addr);qd=data;qm=mask;qc=cached;
    own_addr=qa;own_write=write;own_data=data;own_mask=mask;own_cached=cached;
    tick();qv=0;demands++;
  endtask
  task automatic beat;
    logic [68:0] saved;
    logic [31:0] response;
    bit failed;int ad,del;
    saved={bw,bm,ba,bd};
    if(ba>=8192 || ba[1:0]!=0 || (bw && bm==0) || (!bw && (bm!=0 || bd!=0))) $fatal(1,"CACHE_BUS_ADDRESS");
    if(RO && bw) $fatal(1,"CACHE_READ_ONLY_WRITE");
    if(bw && own_cached && bd!==word(int'(ba),1))$fatal(1,"CACHE_VICTIM_DATA addr=%h got=%h expected=%h",ba,bd,word(int'(ba),1));
    ad=bw?wa:ra;del=bw?wr:rdly; failed=fault && ba==32'(fault_addr) && bw==fault_write;
    response=word(int'(ba));
    for(int n=0;n<ad;n++)begin
      if(!bv || {bw,bm,ba,bd}!==saved || qr || rv || sr)$fatal(1,"CACHE_REQUEST_STABLE");tick();
    end
    br=1;tick();br=0;
    if(bv || !sr || qr || rv)$fatal(1,"CACHE_BUS_OWNER");
    if(saved[68])writes++;else reads++;
    repeat(del)begin if(bv || !sr || qr || rv)$fatal(1,"CACHE_BUS_OWNER");tick();end
    sd=response;se=failed;sv=1;
    // Successful external writes become visible exactly at response acceptance.
    if(saved[68] && !failed)for(int b=0;b<4;b++)if(saved[64+b])backing[int'(saved[63:32])+b]=saved[8*b+:8];
    tick();sv=0;se=0;
  endtask
  task automatic complete(input bit expected_error=0,input bit next_pending=0);
    logic [31:0] observed;int guard;
    guard=0;
    while(!rv)begin
      if(qr)$fatal(1,"CACHE_DOUBLE_OWNER");
      if(bv)beat();else tick();
      if(guard++>2000)$fatal(1,"CACHE_TIMEOUT");
    end
    observed=rd;
    if($test$plusargs("CORRUPT_VALUE") && !own_write && !expected_error)observed^=1;
    if(re!=expected_error || (!own_write && !expected_error && observed!==word(int'(own_addr)&~3,1)))
      $fatal(1,"CACHE_VALUE addr=%h got=%h expected=%h error=%d",own_addr,observed,word(int'(own_addr)&~3,1),re);
    if(!expected_error && own_write && !RO)for(int b=0;b<4;b++)if(own_mask[b])arch[(int'(own_addr)&~3)+b]=own_data[8*b+:8];
    repeat(hold)begin tick();if(!rv || rd!==observed || re!=expected_error || qr || bv)$fatal(1,"CACHE_RESPONSE_STABLE");end
    if(next_pending && (!qv || qr))$fatal(1,"CACHE_PENDING_OWNER");
    rr=1;tick();rr=0;responses++;
    if(rv || bv || !qr)$fatal(1,"CACHE_RESPONSE_ONCE");
  endtask
  task automatic access(input bit write,input int addr,input logic [31:0] data=0,input logic [3:0] mask=0,input bit cached=1,input bit fail=0);
    issue(write,addr,data,mask,cached);complete(fail);
  endtask
  task automatic record_cell(input string key);
    $display("CPU03_CACHE_CELL %s hits=1",key);cells++;
  endtask
  task automatic conflicts;
    int r0,w0,a,b;
    for(int idx=0;idx<2;idx++)for(int dirty=0;dirty<(RO?1:2);dirty++)for(int conflict=0;conflict<2;conflict++)begin
      reset();a='h100+16*idx;b=conflict?a+32:a;
      access(0,a);if(dirty)access(1,a,32'hf1a5807f,15);
      r0=reads;w0=writes;access(0,b);
      if(reads-r0!=(conflict?4:0)||writes-w0!=(conflict&&dirty?4:0))$fatal(1,"CACHE_TAG_REPLACEMENT");
      access(0,a);if(dirty&&conflict&&word(a)!==word(a,1))$fatal(1,"CACHE_DIRTY_PERSIST");
      record_cell($sformatf("matrix=conflict ro=%0d index=%0d dirty=%0d conflict=%0d",RO,idx,dirty,conflict));
    end
  endtask
  task automatic delayed_victims;
    int base,sub,r0,w0;
    if(!RO)for(int wd=0;wd<3;wd++)for(int rf=0;rf<3;rf++)for(int subsequent=0;subsequent<2;subsequent++)for(int mask=1;mask<16;mask++)begin
      reset();wa=0;wr=0;ra=0;rdly=0;base='h300;sub=subsequent?base+64:base+32;
      access(1,base,32'hfa810023,4'(mask));
      wa=wd==0?0:(wd==1?1:9);wr=wa;ra=rf==0?0:(rf==1?1:9);rdly=ra;
      issue(0,base+32);qv=1;qa=32'(sub);qw=0;qd=0;qm=0;qc=1;
      complete(0,1);
      own_addr=qa;own_write=0;own_data=0;own_mask=0;own_cached=1;
      tick();qv=0;demands++;r0=reads;w0=writes;complete();
      if(reads-r0!=(subsequent?4:0)||writes!=4||w0!=4||word(base)!==word(base,1))$fatal(1,"CACHE_PENDING_VALUE");
      record_cell($sformatf("matrix=delay write=%0d refill=%0d subsequent=%0d mask=%0d",wd,rf,subsequent,mask));
    end
    wa=0;wr=0;ra=0;rdly=0;
  endtask
  task automatic faults;
    int a,b,r0,w0;
    for(int dirty=0;dirty<(RO?1:2);dirty++)for(int beatno=0;beatno<4;beatno++)for(int latency=0;latency<2;latency++)begin
      reset();wa=latency*3;wr=wa;ra=wa;rdly=wa;a='h500;b=a+32;
      access(0,a);if(dirty)access(1,a+4,32'h87654321,15);
      fault=1;fault_write=0;fault_addr=b+beatno*4;r0=reads;w0=writes;access(0,b,0,0,1,1);
      if(reads-r0!=beatno+1||writes-w0!=(dirty?4:0))$fatal(1,"CACHE_ERROR_STOP");
      fault=0;r0=reads;access(0,b);
      if(reads-r0!=4)$fatal(1,"CACHE_PARTIAL_INSTALL");
      access(0,a+4);if(dirty&&word(a+4)!==word(a+4,1))$fatal(1,"CACHE_ERROR_VICTIM");
      record_cell($sformatf("matrix=error ro=%0d dirty=%0d kind=refill beat=%0d latency=%0d",RO,dirty,beatno,latency));
    end
    if(!RO)for(int beatno=0;beatno<4;beatno++)for(int latency=0;latency<2;latency++)begin
      reset();wa=latency*3;wr=wa;ra=wa;rdly=wa;a='h600;b=a+32;
      access(1,a+12,32'h1234feed,15);fault=1;fault_write=1;fault_addr=a+beatno*4;
      r0=reads;w0=writes;access(0,b,0,0,1,1);
      if(reads!=r0||writes-w0!=beatno+1)$fatal(1,"CACHE_ERROR_STOP");
      fault=0;r0=reads;access(0,a+12);if(reads!=r0)$fatal(1,"CACHE_LOST_DIRTY");
      w0=writes;access(0,b);if(writes-w0!=4||word(a+12)!==word(a+12,1))$fatal(1,"CACHE_DIRTY_RETRY");
      record_cell($sformatf("matrix=error ro=0 dirty=1 kind=writeback beat=%0d latency=%0d",beatno,latency));
    end
    wa=0;wr=0;ra=0;rdly=0;
  endtask
  task automatic reset_phases;
    int a,b,st,r0;
    for(int state=0;state<11;state++)if(!RO || (state!=2 && state!=3))
    for(int beatno=0;beatno<((state>=2&&state<=5)?4:1);beatno++)
    for(int duration=1;duration<=3;duration+=2)for(int reuse=0;reuse<2;reuse++)begin
      reset();a='h700;b=a+32;wa=0;wr=0;ra=0;rdly=0;
      access(0,a);if(!RO)access(1,a+4,32'hf00dabcd,15);
      if(state==9||state==10)begin mv=1;mi=1;tick();mv=0;end
      else if(state!=0)issue(0,b,0,0,state!=6&&state!=7);
      st=0;
      while(int'(dut.state_q)!=state || ((state>=2&&state<=5)&&int'(dbg.beat)!=beatno))begin
        if(rv)begin rr=1;tick();rr=0;end
        else if(mrv)begin mrr=1;tick();mrr=0;end
        else if(bv)begin
          if((state==3||state==5||state==7) && int'(dut.state_q)==state-1 && (state==7 || int'(dbg.beat)==beatno))begin br=1;tick();br=0;end
          else beat();
        end else tick();
        if(st++>300)$fatal(1,"CACHE_RESET_PHASE state=%0d beat=%0d actual=%0d",state,beatno,dut.state_q);
      end
      if((state==3||state==5||state==7)&&!sr)$fatal(1,"CACHE_RESET_CHANNEL");
      reset(duration,0);for(int n=0;n<16;n++)begin backing[a+n]=8'(n+duration+reuse+state);arch[a+n]=backing[a+n];end
      r0=reads;access(0,reuse?a:b);if(reads-r0!=4||writes!=0)$fatal(1,"CACHE_RESET_STALE");
      record_cell($sformatf("matrix=reset ro=%0d state=%0d beat=%0d duration=%0d reuse=%0d",RO,state,beatno,duration,reuse));
    end
  endtask
  task automatic experiment;
    int costs[3],traffic[3],start;
    for(int mode=0;mode<3;mode++)begin
      reset();wa=2;wr=2;ra=2;rdly=2;start=ticks;
      for(int n=0;n<32;n++)access(0,mode==2 ? 'h100+(n%2)*32 : 'h100,0,0,mode!=0);
      costs[mode]=ticks-start;traffic[mode]=reads;
      $display("CPU03_CACHE_EXPERIMENT ro=%0d mode=%0d operations=32 comparisons=32 cycles=%0d reads=%0d",RO,mode,costs[mode],traffic[mode]);
    end
    if(traffic[0]!=32||traffic[1]!=4||traffic[2]!=128||costs[1]>=costs[0]||costs[2]<=costs[0])$fatal(1,"CACHE_CONTROLLED_LIMIT");
    record_cell($sformatf("matrix=experiment ro=%0d",RO));
    wa=0;wr=0;ra=0;rdly=0;
  endtask
  initial begin
    tick();conflicts();delayed_victims();faults();reset_phases();experiment();
    $display("CPU03_CACHE_PASS ro=%0d cells=%0d",RO,cells);$finish;
  end
  initial begin #1000000000;$fatal(1,"CACHE_GLOBAL_TIMEOUT");end
endmodule
