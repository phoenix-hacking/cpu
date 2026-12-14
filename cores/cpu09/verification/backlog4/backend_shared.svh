// Finite backend interface matrices. Synthetic execution responses deliberately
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
      require(active.size()!=0,"B4_RETIRE","retirement has a live oldest instruction");
      token=active[0];rec=ledger[token];value=observed.rd_write?observed.rd_data:observed.fd_data;
      if(mutation=="retire"&&!mutation_used&&writes(rec.uop))begin value^=1;mutation_used=1;end
      require(rec.issued&&rec.done&&!rec.retired,"B4_RETIRE","only completed oldest entry retires once");
      require(observed.pc==rec.uop.pc&&observed.order==order_next,"B4_RETIRE","ordered instruction identity");
      if(mutation=="trap"&&!mutation_used&&rec.fault)begin observed.trap=0;mutation_used=1;end
      require(observed.interrupt_taken==rec.uop.interrupt_taken,"B4_INTERRUPT","interrupt identity preserved at precise retirement");
      require(observed.trap==rec.fault,"B4_TRAP","trap bit matches accepted completion metadata");
      require(observed.privilege==rec.uop.privilege,"B4_TRAP","origin privilege preserved");
      if(rec.fault)begin
        require(observed.cause==rec.cause&&observed.tval==rec.tval,"B4_TRAP","cause and fault value are precise");
        require(!observed.rd_write&&!observed.fp_write&&!observed.mem_valid&&observed.fflags==0,"B4_TRAP","fault suppresses destination, memory and floating flags");
        trap_this_edge=1;trap_target=rec.next_pc;fault_count++;
      end else begin
        require(observed.fflags==rec.flags,"B4_FLAGS","retirement retains prescribed flags");
        require(observed.mem_valid==rec.mem_valid&&observed.mem_write==rec.mem_write,"B4_MEMORY","only authorized serial metadata retires");
        if(rec.mem_valid)require(observed.mem_addr==rec.mem_addr&&observed.mem_wdata==rec.mem_wdata&&observed.mem_rdata==rec.mem_rdata&&observed.mem_mask==rec.mem_mask,"B4_MEMORY","memory metadata unchanged");
      end
      require(observed.next_pc==rec.next_pc,"B4_RETIRE","retirement preserves the independently prescribed next PC");
      require(observed.rd_write==(writes(rec.uop)&&!rec.uop.destination_fp&&!rec.fault)&&
              observed.fp_write==(writes(rec.uop)&&rec.uop.destination_fp&&!rec.fault),"B4_RETIRE","destination write enables");
      if(writes(rec.uop)&&!rec.fault)begin
        require((observed.rd_write?observed.rd:observed.fd)==rec.uop.destination,"B4_RETIRE","retirement destination identity");
        require(value==rec.value,"B4_RETIRE","retired value matches independent accepted program");
        if(rec.uop.destination_fp)begin af[rec.uop.destination]=rec.value;cf[rec.uop.destination]=int'(rec.physical);end
        else begin ax[rec.uop.destination]=rec.value;cx[rec.uop.destination]=int'(rec.physical);end
      end
      ledger[token].alive=0;ledger[token].retired=1;token=active.pop_front();
      order_next++;retirements++;
    end
  endtask
  task automatic state_check;
    for(int a=0;a<32;a++)require(x[a]==ax[a]&&f[a]==af[a],"B4_ARCH","architectural state changes only at ordered retirement");
    require(int'(dbg.occupancy)==active.size(),"B4_OCCUPANCY","accepted minus retired/killed population");
`ifdef CPU09_B3
    for(int a=0;a<32;a++)require(dut.xmap_q[a]==youngest(0,a)&&dut.fmap_q[a]==youngest(1,a),"B4_MAP","producer maps name youngest surviving older destination");
`endif
`ifdef CPU10_B3
    for(int a=0;a<32;a++)begin
      require(int'(dut.integer_map_q[a])==mapped(0,a)&&int'(dut.fp_map_q[a])==mapped(1,a),"B4_PHYSICAL","speculative map follows accepted age order");
      require(int'(dut.integer_commit_q[a])==cx[a]&&int'(dut.fp_commit_q[a])==cf[a],"B4_PHYSICAL","committed map follows retirement");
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
      require(observed_free_x==!physical_used(0,p)&&observed_free_f==!physical_used(1,p),"B4_PHYSICAL","free sets are exact complements of committed and live ownership");
    end
    foreach(active[i])for(int s=0;s<3;s++)if(ledger[active[i]].uop.source_used[s])begin
      int p;
      p=int'(ledger[active[i]].physical_sources[s]);
      require(!(ledger[active[i]].uop.source_fp[s]?dut.fp_free_q[p]:dut.integer_free_q[p]),"B4_PHYSICAL","captured source physical value remains owned");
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
      require(!sr1.valid||sr0.valid,"B4_RETIRE","retirement is an oldest prefix");
      trap_this_edge=0;retire_check(sr0);retire_check(sr1);
      if(trap_this_edge)while(active.size()!=0)begin drop=active.pop_back();ledger[drop].alive=0;end
      winner=-1;expect_winner=-1;expect_redirect=trap_this_edge;
      for(int k=0;k<FU_COUNT;k++)begin
        int p;
        p=(rr_model+k)%FU_COUNT;
        if(expect_winner<0&&rq[p].valid)expect_winner=p;
        if(rr[k])begin require(winner<0,"B4_ARBITRATION","one accepted common result");winner=k;end
      end
      if((flush||trap_this_edge)&&CPU!=8)expect_winner=-1;
      require(winner==expect_winner,"B4_ARBITRATION","round-robin winner follows durable grant history");
      if(winner>=0)begin
        rr_model=(winner+1)%FU_COUNT;token=rq[winner].token;
        if(ledger.exists(token)&&ledger[token].alive)begin
          require(ledger[token].issued&&!ledger[token].done,"B4_COMPLETION","response owns accepted incomplete operation");
          require(rq[winner].value==ledger[token].value,"B4_COMPLETION","response retains independent value");
          require(rq[winner].fault==ledger[token].fault&&rq[winner].cause==ledger[token].cause&&rq[winner].tval==ledger[token].tval,"B4_COMPLETION","response fault metadata matches prescribed event");
          ledger[token].done=1;completions++;
          if(ledger[token].uop.kind==OP_CONTROL&&!rq[winner].fault&&rq[winner].next_pc!=ledger[token].uop.predicted_pc)begin
            expect_redirect=1;redirects++;
            require(redirect_pc==ledger[token].next_pc,"B4_RECOVERY","redirect target equals prescribed branch result");
            while(active.size()!=0&&active[active.size()-1]>token)begin
              drop=active.pop_back();ledger[drop].alive=0;
            end
          end
        end else stale_count++;
      end
      if(trap_this_edge)require(redirect_pc==trap_target,"B4_TRAP","trap redirect target equals precise fault next PC");
      if(flush)while(active.size()!=0)begin drop=active.pop_back();ledger[drop].alive=0;end
      require(redirect==expect_redirect,"B4_RECOVERY","branch redirect presence matches accepted result");
      for(int p=0;p<FU_COUNT;p++)begin
        observed=iq[p];
        if(held_previous[p].valid&&ledger.exists(held_previous[p].token)&&ledger[held_previous[p].token].alive)
          require(observed==held_previous[p],"B4_HELD","held unit request preserves identity and operand bits");
        held_previous[p]='0;
        if(observed.valid&&!ir[p])held_previous[p]=observed;
        if(observed.valid&&ir[p])begin
          token=observed.token;
          require(ledger.exists(token)&&ledger[token].alive&&!ledger[token].issued,"B4_ISSUE","unique live issue ownership");
          if(p==FU_SERIAL)require(active.size()!=0&&token==active[0],"B4_SERIAL","irreversible serial request is actual oldest live instruction");
          require(observed.uop==ledger[token].uop,"B4_ISSUE","issued instruction identity");
          if(mutation=="operand"&&!mutation_used&&observed.uop.source_used!=0)begin observed.operand[0]^=1;mutation_used=1;end
          require(observed.operand==ledger[token].operands&&observed.source_token==ledger[token].sources,"B4_OPERAND","issued values and versions match independent youngest-older ledger");
          for(int s=0;s<3;s++)if(ledger[token].sources[s]!=0)
            require(ledger[ledger[token].sources[s]].done,"B4_OPERAND","pending source cannot issue before durable response");
          ledger[token].issued=1;ledger[token].port_id=p;issues++;
        end
      end
      for(int lane=0;lane<2;lane++)begin
        require(sa[lane].valid==(dv[lane]&&dr[lane]),"B4_PREFIX","allocation equals accepted handshake");
        if(sa[lane].valid)begin
          require(lane==0||sa[0].valid,"B4_PREFIX","lane one requires accepted lane zero");
          token=sa[lane].token;require(!ledger.exists(token),"B4_OWNER","allocation token never reused within reset epoch");
          rec='0;rec.alive=1;rec.uop=di[lane];rec.port_id=-1;
          require(sa[lane].uop==di[lane],"B4_PREFIX","allocation preserves offered instruction");
          for(int s=0;s<3;s++)if(rec.uop.source_used[s])begin
            source=youngest(rec.uop.source_fp[s],int'(rec.uop.source_reg[s]));rec.sources[s]=source;
            rec.operands[s]=source!=0?ledger[source].value:(rec.uop.source_fp[s]?af[rec.uop.source_reg[s]]:ax[rec.uop.source_reg[s]]);
            rec.physical_sources[s]=8'(mapped(rec.uop.source_fp[s],int'(rec.uop.source_reg[s])));
          end
          require(sa[lane].source_token==rec.sources,"B4_SOURCE","accepted source tokens follow program age and namespace");
          rec.value=wanted_value(rec.uop,rec.operands);rec.next_pc=rec.uop.pc+4;
          if(rec.uop.fault)begin rec.fault=1;rec.done=1;rec.issued=1;rec.cause=rec.uop.cause;rec.tval=rec.uop.tval;rec.next_pc=rec.uop.pc;end
`ifdef CPU10_B3
          if(writes(rec.uop))begin
            int p;
            p=-1;
            for(int k=0;k<REGS;k++)if(p<0&&!physical_used(rec.uop.destination_fp,k))p=k;
            rec.physical=8'(p);rec.stale=8'(mapped(rec.uop.destination_fp,int'(rec.uop.destination)));
            require(p>=0&&sa[lane].physical_destination==rec.physical&&sa[lane].stale_destination==rec.stale,"B4_PHYSICAL","atomic lowest-free allocation and preceding map identity");
          end else require(sa[lane].physical_destination==0,"B4_PHYSICAL","zero and no-destination operations allocate no physical location");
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
    require(empty,"B4_RESET","empty reset epoch");
  endtask
  task automatic send_one(input uop_t u,output logic[63:0] token);
    dv=1;di[0]=u;di[1]='0;step();dv=0;
    require(sa[0].valid&&!sa[1].valid,"B4_SEND","single offered instruction accepted");
    token=sa[0].token;
  endtask
  task automatic wait_issue(input logic[63:0] token);
    int n;
    n=0;while(!ledger[token].issued&&n<20)begin step();n++;end
    require(ledger[token].issued,"B4_PROGRESS","available ready operation issues within bounded queue scan");
  endtask
  task automatic offer(input logic[63:0] token,input bit branch=0);
    int p;
    require(ledger[token].issued,"B4_TEST_PROTOCOL","test offers only accepted request responses");
    p=ledger[token].port_id;require(!rq[p].valid,"B4_TEST_PROTOCOL","one held external result per port");
    rq[p]='0;rq[p].valid=1;rq[p].token=token;rq[p].value=ledger[token].value;
    ledger[token].next_pc=ledger[token].uop.pc+(branch?64:4);
    rq[p].next_pc=ledger[token].next_pc;
    rq[p].interrupt_taken=ledger[token].uop.interrupt_taken;rq[p].fault=ledger[token].fault;rq[p].cause=ledger[token].cause;rq[p].tval=ledger[token].tval;rq[p].flags=ledger[token].flags;
    rq[p].mem_valid=ledger[token].mem_valid;rq[p].mem_write=ledger[token].mem_write;
    rq[p].mem_addr=ledger[token].mem_addr;rq[p].mem_rdata=ledger[token].mem_rdata;rq[p].mem_wdata=ledger[token].mem_wdata;rq[p].mem_mask=ledger[token].mem_mask;
  endtask
  task automatic complete(input logic[63:0] token,input bit branch=0);
    int p;
    wait_issue(token);p=ledger[token].port_id;offer(token,branch);step();
    require(seen_rr[p],"B4_TEST_PROTOCOL","uncontended external result accepted");rq[p]='0;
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
    require(empty&&active.size()==0,"B4_DRAIN","all surviving work retires");commit_ready=0;
  endtask
  task automatic seed_name(input bit fp,input int regno,output logic[63:0] value);
    logic[63:0] token;
    send_one(op(fp?OP_FP:OP_ALU,regno,fp),token);complete(token);drain();
    value=fp?af[regno]:ax[regno];require(value!=0,"B4_SEED","old architectural value differs from reset");
  endtask
  task automatic cell_done(input string id,input string key);
    require(active.size()==0,"B4_CELL","cell ends with all surviving work independently checked");
    $display("CPU%02d_BACKLOG4_CELL id=%s key=%s checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d",CPU,id,key,checks,cycles,allocations,issues,completions,retirements);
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


  task automatic serial_matrix;
    logic[63:0] older,mem,young,irqtoken;
    uop_t u;
    for(int kind=0;kind<4;kind++)for(int older_kind=0;older_kind<3;older_kind++)
    for(int event_kind=0;event_kind<3;event_kind++)for(int arithmetic_done=0;arithmetic_done<2;arithmetic_done++)
    for(int delay_select=0;delay_select<2;delay_select++)begin
      current=$sformatf("memory=%0d:older=%0d:event=%0d:arithmetic=%0d:delay=%0d",kind,older_kind,event_kind,arithmetic_done,delay_select);
      reset_core();
      send_one(op(older_kind==0?OP_ALU:(older_kind==1?OP_MDU:OP_FP),10,older_kind==2),older);
      u=op(OP_SERIAL,kind%2==0?11:-1);u.insn=kind%2==0?32'h0005b583:32'h00b5b023;u.raw=u.insn;
      send_one(u,mem);send_one(op(OP_ALU,12),young);
      wait_issue(older);wait_issue(young);
      if(arithmetic_done!=0)complete(young);
      repeat(delay_select!=0?7:1)begin
        step();require(!ledger[mem].issued,"B4_SERIAL","memory/device operation waits behind unresolved older arithmetic");
      end
      require(ledger[young].done==bit'(arithmetic_done),"B4_ARITHMETIC","completed arithmetic domain actually reached");
      complete(older);commit_ready=1;
      wait_issue(mem);require(ledger[older].retired,"B4_SERIAL","older instruction retired before serial authorization");
      ledger[mem].mem_valid=1;ledger[mem].mem_write=bit'(kind%2);ledger[mem].mem_mask=8'hff;
      ledger[mem].mem_addr=kind>=2?64'h10000000:64'h80004000;
      ledger[mem].mem_rdata=64'h1122334455667788;ledger[mem].mem_wdata=ledger[mem].value;
      if(event_kind==1)begin ledger[mem].fault=1;ledger[mem].cause=kind%2==0?5:7;ledger[mem].tval=ledger[mem].mem_addr;end
      complete(mem);drain();
      if(event_kind==1)require(!ledger[young].retired,"B4_PRECISE","memory fault kills completed and incomplete younger arithmetic");
      else require(ledger[young].retired,"B4_PRECISE","successful memory preserves younger arithmetic");
      if(event_kind==2)begin
        // Integrated frontend drains before offering its interrupt uop. The
        // actual IRQ input and drain sequence is also checked in core_tb.
        u=op(OP_SERIAL,-1);u.fault=1;u.interrupt_taken=1;u.cause=64'h800000000000000b;u.serializing=1;
        send_one(u,irqtoken);drain();require(ledger[irqtoken].retired,"B4_INTERRUPT","interrupt precisely commits after drained memory");
      end
      cell_done($sformatf("CPU%02d-V011",CPU),current);
    end
  endtask
  task automatic store_matrix;
    logic[63:0] branch,address_producer,data_producer,store_token,load_token,device_token,dummy;
    uop_t u;
    for(int readiness=0;readiness<4;readiness++)for(int alias_kind=0;alias_kind<2;alias_kind++)
    for(int mmio=0;mmio<3;mmio++)for(int squash=0;squash<2;squash++)for(int delay_select=0;delay_select<2;delay_select++)begin
      current=$sformatf("ready=%0d:alias=%0d:mmio=%0d:squash=%0d:delay=%0d",readiness,alias_kind,mmio,squash,delay_select);
      reset_core();address_producer=0;data_producer=0;device_token=0;
      if((readiness&1)==0)seed_name(0,1,dummy);
      if((readiness&2)==0)seed_name(0,2,dummy);
      send_one(op(OP_CONTROL,-1),branch);
      if((readiness&1)!=0)send_one(op(OP_MDU,1),address_producer);
      if((readiness&2)!=0)send_one(op(OP_ALU,2),data_producer);
      u=op(OP_SERIAL,-1);u.source_used=3;u.source_reg[0]=1;u.source_reg[1]=2;u.insn=32'h0020b023;u.raw=u.insn;send_one(u,store_token);
      u=op(OP_SERIAL,11,0,1,1);u.insn=alias_kind!=0?32'h0000b583:32'h0080b583;u.raw=u.insn;send_one(u,load_token);
      if(mmio!=0)begin u=op(OP_SERIAL,mmio==1?12:-1);u.insn=mmio==1?32'h0006b603:32'h00c6b023;u.raw=u.insn;send_one(u,device_token);end
      wait_issue(branch);
      require(!ledger[store_token].issued&&!ledger[load_token].issued,"B4_STORE_ORDER","available stations cannot authorize younger memory");
      if(address_producer!=0)complete(address_producer);
      if(data_producer!=0)complete(data_producer);
      repeat(delay_select!=0?7:1)begin step();require(!ledger[store_token].issued,"B4_STORE_ORDER","ready store waits behind unresolved branch");end
      complete(branch,bit'(squash));commit_ready=1;
      if(squash!=0)begin
        drain();require(!ledger[store_token].issued&&!ledger[load_token].issued,"B4_SQUASH","squashed load/store has no accepted unit request");
        if(device_token!=0)require(!ledger[device_token].issued,"B4_SQUASH","squashed MMIO has no accepted unit request");
      end else begin
        wait_issue(store_token);
        repeat(delay_select!=0?7:1)begin step();require(!ledger[load_token].issued,"B4_STORE_ORDER","load waits for accepted store response and retirement regardless of alias");end
        ledger[store_token].mem_valid=1;ledger[store_token].mem_write=1;ledger[store_token].mem_addr=64'h80004000;
        ledger[store_token].mem_mask=8'hff;ledger[store_token].mem_wdata=ledger[store_token].operands[1];complete(store_token);
        wait_issue(load_token);require(ledger[store_token].retired,"B4_STORE_ORDER","load issue follows older store retirement");
        ledger[load_token].mem_valid=1;ledger[load_token].mem_addr=alias_kind!=0?64'h80004000:64'h80004008;
        ledger[load_token].mem_mask=8'hff;ledger[load_token].mem_rdata=alias_kind!=0?ledger[store_token].mem_wdata:64'h0123456789abcdef;complete(load_token);
        if(device_token!=0)begin
          wait_issue(device_token);require(ledger[load_token].retired,"B4_STORE_ORDER","device issue is the safe oldest boundary");
          ledger[device_token].mem_valid=1;ledger[device_token].mem_write=mmio==2;ledger[device_token].mem_addr=64'h10000000;
          ledger[device_token].mem_mask=8'hff;ledger[device_token].mem_wdata=ledger[device_token].value;complete(device_token);
        end
        drain();
      end
      cell_done($sformatf("CPU%02d-V011",CPU),current);
    end
  endtask
  initial begin
    rst_n=0;dv=0;ir=0;commit_ready=0;flush=0;di[0]='0;di[1]='0;
    for(int p=0;p<FU_COUNT;p++)rq[p]='0;
    void'($value$plusargs("MUTATE=%s",mutation));@(negedge clk);
    if(CPU==9)store_matrix();else serial_matrix();
    require(cells==(CPU==9?96:144),"B4_CAMPAIGN","complete finite interaction product");
    require(mutation=="","B4_NEGATIVE","requested checker corruption must be caught");
    $display("CPU%02d_BACKLOG4_PASS cells=%0d checks=%0d cycles=%0d allocations=%0d issues=%0d completions=%0d retirements=%0d redirects=%0d faults=%0d",CPU,cells,checks,cycles,allocations,issues,completions,retirements,redirects,fault_count);$finish;
  end
  initial begin #1000000000;$fatal(1,"B4_TIMEOUT");end
endmodule
