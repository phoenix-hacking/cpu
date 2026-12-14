#!/usr/bin/env python3
"""Emit reviewed finite recovery matrices into self-contained CPU stages."""
from pathlib import Path

TEMPLATE = r'''// Finite backend interface matrices. Synthetic execution responses deliberately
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
`ifdef CPU10_B3
    ,.INTEGER_REGS(REGS),.FP_REGS(REGS)
`endif
  ) dut(.clk_i(clk),.rst_ni(rst_n),.dispatch_valid_i(dv),.dispatch_i(di),
    .dispatch_ready_o(dr),.issue_ready_i(ir),.issue_o(iq),.result_i(rq),
    .result_ready_o(rr),.commit_ready_i(commit_ready),.flush_i(flush),
    .retire0_o(r0),.retire1_o(r1),.redirect_valid_o(redirect),
    .redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocation),.debug_o(dbg));


  typedef struct packed {
    bit alive,issued,done,retired,fault;
    logic[63:0] cause,tval;
    logic[4:0] flags;
    bit mem_valid,mem_write;
    logic[63:0] mem_addr,mem_rdata,mem_wdata;
    logic[7:0] mem_mask;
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
  bit seen_redirect,trap_this_edge;
  logic[63:0] trap_target;
  longint unsigned fault_count=0,stale_count=0,reset_count=0;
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
      require(active.size()!=0,"B3_RETIRE","retirement has a live oldest instruction");
      token=active[0];rec=ledger[token];value=observed.rd_write?observed.rd_data:observed.fd_data;
      if(mutation=="retire"&&!mutation_used&&writes(rec.uop))begin value^=1;mutation_used=1;end
      require(rec.issued&&rec.done&&!rec.retired,"B3_RETIRE","only completed oldest entry retires once");
      require(observed.pc==rec.uop.pc&&observed.order==order_next,"B3_RETIRE","ordered instruction identity");
      if(mutation=="trap"&&!mutation_used&&rec.fault)begin observed.trap=0;mutation_used=1;end
      require(observed.trap==rec.fault,"B3_TRAP","trap bit matches accepted completion metadata");
      require(observed.privilege==rec.uop.privilege,"B3_TRAP","origin privilege preserved");
      if(rec.fault)begin
        require(observed.cause==rec.cause&&observed.tval==rec.tval,"B3_TRAP","cause and fault value are precise");
        require(!observed.rd_write&&!observed.fp_write&&!observed.mem_valid&&observed.fflags==0,"B3_TRAP","fault suppresses destination, memory and floating flags");
        trap_this_edge=1;trap_target=rec.next_pc;fault_count++;
      end else begin
        require(observed.fflags==rec.flags,"B3_FLAGS","retirement retains prescribed flags");
        require(observed.mem_valid==rec.mem_valid&&observed.mem_write==rec.mem_write,"B3_MEMORY","only authorized serial metadata retires");
        if(rec.mem_valid)require(observed.mem_addr==rec.mem_addr&&observed.mem_wdata==rec.mem_wdata&&observed.mem_rdata==rec.mem_rdata&&observed.mem_mask==rec.mem_mask,"B3_MEMORY","memory metadata unchanged");
      end
      require(observed.next_pc==rec.next_pc,"B3_RETIRE","retirement preserves the independently prescribed next PC");
      require(observed.rd_write==(writes(rec.uop)&&!rec.uop.destination_fp&&!rec.fault)&&
              observed.fp_write==(writes(rec.uop)&&rec.uop.destination_fp&&!rec.fault),"B3_RETIRE","destination write enables");
      if(writes(rec.uop)&&!rec.fault)begin
        require((observed.rd_write?observed.rd:observed.fd)==rec.uop.destination,"B3_RETIRE","retirement destination identity");
        require(value==rec.value,"B3_RETIRE","retired value matches independent accepted program");
        if(rec.uop.destination_fp)begin af[rec.uop.destination]=rec.value;cf[rec.uop.destination]=int'(rec.physical);end
        else begin ax[rec.uop.destination]=rec.value;cx[rec.uop.destination]=int'(rec.physical);end
      end
      ledger[token].alive=0;ledger[token].retired=1;token=active.pop_front();
      order_next++;retirements++;
    end
  endtask
  task automatic state_check;
    for(int a=0;a<32;a++)require(x[a]==ax[a]&&f[a]==af[a],"B3_ARCH","architectural state changes only at ordered retirement");
    require(int'(dbg.occupancy)==active.size(),"B3_OCCUPANCY","accepted minus retired/killed population");
`ifdef CPU09_B3
    for(int a=0;a<32;a++)require(dut.xmap_q[a]==youngest(0,a)&&dut.fmap_q[a]==youngest(1,a),"B3_MAP","producer maps name youngest surviving older destination");
`endif
`ifdef CPU10_B3
    for(int a=0;a<32;a++)begin
      require(int'(dut.integer_map_q[a])==mapped(0,a)&&int'(dut.fp_map_q[a])==mapped(1,a),"B3_PHYSICAL","speculative map follows accepted age order");
      require(int'(dut.integer_commit_q[a])==cx[a]&&int'(dut.fp_commit_q[a])==cf[a],"B3_PHYSICAL","committed map follows retirement");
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
      require(observed_free_x==!physical_used(0,p)&&observed_free_f==!physical_used(1,p),"B3_PHYSICAL","free sets are exact complements of committed and live ownership");
    end
    foreach(active[i])for(int s=0;s<3;s++)if(ledger[active[i]].uop.source_used[s])begin
      int p;
      p=int'(ledger[active[i]].physical_sources[s]);
      require(!(ledger[active[i]].uop.source_fp[s]?dut.fp_free_q[p]:dut.integer_free_q[p]),"B3_PHYSICAL","captured source physical value remains owned");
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
      require(!sr1.valid||sr0.valid,"B3_RETIRE","retirement is an oldest prefix");
      trap_this_edge=0;retire_check(sr0);retire_check(sr1);
      if(trap_this_edge)while(active.size()!=0)begin drop=active.pop_back();ledger[drop].alive=0;end
      winner=-1;expect_winner=-1;expect_redirect=trap_this_edge;
      for(int k=0;k<FU_COUNT;k++)begin
        int p;
        p=(rr_model+k)%FU_COUNT;
        if(expect_winner<0&&rq[p].valid)expect_winner=p;
        if(rr[k])begin require(winner<0,"B3_ARBITRATION","one accepted common result");winner=k;end
      end
      if((flush||trap_this_edge)&&CPU!=8)expect_winner=-1;
      require(winner==expect_winner,"B3_ARBITRATION","round-robin winner follows durable grant history");
      if(winner>=0)begin
        rr_model=(winner+1)%FU_COUNT;token=rq[winner].token;
        if(ledger.exists(token)&&ledger[token].alive)begin
          require(ledger[token].issued&&!ledger[token].done,"B3_COMPLETION","response owns accepted incomplete operation");
          require(rq[winner].value==ledger[token].value,"B3_COMPLETION","response retains independent value");
          require(rq[winner].fault==ledger[token].fault&&rq[winner].cause==ledger[token].cause&&rq[winner].tval==ledger[token].tval,"B3_COMPLETION","response fault metadata matches prescribed event");
          ledger[token].done=1;completions++;
          if(ledger[token].uop.kind==OP_CONTROL&&!rq[winner].fault&&rq[winner].next_pc!=ledger[token].uop.predicted_pc)begin
            expect_redirect=1;redirects++;
            require(redirect_pc==ledger[token].next_pc,"B3_RECOVERY","redirect target equals prescribed branch result");
            while(active.size()!=0&&active[active.size()-1]>token)begin
              drop=active.pop_back();ledger[drop].alive=0;
            end
          end
        end else stale_count++;
      end
      if(trap_this_edge)require(redirect_pc==trap_target,"B3_TRAP","trap redirect target equals precise fault next PC");
      if(flush)while(active.size()!=0)begin drop=active.pop_back();ledger[drop].alive=0;end
      require(redirect==expect_redirect,"B3_RECOVERY","branch redirect presence matches accepted result");
      for(int p=0;p<FU_COUNT;p++)begin
        observed=iq[p];
        if(held_previous[p].valid&&ledger.exists(held_previous[p].token)&&ledger[held_previous[p].token].alive)
          require(observed==held_previous[p],"B3_HELD","held unit request preserves identity and operand bits");
        held_previous[p]='0;
        if(observed.valid&&!ir[p])held_previous[p]=observed;
        if(observed.valid&&ir[p])begin
          token=observed.token;
          require(ledger.exists(token)&&ledger[token].alive&&!ledger[token].issued,"B3_ISSUE","unique live issue ownership");
          require(observed.uop==ledger[token].uop,"B3_ISSUE","issued instruction identity");
          if(mutation=="operand"&&!mutation_used&&observed.uop.source_used!=0)begin observed.operand[0]^=1;mutation_used=1;end
          require(observed.operand==ledger[token].operands&&observed.source_token==ledger[token].sources,"B3_OPERAND","issued values and versions match independent youngest-older ledger");
          for(int s=0;s<3;s++)if(ledger[token].sources[s]!=0)
            require(ledger[ledger[token].sources[s]].done,"B3_OPERAND","pending source cannot issue before durable response");
          ledger[token].issued=1;ledger[token].port_id=p;issues++;
        end
      end
      for(int lane=0;lane<2;lane++)begin
        require(sa[lane].valid==(dv[lane]&&dr[lane]),"B3_PREFIX","allocation equals accepted handshake");
        if(sa[lane].valid)begin
          require(lane==0||sa[0].valid,"B3_PREFIX","lane one requires accepted lane zero");
          token=sa[lane].token;require(!ledger.exists(token),"B3_OWNER","allocation token never reused within reset epoch");
          rec='0;rec.alive=1;rec.uop=di[lane];rec.port_id=-1;
          require(sa[lane].uop==di[lane],"B3_PREFIX","allocation preserves offered instruction");
          for(int s=0;s<3;s++)if(rec.uop.source_used[s])begin
            source=youngest(rec.uop.source_fp[s],int'(rec.uop.source_reg[s]));rec.sources[s]=source;
            rec.operands[s]=source!=0?ledger[source].value:(rec.uop.source_fp[s]?af[rec.uop.source_reg[s]]:ax[rec.uop.source_reg[s]]);
            rec.physical_sources[s]=8'(mapped(rec.uop.source_fp[s],int'(rec.uop.source_reg[s])));
          end
          require(sa[lane].source_token==rec.sources,"B3_SOURCE","accepted source tokens follow program age and namespace");
          rec.value=wanted_value(rec.uop,rec.operands);rec.next_pc=rec.uop.pc+4;
          if(rec.uop.fault)begin rec.fault=1;rec.done=1;rec.issued=1;rec.cause=rec.uop.cause;rec.tval=rec.uop.tval;rec.next_pc=rec.uop.pc;end
`ifdef CPU10_B3
          if(writes(rec.uop))begin
            int p;
            p=-1;
            for(int k=0;k<REGS;k++)if(p<0&&!physical_used(rec.uop.destination_fp,k))p=k;
            rec.physical=8'(p);rec.stale=8'(mapped(rec.uop.destination_fp,int'(rec.uop.destination)));
            require(p>=0&&sa[lane].physical_destination==rec.physical&&sa[lane].stale_destination==rec.stale,"B3_PHYSICAL","atomic lowest-free allocation and preceding map identity");
          end else require(sa[lane].physical_destination==0,"B3_PHYSICAL","zero and no-destination operations allocate no physical location");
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
    require(empty,"B3_RESET","empty reset epoch");
  endtask
  task automatic send_one(input uop_t u,output logic[63:0] token);
    dv=1;di[0]=u;di[1]='0;step();dv=0;
    require(sa[0].valid&&!sa[1].valid,"B3_SEND","single offered instruction accepted");
    token=sa[0].token;
  endtask
  task automatic wait_issue(input logic[63:0] token);
    int n;
    n=0;while(!ledger[token].issued&&n<20)begin step();n++;end
    require(ledger[token].issued,"B3_PROGRESS","available ready operation issues within bounded queue scan");
  endtask
  task automatic offer(input logic[63:0] token,input bit branch=0);
    int p;
    require(ledger[token].issued,"B3_TEST_PROTOCOL","test offers only accepted request responses");
    p=ledger[token].port_id;require(!rq[p].valid,"B3_TEST_PROTOCOL","one held external result per port");
    rq[p]='0;rq[p].valid=1;rq[p].token=token;rq[p].value=ledger[token].value;
    ledger[token].next_pc=ledger[token].uop.pc+(branch?64:4);
    rq[p].next_pc=ledger[token].next_pc;
    rq[p].fault=ledger[token].fault;rq[p].cause=ledger[token].cause;rq[p].tval=ledger[token].tval;rq[p].flags=ledger[token].flags;
    rq[p].mem_valid=ledger[token].mem_valid;rq[p].mem_write=ledger[token].mem_write;
    rq[p].mem_addr=ledger[token].mem_addr;rq[p].mem_rdata=ledger[token].mem_rdata;rq[p].mem_wdata=ledger[token].mem_wdata;rq[p].mem_mask=ledger[token].mem_mask;
  endtask
  task automatic complete(input logic[63:0] token,input bit branch=0);
    int p;
    wait_issue(token);p=ledger[token].port_id;offer(token,branch);step();
    require(seen_rr[p],"B3_TEST_PROTOCOL","uncontended external result accepted");rq[p]='0;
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
    require(empty&&active.size()==0,"B3_DRAIN","all surviving work retires");commit_ready=0;
  endtask
  task automatic seed_name(input bit fp,input int regno,output logic[63:0] value);
    logic[63:0] token;
    send_one(op(fp?OP_FP:OP_ALU,regno,fp),token);complete(token);drain();
    value=fp?af[regno]:ax[regno];require(value!=0,"B3_SEED","old architectural value differs from reset");
  endtask
  task automatic cell_done(input string id,input string key);
    require(active.size()==0,"B3_CELL","cell ends with all surviving work independently checked");
    $display("CPU%02d_BACKLOG3_CELL id=%s key=%s checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d",CPU,id,key,checks,cycles,allocations,issues,completions,retirements);
    cells++;
  endtask

  function automatic string id_for(input int n);
    return $sformatf("CPU%02d-V%03d",CPU,n);
  endfunction
  task automatic advance_ring(input int amount);
    logic[63:0] token;
    repeat(amount)begin send_one(op(OP_ALU,-1),token);complete(token);drain();end
  endtask
  task automatic finish_memory(input logic[63:0] token,input bit write_enable);
    ledger[token].mem_valid=1;ledger[token].mem_write=write_enable;
    ledger[token].mem_addr=64'h80001000;ledger[token].mem_mask=8'hff;
    ledger[token].mem_rdata=64'h0123456789abcdef;ledger[token].mem_wdata=ledger[token].value;
    complete(token);
  endtask

  // Precise fault product. The backend is fed independent FU metadata; cause
  // propagation is checked here, while cause discovery belongs to ISA tests.
  task automatic fault_matrix;
    uop_t u;
    logic[63:0] old[3],bad,young[2],store_token;
    int mode,kind,old_count,done_mask,young_mask,store_present,flag_value;
    logic[63:0] saved_x,saved_f;
    logic[31:0] returned_flags;
    returned_flags='0;
    for(kind=0;kind<3;kind++)for(int mode_index=0;mode_index<3;mode_index++)
      for(old_count=0;old_count<=3;old_count++)for(done_mask=0;done_mask<(1<<old_count);done_mask++)
      for(young_mask=0;young_mask<4;young_mask++)for(store_present=0;store_present<2;store_present++)
      for(flag_value=0;flag_value<32;flag_value++)begin
        mode=mode_index==2?3:mode_index;
        current=$sformatf("fault/kind=%0d/mode=%0d/old=%0d/done=%0d/young=%0d/store=%0d/flags=%0d",kind,mode,old_count,done_mask,young_mask,store_present,flag_value);
        reset_core();old='{default:0};young='{default:0};store_token=0;
        for(int i=0;i<old_count;i++)begin
          u=op(i==0?OP_SERIAL:OP_MDU,-1);u.privilege=2'(mode);send_one(u,old[i]);
          if((done_mask&(1<<i))!=0)begin
            if(i==0)finish_memory(old[i],1);else complete(old[i]);
          end
        end
        u=op(kind==2?OP_SERIAL:OP_FP,9,1);u.privilege=2'(mode);
        if(kind==0)begin u.fault=1;u.cause=2;u.tval=64'hffffffff;end
        send_one(u,bad);
        if(kind==1)begin
          ledger[bad].fault=1;ledger[bad].cause=5;ledger[bad].tval=64'hdead0000;
          complete(bad);
        end
        for(int i=0;i<2;i++)begin
          u=op(i==0?OP_ALU:OP_FP,i==0?5:7,i!=0);u.privilege=2'(mode);
          send_one(u,young[i]);
          // All 32 patterns are an independent product axis. A pattern is
          // observed only after the actual FP result handshake, never merely
          // because it was prepared on an incomplete ledger entry.
          ledger[young[i]].flags=i==1?5'(flag_value):5'd0;
          if((young_mask&(1<<i))!=0)begin
            complete(young[i]);
            if(i==1)returned_flags[flag_value]=1'b1;
          end
        end
        if(store_present!=0)begin
          u=op(OP_SERIAL,-1,0,5,1);u.privilege=2'(mode);send_one(u,store_token);
          step();require(!ledger[store_token].issued,"B3_SERIAL","younger store cannot pass unresolved old work or fault");
        end
        saved_x=ax[5];saved_f=af[7];
        commit_ready=1;
        for(int i=0;i<old_count;i++)begin
          if(!ledger[old[i]].done)begin
            if(i==0)finish_memory(old[i],1);else complete(old[i]);
          end
          while(!ledger[old[i]].retired)step();
        end
        if(kind==2)begin
          wait_issue(bad);ledger[bad].fault=1;ledger[bad].cause=13;ledger[bad].tval=64'h40000003;
          complete(bad);
        end
        drain();
        require(ledger[bad].retired&&ledger[bad].fault,"B3_TRAP","fault observed exactly once at oldest boundary");
        for(int i=0;i<2;i++)require(!ledger[young[i]].retired&&!ledger[young[i]].alive,"B3_TRAP","all younger completed and incomplete owners discarded");
        if(store_present!=0)require(!ledger[store_token].issued&&!ledger[store_token].retired,"B3_SERIAL","younger serial effect never authorized");
        require(ax[5]==saved_x&&af[7]==saved_f,"B3_TRAP","younger destination and flags have no visible effect");
        cell_done(id_for(CPU==8?5:(CPU==9?10:8)),
          $sformatf("kind=%0d:mode=%0d:old=%0d:done=%0d:young=%0d:store=%0d:flags=%0d",kind,mode,old_count,done_mask,young_mask,store_present,flag_value));
      end
    require(returned_flags==32'hffffffff,"B3_FLAGS","every FP-flag pattern returned on an accepted younger result");
  endtask

  // Every completion-hole bit pattern at full occupancy, every physical head
  // position, empty/single/full cases and coincident dispatch/retirement.
  task automatic queue_matrix;
    logic[63:0] tokens[ENTRIES],new_token;
    int count,mask,pending,offered;
    for(int wrap=0;wrap<ENTRIES;wrap++)for(int occupancy_bin=0;occupancy_bin<3;occupancy_bin++)begin
      count=occupancy_bin==0?0:(occupancy_bin==1?1:ENTRIES);
      for(mask=0;mask<(1<<count);mask++)for(int commit_now=0;commit_now<2;commit_now++)
        for(int allocation_count=0;allocation_count<3;allocation_count++)
          for(int fault_completion=0;fault_completion<(mask==((1<<count)-1)?1:2);fault_completion++)begin
          current=$sformatf("queue/head=%0d/count=%0d/mask=%0d/commit=%0d/allocate=%0d",wrap,count,mask,commit_now,allocation_count);
          reset_core();advance_ring(wrap);
          require(int'(dut.head_q)==wrap,"B3_QUEUE","enumerated physical head observed before occupancy fill");
          for(int i=0;i<count;i++)send_one(op(OP_ALU,-1),tokens[i]);
          for(int i=0;i<count;i++)wait_issue(tokens[i]);
          for(int i=0;i<count;i++)if((mask&(1<<i))!=0)complete(tokens[i]);
          require(active.size()==count,"B3_QUEUE","completed holes do not free queue capacity before commitment");
          pending=-1;
          for(int i=count-1;i>=0;i--)if(pending<0&&(mask&(1<<i))==0)pending=i;
          if(pending>=0)begin
            if(fault_completion!=0)begin ledger[tokens[pending]].fault=1;ledger[tokens[pending]].cause=7;ledger[tokens[pending]].tval=64'hbad0008;end
            offer(tokens[pending]);
          end
          commit_ready=commit_now!=0;dv=allocation_count==2?3:(allocation_count==1?1:0);
          di[0]=op(OP_ALU,-1);di[1]=op(OP_ALU,-1);step();dv=0;
          if(pending>=0)begin require(seen_rr[ledger[tokens[pending]].port_id],"B3_QUEUE","concurrent completion observed");rq[ledger[tokens[pending]].port_id]='0;end
          offered=(sa[0].valid?1:0)+(sa[1].valid?1:0);
          require(active.size()==count-(sr0.valid?1:0)-(sr1.valid?1:0)+offered,"B3_QUEUE","allocate/retire/complete conservation at wrap");
          if(count==ENTRIES&&!sr0.valid)require(offered==0,"B3_QUEUE","full queue never overwrites an owner");
          drain();
          cell_done(id_for(6),$sformatf("head=%0d:count=%0d:mask=%0d:commit=%0d:allocate=%0d:fault=%0d",wrap,count,mask,commit_now,allocation_count,fault_completion));
        end
    end
  endtask

  // Old issued operations return after their original queue/physical location
  // has been reused. Tokens remain monotonic; modulo-2^64 wrap is unsupported.
  task automatic stale_matrix;
    logic[63:0] branch,killed,replacement,competitor;
    result_t late;
    int p,other,old_physical,old_slot,wait_count;
    longint unsigned stale_before;
    for(p=0;p<4;p++)for(int laps=0;laps<3;laps++)for(int wait_bin=0;wait_bin<3;wait_bin++)
      for(int blocked=0;blocked<2;blocked++)begin
        wait_count=wait_bin==2?8:wait_bin;
        current=$sformatf("stale/unit=%0d/laps=%0d/wait=%0d/blocked=%0d",p,laps,wait_count,blocked);
        reset_core();send_one(op(OP_CONTROL,-1),branch);wait_issue(branch);
        ir=5'(1<<p);send_one(op(kind_for(p),5,p==FU_FP),killed);wait_issue(killed);
        require(ledger[killed].port_id==p,"B3_STALE","selected old execution port observed");
        old_physical=int'(ledger[killed].physical);old_slot=int'(dut.tail_q)==0?ENTRIES-1:int'(dut.tail_q)-1;
        offer(killed);late=rq[p];rq[p]='0;ir='1;complete(branch,1);drain();
        advance_ring(laps*ENTRIES);
        ir=5'(1<<p);send_one(op(kind_for(p),5,p==FU_FP),replacement);wait_issue(replacement);
        require((int'(dut.tail_q)==0?ENTRIES-1:int'(dut.tail_q)-1)==old_slot,"B3_STALE","new operation reuses the exact old circular slot");
        require(replacement!=killed,"B3_STALE","reused slot has a distinct dynamic identity");
`ifdef CPU10_B3
        require(int'(ledger[replacement].physical)==old_physical,"B3_STALE","new operation reuses exact old physical index");
`endif
        repeat(wait_count)step();other=(p+1)%4;competitor=0;
        if(blocked!=0)begin
          ir=5'(1<<other);send_one(op(kind_for(other),-1),competitor);wait_issue(competitor);
          require(ledger[competitor].port_id==other,"B3_STALE","independent competing response port observed");
          // Rotate with a drained killed identity, then require the live
          // competitor to win while the late payload remains unchanged.
          rq[(other+4)%5]='0;rq[(other+4)%5].valid=1;rq[(other+4)%5].token=64'hffff000000000001;
          step();rq[(other+4)%5]='0;offer(competitor);
        end
        rq[p]=late;stale_before=dbg.stale_results;
        if(mutation=="stale"&&!mutation_used)begin rq[p].token=replacement;mutation_used=1;end
        if(blocked!=0)begin
          step();require(seen_rr[other]&&!seen_rr[p]&&rq[p]==late,"B3_STALE","old response is stable behind arbitration winner");rq[other]='0;
        end
        step();require(seen_rr[p],"B3_STALE","late stale response drains");rq[p]='0;
        require(!ledger[replacement].done&&dbg.stale_results==stale_before+1,"B3_STALE","stale result cannot complete replacement owner");
`ifdef CPU10_B3
        require(p==FU_FP?dut.fp_busy_q[old_physical]:dut.integer_busy_q[old_physical],"B3_STALE","late result cannot clear new physical owner's busy bit");
`endif
        ir='1;complete(replacement);drain();
        require(!ledger[killed].retired&&ledger[replacement].retired,"B3_STALE","only replacement result reaches architectural state");
        cell_done(id_for(9),$sformatf("unit=%0d:laps=%0d:wait=%0d:blocked=%0d",p,laps,wait_count,blocked));
      end
  endtask

  task automatic nested_matrix;
    logic[63:0] branches[4],writers[4],token;
    int permutations,work,chosen,remaining[$],mask;
    permutations=1;
    for(int depth=1;depth<=4;depth++)begin
      permutations*=depth;
      for(int fp=0;fp<2;fp++)for(int permutation=0;permutation<permutations;permutation++)
        for(mask=0;mask<(1<<depth);mask++)for(int reuse=0;reuse<2;reuse++)begin
          current=$sformatf("nested/depth=%0d/ns=%0d/order=%0d/done=%0d/reuse=%0d",depth,fp,permutation,mask,reuse);
          reset_core();advance_ring(reuse*ENTRIES);remaining.delete();
          for(int i=0;i<depth;i++)begin
            send_one(op(OP_CONTROL,-1),branches[i]);send_one(op(fp!=0?OP_FP:OP_ALU,5,fp!=0),writers[i]);
            remaining.push_back(i);
          end
          for(int i=0;i<depth;i++)begin wait_issue(branches[i]);wait_issue(writers[i]);end
          for(int i=0;i<depth;i++)if((mask&(1<<i))!=0)complete(writers[i]);
          work=permutation;
          for(int i=0;i<depth;i++)begin
            chosen=work%(depth-i);work/=(depth-i);token=branches[remaining[chosen]];remaining.delete(chosen);
            complete(token,1);
          end
          drain();
          for(int i=0;i<depth;i++)require(!ledger[writers[i]].retired,"B3_NESTED","oldest recovered branch kills every intervening younger write");
          require(ledger[branches[0]].retired,"B3_NESTED","oldest branch survives every resolution order");
          cell_done(id_for(CPU==9?8:7),$sformatf("depth=%0d:ns=%0d:order=%0d:done=%0d:reuse=%0d",depth,fp,permutation,mask,reuse));
        end
    end
  endtask

  task automatic recovery_matrix;
    logic[63:0] old[2],branches[3],young;
    int p;
    for(int fp=0;fp<2;fp++)for(int old_count=0;old_count<3;old_count++)
      for(int committed=0;committed<=old_count;committed++)for(int depth=1;depth<=3;depth++)
        for(int resolve=0;resolve<depth;resolve++)for(int offered=0;offered<3;offered++)begin
          current=$sformatf("recovery/ns=%0d/old=%0d/commit=%0d/depth=%0d/resolve=%0d/offer=%0d",fp,old_count,committed,depth,resolve,offered);
          reset_core();
          for(int i=0;i<old_count;i++)begin send_one(op(fp!=0?OP_FP:OP_ALU,5,fp!=0),old[i]);if(i<committed)complete(old[i]);end
          for(int i=0;i<depth;i++)begin send_one(op(OP_CONTROL,-1),branches[i]);wait_issue(branches[i]);end
          send_one(op(fp!=0?OP_FP:OP_ALU,5,fp!=0),young);wait_issue(young);complete(young);
          offer(branches[resolve],1);p=ledger[branches[resolve]].port_id;commit_ready=1;
          dv=offered==2?3:(offered==1?1:0);di[0]=op(OP_ALU,-1);di[1]=op(OP_ALU,-1);step();rq[p]='0;dv=0;
          require((sr0.valid?1:0)+(sr1.valid?1:0)==committed,"B3_RECOVERY","enumerated older commit count coincides with branch result");
          require(seen_redirect&&!sa[0].valid&&!sa[1].valid,"B3_RECOVERY","recovery rejects coincident allocations atomically");
          require(!ledger[young].alive&&!ledger[young].retired,"B3_RECOVERY","younger completed physical writer removed");
          ir='1;drain();
          cell_done(id_for(5),$sformatf("ns=%0d:old=%0d:commit=%0d:depth=%0d:resolve=%0d:offer=%0d",fp,old_count,committed,depth,resolve,offered));
        end
  endtask

  task automatic reclaim_matrix;
    logic[63:0] seed,older,branch,padding,reuser,old_value;
    int released;
    uop_t u;
    for(int fp=0;fp<2;fp++)for(int age=0;age<3;age++)for(int coincident=0;coincident<2;coincident++)
      for(int completed=0;completed<2;completed++)for(int wait_bin=0;wait_bin<3;wait_bin++)begin
        current=$sformatf("reclaim/ns=%0d/age=%0d/coincident=%0d/done=%0d/wait=%0d",fp,age,coincident,completed,wait_bin);
        reset_core();seed_name(fp!=0,5,old_value);released=fp!=0?cf[5]:cx[5];
        send_one(op(fp!=0?OP_FP:OP_ALU,5,fp!=0),older);complete(older);
        repeat(age)begin send_one(op(OP_ALU,-1),padding);complete(padding);end
        send_one(op(OP_CONTROL,-1),branch);wait_issue(branch);
        u=op(fp!=0?OP_FP:OP_ALU,6,fp!=0);
        commit_ready=1;
        if(coincident==0)begin while(!ledger[older].retired)step();end
        send_one(u,reuser);commit_ready=0;
        require(ledger[older].retired&&int'(ledger[reuser].physical)==released,"B3_RECLAIM","older commit frees exact prebranch physical location reused after branch");
        if(completed!=0)complete(reuser);
        repeat(wait_bin==2?8:wait_bin)step();complete(branch,1);drain();
        require(!ledger[reuser].retired&&(fp!=0?af[6]:ax[6])==0,"B3_RECLAIM","killed reused owner never commits");
        require((fp!=0?af[5]:ax[5])==ledger[older].value,"B3_RECLAIM","older committed value survives recovery");
`ifdef CPU10_B3
        require(fp!=0?dut.fp_free_q[released]:dut.integer_free_q[released],"B3_RECLAIM","killed postbranch allocation returns to free set without leak");
`endif
        cell_done(id_for(6),$sformatf("ns=%0d:age=%0d:coincident=%0d:done=%0d:wait=%0d",fp,age,coincident,completed,wait_bin));
      end
  endtask

  // Reset is joint: backend and the external job ledger lose all ownership at
  // the same assertion edge. An old payload may be presented at that edge but
  // no transaction from the cancelled epoch is allowed after deassertion.
  task automatic reset_matrix;
    logic[63:0] tokens[8],fresh,source;
    uop_t u;
    int count,duration;
    for(int fp=0;fp<2;fp++)for(int occupancy_bin=0;occupancy_bin<3;occupancy_bin++)
      for(int phase=0;phase<5;phase++)for(int presented=0;presented<2;presented++)if(presented==0||phase==1||phase==2)for(int reset_bin=0;reset_bin<3;reset_bin++)begin
        count=occupancy_bin==0?1:(occupancy_bin==1?2:4);duration=reset_bin==2?7:reset_bin+1;
        current=$sformatf("reset/ns=%0d/count=%0d/phase=%0d/present=%0d/duration=%0d",fp,count,phase,presented,duration);
        reset_core();if(phase==0)ir=0;
        for(int i=0;i<count;i++)begin
          u=op(fp!=0?OP_FP:OP_ALU,CPU==8?5+i:5,fp!=0);
          if(i>0&&phase==0)begin u.source_used[0]=1;u.source_reg[0]=5;u.source_fp[0]=fp!=0;end
          send_one(u,tokens[i]);
        end
        if(phase!=0)for(int i=0;i<count;i++)wait_issue(tokens[i]);
        if(phase==3||phase==4)for(int i=0;i<count;i++)complete(tokens[i]);
        if(phase==2&&count>1)begin offer(tokens[0]);step();rq[ledger[tokens[0]].port_id]='0;end
        if(presented!=0&&phase!=0&&phase<3)offer(tokens[count-1]);
        if(phase==4)begin commit_ready=1;dv=1;di[0]=op(OP_ALU,-1);end
`ifdef CPU10_B3
        if(count==4)require(fp!=0?dbg.free_fp==0:dbg.free_integer==0,"B3_RESET","enumerated free-list exhaustion observed before reset");
`endif
        // A negative control corrupts the new epoch's observed committed
        // state, not its environment contract.
        rst_n=0;step();reset_count++;
        dv=0;commit_ready=0;flush=0;ir='1;di[0]='0;di[1]='0;
        for(int p=0;p<FU_COUNT;p++)begin rq[p]='0;held_previous[p]='0;end
        ledger.delete();active.delete();order_next=0;rr_model=0;
        for(int a=0;a<32;a++)begin ax[a]=0;af[a]=0;cx[a]=a;cf[a]=a;end
        repeat(duration-1)step();rst_n=1;
        if(mutation=="reset"&&!mutation_used)begin ax[5]=64'hdeadbeef;mutation_used=1;end
        step();require(empty&&dbg.occupancy==0,"B3_RESET","reset clears all queue, issue, map and value ownership");
        send_one(op(fp!=0?OP_FP:OP_ALU,5,fp!=0),fresh);
        require(fresh==1,"B3_RESET","token reuse is permitted only after joint epoch cancellation");
        complete(fresh);drain();
        cell_done(id_for(12),$sformatf("ns=%0d:count=%0d:phase=%0d:present=%0d:duration=%0d",fp,count,phase,presented,duration));
      end
  endtask

  task automatic scheduling_matrix;
    logic[63:0] producer,older,younger,extra;
    uop_t a,b;
    int old_port,young_port;
    for(int ports=1;ports<32;ports++)for(int old_kind=0;old_kind<5;old_kind++)
      for(int young_kind=0;young_kind<5;young_kind++)for(int ready_mask=0;ready_mask<4;ready_mask++)begin
        current=$sformatf("scheduler/ports=%0d/old=%0d/young=%0d/ready=%0d",ports,old_kind,young_kind,ready_mask);
        reset_core();send_one(op(OP_MDU,31),producer);wait_issue(producer);ir=0;
        a=op(old_kind==1?OP_CONTROL:kind_for(old_kind),-1,0,31,(ready_mask&1)!=0?0:1);
        b=op(young_kind==1?OP_CONTROL:kind_for(young_kind),-1,0,31,(ready_mask&2)!=0?0:1);
        send_one(a,older);send_one(b,younger);
        // Maintain a full queue of younger ready traffic while the oldest
        // source and selected unit grants are held. Recovery of the older
        // operand must still obtain a bounded compatible grant.
        repeat(5)send_one(op(young_kind==1?OP_CONTROL:kind_for(young_kind),-1),extra);
        require(active.size()==ENTRIES,"B3_SCHEDULER","young traffic sustains maximum queue pressure");
        repeat(2)step();ir=5'(ports);
        repeat(3)begin
          step();
          if((ready_mask&1)==0)require(!ledger[older].issued,"B3_SCHEDULER","unready older operand cannot issue");
          if((ready_mask&2)==0)require(!ledger[younger].issued,"B3_SCHEDULER","unready younger operand cannot issue");
        end
        ir='1;complete(producer);commit_ready=1;while(!ledger[producer].retired)step();
        wait_issue(older);old_port=ledger[older].port_id;
        require(old_kind<2?(old_port==0||old_port==1):old_port==old_kind,"B3_SCHEDULER","older request uses compatible asymmetric port");
        complete(older);while(!ledger[older].retired)step();
        wait_issue(younger);young_port=ledger[younger].port_id;
        require(young_kind<2?(young_port==0||young_port==1):young_port==young_kind,"B3_SCHEDULER","younger request uses compatible asymmetric port");
        complete(younger);drain();
        cell_done(id_for(10),$sformatf("ports=%0d:old=%0d:young=%0d:ready=%0d",ports,old_kind,young_kind,ready_mask));
      end
  endtask

  initial begin
    rst_n=0;dv=0;ir=0;commit_ready=0;flush=0;di[0]='0;di[1]='0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    void'($value$plusargs("CASE=%s",which));void'($value$plusargs("MUTATE=%s",mutation));
    @(negedge clk);
    if(which=="all"||which=="fault")fault_matrix();
    if(CPU!=10&&(which=="all"||which=="queue"))queue_matrix();
    if(which=="all"||which=="stale")stale_matrix();
    if(CPU!=8&&(which=="all"||which=="nested"))nested_matrix();
    if(CPU==10&&(which=="all"||which=="recovery"))recovery_matrix();
    if(CPU==10&&(which=="all"||which=="reclaim"))reclaim_matrix();
    if(which=="all"||which=="reset")reset_matrix();
    if(CPU==8&&(which=="all"||which=="scheduling"))scheduling_matrix();
    require(cells!=0,"B3_CAMPAIGN","selected matrix executes cells");
    require(mutation=="","B3_NEGATIVE","requested observation corruption must be detected");
    $display("CPU%02d_BACKLOG3_PASS cells=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d redirects=%0d faults=%0d stale=%0d resets=%0d entries=%0d registers=%0d",CPU,cells,checks,cycles,allocations,issues,completions,retirements,redirects,fault_count,stale_count,reset_count,ENTRIES,CPU==10?REGS:0);$finish;
  end
  initial begin #1000000000;$fatal(1,"B3_TIMEOUT");end
endmodule
'''

if __name__ == '__main__':
    root=Path(__file__).resolve().parents[1]
    for cpu in (8,9,10):
        directory=root/f'cores/cpu{cpu:02}/verification/backlog3'
        directory.mkdir(parents=True,exist_ok=True)
        (directory/'backend_shared.svh').write_text(TEMPLATE)
        (directory/f'cpu{cpu:02}_backlog3_tb.sv').write_text(f'`timescale 1ns/1ps\n`define BACKLOG_MODULE cpu{cpu:02}_backlog3_tb\n`define BACKLOG_BACKEND cpu{cpu:02}_backend\n`define BACKLOG_CPU {cpu}\n'+('`define CPU10_B3\n' if cpu==10 else '`define CPU09_B3\n' if cpu==9 else '')+'`include "backend_shared.svh"\n')
