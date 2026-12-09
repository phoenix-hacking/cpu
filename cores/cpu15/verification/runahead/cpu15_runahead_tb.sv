`timescale 1ns/1ps
module cpu15_runahead_tb #(
  parameter int EXP_SLOTS=2, STORE_BYTES=8, STORE_WORDS=2
);
  bit c_done,p_done,s_done,q_done;
  integer c_checks,p_checks,s_checks,q_checks,c_cycles,p_cycles,s_cycles,q_cycles;
  integer c_cov,p_cov,s_cov,q_cov;
  integer seed;
  cpu15_ra_controller_test #(.E(EXP_SLOTS)) c(c_done,c_checks,c_cycles,c_cov);
  cpu15_ra_poison_test p(p_done,p_checks,p_cycles,p_cov);
  cpu15_ra_store_test #(.B(STORE_BYTES),.W(STORE_WORDS)) s(s_done,s_checks,s_cycles,s_cov);
  cpu15_ra_credits_test #(.E(EXP_SLOTS)) q(q_done,q_checks,q_cycles,q_cov);
  initial begin
    seed=1; void'($value$plusargs("SEED=%d",seed));
    $display("CPU15_RA_BEGIN seed=%0d explore_slots=%0d store_bytes=%0d store_words=%0d",seed,EXP_SLOTS,STORE_BYTES,STORE_WORDS);
    wait(c_done && p_done && s_done && q_done);
    $display("CPU15_RA_PASS seed=%0d checks=%0d cycles=%0d coverage_hit=%0d coverage_defined=%0d",seed,
      c_checks+p_checks+s_checks+q_checks,c_cycles+p_cycles+s_cycles+q_cycles,
      c_cov+p_cov+s_cov+q_cov,94+2*(1<<STORE_BYTES));
    $finish;
  end
  initial begin #1000000; $fatal(1,"CPU15_RA_TIMEOUT"); end
endmodule

// Independent module-level checkers deliberately share one native test source.
/* verilator lint_off DECLFILENAME */
module cpu15_ra_store_test #(parameter int B=8,W=2)
  (output bit done,output integer checks,cycles,covered);
  localparam int A=12,CW=128,M=1<<B,C=2*M+8;
  typedef bit[CW-1:0] context_t;
  typedef bit[CW+A-1:0] key_t;
  logic clk=0,rst_n=0,active_i=1,clear_i=0;
  context_t context_i;
  logic store_valid_i,store_ready_o,store_accepted_o,store_rejected_o,eviction_o;
  logic [A-1:0] store_address_i,load_address_i;
  logic store_address_poison_i,load_valid_i,load_address_poison_i,load_invalid_o,load_complete_o;
  logic [B-1:0] store_mask_i,store_poison_i,load_mask_i,forward_mask_o,poison_mask_o,miss_mask_o;
  logic [B*8-1:0] store_data_i,load_data_o;
  cpu15_runahead_temp_store #(.WORDS(W),.BYTES(B),.ADDR_W(A),.CONTEXT_W(CW)) dut(.*);
  byte unsigned bytes_by_address[key_t];bit unknown_by_address[key_t];
  bit hit[C],last_store,last_complete,last_invalid,last_eviction;
  bit[B-1:0] last_forward,last_poison,last_miss;
  int unsigned random_state;integer seed;
  covergroup observed_cg with function sample(int id);
    event_seen:coverpoint id {bins events[]={[0:C-1]};illegal_bins invalid=default;}
  endgroup
  observed_cg coverage=new;
  function automatic int unsigned random_word;
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;return random_state;
  endfunction
  task automatic check(bit condition,string message);
    checks++;if(!condition)$fatal(1,"CPU15_RA_TEMP_BYTES %s",message);
  endtask
  task automatic observe(int id,string name);
    check(id>=0&&id<C,"coverage index");if(!hit[id])$display("CPU15_RA_COVER store.%0d %s",id,name);
    hit[id]=1;coverage.sample(id);
  endtask
  task automatic defaults;
    store_valid_i=0;load_valid_i=0;store_address_poison_i=0;load_address_poison_i=0;
    store_mask_i='1;load_mask_i='1;store_poison_i='0;
  endtask
  task automatic step;
    bit accept,invalid,overflow,evicted;bit[B-1:0] forwards,poisons,misses;bit[B*8-1:0] data;
    int address;key_t key,victims[$];
    #2;forwards=0;poisons=0;misses=0;data=0;overflow=0;evicted=0;
    for(int b=0;b<B;b++)if(store_mask_i[b]&&int'(store_address_i)+b>=(1<<A))overflow=1;
    accept=rst_n&&active_i&&!clear_i&&store_valid_i&&store_mask_i!='0&&!store_address_poison_i&&!overflow;
    overflow=0;for(int b=0;b<B;b++)if(load_mask_i[b]&&int'(load_address_i)+b>=(1<<A))overflow=1;
    invalid=load_valid_i&&(load_address_poison_i||overflow||load_mask_i=='0);
    if(rst_n&&active_i&&!clear_i&&load_valid_i&&!invalid)for(int b=0;b<B;b++)if(load_mask_i[b])begin
      key={context_i,A'(int'(load_address_i)+b)};
      if(bytes_by_address.exists(key)!=0)begin
        if(unknown_by_address[key])poisons[b]=1;
        else begin forwards[b]=1;data[b*8+:8]=bytes_by_address[key];end
      end else misses[b]=1;
    end
    if(rst_n)begin
      check(store_accepted_o==accept,"store acceptance/invalid address");
      check(load_data_o==data&&forward_mask_o==forwards&&poison_mask_o==poisons&&miss_mask_o==misses,"independent byte-address dictionary");
      check(load_invalid_o==invalid,"invalid load classification");
      check(load_complete_o==(rst_n&&active_i&&!clear_i&&load_valid_i&&!invalid&&forwards==load_mask_i),"complete forwarding requires every requested known byte");
    end
    // The model stores individual byte keys and removes conflicting resident
    // lines by address arithmetic. It never reads DUT tags, ways or masks.
    if(!rst_n||clear_i)begin bytes_by_address.delete();unknown_by_address.delete();end
    else if(accept)for(int b=0;b<B;b++)if(store_mask_i[b])begin
      address=int'(store_address_i)+b;victims.delete();
      foreach(bytes_by_address[k])begin
        if((int'(k[A-1:0])/B)%W==(address/B)%W &&
           (k[CW+A-1:A]!=context_i || int'(k[A-1:0])/B!=address/B))victims.push_back(k);
      end
      if(victims.size()!=0)evicted=1;
      foreach(victims[k])begin bytes_by_address.delete(victims[k]);unknown_by_address.delete(victims[k]);end
      key={context_i,A'(address)};bytes_by_address[key]=store_data_i[b*8+:8];unknown_by_address[key]=store_poison_i[b];
    end
    if(rst_n)check(eviction_o==evicted,"temporary eviction observation");
    last_store=store_accepted_o;last_complete=load_complete_o;last_invalid=load_invalid_o;last_eviction=eviction_o;
    last_forward=forward_mask_o;last_poison=poison_mask_o;last_miss=miss_mask_o;
    clk=1;#2;clk=0;#1;cycles++;
  endtask
  task automatic clear;
    defaults();clear_i=1;step();clear_i=0;context_i=context_t'(42);
  endtask
  task automatic store(int address,bit[B-1:0] mask,bit[B-1:0] bad);
    defaults();store_valid_i=1;store_address_i=A'(address);store_mask_i=mask;store_poison_i=bad;
    for(int b=0;b<B;b++)store_data_i[b*8+:8]=8'(random_word());step();store_valid_i=0;
  endtask
  task automatic load(int address);
    defaults();load_valid_i=1;load_address_i=A'(address);step();load_valid_i=0;
  endtask
  initial begin
    done=0;checks=0;cycles=0;covered=0;seed=1;void'($value$plusargs("SEED=%d",seed));random_state=32'(seed)^32'h38fa51d9;
    check(B>=2&&B<=8&&W>=2,"test profile supports 2..8-byte words and at least two temporary lines");
    defaults();step();rst_n=1;step();
    for(int bad=0;bad<2;bad++)for(int mask=0;mask<M;mask++)begin
      clear();store('h100,'1,'0);store('h100,B'(mask),(bad!=0)?B'(mask):'0);load('h100);
      check(last_poison==((bad!=0)?B'(mask):B'(0)),"poisoned written bytes override previous known bytes");
      observe(bad*M+mask,$sformatf("byte_mask_%0h_poison_%0d",mask,bad));
    end
    clear();store('h100,'1,'0);store('h102,'1,B'('h55));load('h101);observe(2*M,"partial_overlap");
    clear();store('h100+B-1,'1,'0);load('h100+B-1);check(last_complete,"cross-line unaligned forwarding");observe(2*M+1,"cross_line");
    clear();store('h100,'1,'0);store('h100+W*B,'1,'0);check(last_eviction,"colliding temporary line eviction");load('h100);check(last_miss=='1,"evicted data is unavailable");observe(2*M+2,"eviction_unavailable");
    clear();store('h100,'1,'0);
    for(int b=0;b<CW;b++)begin context_i=context_t'(42)^(context_t'(1)<<b);load('h100);check(last_miss=='1,"complete context identity");end
    observe(2*M+3,"all_context_bits");context_i=context_t'(42);
    defaults();store_valid_i=1;store_address_i='1;store_mask_i='1;load_valid_i=1;load_address_i='1;step();
    check(!last_store&&last_invalid,"address overflow rejects entire transaction");defaults();observe(2*M+4,"address_overflow");
    store_valid_i=1;store_address_poison_i=1;store_address_i='h100;load_valid_i=1;load_address_i='h100;load_address_poison_i=1;step();
    check(!last_store&&last_invalid&&last_forward=='0,"poisoned address produces no access");defaults();observe(2*M+5,"poisoned_address");
    clear();store('h100,'1,'0);defaults();store_valid_i=1;store_address_i='h100;store_data_i='1;load_valid_i=1;load_address_i='h100;step();
    check(last_complete,"same-edge load observes previously stored bytes");defaults();load('h100);check(last_complete,"new bytes visible on following edge");observe(2*M+6,"read_before_write");
    clear();load('h100);check(last_miss=='1,"clear invalidates every temporary byte");observe(2*M+7,"clear");
    for(int i=0;i<C;i++)begin check(hit[i],$sformatf("unhit store bin %0d",i));covered++;end
    done=1;
  end
endmodule

module cpu15_ra_credits_test #(parameter int E=2)
  (output bit done,output integer checks,cycles,covered);
  localparam int OW=128,C=20;
  typedef bit[OW-1:0] token_t;
  typedef struct packed {token_t owner;bit[1:0] kind;bit killed;} obligation_t;
  logic clk=0,rst_n=0,explore_enable_i=1,cancel_explore_i,cancel_all_i;
  logic trigger_valid_i,demand_valid_i,explore_valid_i,trigger_ready_o,demand_ready_o,explore_ready_o;
  token_t trigger_owner_i,demand_owner_i,explore_owner_i,admission_owner_o,response_owner_i;
  logic admission_valid_o,response_valid_i,response_allow_i,response_ready_o,response_accepted_o,response_rejected_o,response_killed_o;
  logic[1:0] admission_class_o,response_class_o;
  logic[$clog2(E+3)-1:0] outstanding_o;
  logic[$clog2(E+1)-1:0] exploration_outstanding_o;
  logic trigger_credit_free_o,demand_credit_free_o;
  cpu15_runahead_credits #(.EXP_SLOTS(E),.OWNER_W(OW)) dut(.*);
  obligation_t obligations[$];bit prefer_demand,hit[C];integer serial=20000;
  bit last_admit,last_response,last_killed;bit[1:0] last_class;
  covergroup observed_cg with function sample(int id);
    event_seen:coverpoint id {bins events[]={[0:C-1]};illegal_bins invalid=default;}
  endgroup
  observed_cg coverage=new;
  task automatic check(bit condition,string message);
    checks++;if(!condition)$fatal(1,"CPU15_RA_RESERVATION %s",message);
  endtask
  task automatic observe(int id,string name);
    check(id>=0&&id<C,"coverage index");if(!hit[id])$display("CPU15_RA_COVER credits.%0d %s",id,name);
    hit[id]=1;coverage.sample(id);
  endtask
  task automatic defaults;
    trigger_valid_i=0;demand_valid_i=0;explore_valid_i=0;response_valid_i=0;
    response_allow_i=1;cancel_explore_i=0;cancel_all_i=0;
  endtask
  task automatic step;
    int counts[3],choice,ri;bit dt,dd,de,et,ed,ee;token_t owner;obligation_t item;
    #2;for(int c=0;c<3;c++)counts[c]=0;dt=0;dd=0;de=0;
    foreach(obligations[k])begin
      counts[int'(obligations[k].kind)]++;
      dt|=obligations[k].owner==trigger_owner_i;dd|=obligations[k].owner==demand_owner_i;de|=obligations[k].owner==explore_owner_i;
    end
    et=rst_n&&!cancel_all_i&&trigger_valid_i&&counts[0]==0&&!dt;
    ed=rst_n&&!cancel_all_i&&demand_valid_i&&counts[1]==0&&!dd;
    ee=rst_n&&!cancel_all_i&&!cancel_explore_i&&explore_enable_i&&explore_valid_i&&counts[2]<E&&!de;
    choice=-1;if(et&&ed)choice=prefer_demand?1:0;else if(et)choice=0;else if(ed)choice=1;else if(ee)choice=2;
    owner=(choice==0)?trigger_owner_i:((choice==1)?demand_owner_i:explore_owner_i);
    if(rst_n)begin
      check(int'(outstanding_o)==obligations.size()&&int'(exploration_outstanding_o)==counts[2],"independent outstanding-owner ledger");
      check(trigger_credit_free_o==(counts[0]==0)&&demand_credit_free_o==(counts[1]==0),"reserved critical credits");
      check(admission_valid_o==(choice>=0)&&trigger_ready_o==(choice==0)&&demand_ready_o==(choice==1)&&explore_ready_o==(choice==2),"reservation and arbitration grant");
      if(choice>=0)check(admission_class_o==2'(choice)&&admission_owner_o==owner,"admission identity/class");
      foreach(obligations[k])if(cancel_all_i||(cancel_explore_i&&obligations[k].kind==2))obligations[k].killed=1;
      if(choice>=0)begin item.owner=owner;item.kind=2'(choice);item.killed=0;obligations.push_back(item);if(choice<2)prefer_demand=choice==0;end
      ri=-1;foreach(obligations[k])if(obligations[k].owner==response_owner_i)ri=k;
      check(response_accepted_o==(response_valid_i&&response_allow_i&&ri>=0),"exact accepted response identity");
      check(response_rejected_o==(response_valid_i&&response_allow_i&&ri<0),"stale response rejection");
      if(response_accepted_o)begin
        check(response_class_o==obligations[ri].kind&&response_killed_o==obligations[ri].killed,"canceled response remains owned until drained");obligations.delete(ri);
      end
    end else begin obligations.delete();prefer_demand=0;end
    last_admit=admission_valid_o;last_class=admission_class_o;last_response=response_accepted_o;last_killed=response_killed_o;
    clk=1;#2;clk=0;#1;cycles++;
  endtask
  task automatic offer(int kind);
    defaults();serial++;
    case(kind)0:begin trigger_valid_i=1;trigger_owner_i=token_t'(serial);end
      1:begin demand_valid_i=1;demand_owner_i=token_t'(serial);end
      2:begin explore_valid_i=1;explore_owner_i=token_t'(serial);end endcase
    step();check(last_admit&&int'(last_class)==kind,"requested free class admitted");defaults();
  endtask
  task automatic drain;
    defaults();while(obligations.size()!=0)begin response_owner_i=obligations[$].owner;response_valid_i=1;step();check(last_response,"owned response drains");end
    defaults();
  endtask
  task automatic cold;
    check(obligations.size()==0,"cold reset requires transport quiescence");defaults();rst_n=0;step();rst_n=1;step();
  endtask
  initial begin
    done=0;checks=0;cycles=0;covered=0;defaults();cold();check(E>=2,"distinct empty/near/full test profile");
    for(int budget=0;budget<3;budget++)for(int present=0;present<4;present++)begin
      int count;cold();count=(budget==0)?0:((budget==1)?E-1:E);repeat(count)offer(2);
      defaults();serial+=3;trigger_valid_i=1'(present&1);demand_valid_i=1'((present>>1)&1);explore_valid_i=1;
      trigger_owner_i=token_t'(serial);demand_owner_i=token_t'(serial)+token_t'(1);explore_owner_i=token_t'(serial)+token_t'(2);
      step();observe(budget*4+present,$sformatf("budget_%0d_critical_presence_%0d",budget,present));drain();
    end
    cold();repeat(E)offer(2);defaults();serial+=2;trigger_valid_i=1;demand_valid_i=1;trigger_owner_i=token_t'(serial);demand_owner_i=token_t'(serial)+token_t'(1);
    response_valid_i=1;response_owner_i=trigger_owner_i;step();check(last_admit&&last_class==0&&last_response,"first critical service");
    serial++;trigger_owner_i=token_t'(serial)+token_t'(2);response_valid_i=0;step();check(last_admit&&last_class==1,"demand service at maximum exploration pressure");observe(12,"bounded_critical_fairness");drain();
    offer(0);defaults();demand_valid_i=1;demand_owner_i=obligations[0].owner;step();check(!last_admit,"duplicate owner across classes");defaults();observe(13,"duplicate_owner");
    for(int b=0;b<OW;b++)begin response_valid_i=1;response_owner_i=obligations[0].owner^(token_t'(1)<<b);step();check(!last_response,"all owner bits reject stale responses");end
    defaults();observe(14,"all_owner_bits");response_valid_i=1;response_owner_i=obligations[0].owner;response_allow_i=0;
    repeat(3)begin step();check(!last_response&&obligations.size()==1,"held response retains credit");end
    response_allow_i=1;step();check(last_response,"finite response backpressure released");defaults();observe(15,"response_backpressure");
    repeat(E)offer(2);offer(0);offer(1);cancel_explore_i=1;step();defaults();drain();observe(16,"cancel_exploration_only");
    offer(2);offer(0);offer(1);cancel_all_i=1;trigger_valid_i=1;response_allow_i=0;repeat(2)begin step();check(!last_admit&&obligations.size()==3,"warm cancellation holds every obligation");end
    defaults();drain();observe(17,"cancel_all_drain");
    offer(2);cancel_explore_i=1;response_valid_i=1;response_owner_i=obligations[0].owner;step();check(last_response&&last_killed,"same-edge cancellation classifies response killed");defaults();observe(18,"cancel_response_coincidence");
    for(int kind=0;kind<3;kind++)begin
      defaults();serial++;case(kind)0:begin trigger_valid_i=1;trigger_owner_i=token_t'(serial);end
        1:begin demand_valid_i=1;demand_owner_i=token_t'(serial);end
        2:begin explore_valid_i=1;explore_owner_i=token_t'(serial);end endcase
      response_valid_i=1;response_owner_i=token_t'(serial);step();check(last_admit&&last_response&&obligations.size()==0,"same-edge admission/response leaves no credit debt");
      defaults();response_valid_i=1;response_owner_i=token_t'(serial);step();check(!last_response,"duplicate terminal response rejected");
    end
    defaults();observe(19,"zero_latency_and_terminal_reuse");
    for(int i=0;i<C;i++)begin check(hit[i],$sformatf("unhit credit bin %0d",i));covered++;end
    done=1;
  end
endmodule

module cpu15_ra_poison_test(output bit done,output integer checks,cycles,covered);
  localparam int R=16,OW=128,X=64,C=23;
  typedef bit[OW-1:0] token_t;
  logic clk=0,rst_n=0,active_i=1,clear_i=0,alloc_valid_i=0;
  logic [3:0] alloc_index_i,source0_index_i,source1_index_i,destination_index_i;
  token_t alloc_owner_i,source0_owner_i,source1_owner_i,destination_owner_i;
  logic [X-1:0] alloc_value_i,immediate_i,result_value_o;
  logic alloc_poison_i,execute_valid_i,execute_ready_o,execute_accepted_o,execute_rejected_o;
  logic [1:0] operation_i;
  logic source0_used_i,source1_used_i,force_poison_i,destination_write_i;
  logic result_poison_o,address_request_o,branch_valid_o,branch_taken_o;
  cpu15_runahead_poison_map #(.REGS(R),.OWNER_W(OW),.XLEN(X)) dut(.*);
  token_t identities[R];bit available[R];bit [X-1:0] values[R];
  // A set of unavailable ancestors, rather than a copy of DUT poison bits.
  bit[255:0] ancestry[R];bit hit[C];integer serial=10000;
  bit last_accept,last_poison,last_address,last_branch,last_taken;
  covergroup observed_cg with function sample(int id);
    event_seen:coverpoint id {bins events[]={[0:C-1]};illegal_bins invalid=default;}
  endgroup
  observed_cg coverage=new;
  task automatic check(bit condition,string message);
    checks++;if(!condition)$fatal(1,"CPU15_RA_POISON %s",message);
  endtask
  task automatic observe(int id,string name);
    check(id>=0&&id<C,"coverage index");if(!hit[id])$display("CPU15_RA_COVER poison.%0d %s",id,name);
    hit[id]=1;coverage.sample(id);
  endtask
  task automatic defaults;
    alloc_valid_i=0;execute_valid_i=0;source0_used_i=1;source1_used_i=1;
    force_poison_i=0;destination_write_i=1;operation_i=0;immediate_i=0;
  endtask
  task automatic step;
    bit accept;bit[255:0] origins;bit[X-1:0] a,b,result;
    #2;
    origins='0;a=0;b=immediate_i;
    if(source0_used_i)begin
      if(!available[source0_index_i]||identities[source0_index_i]!=source0_owner_i||
         (alloc_valid_i&&alloc_index_i==source0_index_i))origins[255]=1;
      else begin origins|=ancestry[source0_index_i];a=values[source0_index_i];end
    end
    if(source1_used_i)begin
      if(!available[source1_index_i]||identities[source1_index_i]!=source1_owner_i||
         (alloc_valid_i&&alloc_index_i==source1_index_i))origins[255]=1;
      else begin origins|=ancestry[source1_index_i];b=values[source1_index_i];end
    end
    if(force_poison_i)origins[254]=1;
    accept=rst_n&&active_i&&!clear_i&&execute_valid_i&&(!destination_write_i||
      (available[destination_index_i]&&identities[destination_index_i]==destination_owner_i&&
       !(alloc_valid_i&&alloc_index_i==destination_index_i)));
    result=(operation_i==1)?(a^b):((operation_i==2)?X'(a==b):a+b);
    if(origins!='0)result=0;
    if(rst_n)begin
      check(execute_accepted_o==accept,"complete destination ownership");
      if(accept)begin
        check(result_poison_o==(origins!='0),"transitive unavailable-ancestor propagation");
        check(result_value_o==result,"independent arithmetic result");
        check(address_request_o==(operation_i==3&&origins=='0),"no invented address request");
        check(branch_valid_o==(operation_i==2&&origins=='0),"poisoned branch cannot redirect");
        check(branch_taken_o==(operation_i==2&&origins=='0&&a==b),"known branch decision");
      end else check(!address_request_o&&!branch_valid_o,"rejected execution cannot request or branch");
    end
    last_accept=accept;last_poison=result_poison_o;last_address=address_request_o;last_branch=branch_valid_o;last_taken=branch_taken_o;
    if(!rst_n||clear_i)for(int i=0;i<R;i++)begin available[i]=0;ancestry[i]='0;values[i]=0;identities[i]=0;end
    else if(active_i)begin
      if(accept&&destination_write_i)begin values[destination_index_i]=result;ancestry[destination_index_i]=origins;end
      if(alloc_valid_i)begin
        available[alloc_index_i]=1;identities[alloc_index_i]=alloc_owner_i;values[alloc_index_i]=alloc_value_i;
        ancestry[alloc_index_i]='0;if(alloc_poison_i)ancestry[alloc_index_i][int'(alloc_index_i)]=1;
      end
    end
    clk=1;#2;clk=0;#1;cycles++;
  endtask
  task automatic seed_reg(int index,bit bad,bit[63:0] value);
    defaults();serial++;alloc_valid_i=1;alloc_index_i=4'(index);alloc_owner_i=token_t'(serial);
    alloc_poison_i=bad;alloc_value_i=value;step();alloc_valid_i=0;
  endtask
  task automatic run_op(int op,int a,int b,int dest,bit write_dest);
    defaults();execute_valid_i=1;operation_i=2'(op);source0_index_i=4'(a);source1_index_i=4'(b);
    source0_owner_i=identities[a];source1_owner_i=identities[b];destination_write_i=write_dest;
    destination_index_i=4'(dest);destination_owner_i=identities[dest];step();execute_valid_i=0;
  endtask
  initial begin
    done=0;checks=0;cycles=0;covered=0;defaults();step();rst_n=1;step();
    for(int depth_kind=0;depth_kind<3;depth_kind++)for(int kind=0;kind<3;kind++)for(int independent=0;independent<2;independent++)begin
      int depth,last,op;depth=(depth_kind==0)?1:((depth_kind==1)?2:6);last=1;
      clear_i=1;step();clear_i=0;seed_reg(0,0,64'h120);seed_reg(1,1,0);
      for(int n=0;n<depth-1;n++)begin seed_reg(n+2,0,0);run_op(n%2,0,last,n+2,1);check(last_poison,"poison chain");last=n+2;end
      seed_reg(12,0,0);op=(kind==0)?0:((kind==1)?2:3);
      run_op(op,0,last,12,1);check(last_accept&&last_poison&&!last_address&&!last_branch,"poisoned final consumer");
      if(independent!=0)begin run_op(3,0,0,0,0);check(last_address&&!last_poison,"independent valid address progresses");end
      observe(depth_kind*6+kind*2+independent,$sformatf("depth_%0d_kind_%0d_independent_%0d",depth,kind,independent));
    end
    seed_reg(0,0,9);seed_reg(1,0,9);seed_reg(2,0,0);
    for(int bit_index=0;bit_index<OW;bit_index++)begin
      defaults();execute_valid_i=1;operation_i=3;source0_index_i=0;source0_owner_i=identities[0]^(token_t'(1)<<bit_index);
      source1_index_i=1;source1_owner_i=identities[1];destination_index_i=2;destination_owner_i=identities[2];step();
      check(last_poison&&!last_address,"full source identity");
    end
    execute_valid_i=0;observe(18,"all_source_owner_bits");
    defaults();execute_valid_i=1;destination_index_i=2;destination_owner_i=identities[2]^token_t'(1);step();
    check(!last_accept&&execute_rejected_o,"stale destination cannot overwrite");execute_valid_i=0;observe(19,"stale_destination");
    defaults();execute_valid_i=1;operation_i=3;source0_index_i=0;source0_owner_i=identities[0];source1_index_i=1;source1_owner_i=identities[1];
    destination_index_i=2;destination_owner_i=identities[2];alloc_valid_i=1;alloc_index_i=0;alloc_owner_i=token_t'(70000);alloc_poison_i=0;alloc_value_i=44;
    step();check(last_poison&&!last_address,"same-edge source reallocation invalidates operand");defaults();observe(20,"same_edge_source_reallocation");
    clear_i=1;step();clear_i=0;defaults();execute_valid_i=1;destination_write_i=0;operation_i=3;step();
    check(last_poison&&!last_address,"cleared map suppresses stale operands");defaults();observe(21,"clear_invalidates_ancestry");
    seed_reg(0,0,9);seed_reg(1,0,9);run_op(2,0,1,0,0);check(last_branch&&last_taken,"known equality branch");
    seed_reg(1,0,3);seed_reg(2,0,0);run_op(1,0,1,2,1);check(!last_poison,"known XOR result");
    run_op(2,0,1,0,0);check(last_branch&&!last_taken,"known unequal branch");
    defaults();execute_valid_i=1;source0_index_i=0;source0_owner_i=identities[0];source1_index_i=1;source1_owner_i=identities[1];
    destination_index_i=2;destination_owner_i=identities[2];force_poison_i=1;operation_i=3;step();check(last_poison&&!last_address,"forced unavailable value");defaults();observe(22,"known_datapath_and_branch");
    for(int i=0;i<C;i++)begin check(hit[i],$sformatf("unhit poison bin %0d",i));covered++;end
    done=1;
  end
endmodule

module cpu15_ra_controller_test #(parameter int E=2)
  (output bit done,output integer checks,cycles,covered);
  localparam int OW=128,IW=256,C=43;
  typedef bit[OW-1:0] token_t;
  logic clk=0,rst_n=0,enable_i,entry_valid_i;
  logic entry_at_head_i,entry_long_latency_i,entry_restartable_i,entry_domain_ok_i;
  token_t entry_owner_i,checkpoint_owner_o,checkpoint_ack_owner_i,trigger_owner_i;
  token_t explore_owner_i,response_owner_i,restore_owner_o;
  logic [63:0] entry_pc_i,restore_pc_o;
  logic entry_ready_o,cancel_i,warm_reset_i,budget_stop_i,warm_reset_done_o;
  logic checkpoint_valid_o,checkpoint_ready_i,checkpoint_ack_valid_i,checkpoint_ack_ready_o;
  logic checkpoint_ack_accepted_o,checkpoint_ack_rejected_o,trigger_valid_i,trigger_ready_o;
  logic trigger_accepted_o,trigger_rejected_o,response_allow_i,explore_valid_i,explore_ready_o;
  logic response_valid_i,response_ready_o,response_accepted_o,response_rejected_o;
  logic pseudo_valid_i,pseudo_ready_o,pseudo_accepted_o,restore_valid_o,restore_ready_i;
  logic normal_retire_allow_o,architectural_store_allow_o,epoch_clear_o;
  logic [IW-1:0] committed_image_i,restore_image_o;
  logic [2:0] state_o,exit_reason_o;
  logic [$clog2(E+1)-1:0] outstanding_o;
  cpu15_runahead_controller #(.OWNER_W(OW),.IMAGE_W(IW),.EXP_SLOTS(E)) dut(.*);
  token_t pending[$],m_owner;
  bit [IW-1:0] m_image,held_image;
  bit [63:0] m_pc;
  bit saved,acked,held,hit[C];
  bit last_entry,last_ack,last_trigger,last_issue,last_response,last_pseudo,last_restore;
  integer serial=100,prestate;
  covergroup observed_cg with function sample(int id);
    event_seen:coverpoint id {bins events[]={[0:C-1]};illegal_bins invalid=default;}
  endgroup
  observed_cg coverage=new;
  task automatic check(bit condition,string message);
    checks++; if(!condition)$fatal(1,"CPU15_RA_CONTROL %s",message);
  endtask
  task automatic checkpoint_check(bit condition,string message);
    checks++; if(!condition)$fatal(1,"CPU15_RA_CHECKPOINT_GATE %s",message);
  endtask
  task automatic observe(int id,string name);
    check(id>=0&&id<C,"coverage index");
    if(!hit[id])$display("CPU15_RA_COVER controller.%0d %s",id,name);
    hit[id]=1;coverage.sample(id);
  endtask
  task automatic defaults;
    enable_i=1;entry_valid_i=0;entry_at_head_i=1;entry_long_latency_i=1;
    entry_restartable_i=1;entry_domain_ok_i=1;cancel_i=0;warm_reset_i=0;budget_stop_i=0;
    checkpoint_ready_i=0;checkpoint_ack_valid_i=0;trigger_valid_i=0;
    response_allow_i=1;explore_valid_i=0;response_valid_i=0;pseudo_valid_i=0;restore_ready_i=0;
  endtask
  task automatic step;
    integer ri;
    bit expected_ack;
    #2;prestate=int'(state_o);
    last_entry=entry_valid_i&&entry_ready_o;last_ack=checkpoint_ack_accepted_o;
    last_trigger=trigger_accepted_o;last_issue=explore_valid_i&&explore_ready_o;
    last_response=response_accepted_o;last_pseudo=pseudo_accepted_o;last_restore=restore_valid_o&&restore_ready_i;
    if(rst_n)begin
      check(int'(outstanding_o)==pending.size(),"accepted-request population");
      if(state_o!=0 || last_entry || warm_reset_i || cancel_i)
        check(!normal_retire_allow_o&&!architectural_store_allow_o,"architectural event guard");
      if(state_o==2)checkpoint_check(acked,"exploration before matching checkpoint ack");
      expected_ack=checkpoint_ack_valid_i&&response_allow_i&&state_o==1&&
        (saved||(checkpoint_valid_o&&checkpoint_ready_i))&&checkpoint_ack_owner_i==m_owner;
      checkpoint_check(checkpoint_ack_accepted_o==expected_ack,"checkpoint ack identity/handshake");
      if(checkpoint_valid_o&&checkpoint_ready_i)begin m_image=committed_image_i;saved=1;end
      if(last_ack)acked=1;
      if(last_entry)begin m_owner=entry_owner_i;m_pc=entry_pc_i;saved=0;acked=0;end
      if(restore_valid_o)begin
        checkpoint_check(acked&&saved,"restore without completed checkpoint");
        check(pending.size()==0,"restore before accepted response drainage");
        check(restore_owner_o==m_owner&&restore_pc_o==m_pc&&restore_image_o==m_image,"exact checkpoint restoration");
        if(held)check(restore_image_o==held_image,"held restore payload changed");
      end
      held=restore_valid_o&&!restore_ready_i;held_image=restore_image_o;
      // Independent ordered accepted-owner queue; no DUT table-slot references.
      if(last_issue)begin
        foreach(pending[k])check(pending[k]!=explore_owner_i,"duplicate owner accepted");
        pending.push_back(explore_owner_i);
      end
      ri=-1;foreach(pending[k])if(pending[k]==response_owner_i)ri=k;
      check(response_accepted_o==(response_valid_i&&response_allow_i&&ri>=0),"response must name an accepted owner");
      check(response_rejected_o==(response_valid_i&&response_allow_i&&ri<0),"stale response diagnosis");
      if(last_response)pending.delete(ri);
    end else begin pending.delete();saved=0;acked=0;held=0;end
    clk=1;#2;clk=0;#1;cycles++;
  endtask
  task automatic cold;
    check(pending.size()==0,"cold reset requires drained transport");
    defaults();rst_n=0;step();rst_n=1;step();check(state_o==0,"cold reset state");
  endtask
  task automatic enter;
    defaults();serial++;entry_owner_i=token_t'(serial);entry_pc_i=64'(serial*4);
    committed_image_i={64'h0123456789abcdef,64'(serial),64'hfedcba9876543210,64'(serial+7)};
    entry_valid_i=1;step();check(last_entry&&state_o==1,"eligible entry accepted");entry_valid_i=0;
  endtask
  task automatic checkpoint;
    checkpoint_ack_owner_i=m_owner;
    checkpoint_ack_valid_i=1;step();check(!last_ack&&state_o==1,"early acknowledgement rejected");observe(29,"early_ack");
    checkpoint_ack_valid_i=0;step();check(checkpoint_valid_o&&state_o==1,"held checkpoint request");observe(27,"checkpoint_request_backpressure");
    checkpoint_ready_i=1;step();checkpoint_ready_i=0;committed_image_i=~committed_image_i;
    step();step();checkpoint_check(state_o==1,"capturing snapshot alone cannot start exploration");
    checkpoint_ack_valid_i=1;checkpoint_ack_owner_i=m_owner^token_t'(1<<7);step();
    check(!last_ack&&state_o==1,"wrong checkpoint ack");observe(28,"checkpoint_owner_rejection");
    checkpoint_ack_owner_i=m_owner;step();check(last_ack,"correct checkpoint ack");checkpoint_ack_valid_i=0;
  endtask
  task automatic issue_n(int n);
    for(int k=0;k<n;k++)begin serial++;explore_owner_i=token_t'(serial);explore_valid_i=1;step();check(last_issue,"exploration accepted");end
    explore_valid_i=0;
  endtask
  task automatic prepare(int target,int n);
    cold();if(target==0)return;enter();if(target==1)return;checkpoint();check(state_o==2,"exploration state");
    issue_n(n);if(target==2)return;
    budget_stop_i=1;step();budget_stop_i=0;check(state_o==3,"drain state");if(target==3)return;
    step();check(state_o==4,"restore state");
  endtask
  task automatic finish_epoch;
    if(state_o==1)checkpoint();
    if(state_o==2)begin cancel_i=1;step();cancel_i=0;end
    while(pending.size()!=0)begin response_owner_i=pending[$];response_valid_i=1;response_allow_i=1;step();check(last_response,"drained accepted owner");end
    response_valid_i=0;
    if(state_o==3)step();
    if(state_o==4)begin
      step();step();check(restore_valid_o,"held restoration");observe(32,"held_restore_image");
      restore_ready_i=1;step();check(last_restore&&state_o==0,"restore accepted");restore_ready_i=0;
    end
    check(state_o==0&&pending.size()==0,"epoch terminated after drain");
  endtask
  initial begin
    done=0;checks=0;cycles=0;covered=0;defaults();cold();
    for(int g=0;g<5;g++)begin
      entry_valid_i=1;
      case(g)0:enable_i=0;1:entry_at_head_i=0;2:entry_long_latency_i=0;3:entry_restartable_i=0;4:entry_domain_ok_i=0;endcase
      step();check(!last_entry&&state_o==0,"entry eligibility gate");observe(22+g,$sformatf("eligibility_%0d",g));defaults();
    end
    for(int st=0;st<5;st++)for(int back=0;back<2;back++)begin
      prepare(st,st==3?1:0);trigger_owner_i=(st==0)?token_t'(9000):m_owner;
      if(st==0)begin entry_owner_i=trigger_owner_i;entry_valid_i=1;end
      trigger_valid_i=1;
      if(back!=0)begin
        response_allow_i=0;if(st==0)enable_i=0;
        repeat(2)begin step();check(!last_trigger,"trigger notification backpressure");end
        response_allow_i=1;enable_i=1;
      end
      if(st==2)begin pseudo_valid_i=1;explore_valid_i=1;explore_owner_i=token_t'(9001);end
      step();check(last_trigger&&prestate==st,"trigger accepted in requested phase");
      if(st==2)begin check(!last_issue&&!last_pseudo,"trigger suppresses same-edge exploration");observe(33,"trigger_work_coincidence");end
      observe(st*2+back,$sformatf("trigger_state_%0d_backpressure_%0d",st,back));
      trigger_valid_i=0;entry_valid_i=0;pseudo_valid_i=0;explore_valid_i=0;finish_epoch();
    end
    for(int item=0;item<7;item++)begin
      int st,n;st=(item<2)?item:((item<4)?2:((item<6)?3:4));n=(item==3||item==5)?1:0;
      prepare(st,n);warm_reset_i=1;step();warm_reset_i=0;
      check(int'(outstanding_o)==n,"warm reset retains accepted obligations");
      if(n!=0)begin response_allow_i=0;repeat(3)step();check(!warm_reset_done_o,"reset cannot finish before drainage");response_allow_i=1;observe(34,"warm_reset_drains");end
      if(st==0)check(warm_reset_done_o,"idle reset acknowledgement");
      else begin finish_epoch();check(warm_reset_done_o,"reset acknowledgement follows restore");end
      observe(10+item,$sformatf("warm_reset_state_%0d_outstanding_%0d",st,n));
    end
    for(int st=0;st<5;st++)begin
      prepare(st,0);cold();trigger_valid_i=1;trigger_owner_i=m_owner;step();
      check(!last_trigger&&trigger_rejected_o,"late pre-reset trigger is stale");trigger_valid_i=0;observe(17+st,$sformatf("cold_reset_quiescent_state_%0d",st));
    end
    prepare(2,0);issue_n(E);explore_valid_i=1;explore_owner_i=pending[0];step();
    check(!last_issue&&int'(outstanding_o)==E,"full or duplicate request rejected");observe(30,"full_and_duplicate_admission");explore_valid_i=0;
    cancel_i=1;step();cancel_i=0;response_allow_i=0;repeat(2)step();check(state_o==3&&int'(outstanding_o)==E,"cancel holds accepted obligations");observe(35,"cancel_drains");response_allow_i=1;finish_epoch();
    response_valid_i=1;response_owner_i=token_t'(123456);step();check(!last_response&&response_rejected_o,"late stale response");observe(31,"stale_response");response_valid_i=0;
    enter();checkpoint_ready_i=1;checkpoint_ack_valid_i=1;checkpoint_ack_owner_i=m_owner;step();
    check(last_ack&&state_o==2,"zero-latency checkpoint acknowledgement");checkpoint_ready_i=0;checkpoint_ack_valid_i=0;
    explore_valid_i=1;explore_owner_i=token_t'(7654321);response_valid_i=1;response_owner_i=explore_owner_i;step();
    check(last_issue&&last_response&&outstanding_o==0,"zero-latency exploration response");observe(36,"zero_latency_handshakes");
    explore_valid_i=0;response_valid_i=0;finish_epoch();
    prepare(2,0);pseudo_valid_i=1;
    repeat(3)begin step();check(last_pseudo&&!normal_retire_allow_o&&!architectural_store_allow_o,"pseudo events never authorize architectural events");end
    pseudo_valid_i=0;observe(37,"pseudo_retirement_separation");finish_epoch();
    prepare(2,1);warm_reset_i=1;step();check(state_o==3&&outstanding_o==1,"held warm reset begins drainage");
    response_allow_i=0;repeat(2)step();response_allow_i=1;finish_epoch();
    repeat(2)begin step();check(warm_reset_done_o&&!entry_ready_o&&!normal_retire_allow_o,"held reset acknowledgement blocks new work");end
    warm_reset_i=0;step();check(!warm_reset_done_o&&normal_retire_allow_o,"reset release");observe(38,"held_warm_reset");
    prepare(1,0);cancel_i=1;step();cancel_i=0;check(state_o==1&&checkpoint_valid_o,"cancel cannot abandon held checkpoint request");
    finish_epoch();observe(39,"cancel_before_checkpoint_acceptance");
    prepare(4,0);cancel_i=1;repeat(3)begin step();check(state_o==4&&restore_valid_o,"cancel cannot withdraw held restoration");end
    cancel_i=0;finish_epoch();observe(40,"cancel_while_restore_held");
    trigger_valid_i=1;trigger_owner_i=m_owner;step();check(!last_trigger&&trigger_rejected_o,"late trigger after budget restore is stale observer notification");
    trigger_valid_i=0;observe(41,"late_trigger_after_restore");
    for(int stop_kind=0;stop_kind<2;stop_kind++)begin
      prepare(1,0);checkpoint_ready_i=1;step();checkpoint_ready_i=0;committed_image_i=~committed_image_i;
      if(stop_kind==0)begin trigger_valid_i=1;trigger_owner_i=m_owner;end else cancel_i=1;
      step();trigger_valid_i=0;cancel_i=0;check(state_o==1,"stop waits for accepted checkpoint acknowledgement");
      checkpoint_ack_valid_i=1;checkpoint_ack_owner_i=m_owner;step();checkpoint_ack_valid_i=0;
      check(last_ack&&state_o==3,"stopped checkpoint proceeds directly to drain");finish_epoch();
    end
    observe(42,"stop_after_capture_before_ack");
    for(int i=0;i<C;i++)begin check(hit[i],$sformatf("unhit controller bin %0d",i));covered++;end
    done=1;
  end
endmodule
/* verilator lint_on DECLFILENAME */
