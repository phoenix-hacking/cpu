#!/usr/bin/env python3
"""Emit identical reviewed backend matrix helpers into self-contained stages."""
from pathlib import Path

TEMPLATE = r"""// Finite backend interface matrices. Synthetic execution responses deliberately
// carry distinct opaque values; this is not an ISA/execution-unit test.
module `BACKLOG_MODULE;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  localparam int CPU=`BACKLOG_CPU, ENTRIES=8, REGS=36;
  logic clk,rst_n;
  initial begin clk=0;forever #5 clk=~clk;end
  logic[1:0] dv,dr;
  uop_t di[2];
  logic[FU_COUNT-1:0] ir,rr;
  issue_t iq[FU_COUNT];
  result_t rq[FU_COUNT];
  logic commit_ready,flush,redirect,empty;
  logic[63:0] redirect_pc,x[32],f[32];
  retire_t r0,r1,sr0,sr1;
  allocation_t allocation[2],sa[2];
  backend_debug_t dbg;
  `BACKLOG_BACKEND #(.ENTRIES(ENTRIES)
`ifdef CPU10_B2
    ,.INTEGER_REGS(REGS),.FP_REGS(REGS)
`endif
  ) dut(.clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dv),.dispatch_i(di),
    .dispatch_ready_o(dr),.issue_ready_i(ir),.issue_o(iq),.result_i(rq),
    .result_ready_o(rr),.commit_ready_i(commit_ready),.flush_i(flush),
    .retire0_o(r0),.retire1_o(r1),.redirect_valid_o(redirect),
    .redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocation),.debug_o(dbg));

  `BACKLOG_HOLD_MODULE retention(.clk(clk));

  typedef struct packed {
    bit alive,issued,done,retired;
    uop_t uop;
    logic[63:0] value,next_pc;
    logic[2:0][63:0] operands,sources;
    logic[2:0][7:0] physical_sources;
    logic[7:0] physical,stale;
    int port_id;
  } record_t;
  record_t ledger[longint unsigned];
  longint unsigned active[$];
  logic[63:0] ax[32],af[32];
  int cx[32],cf[32];
  logic[63:0] pc_next=64'h80000000,order_next;
  longint unsigned checks=0,cycles=0,cells=0,allocations=0,issues=0,
    completions=0,retirements=0,redirects=0;
  int rr_model=0;
  string current="startup",which="all",mutation="";
  bit mutation_used=0;
  logic[1:0] seen_ready;
  logic[FU_COUNT-1:0] seen_rr;
  bit seen_redirect;
  issue_t held_previous[FU_COUNT];

  task automatic require(input bit ok,input string id,input string msg);
    checks++;
    if(!ok)$fatal(1,"%s cpu=%0d cell=%s cycle=%0d %s",id,CPU,current,cycles,msg);
  endtask
  function automatic bit writes(input uop_t u);
    return u.destination_valid&&(u.destination_fp||u.destination!=0);
  endfunction
  function automatic logic[63:0] wanted_value(input uop_t u,input logic[2:0][63:0] operands);
    logic[63:0] v;
    v=(u.pc*64'h9e3779b97f4a7c15) ^
      (operands[0]*3+operands[1]*5+operands[2]*7) ^ {32'hc3a55a3c,u.insn};
    v[63]=u.insn[31];
    if(u.kind==OP_ALU&&u.insn[6:0]==7'h13&&u.insn[31:20]==0&&u.source_used[0])return operands[0];
    if(u.kind==OP_FP&&u.insn[31:25]==7'h11&&u.insn[14:12]==0)return {operands[1][63],operands[0][62:0]};
    return v;
  endfunction
  function automatic uop_t op(input op_kind_t kind,input int dest,input bit fp=0,
                              input int source=-1,input int mask=0,input bit source_fp=0);
    uop_t u;
    u='0;u.pc=pc_next;pc_next+=4;u.predicted_pc=u.pc+4;u.length=4;
    u.privilege=PRIV_M;u.kind=kind;u.destination_valid=dest>=0;
    u.destination=5'(dest);u.destination_fp=fp;u.insn=32'h13;u.raw=u.insn;
    for(int s=0;s<3;s++)if((mask&(1<<s))!=0)begin
      u.source_used[s]=1;u.source_fp[s]=source_fp;u.source_reg[s]=5'(source);
    end
    return u;
  endfunction
  function automatic op_kind_t kind_for(input int p);
    case(p)
      FU_MDU:return OP_MDU;
      FU_FP:return OP_FP;
      FU_SERIAL:return OP_SERIAL;
      default:return OP_ALU;
    endcase
  endfunction
  function automatic logic[63:0] youngest(input bit fp,input int regno);
    logic[63:0] token;
    token=0;
    foreach(active[i])if(writes(ledger[active[i]].uop)&&
      ledger[active[i]].uop.destination_fp==fp&&int'(ledger[active[i]].uop.destination)==regno)
      token=active[i];
    return token;
  endfunction
  function automatic int mapped(input bit fp,input int regno);
    int physical;
    physical=fp?cf[regno]:cx[regno];
    foreach(active[i])if(writes(ledger[active[i]].uop)&&
      ledger[active[i]].uop.destination_fp==fp&&int'(ledger[active[i]].uop.destination)==regno)
      physical=int'(ledger[active[i]].physical);
    return physical;
  endfunction
  function automatic bit physical_used(input bit fp,input int physical);
    bit used;
    used=0;
    for(int a=0;a<32;a++)if((fp?cf[a]:cx[a])==physical)used=1;
    foreach(active[i])if(writes(ledger[active[i]].uop)&&
      ledger[active[i]].uop.destination_fp==fp&&int'(ledger[active[i]].physical)==physical)used=1;
    return used;
  endfunction
  task automatic retire_check(input retire_t observed);
    logic[63:0] token,value;
    record_t rec;
    if(observed.valid)begin
      require(active.size()!=0,"B2_RETIRE","retirement has a live oldest instruction");
      token=active[0];rec=ledger[token];value=observed.rd_write?observed.rd_data:observed.fd_data;
      if(mutation=="retire"&&!mutation_used&&writes(rec.uop))begin value^=1;mutation_used=1;end
      require(rec.issued&&rec.done&&!rec.retired,"B2_RETIRE","only completed oldest entry retires once");
      require(observed.pc==rec.uop.pc&&observed.order==order_next,"B2_RETIRE","ordered instruction identity");
      require(!observed.trap&&!observed.mem_valid,"B2_RETIRE","opaque response carries no extra architectural effect");
      require(observed.next_pc==rec.next_pc,"B2_RETIRE","retirement preserves the independently prescribed next PC");
      require(observed.rd_write==(writes(rec.uop)&&!rec.uop.destination_fp)&&
              observed.fp_write==(writes(rec.uop)&&rec.uop.destination_fp),"B2_RETIRE","destination write enables");
      if(writes(rec.uop))begin
        require((observed.rd_write?observed.rd:observed.fd)==rec.uop.destination,"B2_RETIRE","retirement destination identity");
        require(value==rec.value,"B2_RETIRE","retired value matches independent accepted program");
        if(rec.uop.destination_fp)begin af[rec.uop.destination]=rec.value;cf[rec.uop.destination]=int'(rec.physical);end
        else begin ax[rec.uop.destination]=rec.value;cx[rec.uop.destination]=int'(rec.physical);end
      end
      ledger[token].alive=0;ledger[token].retired=1;token=active.pop_front();
      order_next++;retirements++;
    end
  endtask
  task automatic state_check;
    for(int a=0;a<32;a++)require(x[a]==ax[a]&&f[a]==af[a],"B2_ARCH","architectural state changes only at ordered retirement");
    require(int'(dbg.occupancy)==active.size(),"B2_OCCUPANCY","accepted minus retired/killed population");
`ifdef CPU10_B2
    for(int a=0;a<32;a++)begin
      require(int'(dut.integer_map_q[a])==mapped(0,a)&&int'(dut.fp_map_q[a])==mapped(1,a),"B2_PHYSICAL","speculative map follows accepted age order");
      require(int'(dut.integer_commit_q[a])==cx[a]&&int'(dut.fp_commit_q[a])==cf[a],"B2_PHYSICAL","committed map follows retirement");
    end
    for(int p=0;p<REGS;p++)begin
      bit observed_free_x,observed_free_f;
      observed_free_x=dut.integer_free_q[p];observed_free_f=dut.fp_free_q[p];
      if(mutation=="physical"&&!mutation_used&&active.size()!=0)begin
        if(writes(ledger[active[0]].uop)&&int'(ledger[active[0]].physical)==p)begin
          if(ledger[active[0]].uop.destination_fp)observed_free_f=1;else observed_free_x=1;
          mutation_used=1;
        end
      end
      require(observed_free_x==!physical_used(0,p)&&observed_free_f==!physical_used(1,p),"B2_PHYSICAL","free sets are exact complements of committed and live ownership");
    end
    foreach(active[i])for(int s=0;s<3;s++)if(ledger[active[i]].uop.source_used[s])begin
      int p;
      p=int'(ledger[active[i]].physical_sources[s]);
      require(!(ledger[active[i]].uop.source_fp[s]?dut.fp_free_q[p]:dut.integer_free_q[p]),"B2_PHYSICAL","captured source physical value remains owned");
    end
`endif
  endtask
  task automatic perform_step;
    int winner,expect_winner;
    logic[63:0] token,drop,source;
    bit expect_redirect;
    record_t rec;
    issue_t observed;
    #1;sr0=r0;sr1=r1;seen_ready=dr;seen_rr=rr;seen_redirect=redirect;
    for(int lane=0;lane<2;lane++)sa[lane]=allocation[lane];
    if(rst_n)begin
      require(!sr1.valid||sr0.valid,"B2_RETIRE","retirement is an oldest prefix");
      retire_check(sr0);retire_check(sr1);
      winner=-1;expect_winner=-1;expect_redirect=0;
      for(int k=0;k<FU_COUNT;k++)begin
        int p;
        p=(rr_model+k)%FU_COUNT;
        if(expect_winner<0&&rq[p].valid)expect_winner=p;
        if(rr[k])begin require(winner<0,"B2_ARBITRATION","one accepted common result");winner=k;end
      end
      if(flush&&CPU!=8)expect_winner=-1;
      require(winner==expect_winner,"B2_ARBITRATION","round-robin winner follows durable grant history");
      if(winner>=0)begin
        rr_model=(winner+1)%FU_COUNT;token=rq[winner].token;
        if(ledger.exists(token)&&ledger[token].alive)begin
          require(ledger[token].issued&&!ledger[token].done,"B2_COMPLETION","response owns accepted incomplete operation");
          require(rq[winner].value==ledger[token].value,"B2_COMPLETION","response retains independent value");
          ledger[token].done=1;completions++;
          if(ledger[token].uop.kind==OP_CONTROL&&rq[winner].next_pc!=ledger[token].uop.predicted_pc)begin
            expect_redirect=1;redirects++;
            require(redirect_pc==ledger[token].next_pc,"B2_RECOVERY","redirect target equals prescribed branch result");
            while(active.size()!=0&&active[active.size()-1]>token)begin
              drop=active.pop_back();ledger[drop].alive=0;
            end
          end
        end
      end
      if(flush)while(active.size()!=0)begin drop=active.pop_back();ledger[drop].alive=0;end
      require(redirect==expect_redirect,"B2_RECOVERY","branch redirect presence matches accepted result");
      for(int p=0;p<FU_COUNT;p++)begin
        observed=iq[p];
        if(held_previous[p].valid&&ledger.exists(held_previous[p].token)&&ledger[held_previous[p].token].alive)
          require(observed==held_previous[p],"B2_HELD","held unit request preserves identity and operand bits");
        held_previous[p]='0;
        if(observed.valid&&!ir[p])held_previous[p]=observed;
        if(observed.valid&&ir[p])begin
          token=observed.token;
          require(ledger.exists(token)&&ledger[token].alive&&!ledger[token].issued,"B2_ISSUE","unique live issue ownership");
          require(observed.uop==ledger[token].uop,"B2_ISSUE","issued instruction identity");
          if(mutation=="operand"&&!mutation_used&&observed.uop.source_used!=0)begin observed.operand[0]^=1;mutation_used=1;end
          require(observed.operand==ledger[token].operands&&observed.source_token==ledger[token].sources,"B2_OPERAND","issued values and versions match independent youngest-older ledger");
          for(int s=0;s<3;s++)if(ledger[token].sources[s]!=0)
            require(ledger[ledger[token].sources[s]].done,"B2_OPERAND","pending source cannot issue before durable response");
          ledger[token].issued=1;ledger[token].port_id=p;issues++;
        end
      end
      for(int lane=0;lane<2;lane++)begin
        require(sa[lane].valid==(dv[lane]&&dr[lane]),"B2_PREFIX","allocation equals accepted handshake");
        if(sa[lane].valid)begin
          require(lane==0||sa[0].valid,"B2_PREFIX","lane one requires accepted lane zero");
          token=sa[lane].token;require(!ledger.exists(token),"B2_OWNER","allocation token never reused within reset epoch");
          rec='0;rec.alive=1;rec.uop=di[lane];rec.port_id=-1;
          require(sa[lane].uop==di[lane],"B2_PREFIX","allocation preserves offered instruction");
          for(int s=0;s<3;s++)if(rec.uop.source_used[s])begin
            source=youngest(rec.uop.source_fp[s],int'(rec.uop.source_reg[s]));rec.sources[s]=source;
            rec.operands[s]=source!=0?ledger[source].value:(rec.uop.source_fp[s]?af[rec.uop.source_reg[s]]:ax[rec.uop.source_reg[s]]);
            rec.physical_sources[s]=8'(mapped(rec.uop.source_fp[s],int'(rec.uop.source_reg[s])));
          end
          require(sa[lane].source_token==rec.sources,"B2_SOURCE","accepted source tokens follow program age and namespace");
          rec.value=wanted_value(rec.uop,rec.operands);rec.next_pc=rec.uop.pc+4;
`ifdef CPU10_B2
          if(writes(rec.uop))begin
            int p;
            p=-1;
            for(int k=0;k<REGS;k++)if(p<0&&!physical_used(rec.uop.destination_fp,k))p=k;
            rec.physical=8'(p);rec.stale=8'(mapped(rec.uop.destination_fp,int'(rec.uop.destination)));
            require(p>=0&&sa[lane].physical_destination==rec.physical&&sa[lane].stale_destination==rec.stale,"B2_PHYSICAL","atomic lowest-free allocation and preceding map identity");
          end else require(sa[lane].physical_destination==0,"B2_PHYSICAL","zero and no-destination operations allocate no physical location");
`endif
          ledger[token]=rec;active.push_back(token);allocations++;
        end
      end
    end
    @(posedge clk);cycles++;#1;
    if(rst_n)state_check();
    @(negedge clk);
  endtask
  event step_request,step_finished;
  initial begin : backend_step_worker
    forever begin @step_request;perform_step();->step_finished;end
  end
  task automatic step;
    ->step_request;@step_finished;
  endtask
  task automatic reset_core;
    rst_n=0;dv=0;di[0]='0;di[1]='0;ir='1;commit_ready=0;flush=0;
    for(int p=0;p<FU_COUNT;p++)begin rq[p]='0;held_previous[p]='0;end
    ledger.delete();active.delete();order_next=0;rr_model=0;
    for(int a=0;a<32;a++)begin ax[a]=0;af[a]=0;cx[a]=a;cf[a]=a;end
    repeat(2)step();rst_n=1;step();
    require(empty,"B2_RESET","empty reset epoch");
  endtask
  task automatic send_one(input uop_t u,output logic[63:0] token);
    dv=1;di[0]=u;di[1]='0;step();dv=0;
    require(sa[0].valid&&!sa[1].valid,"B2_SEND","single offered instruction accepted");
    token=sa[0].token;
  endtask
  task automatic wait_issue(input logic[63:0] token);
    int n;
    n=0;while(!ledger[token].issued&&n<20)begin step();n++;end
    require(ledger[token].issued,"B2_PROGRESS","available ready operation issues within bounded queue scan");
  endtask
  task automatic offer(input logic[63:0] token,input bit branch=0);
    int p;
    require(ledger[token].issued,"B2_TEST_PROTOCOL","test offers only accepted request responses");
    p=ledger[token].port_id;require(!rq[p].valid,"B2_TEST_PROTOCOL","one held external result per port");
    rq[p]='0;rq[p].valid=1;rq[p].token=token;rq[p].value=ledger[token].value;
    ledger[token].next_pc=ledger[token].uop.pc+(branch?64:4);
    rq[p].next_pc=ledger[token].next_pc;
  endtask
  task automatic complete(input logic[63:0] token,input bit branch=0);
    int p;
    wait_issue(token);p=ledger[token].port_id;offer(token,branch);step();
    require(seen_rr[p],"B2_TEST_PROTOCOL","uncontended external result accepted");rq[p]='0;
  endtask
  task automatic drain;
    int n;
    logic[63:0] token;
    dv=0;ir='1;commit_ready=1;n=0;
    while(active.size()!=0&&n<100)begin
      token=active[0];
      if(!ledger[token].done&&ledger[token].issued)begin
        offer(token);step();rq[ledger[token].port_id]='0;
      end else step();
      n++;
    end
    require(empty&&active.size()==0,"B2_DRAIN","all surviving work retires");commit_ready=0;
  endtask
  task automatic seed_name(input bit fp,input int regno,output logic[63:0] value);
    logic[63:0] token;
    send_one(op(fp?OP_FP:OP_ALU,regno,fp),token);complete(token);drain();
    value=fp?af[regno]:ax[regno];require(value!=0,"B2_SEED","old architectural value differs from reset");
  endtask
  task automatic cell_done(input string id,input string key);
    require(active.size()==0,"B2_CELL","cell ends with all surviving work independently checked");
    $display("CPU%02d_BACKLOG2_CELL id=%s key=%s checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d",CPU,id,key,checks,cycles,allocations,issues,completions,retirements);
    cells++;
  endtask

  // Matrix tasks follow. Every emitted cell passes the ordinary ledger first.

  task automatic timing_matrix;
    uop_t a,b;
    logic[63:0] ta,tb,old_value;
    bit fp;
    int wait_length;
    for(int cls=0;cls<7;cls++)for(int port=0;port<3;port++)
      for(int state=0;state<7;state++)for(int wait_bin=0;wait_bin<(state<2?3:1);wait_bin++)begin
        fp=cls==4||cls==5;wait_length=wait_bin==2?8:wait_bin;
        current=$sformatf("timing/class=%0d/source=%0d/state=%0d/wait=%0d",cls,port,state,wait_length);
        reset_core();seed_name(fp,5,old_value);
        a=op(cls==0?OP_ALU:(cls==1?OP_MDU:((cls==2||cls==4)?OP_FP:(cls==6?OP_CONTROL:OP_SERIAL))),5,fp);
        b=op(fp?OP_FP:OP_ALU,9,fp,5,1<<port,fp);ta=0;tb=0;
        if(state!=6)begin
          if(state==0)ir=0;
          send_one(a,ta);
          if(state>0)wait_issue(ta);
          if(state==3||state==4||state==5)complete(ta);
          if(state==5)drain();
        end
        if(state==2)offer(ta);
        if(state==4)commit_ready=1;
        send_one(b,tb);
        if(state==2)begin require(seen_rr[ledger[ta].port_id],"B2_TIMING","consumer dispatched on producer broadcast");rq[ledger[ta].port_id]='0;end
        if(state==4)begin require(sr0.valid&&sr0.pc==a.pc,"B2_TIMING","consumer dispatched on producer retirement");commit_ready=0;end
        require(ledger[tb].sources[port]==((state>=4)?64'd0:ta),"B2_TIMING","value/tag source agrees with timing phase");
        if(state<2)begin
          require(!ledger[tb].issued,"B2_TIMING","pending source blocks issue");
          repeat(wait_length)begin step();require(!ledger[tb].issued,"B2_TIMING","uncompleted producer continues to block source");end
          ir='1;complete(ta);
        end
        ir='1;wait_issue(tb);
        require(ledger[tb].operands[port]==(state==6?old_value:ledger[ta].value),"B2_TIMING","consumer uses prescribed producer or committed value");
        if(state!=6)require(ledger[ta].value!=old_value,"B2_TIMING","old architectural bits differ from pending producer");
        complete(tb);drain();
        cell_done(CPU==8?"CPU08-V002":"CPU09-V002",$sformatf("class=%0d:source=%0d:state=%0d:wait=%0d",cls,port,state,wait_length));
      end
  endtask

  task automatic completion_matrix;
    uop_t a,b;
    logic[63:0] ta,tb;
    int delay_cycles;
    for(int oldp=0;oldp<FU_COUNT;oldp++)for(int youngp=0;youngp<FU_COUNT;youngp++)
      for(int reverse=0;reverse<2;reverse++)if(!(reverse!=0&&youngp==FU_SERIAL))
      for(int delay_bin=0;delay_bin<3;delay_bin++)begin
        delay_cycles=delay_bin==2?8:delay_bin;
        current=$sformatf("completion/old=%0d/young=%0d/reverse=%0d/wait=%0d",oldp,youngp,reverse,delay_cycles);
        reset_core();ir=5'(1<<oldp);a=op(kind_for(oldp),1,oldp==FU_FP);send_one(a,ta);wait_issue(ta);
        require(ledger[ta].port_id==oldp,"B2_UNIT","requested older unit exercised");
        ir=5'(1<<youngp);b=op(kind_for(youngp),2,youngp==FU_FP);send_one(b,tb);
        if(youngp!=FU_SERIAL)begin wait_issue(tb);require(ledger[tb].port_id==youngp,"B2_UNIT","requested younger unit exercised");end
        commit_ready=1;
        if(reverse!=0)begin
          complete(tb);
          require(!ledger[ta].done&&ledger[tb].done&&!ledger[tb].retired,"B2_COMPLETION_ORDER","completed younger entry waits behind old hole");
          repeat(delay_cycles)begin step();require(!ledger[tb].retired,"B2_COMPLETION_ORDER","head hole blocks all younger architectural effects");end
          complete(ta);
        end else begin
          repeat(delay_cycles)step();complete(ta);ir='1;
          if(youngp==FU_SERIAL)begin
            while(!ledger[ta].retired)step();
            wait_issue(tb);
          end
          complete(tb);
        end
        ir='1;drain();
        require(ledger[ta].retired&&ledger[tb].retired,"B2_COMPLETION_ORDER","both results retire in allocation order");
        cell_done("CPU08-V001",$sformatf("old=%0d:young=%0d:reverse=%0d:wait=%0d",oldp,youngp,reverse,delay_cycles));
      end
  endtask

  task automatic war_matrix;
    uop_t producer,reader,writer,gate;
    logic[63:0] tp,tr,tw,tg,old_value,want;
    for(int fp=0;fp<2;fp++)for(int pending=0;pending<2;pending++)
      for(int mask=0;mask<8;mask++)for(int completion_order=0;completion_order<2;completion_order++)begin
        current=$sformatf("war/ns=%0d/pending=%0d/mask=%0d/order=%0d",fp,pending,mask,completion_order);
        reset_core();seed_name(1'(fp),5,old_value);tp=0;
        if(pending!=0)begin producer=op(fp!=0?OP_FP:OP_MDU,5,1'(fp));send_one(producer,tp);end
        gate=op(OP_MDU,7);send_one(gate,tg);
        reader=op(fp!=0?OP_FP:OP_ALU,8,1'(fp),5,mask,1'(fp));
        // A source not in the alias mask waits on the independent gate. With
        // all three aliased, hold the request itself after operand capture.
        for(int s=0;s<3;s++)if((mask&(1<<s))==0)begin reader.source_used[s]=1;reader.source_reg[s]=7;reader.source_fp[s]=0;end
        ir=0;send_one(reader,tr);writer=op(fp!=0?OP_FP:OP_ALU,5,1'(fp));
        if(pending!=0)begin
          dv=1;di[0]=writer;step();dv=0;
          require(!sa[0].valid,"B2_WAR","uncaptured same-name producer enforces baseline WAW stall");
          ir='1;complete(tp);commit_ready=1;step();commit_ready=0;
          require(ledger[tp].retired,"B2_WAR","old writer retires before same-name replacement is permitted");
        end
        ir='1;send_one(writer,tw);wait_issue(tw);
        want=pending!=0?ledger[tp].value:old_value;
        for(int s=0;s<3;s++)if((mask&(1<<s))!=0)require(ledger[tr].operands[s]==want,"B2_WAR","older reader selected predecessor before overwrite");
        if(completion_order==0)begin complete(tw);complete(tg);end
        else begin complete(tg);wait_issue(tr);complete(tw);end
        wait_issue(tr);complete(tr);drain();
        cell_done("CPU08-V004",$sformatf("ns=%0d:pending=%0d:mask=%0d:order=%0d",fp,pending,mask,completion_order));
      end
  endtask

  task automatic versions_cell(input int depth,input int consumer_age,input int permutation,input int source_port,input int commit_mode);
    uop_t u;
    logic[63:0] writers[4],reader,after_reader,old_value;
    int digits[4],work,chosen,remaining[$];
    int dest;
    dest=CPU==10?1:5;current=$sformatf("versions/depth=%0d/age=%0d/perm=%0d/source=%0d/commit=%0d",depth,consumer_age,permutation,source_port,commit_mode);
    reset_core();seed_name(0,dest,old_value);reader=0;after_reader=0;
    for(int i=0;i<=depth;i++)begin
      if(i==consumer_age)begin u=op(OP_ALU,-1,0,dest,1<<source_port);send_one(u,reader);end
      if(i<depth)begin u=op(OP_ALU,dest);send_one(u,writers[i]);end
    end
    u=op(OP_ALU,-1,0,dest,1<<source_port);send_one(u,after_reader);
    require(ledger[reader].sources[source_port]==(consumer_age==0?64'd0:writers[consumer_age-1]),"B2_VERSION","intervening consumer owns youngest older writer");
    require(ledger[after_reader].sources[source_port]==writers[depth-1],"B2_VERSION","after consumer owns final writer");
    for(int i=0;i<depth;i++)begin wait_issue(writers[i]);remaining.push_back(i);end
    commit_ready=commit_mode!=0;
    if(commit_mode!=0&&consumer_age==0)complete(reader);
    work=permutation;
    for(int i=0;i<depth;i++)begin digits[i]=work%(depth-i);work/=(depth-i);end
    for(int i=0;i<depth;i++)begin
      chosen=remaining[digits[i]];remaining.delete(digits[i]);complete(writers[chosen]);
      if(commit_mode!=0&&!ledger[reader].done&&
         (consumer_age==0||ledger[writers[consumer_age-1]].done))complete(reader);
    end
    wait_issue(reader);wait_issue(after_reader);
    if(!ledger[reader].done)complete(reader);complete(after_reader);drain();
    require(ax[dest]==ledger[writers[depth-1]].value,"B2_VERSION","completion permutation cannot replace youngest final value");
    cell_done(CPU==9?"CPU09-V001":"CPU10-V001",$sformatf("depth=%0d:age=%0d:perm=%0d:source=%0d:commit=%0d",depth,consumer_age,permutation,source_port,commit_mode));
  endtask
  task automatic versions_matrix;
    int permutations;
    permutations=1;
    for(int depth=1;depth<=4;depth++)begin
      permutations*=depth;
      for(int age=0;age<=depth;age++)for(int permutation=0;permutation<permutations;permutation++)
        for(int s=0;s<3;s++)for(int commit_mode=0;commit_mode<2;commit_mode++)versions_cell(depth,age,permutation,s,commit_mode);
    end
  endtask

  task automatic broadcast_cell(input int mask,input int start,input int signs,input int cut,input int target,input int timing);
    logic[63:0] tokens[FU_COUNT],consumer;
    uop_t u;
    int remaining,grants,winner,waits[FU_COUNT],first_grant;
    bit did_flush;
    current=$sformatf("broadcast/mask=%0d/start=%0d/signs=%0d/cut=%0d/target=%0d/timing=%0d",mask,start,signs,cut,target,timing);
    reset_core();consumer=0;did_flush=0;
    // A drained stale response rotates the arbiter without inventing a live
    // instruction. Generation safety is not claimed by this test.
    if(start!=0)begin
      rq[start-1]='0;rq[start-1].valid=1;rq[start-1].token=64'hffff0000;
      step();rq[start-1]='0;
    end
    for(int visit=0;visit<FU_COUNT;visit++)begin
      int p;
      p=visit==0?FU_SERIAL:visit-1;tokens[p]=0;waits[p]=0;
      if((mask&(1<<p))!=0)begin
        ir=5'(1<<p);u=op(kind_for(p),p+1,p==FU_FP);u.insn[31]=1'((signs>>p)&1);
        send_one(u,tokens[p]);wait_issue(tokens[p]);
        require(ledger[tokens[p]].port_id==p,"B2_UNIT","every selected producer uses declared port");
        require(ledger[tokens[p]].value[63]==u.insn[31],"B2_SIGN","result sign equals enumerated sign pattern");
      end
    end
    ir='1;
    if(target>=0&&timing==0)begin
      u=op(OP_ALU,-1,0,target+1,7,target==FU_FP);send_one(u,consumer);
      require(!ledger[consumer].issued,"B2_BYPASS","busy-table reader waits before producer acceptance");
    end
    if(CPU==9&&cut>=0&&(mask&16)!=0)commit_ready=1;
    for(int p=0;p<FU_COUNT;p++)if((mask&(1<<p))!=0)offer(tokens[p]);
    remaining=mask;grants=0;first_grant=-1;
    while(remaining!=0)begin
      winner=-1;
      for(int k=0;k<FU_COUNT;k++)if(winner<0&&((remaining&(1<<((rr_model+k)%FU_COUNT)))!=0))winner=(rr_model+k)%FU_COUNT;
      if(cut==grants&&!did_flush)begin
        if(CPU==9&&(mask&16)!=0)require(ledger[tokens[FU_SERIAL]].retired,"B2_SERIAL_BOUNDARY","full flush waits for accepted serial head retirement");
        flush=1;step();flush=0;did_flush=1;
        require(active.size()==0,"B2_SQUASH","full recovery removes all waiting producer owners");
      end
      if(target>=0&&timing==1&&winner==target)begin
        u=op(OP_ALU,-1,0,target+1,7,target==FU_FP);dv=1;di[0]=u;
      end
      step();
      require(seen_rr==5'(1<<winner),"B2_ARBITRATION","expected current contender wins exactly once");
      if(first_grant<0)first_grant=winner;
      if(target>=0&&timing==1&&winner==target)begin
        require(sa[0].valid,"B2_BYPASS","consumer accepted on producer writeback edge");consumer=sa[0].token;dv=0;
      end
      rq[winner]='0;remaining&=~(1<<winner);grants++;
      require(waits[winner]<FU_COUNT,"B2_FAIRNESS","continuously pending response wins within one arbiter revolution");
      for(int p=0;p<FU_COUNT;p++)if((remaining&(1<<p))!=0)begin
        waits[p]++;
        require(rq[p].valid&&rq[p].token==tokens[p]&&rq[p].value==ledger[tokens[p]].value,"B2_RESULT_HOLD","loser remains presented with unchanged identity and value");
      end
    end
    if(cut==grants&&!did_flush)begin
      if(CPU==9&&(mask&16)!=0)begin
        if(!ledger[tokens[FU_SERIAL]].retired)step();
        require(ledger[tokens[FU_SERIAL]].retired,"B2_SERIAL_BOUNDARY","final cut preserves completed serial architectural obligation");
      end
      flush=1;step();flush=0;did_flush=1;
    end
    if(target>=0&&timing==2)begin u=op(OP_ALU,-1,0,target+1,7,target==FU_FP);send_one(u,consumer);end
    if(target>=0)begin wait_issue(consumer);complete(consumer);end
    drain();
    if(CPU==8)cell_done("CPU08-V007",$sformatf("mask=%0d:start=%0d:signs=%0d",mask,start,signs));
    if(CPU==9)cell_done("CPU09-V005",$sformatf("mask=%0d:start=%0d:cut=%0d",mask,start,cut));
    if(CPU==10)cell_done("CPU10-V004",$sformatf("mask=%0d:start=%0d:target=%0d:timing=%0d",mask,start,target,timing));
  endtask
  function automatic bit legal_serial_cut(input int mask,input int start,input int cut);
    int rank;
    if((mask&16)==0||cut<0)return 1;
    rank=0;
    for(int k=0;k<FU_COUNT;k++)begin
      int p;
      p=(start+k)%FU_COUNT;
      if((mask&(1<<p))!=0)begin
        if(p==FU_SERIAL)break;
        rank++;
      end
    end
    // A grant sets done; retirement can occur only on a later edge. With
    // pending competitors that edge also accepts one more result. After the
    // final grant an explicit empty-response edge can retire the serial head.
    return cut==$countones(5'(mask))||cut>=rank+2;
  endfunction
  task automatic broadcast_matrix;
    for(int mask=1;mask<32;mask++)for(int start=0;start<FU_COUNT;start++)begin
      if(CPU==8)for(int signs=0;signs<32;signs++)if((signs&~mask)==0)broadcast_cell(mask,start,signs,-1,-1,0);
      if(CPU==9)for(int cut=-1;cut<=$countones(5'(mask));cut++)if(legal_serial_cut(mask,start,cut))broadcast_cell(mask,start,0,cut,-1,0);
      if(CPU==10)for(int target=0;target<FU_COUNT;target++)if((mask&(1<<target))!=0)
        for(int timing=0;timing<3;timing++)broadcast_cell(mask,start,0,-1,target,timing);
    end
  endtask

  task automatic fanout_matrix;
    logic[63:0] old,producer,readers[7],old_value;
    int old_slot,new_slot;
    for(int fanout=1;fanout<=7;fanout++)for(int mask=1;mask<8;mask++)for(int reuse=0;reuse<2;reuse++)begin
      current=$sformatf("fanout/count=%0d/mask=%0d/reuse=%0d",fanout,mask,reuse);
      reset_core();seed_name(0,5,old_value);old=0;old_slot=-1;new_slot=-1;
      if(reuse!=0)begin
        flush=1;step();flush=0;
        send_one(op(OP_MDU,5),old);wait_issue(old);
`ifdef CPU09_B2
        for(int i=0;i<ENTRIES;i++)if(dut.rob_q[i].valid&&dut.rob_q[i].token==old)old_slot=i;
`endif
        flush=1;step();flush=0;
      end
      send_one(op(OP_MDU,5),producer);wait_issue(producer);
`ifdef CPU09_B2
      for(int i=0;i<ENTRIES;i++)if(dut.rob_q[i].valid&&dut.rob_q[i].token==producer)new_slot=i;
`endif
      for(int i=0;i<fanout;i++)send_one(op(OP_ALU,-1,0,5,mask),readers[i]);
      if(reuse!=0)begin
        require(old!=producer&&old_slot>=0&&new_slot==old_slot,"B2_GENERATION","equal physical ROB index has different accepted producer lifetime");
        offer(old);step();rq[ledger[old].port_id]='0;
        require(!ledger[producer].done,"B2_GENERATION","old lifetime cannot complete current producer");
        for(int i=0;i<fanout;i++)require(!ledger[readers[i]].issued,"B2_GENERATION","old response wakes no current-lifetime station operand");
      end
      complete(producer);
      for(int i=0;i<fanout;i++)begin
        wait_issue(readers[i]);
        for(int s=0;s<3;s++)if((mask&(1<<s))!=0)
          require(ledger[readers[i]].sources[s]==producer&&ledger[readers[i]].operands[s]==ledger[producer].value,"B2_FANOUT","every aliased source at every station age receives matching producer");
        complete(readers[i]);
      end
      drain();cell_done("CPU09-V004",$sformatf("fanout=%0d:mask=%0d:reuse=%0d",fanout,mask,reuse));
    end
  endtask

  task automatic bundle_matrix;
    uop_t a,b,u;
    logic[63:0] token,old_value;
    int first_dest,second_dest,expected_prefix,available;
    for(int fp=0;fp<2;fp++)for(int first_zero=0;first_zero<2;first_zero++)
      for(int second_name=0;second_name<3;second_name++)for(int reads=0;reads<4;reads++)
      for(int resource=0;resource<4;resource++)for(int offered=1;offered<=2;offered++)begin
        first_dest=first_zero!=0?0:5;second_dest=second_name==0?0:(second_name==1?5:6);
        available=resource==3?ENTRIES:resource;
        current=$sformatf("bundle/ns=%0d/d0=%0d/d1=%0d/reads=%0d/space=%0d/offered=%0d",fp,first_dest,second_dest,reads,available,offered);
        reset_core();seed_name(1'(fp),5,old_value);seed_name(1'(fp),6,old_value);
        for(int i=0;i<ENTRIES-available;i++)begin u=op(OP_MDU,-1);send_one(u,token);end
        a=op(fp!=0?OP_FP:OP_ALU,first_dest,1'(fp),second_dest,(reads&2)!=0?7:0,1'(fp));
        b=op(fp!=0?OP_FP:OP_ALU,second_dest,1'(fp),first_dest,(reads&1)!=0?7:0,1'(fp));
        dv=offered==2?3:1;di[0]=a;di[1]=b;step();dv=0;
        expected_prefix=available<offered?available:offered;
        require(int'(sa[0].valid)+int'(sa[1].valid)==expected_prefix,"B2_PREFIX","resource shortage accepts exactly available oldest prefix");
        if(expected_prefix==2&&(reads&1)!=0&&writes(a)&&a.destination==b.source_reg[0])
          require(sa[1].source_token=={3{sa[0].token}},"B2_PREFIX","lane one reads newly renamed lane zero producer");
        drain();
        cell_done(CPU==9?"CPU09-V007":"CPU10-V002",$sformatf("ns=%0d:d0=%0d:d1=%0d:reads=%0d:space=%0d:offered=%0d",fp,first_dest,second_dest,reads,available,offered));
      end
  endtask

  task automatic resource_matrix;
`ifdef CPU10_B2
    logic[63:0] owners[4],token;
    uop_t a,b;
    int used,accepted,expected,free_before,finishing_port;
    for(int fp=0;fp<2;fp++)for(int free_bin=0;free_bin<4;free_bin++)
      for(int retiring=0;retiring<=2;retiring++)for(int finishing=0;finishing<2;finishing++)
      for(int offered=1;offered<=2;offered++)begin
        free_before=free_bin==3?4:free_bin;used=4-free_before;
        if(retiring<=used&&(finishing==0||used>retiring))begin
          current=$sformatf("resource/ns=%0d/free=%0d/retire=%0d/finish=%0d/offered=%0d",fp,free_before,retiring,finishing,offered);
          reset_core();
          for(int i=0;i<used;i++)send_one(op(fp!=0?OP_FP:OP_ALU,20+i,1'(fp)),owners[i]);
          for(int i=0;i<used;i++)wait_issue(owners[i]);
          for(int i=0;i<retiring;i++)complete(owners[i]);
          require((fp!=0?int'(dbg.free_fp):int'(dbg.free_integer))==free_before,"B2_RESOURCE","requested exact free-count boundary reached with ROB capacity remaining");
          require(int'(dbg.occupancy)<=4,"B2_RESOURCE","free-list pressure is independent of queue exhaustion");
          finishing_port=-1;
          if(finishing!=0)begin finishing_port=ledger[owners[retiring]].port_id;offer(owners[retiring]);end
          a=op(fp!=0?OP_FP:OP_ALU,5,1'(fp));b=op(fp!=0?OP_FP:OP_ALU,6,1'(fp));
          commit_ready=retiring!=0;dv=offered==2?3:1;di[0]=a;di[1]=b;step();dv=0;commit_ready=0;
          if(finishing!=0)rq[finishing_port]='0;
          accepted=int'(sa[0].valid)+int'(sa[1].valid);expected=free_before+retiring;
          if(expected>offered)expected=offered;
          require(accepted==expected,"B2_RESOURCE","same-edge committed reclamation supplies atomic allocation prefix");
          require(int'(sr0.valid)+int'(sr1.valid)==retiring,"B2_RESOURCE","requested concurrent retirement count observed");
          require((fp!=0?int'(dbg.free_fp):int'(dbg.free_integer))==free_before+retiring-accepted,"B2_RESOURCE","free count conserved across simultaneous events");
          drain();
          require(dbg.free_integer==4&&dbg.free_fp==4,"B2_RESOURCE","all speculative allocations reclaimed after drain");
          cell_done("CPU10-V003",$sformatf("ns=%0d:free=%0d:retire=%0d:finish=%0d:offered=%0d",fp,free_before,retiring,finishing,offered));
        end
      end
`endif
  endtask

  task automatic copy_matrix;
`ifdef CPU10_B2
    logic[63:0] copies[3],overwriters[3],branch,source_value;
    int permutations,work,chosen,choice_index,remaining[$];
    uop_t u;
    permutations=1;
    for(int fanout=1;fanout<=3;fanout++)begin
      permutations*=fanout;
      for(int fp=0;fp<2;fp++)for(int permutation=0;permutation<permutations;permutation++)for(int recovery=0;recovery<2;recovery++)begin
        current=$sformatf("copy/ns=%0d/fanout=%0d/overwrite=%0d/recovery=%0d",fp,fanout,permutation,recovery);
        reset_core();seed_name(1'(fp),5,source_value);
        for(int i=0;i<fanout;i++)begin
          u=op(fp!=0?OP_FP:OP_ALU,8+i,1'(fp),5,fp!=0?3:1,1'(fp));
          u.insn=fp!=0?((32'h11<<25)|(32'd5<<20)|(32'd5<<15)|(32'(8+i)<<7)|32'h53):((32'd5<<15)|(32'(8+i)<<7)|32'h13);
          u.raw=u.insn;send_one(u,copies[i]);
          require(ledger[copies[i]].physical!=8'(mapped(1'(fp),5)),"B2_COPY","baseline copies allocate distinct storage from source");
          for(int j=0;j<i;j++)require(ledger[copies[i]].physical!=ledger[copies[j]].physical,"B2_COPY","copy fanout has distinct physical ownership");
          complete(copies[i]);
        end
        drain();
        for(int i=0;i<fanout;i++)require((fp!=0?af[8+i]:ax[8+i])==source_value,"B2_COPY","ordinary copied bits reach architectural names");
        send_one(op(OP_CONTROL,-1),branch);wait_issue(branch);remaining.delete();
        for(int i=0;i<fanout;i++)remaining.push_back(i);
        work=permutation;
        for(int i=0;i<fanout;i++)begin
          choice_index=work%(fanout-i);work/=(fanout-i);
          chosen=remaining[choice_index];remaining.delete(choice_index);
          send_one(op(fp!=0?OP_FP:OP_ALU,8+chosen,1'(fp)),overwriters[i]);complete(overwriters[i]);
        end
        complete(branch,1'(recovery));drain();
        for(int i=0;i<fanout;i++)begin
          if(recovery!=0)require((fp!=0?af[8+i]:ax[8+i])==source_value,"B2_COPY","rollback preserves committed copy values and ownership");
        end
        cell_done("CPU10-V011",$sformatf("ns=%0d:fanout=%0d:overwrite=%0d:recovery=%0d",fp,fanout,permutation,recovery));
      end
    end
`endif
  endtask

  task automatic lifetime_matrix;
`ifdef CPU10_B2
    logic[63:0] gate,branch,reader,writer,source_value;
    uop_t u;
    int delay_cycles,old_physical;
    for(int fp=0;fp<2;fp++)for(int kind=0;kind<4;kind++)for(int noncurrent=0;noncurrent<2;noncurrent++)
      for(int delay_bin=0;delay_bin<3;delay_bin++)for(int squash=0;squash<2;squash++)begin
        delay_cycles=delay_bin==2?8:delay_bin;
        current=$sformatf("lifetime/ns=%0d/consumer=%0d/noncurrent=%0d/delay=%0d/squash=%0d",fp,kind,noncurrent,delay_cycles,squash);
        reset_core();seed_name(1'(fp),5,source_value);old_physical=mapped(1'(fp),5);
        send_one(op(OP_MDU,1),gate);wait_issue(gate);
        send_one(op(OP_CONTROL,-1),branch);wait_issue(branch);
        ir=0;u=op(kind==0?OP_ALU:(kind==1?OP_MDU:(kind==2?OP_FP:OP_SERIAL)),-1,0,5,7,1'(fp));
        if(kind==3)begin
          // Actual SD/FSD metadata: x0 supplies the address, and the old
          // integer/FP physical value is specifically the store-data operand.
          u.insn=fp!=0?32'h00503027:32'h00503023;u.raw=u.insn;
          u.source_used=3'b011;u.source_reg[0]=0;u.source_fp[0]=0;
          u.source_reg[1]=5;u.source_fp[1]=1'(fp);u.source_reg[2]=0;u.source_fp[2]=0;
        end
        send_one(u,reader);step();
        ir=5'b00010;send_one(op(fp!=0?OP_FP:OP_ALU,noncurrent!=0?5:6,1'(fp)),writer);ir='1;wait_issue(writer);complete(writer);
        require(mapped(1'(fp),5)==(noncurrent!=0?int'(ledger[writer].physical):old_physical),"B2_LIFETIME","current/noncurrent source classification observed");
        repeat(delay_cycles)begin
          step();require(!(fp!=0?dut.fp_free_q[old_physical]:dut.integer_free_q[old_physical]),"B2_LIFETIME","old location remains live throughout delayed consumer");
          require((fp!=0?dut.fp_data_q[old_physical]:dut.integer_data_q[old_physical])==source_value,"B2_LIFETIME","old physical value bits remain recoverable");
        end
        ir='1;
        if(squash!=0)begin complete(branch,1);require(!ledger[reader].alive,"B2_LIFETIME","redirect kills delayed consumer");end
        else complete(branch);
        complete(gate);drain();
        cell_done("CPU10-V010",$sformatf("ns=%0d:consumer=%0d:noncurrent=%0d:delay=%0d:squash=%0d",fp,kind,noncurrent,delay_cycles,squash));
      end
`endif
  endtask

  task automatic squash_matrix;
    uop_t u;
    logic[63:0] older,branch,killed,replacement;
    int branch_port,contender_port;
    for(int oldp=0;oldp<FU_COUNT;oldp++)for(int killedp=0;killedp<FU_COUNT;killedp++)
      for(int state=0;state<4;state++)if(killedp!=FU_SERIAL||state==0)
      for(int allocate=0;allocate<2;allocate++)for(int contender=0;contender<3;contender++)begin
        current=$sformatf("squash/old=%0d/killed=%0d/state=%0d/allocate=%0d/contender=%0d",oldp,killedp,state,allocate,contender);
        reset_core();ir=5'(1<<oldp);send_one(op(kind_for(oldp),1,oldp==FU_FP),older);wait_issue(older);
        ir='1;send_one(op(OP_CONTROL,-1),branch);wait_issue(branch);branch_port=ledger[branch].port_id;require(branch_port==0,"B2_SETUP","branch uses the controlled ALU0 port");
        u=op(kind_for(killedp),5,killedp==FU_FP,1,state==0?7:0,oldp==FU_FP);
        ir=5'(1<<killedp);send_one(u,killed);
        if(state==1)begin ir=0;step();require(iq[killedp].valid&&!ir[killedp],"B2_SQUASH","killed unit holds an unaccepted request");end
        if(state>=2)begin wait_issue(killed);require(ledger[killed].port_id==killedp,"B2_SQUASH","killed request launched on declared unit");end
        if(state==3)complete(killed);
        // An offer on the same physical result port as the branch cannot
        // coexist. Pending/not-launched or already-completed owners cannot
        // produce a second live result either; these combinations are excluded.
        contender_port=contender==1?ledger[older].port_id:(contender==2?ledger[killed].port_id:-1);
        if((contender==0)||(contender==1&&contender_port!=branch_port)||
           (contender==2&&state==2&&contender_port!=branch_port))begin
          rq[(branch_port+FU_COUNT-1)%FU_COUNT]='0;
          rq[(branch_port+FU_COUNT-1)%FU_COUNT].valid=1;
          rq[(branch_port+FU_COUNT-1)%FU_COUNT].token=64'hffff0000;
          step();rq[(branch_port+FU_COUNT-1)%FU_COUNT]='0;
          offer(branch,1);
          if(contender==1)offer(older);
          if(contender==2)offer(killed);
          if(allocate!=0)begin dv=1;di[0]=op(OP_ALU,10);end
          step();dv=0;rq[branch_port]='0;
          require(seen_redirect&&!ledger[killed].alive&&ledger[older].alive,"B2_SQUASH","branch removes younger owner and preserves unresolved older owner atomically");
          require(!sa[0].valid&&!sa[1].valid,"B2_SQUASH","redirect rejects coincident dispatch");
          if(contender!=0)begin step();require(seen_rr[contender_port],"B2_SQUASH","waiting response drains after redirect");rq[contender_port]='0;end
          ir='1;if(!ledger[older].done)complete(older);drain();
          require(!ledger[killed].retired&&(killedp==FU_FP?af[5]:ax[5])==0,"B2_SQUASH","killed completed value has no architectural effect");
          send_one(op(kind_for(killedp),5,killedp==FU_FP),replacement);complete(replacement);drain();
          require(ledger[replacement].retired,"B2_SQUASH","same architectural name and unit are reusable after cleanup");
          cell_done("CPU08-V008",$sformatf("old=%0d:killed=%0d:state=%0d:allocate=%0d:contender=%0d:branch_port=%0d",oldp,killedp,state,allocate,contender,branch_port));
        end
      end
  endtask

  initial begin
    rst_n=0;dv=0;ir=0;commit_ready=0;flush=0;di[0]='0;di[1]='0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    void'($value$plusargs("CASE=%s",which));void'($value$plusargs("MUTATE=%s",mutation));
    @(negedge clk);
    if(mutation!="unit_hold")begin
    if((which=="all"||which=="timing")&&CPU!=10)timing_matrix();
    if((which=="all"||which=="completion")&&CPU==8)completion_matrix();
    if((which=="all"||which=="war")&&CPU==8)war_matrix();
    if((which=="all"||which=="squash")&&CPU==8)squash_matrix();
    if((which=="all"||which=="versions")&&CPU!=8)versions_matrix();
    if(which=="all"||which=="broadcast")broadcast_matrix();
    if((which=="all"||which=="fanout")&&CPU==9)fanout_matrix();
    if((which=="all"||which=="bundle")&&CPU!=8)bundle_matrix();
    if((which=="all"||which=="resource")&&CPU==10)resource_matrix();
    if((which=="all"||which=="copy")&&CPU==10)copy_matrix();
    if((which=="all"||which=="lifetime")&&CPU==10)lifetime_matrix();
    end
    if(which=="all")retention.run();
    require(cells!=0,"B2_CAMPAIGN","selected matrix executed at least one cell");
    require(mutation=="","B2_NEGATIVE","requested observation mutation must be detected");
    $display("CPU%02d_BACKLOG2_PASS cells=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d redirects=%0d entries=%0d registers=%0d",CPU,cells,checks,cycles,allocations,issues,completions,retirements,redirects,ENTRIES,CPU==10?REGS:0);$finish;
  end
  initial begin #100000000;$fatal(1,"B2_TIMEOUT");end

endmodule

// Actual production frontend execution outputs, including the serialized load
// responder, supplement the synthetic backend ownership matrices above.
module `BACKLOG_HOLD_MODULE(input logic clk);
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  localparam int CPU=`BACKLOG_CPU;
  logic rst_n=0,req_valid,req_ready,rsp_valid,rsp_ready,reservation_clear,halted;
  mem_req_t request;
  mem_rsp_t response;
  logic[1:0] dispatch_valid;
  uop_t dispatch[2];
  issue_t issued[FU_COUNT];
  logic[FU_COUNT-1:0] issue_ready,result_ready;
  result_t results[FU_COUNT],saved[FU_COUNT];
  retire_t r0,r1;
  allocation_t allocations[2];
  csr_state_t csr;
  cpu07_pkg::predictor_debug_t predictor;
  logic[63:0] fetches,pairs,discards,services,contexts,memory_value;
  bit pending=0,mutated=0;
  logic[63:0] token_next=1;
  longint unsigned checks=0,cycles=0,cells=0;
  string mutation,current;
  cpu08_frontend dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'd0),.time_i(64'd0),
    .prediction_enable_i(1'b0),.gshare_i(1'b0),.req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),
    .rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),.reservation_clear_o(reservation_clear),
    .retire0_o(r0),.retire1_o(r1),.csr_state_o(csr),.halted_o(halted),
    .dispatch_valid_o(dispatch_valid),.dispatch_ready_i(2'd0),.dispatch_o(dispatch),
    .issue_i(issued),.issue_ready_o(issue_ready),.result_o(results),.result_ready_i(result_ready),
    .retire0_i('0),.retire1_i('0),.redirect_valid_i(1'b0),.redirect_pc_i(64'd0),.empty_i(1'b0),
    .backend_occupancy_i(16'd1),.allocation_i(allocations),.predictor_debug_o(predictor),
    .fetches_o(fetches),.dispatch_pairs_o(pairs),.fetch_discards_o(discards),.service_requests_o(services),.context_flushes_o(contexts));
  assign req_ready=!pending;
  assign rsp_valid=pending;
  task automatic require(input bit ok,input string id,input string message);
    checks++;if(!ok)$fatal(1,"%s cpu=%0d retention=%s cycle=%0d %s",id,CPU,current,cycles,message);
  endtask
  task automatic perform_tick;
    bit request_fire,response_fire;
    logic[FU_COUNT-1:0] accepted;
    mem_req_t observed;
    #1;accepted='0;
    for(int p=0;p<FU_COUNT;p++)accepted[p]=issued[p].valid&&issue_ready[p];
    request_fire=req_valid&&req_ready;response_fire=rsp_valid&&rsp_ready;observed=request;
    @(posedge clk);cycles++;#1;
    if(!rst_n)begin pending=0;response='0;end
    else begin
      for(int p=0;p<FU_COUNT;p++)if(accepted[p])issued[p].valid=0;
      if(response_fire)pending=0;
      if(request_fire)begin
        require(observed.kind==MEM_READ,"B2_FU_MEMORY","supplement performs only instruction or load reads");
        response='0;response.id=observed.id;
        response.rdata=(observed.addr&~64'd7)==64'h1000 ? memory_value : 64'h0000001300000013;
        pending=1;
      end
    end
    @(negedge clk);
  endtask
  event tick_request,tick_finished;
  initial begin : retention_tick_worker
    forever begin @tick_request;perform_tick();->tick_finished;end
  end
  task automatic tick;
    ->tick_request;@tick_finished;
  endtask
  task automatic compare_held(input int remaining);
    result_t observed;
    for(int p=0;p<FU_COUNT;p++)if((remaining&(1<<p))!=0)begin
      observed=results[p];
      if(mutation=="unit_hold"&&!mutated)begin observed.value^=1;mutated=1;end
      require(observed==saved[p]&&!issue_ready[p],"B2_FU_HOLD","actual execution output retains all value/owner/metadata bits while blocked");
    end
  endtask
  task automatic copy_units;
    int port_id,elapsed,hold_cycles;
    logic[63:0] value;
    for(int fp=0;fp<2;fp++)for(int sign=0;sign<2;sign++)for(int wait_bin=0;wait_bin<3;wait_bin++)begin
      hold_cycles=wait_bin==2?8:wait_bin;port_id=fp!=0?FU_FP:FU_ALU0;
      current=$sformatf("copy/ns=%0d:sign=%0d:wait=%0d",fp,sign,hold_cycles);
      rst_n=0;result_ready=0;pending=0;response='0;allocations[0]='0;allocations[1]='0;
      for(int p=0;p<FU_COUNT;p++)issued[p]='0;
      repeat(2)tick();rst_n=1;
      value=sign!=0?64'hfedcba9876543210:64'h0123456789abcdef;
      issued[port_id]='0;issued[port_id].valid=1;issued[port_id].token=token_next;token_next++;
      issued[port_id].uop.pc=64'h80000200;issued[port_id].uop.length=4;
      issued[port_id].uop.kind=fp!=0?OP_FP:OP_ALU;
      issued[port_id].uop.destination_valid=1;issued[port_id].uop.destination=8;issued[port_id].uop.destination_fp=1'(fp);
      issued[port_id].uop.insn=fp!=0?32'h22528453:32'h00028413;
      issued[port_id].uop.raw=issued[port_id].uop.insn;
      issued[port_id].operand[0]=value;issued[port_id].operand[1]=value;
      elapsed=0;
      while(!results[port_id].valid&&elapsed<20)begin tick();elapsed++;end
      require(results[port_id].valid&&!results[port_id].fault&&results[port_id].value==value&&
              results[port_id].flags==0&&results[port_id].token==issued[port_id].token,"B2_COPY_UNIT","actual ADDI-zero/FSGNJ.D copies exact source bits");
      saved[port_id]=results[port_id];issued[port_id].valid=1;issued[port_id].token=token_next;token_next++;
      repeat(hold_cycles)begin compare_held(1<<port_id);tick();end
      compare_held(1<<port_id);issued[port_id].valid=0;result_ready=5'(1<<port_id);tick();result_ready=0;
      require(!results[port_id].valid,"B2_COPY_UNIT","actual copy response consumed exactly once");
      rst_n=0;repeat(2)tick();
      $display("CPU%02d_BACKLOG2_COPY_CELL key=ns=%0d:sign=%0d:wait=%0d checks=%0d cycles=%0d",CPU,fp,sign,hold_cycles,checks,cycles);
    end
  endtask
  task automatic run;
    int elapsed,ready_mask,remaining,turn,winner,hold_cycles;
    logic[63:0] expected[FU_COUNT];
    void'($value$plusargs("MUTATE=%s",mutation));
    if(CPU==10)copy_units();
    for(int mask=1;mask<32;mask++)for(int start=0;start<FU_COUNT;start++)
      for(int signs=0;signs<32;signs++)if((signs&~mask)==0)
      for(int wait_bin=0;wait_bin<3;wait_bin++)begin
        hold_cycles=wait_bin==2?8:wait_bin;
        current=$sformatf("mask=%0d:start=%0d:signs=%0d:wait=%0d",mask,start,signs,hold_cycles);
        rst_n=0;result_ready=0;pending=0;response='0;allocations[0]='0;allocations[1]='0;
        for(int p=0;p<FU_COUNT;p++)issued[p]='0;
        repeat(2)tick();rst_n=1;
        memory_value=(signs&16)!=0?64'hfedcba9876543210:64'h123456789abcdef;
        for(int p=0;p<FU_COUNT;p++)begin
          issued[p]='0;expected[p]=0;
          if((mask&(1<<p))!=0)begin
            issued[p].valid=1;issued[p].token=token_next;token_next++;
            issued[p].uop.pc=64'h80000100+64'(4*p);issued[p].uop.length=4;
            issued[p].uop.destination_valid=1;issued[p].uop.destination=3;
            if(p<2)begin
              issued[p].uop.kind=OP_ALU;issued[p].uop.insn=32'h00108193;
              issued[p].operand[0]=(signs&(1<<p))!=0?-64'd11:64'd10;expected[p]=issued[p].operand[0]+1;
            end else if(p==FU_MDU)begin
              issued[p].uop.kind=OP_MDU;issued[p].uop.insn=32'h022081b3;
              issued[p].operand[0]=(signs&(1<<p))!=0?-64'd3:64'd3;issued[p].operand[1]=7;
              expected[p]=issued[p].operand[0]*7;
            end else if(p==FU_FP)begin
              issued[p].uop.kind=OP_FP;issued[p].uop.insn=32'h022081d3;issued[p].uop.destination_fp=1;
              issued[p].operand[0]=(signs&(1<<p))!=0?64'hbff0000000000000:64'h3ff0000000000000;
              issued[p].operand[1]=issued[p].operand[0];expected[p]=(signs&(1<<p))!=0?64'hc000000000000000:64'h4000000000000000;
            end else begin
              issued[p].uop.kind=OP_SERIAL;issued[p].uop.insn=32'h0000b183;
              issued[p].operand[0]=64'h1000;expected[p]=memory_value;
            end
            issued[p].uop.raw=issued[p].uop.insn;
          end
        end
        elapsed=0;ready_mask=0;
        while(ready_mask!=mask&&elapsed<180)begin
          tick();elapsed++;ready_mask=0;
          for(int p=0;p<FU_COUNT;p++)if(results[p].valid)ready_mask|=1<<p;
        end
        require(ready_mask==mask,"B2_FU_PROGRESS","every selected production unit completed with outputs blocked");
        for(int p=0;p<FU_COUNT;p++)if((mask&(1<<p))!=0)begin
          saved[p]=results[p];
          require(!saved[p].fault&&saved[p].value==expected[p]&&saved[p].token==issued[p].token,"B2_FU_VALUE","independently expected ADDI/MUL/FADD.D/LD data and lifetime");
          require(saved[p].value[63]==1'((signs>>p)&1),"B2_FU_VALUE","both result signs execute in actual units");
          // A new request offered while the old result is retained must block.
          issued[p].valid=1;issued[p].token=token_next;token_next++;
        end
        repeat(hold_cycles)begin compare_held(mask);tick();end
        remaining=mask;turn=start;
        while(remaining!=0)begin
          compare_held(remaining);winner=-1;
          for(int k=0;k<FU_COUNT;k++)if(winner<0&&((remaining&(1<<((turn+k)%FU_COUNT)))!=0))winner=(turn+k)%FU_COUNT;
          issued[winner].valid=0;result_ready=5'(1<<winner);tick();result_ready=0;
          require(!results[winner].valid,"B2_FU_DRAIN","accepted actual result disappears exactly once");
          remaining&=~(1<<winner);turn=(winner+1)%FU_COUNT;
        end
        rst_n=0;repeat(2)tick();
        $display("CPU%02d_BACKLOG2_HOLD_CELL key=%s checks=%0d cycles=%0d",CPU,current,checks,cycles);cells++;
      end
    $display("CPU%02d_BACKLOG2_HOLD_PASS cells=%0d checks=%0d cycles=%0d",CPU,cells,checks,cycles);
  endtask
endmodule
"""

if __name__ == '__main__':
    root = Path(__file__).resolve().parents[1]
    for cpu in (8, 9, 10):
        target = root / f'cores/cpu{cpu:02}/tb/cpu08_10_backlog2_shared.svh'
        target.write_text(TEMPLATE)
