`timescale 1ns/1ps
// Transaction reference: unbounded architectural PCs/history and integer table
// counters. No DUT helper function computes an expected value in this test.
module cpu12_predictor_matrix_tb;
  import cpu12_pkg::*;
  logic clk;initial clk=0;always #5 clk=~clk;
  logic rst_n=0,invalidate=0,lookup=0,accept=0,repair=0,repair_committed=0;
  logic[63:0] pc=0,token=1,epoch=0;
  history_t repair_context,committed;
  train_t training[4];prediction_t fast,slow;logic slow_valid;
  cpu12_pkg::predictor_debug_t debug_state;
  cpu12_predictor dut(.clk_i(clk),.rst_ni(rst_n),.invalidate_i(invalidate),.lookup_valid_i(lookup),.lookup_accept_i(accept),
    .lookup_pc_i(pc),.lookup_token_i(token),.lookup_epoch_i(epoch),.fast_o(fast),.slow_valid_o(slow_valid),.slow_o(slow),
    .repair_i(repair),.repair_committed_i(repair_committed),.repair_context_i(repair_context),.train_i(training),.committed_o(committed),.debug_o(debug_state));
  int base[64],direction[64],counter[3][64],useful[3][64];
  bit valid[3][64];logic[9:0] tags[3][64];
  history_t committed_model;
  int backing_context_checks;int checked,training_count,metadata_checks,saved_context_checks,ras_checks,indirect_checks,multi_checks;
  bit[7:0] taken_position_seen;bit no_taken_seen;bit[35:0] ras_cross_seen;bit[3:0] providers_seen;bit[3:0] ras_actions_seen;bit[8:0] ras_depth_seen;bit alternate_seen;
  bit[2:0] allocated_seen;bit aging_seen,tag_miss_seen,tag_replacement_seen;
  bit[7:0] counter_seen;bit[3:0] usefulness_seen;
  prediction_t captured,saved_fast;
  bit negative_metadata,negative_restore,negative_seen;int matrix_cells,experiment_rows;
  covergroup coverage with function sample(int provider_value,int alternate_value,int ras_action,int ras_depth,bit saved_context);
    option.per_instance=1;
    provider_cp:coverpoint provider_value{bins legal[]={[0:3]};}
    alternate_cp:coverpoint alternate_value{bins used={1};bins unused={0};}
    ras_action_cp:coverpoint ras_action{bins legal[]={[0:3]};}
    ras_depth_cp:coverpoint ras_depth{bins legal[]={[0:8]};}
    saved_cp:coverpoint saved_context;
    ras_cross:cross ras_action_cp,ras_depth_cp;
  endgroup
  coverage cv=new;
  function automatic int fold(input logic[63:0] h,input int used,input int width_value);
    int answer;
    answer=0;for(int bit_number=0;bit_number<used;bit_number++)if(h[bit_number])answer^=(1<<(bit_number%width_value));return answer;
  endfunction
  function automatic int hlength(input int t);return t==0?4:t==1?16:48;endfunction
  function automatic int action_for(input logic[31:0] instruction);
    int rd,rs1;bit rd_link,rs1_link;logic unused_instruction;unused_instruction=^instruction;
    rd=int'(instruction[11:7]);rs1=int'(instruction[19:15]);rd_link=rd==1||rd==5;rs1_link=rs1==1||rs1==5;
    if(instruction[6:0]==7'h6f)return rd_link?2:0;
    if(instruction[6:0]!=7'h67||instruction[14:12]!=0)return 0;
    if(rd_link&&rs1_link)return rd==rs1?2:3;
    if(rd_link)return 2;return rs1_link?1:0;
  endfunction
  function automatic history_t evolve(input history_t prior,input logic[31:0] instruction,input logic[63:0] address,input int size_value,input bit taken);
    history_t answer;int a,n;
    answer=prior;a=action_for(instruction);n=int'(answer.ras_count);
    if(instruction[6:0]==7'h63)answer.history=(answer.history<<1)|64'(taken);
    if((a==1||a==3)&&n>0)n--;
    if(a==2||a==3)begin
      if(n==8)begin for(int k=0;k<7;k++)answer.ras[k]=answer.ras[k+1];answer.ras[7]=address+64'(size_value);end
      else begin answer.ras[n]=address+64'(size_value);n++;end
    end
    answer.ras_count=4'(n);return answer;
  endfunction
  function automatic branch_meta_t metadata(input logic[63:0] address,input history_t h);
    branch_meta_t m;int p,a;
    m='0;m.valid=1;m.pc=address;m.context_before=h;m.base_index=6'((address/2)%64);
    m.indirect_index=6'(int'(m.base_index)^fold(h.history,16,6));p=0;a=0;
    for(int t=0;t<3;t++)begin
      m.index[t]=6'(int'(m.base_index)^fold(h.history,hlength(t),6));
      m.tag[t]=10'(int'((address/2)%1024)^fold(h.history,hlength(t),10)^(fold(h.history,hlength(t)-1,10)<<1));
      if(valid[t][m.index[t]]&&tags[t][m.index[t]]==m.tag[t])begin a=p;p=t+1;end
    end
    m.provider=2'(p);m.alternate=2'(a);m.provider_direction=p==0?base[m.base_index]>=2:counter[p-1][m.index[p-1]]>=0;
    m.alternate_direction=a==0?base[m.base_index]>=2:counter[a-1][m.index[a-1]]>=0;
    m.used_alternate=p!=0&&useful[p-1][m.index[p-1]]==0&&(counter[p-1][m.index[p-1]]==0||counter[p-1][m.index[p-1]]==-1);
    m.predicted_taken=m.used_alternate?m.alternate_direction:m.provider_direction;return m;
  endfunction
  function automatic int saturate(input int value,input int low,input int high);return value<low?low:value>high?high:value;endfunction
  task automatic reset_model;
    committed_model='0;if(!rst_n)training_count=0;
    for(int i=0;i<64;i++)begin base[i]=1;direction[i]=1;for(int t=0;t<3;t++)begin valid[t][i]=0;tags[t][i]=0;counter[t][i]=0;useful[t][i]=0;end end
  endtask
  task automatic check_tables;
    for(int i=0;i<64;i++)begin
      assert(debug_state.base_counters[i]==2'(base[i])&&debug_state.fast_counters[i]==2'(direction[i]))else $fatal(1,"PREDICTOR_BASE_MODEL index=%0d",i);
      for(int t=0;t<3;t++)begin
        assert(debug_state.tagged_valid[t][i]==valid[t][i]&&debug_state.tags[t][i]==tags[t][i]&&
          $signed(debug_state.counters[t][i])==3'(counter[t][i])&&debug_state.usefulness[t][i]==2'(useful[t][i]))
          else $fatal(1,"PREDICTOR_TABLE_MODEL table=%0d index=%0d",t,i);
        if(valid[t][i])begin counter_seen[counter[t][i]+4]=1;usefulness_seen[useful[t][i]]=1;end
      end
    end
    assert(committed==committed_model)else $fatal(1,"PREDICTOR_COMMITTED_HISTORY_OR_RAS");checked++;
  endtask
  task automatic step;
    @(posedge clk);#1;check_tables();@(negedge clk);
  endtask
  task automatic set_context(input history_t h);
    repair=1;repair_context=h;repair_committed=0;step();repair=0;
    assert(debug_state.speculative==h)else $fatal(1,"PREDICTOR_SNAPSHOT_REPAIR");
  endtask
  task automatic train_one(input branch_meta_t m,input logic[31:0] instruction,input int size_value,input bit taken,input logic[63:0] target_value);
    int p,idx;bit did_allocate;logic unused_index;
    training[0]='0;training[0].valid=1;training[0].pc=m.pc;training[0].instruction=instruction;training[0].length=3'(size_value);
    training[0].meta=m;training[0].target=target_value;training[0].taken=taken;training[0].next_pc=taken?target_value:m.pc+64'(size_value);
    committed_model=evolve(committed_model,instruction,m.pc,size_value,taken);training_count++;
    if(instruction[6:0]==7'h63)begin
      idx=int'(m.base_index);direction[idx]=saturate(direction[idx]+(taken?1:-1),0,3);base[idx]=saturate(base[idx]+(taken?1:-1),0,3);p=int'(m.provider);
      if(p>0&&valid[p-1][m.index[p-1]]&&tags[p-1][m.index[p-1]]==m.tag[p-1])begin
        counter[p-1][m.index[p-1]]=saturate(counter[p-1][m.index[p-1]]+(taken?1:-1),-4,3);
        if(m.provider_direction!=m.alternate_direction)useful[p-1][m.index[p-1]]=saturate(useful[p-1][m.index[p-1]]+(m.provider_direction==taken?1:-1),0,3);
      end
      if((m.used_alternate?m.alternate_direction:m.provider_direction)!=taken&&p<3)begin
        did_allocate=0;
        for(int t=p;t<3;t++)if(!did_allocate&&useful[t][m.index[t]]==0)begin
          if(valid[t][m.index[t]]&&tags[t][m.index[t]]!=m.tag[t])tag_replacement_seen=1;
          valid[t][m.index[t]]=1;tags[t][m.index[t]]=m.tag[t];counter[t][m.index[t]]=taken?0:-1;useful[t][m.index[t]]=0;
          did_allocate=1;allocated_seen[t]=1;
        end
        if(!did_allocate)for(int t=p;t<3;t++)if(useful[t][m.index[t]]>0)useful[t][m.index[t]]--;
      end
    end
    if(training_count%64==0)begin for(int t=0;t<3;t++)for(int i=0;i<64;i++)useful[t][i]/=2;aging_seen=1;end
    step();training[0]='0;unused_index=^idx;
  endtask
  task automatic lookup_one(input logic[63:0] address,input history_t context_value,output prediction_t answer);
    branch_meta_t expected;int slot;logic unused_expected;
    set_context(context_value);pc=address;lookup=1;accept=1;token++;epoch++;#1;
    saved_fast=fast;assert(fast.valid&&fast.token==token&&fast.epoch==epoch&&fast.context_before==context_value)else $fatal(1,"PREDICTOR_FAST_OWNER");
    step();accept=0;lookup=0;step();
    assert(slow_valid&&slow.token==token&&slow.epoch==epoch)else $fatal(1,"PREDICTOR_LATE_LOOKUP_OWNER");answer=slow;
    for(int k=0;k<8;k++)if(answer.branches[k])begin
      expected=metadata(answer.branch[k].pc,answer.branch[k].context_before);
      if(negative_metadata&&!negative_seen)begin expected.tag[0]^=1;negative_seen=1;end
      slot=int'(answer.branch[k].pc[3:1]);
      assert(answer.branch[k].base_index==expected.base_index&&answer.branch[k].index==expected.index&&answer.branch[k].tag==expected.tag&&
        answer.branch[k].provider==expected.provider&&answer.branch[k].alternate==expected.alternate&&answer.branch[k].used_alternate==expected.used_alternate)
        else $fatal(1,"PREDICTOR_LOOKUP_METADATA slot=%0d",slot);
      if(answer.branch[k].conditional)assert(answer.branch[k].predicted_taken==expected.predicted_taken)else $fatal(1,"PREDICTOR_PROVIDER_SELECTION");
      unused_expected=^expected;metadata_checks++;providers_seen[expected.provider]=1;alternate_seen|=expected.used_alternate;
      cv.sample(int'(expected.provider),int'(expected.used_alternate),action_for(answer.branch[k].instruction),int'(answer.branch[k].context_before.ras_count),0);
    end
  endtask

  task automatic cold;
    rst_n=0;lookup=0;accept=0;repair=0;repair_committed=0;invalidate=0;
    for(int k=0;k<4;k++)training[k]='0;
    reset_model();repeat(2)@(posedge clk);@(negedge clk);rst_n=1;step();
  endtask
  task automatic hit(input string rid,group_name,cell_key,input int before_checks);
    assert(checked>before_checks)else $fatal(1,"PREDICTOR_MATRIX_VACUOUS");
    $display("CPU12_MATRIX id=%s group=%s cell=%s checks=%0d",rid,group_name,cell_key,checked-before_checks);matrix_cells++;
  endtask
  task automatic matrix_campaign;
    history_t h,snapshot,expected,observed,walking;
    prediction_t answer;branch_meta_t m;logic[31:0] inst;logic[63:0] address;
    int links[4];int before_checks,idx;
    links[0]=0;links[1]=1;links[2]=5;links[3]=7;
    // Exhaust local transition predicates from explicitly prepared legal table
    // states. This is a unit state-transition product, not a claim that every
    // cross was naturally trained by a workload. The preceding unmodified
    // natural-training campaign independently witnesses all counter/useful
    // values, providers, allocation and aging through the public interface.
    // Only setup deposits state; every lookup and measured update then runs
    // the real clocked DUT and the independent integer-table oracle.
    for(int table_number=0;table_number<3;table_number++)for(int tag_hit=0;tag_hit<2;tag_hit++)
      for(int u=0;u<4;u++)for(int outcome=0;outcome<2;outcome++)for(int age_edge=0;age_edge<2;age_edge++)begin
      cold();h='0;address=64'h8000_004c;
      m=metadata(address,h);train_one(m,32'h0000_0463,4,0,address+64);
      if(age_edge!=0)while(training_count%64!=63)begin
        m=metadata(64'h8000_020c,h);train_one(m,32'h0000_006f,4,1,64'h8000_0400);
      end
      m=metadata(address,h);idx=int'(m.index[table_number]);
      valid[table_number][idx]=1;tags[table_number][idx]=m.tag[table_number]^(tag_hit!=0?10'd0:10'd1);
      counter[table_number][idx]=1;useful[table_number][idx]=u;
      dut.table_q[table_number][idx].valid=1;dut.table_q[table_number][idx].tag=tags[table_number][idx];
      dut.table_q[table_number][idx].counter=3'sd1;dut.table_q[table_number][idx].useful=2'(u);
      #1;check_tables();before_checks=checked;
      lookup_one(address,h,answer);m=answer.branch[6];
      assert(m.valid&&int'(m.provider)==(tag_hit!=0?table_number+1:0))else $fatal(1,"PREDICTOR_MATRIX_PROVIDER_PRECONDITION");
      assert(debug_state.usefulness[table_number][idx]==2'(u))else $fatal(1,"PREDICTOR_MATRIX_USEFUL_PRECONDITION");
      train_one(m,32'h0000_0463,4,1'(outcome),address+64);
      assert(age_edge==0||training_count%64==0)else $fatal(1,"PREDICTOR_MATRIX_AGING_EDGE");
      hit("CPU12-V004","table_transition",$sformatf("table=%0d,tag_hit=%0d,usefulness=%0d,outcome=%0d,aging=%0d",table_number,tag_hit,u,outcome,age_edge),before_checks);
    end
    for(int raw_bit=0;raw_bit<64;raw_bit++)begin
      cold();h='0;h.history=64'b1<<raw_bit;address=64'h8000_004c;
      m=metadata(address,h);train_one(m,32'h0000_0463,4,1,address+64);before_checks=checked;
      lookup_one(address,h,answer);
      // lookup_one checks all three independent indices/tags and selected table.
      hit("CPU12-V004","history_folding",$sformatf("raw_bit=%0d",raw_bit),before_checks);
    end
    for(int cause=0;cause<2;cause++)for(int nesting=0;nesting<4;nesting++)
      for(int phase=0;phase<3;phase++)for(int wrap=0;wrap<2;wrap++)begin
      cold();h='0;h.history=wrap!=0?64'h8000_0000_0000_0001:64'h15;address=64'h8000_004c;
      m=metadata(address,h);train_one(m,32'h0000_0463,4,1,address+64);
      lookup_one(address,h,answer);snapshot=answer.context_before;m=answer.branch[6];walking=answer.context_after;
      before_checks=checked;
      for(int level=0;level<nesting;level++)begin lookup_one(address,walking,answer);walking=answer.context_after;end
      if(phase==2)train_one(m,32'h0000_0463,4,0,address+64);
      repair=1;repair_committed=1'(cause);repair_context=snapshot;
      if(phase==1)train_one(m,32'h0000_0463,4,0,address+64);else step();
      repair=0;repair_committed=0;expected=cause!=0?committed_model:snapshot;observed=debug_state.speculative;
      if(negative_restore&&!negative_seen)begin observed.history^=1;negative_seen=1;end
      assert(observed==expected)else $fatal(1,"PREDICTOR_MATRIX_RESTORE");
      if(phase==0)train_one(m,32'h0000_0463,4,0,address+64);
      hit("CPU12-V005","predictor_repair",$sformatf("cause=%0d,nesting=%0d,update_phase=%0d,history_wrap=%0d",cause,nesting,phase,wrap),before_checks);
    end
    // Exact indirect-target context and BTB alias transitions use only public
    // committed training and accepted lookups; both hit and miss outcomes are
    // independently calculated from the finite direct-mapped tables.
    for(int fanout_kind=0;fanout_kind<3;fanout_kind++)for(int ctx_kind=0;ctx_kind<2;ctx_kind++)
      for(int btb_hit=0;btb_hit<2;btb_hit++)for(int indirect_hit=0;indirect_hit<2;indirect_hit++)for(int mismatch=0;mismatch<2;mismatch++)begin
      int fanout,context_number;logic[63:0] expected_target,actual_target,base_target;logic[63:0] ih0,im0;
      // No indirect lookup occurs without a matching BTB identity. This is
      // an explicit structural exclusion in the declared legal product.
      if(btb_hit==0&&indirect_hit!=0)continue;
      cold();fanout=fanout_kind==0?1:fanout_kind==1?8:65;address=64'h8000_060c;inst=32'h0003_8067;
      for(int i=0;i<fanout;i++)begin
        h='0;h.history=ctx_kind!=0?64'(i):64'd0;m=metadata(address,h);
        train_one(m,inst,4,1,64'hc000_0000+64'(i*32));
      end
      context_number=ctx_kind!=0?(fanout-1):0;h='0;h.history=64'(context_number);base_target=64'hc000_0000+64'(fanout-1)*64'd32;
      // A different history preserves the BTB PC but misses the indirect
      // history tag; a BTB alias uses a distinct full PC.
      if(indirect_hit==0)h.history^=64'h1000;
      if(btb_hit==0)begin
        m=metadata(address+512,h);train_one(m,32'h0000_006f,4,1,address+1024);
      end
      expected_target=btb_hit!=0?base_target:({address[63:4],4'b0}+16);
      actual_target=mismatch!=0?(base_target+16):base_target;before_checks=checked;
      ih0=debug_state.indirect_hits;im0=debug_state.indirect_misses;lookup_one(address,h,answer);
      assert(answer.hit==1'(btb_hit)&&answer.next_pc==expected_target)else $fatal(1,"PREDICTOR_MATRIX_INDIRECT_TARGET");
      if(btb_hit!=0)begin
        assert(debug_state.indirect_hits-ih0==64'(indirect_hit)&&debug_state.indirect_misses-im0==64'(indirect_hit==0))else $fatal(1,"PREDICTOR_MATRIX_INDIRECT_HIT");
        m=answer.branch[6];
      end else m=metadata(address,h);
      train_one(m,inst,4,1,actual_target);lookup_one(address,h,answer);
      assert(answer.hit&&answer.next_pc==actual_target)else $fatal(1,"PREDICTOR_MATRIX_INDIRECT_RETRAIN");
      hit("CPU12-V006","indirect_context",$sformatf("fanout=%0d,context=%0d,btb_hit=%0d,indirect_hit=%0d,mismatch=%0d",fanout,ctx_kind,btb_hit,indirect_hit,mismatch),before_checks);
    end
    for(int rd_index=0;rd_index<4;rd_index++)for(int rs_index=0;rs_index<4;rs_index++)for(int depth=0;depth<=8;depth++)
      for(int age_index=0;age_index<3;age_index++)for(int redirect=0;redirect<2;redirect++)begin
      int age;
      cold();age=age_index==0?0:age_index==1?1:7;
      h='0;h.ras_count=4'(depth);h.history=64'h91;for(int k=0;k<8;k++)h.ras[k]=64'h9000_0000+64'(k*16);
      address=64'h8000_0200;inst=32'h0000_0067|(32'(links[rd_index])<<7)|(32'(links[rs_index])<<15);m=metadata(address,h);
      train_one(m,inst,4,1,64'ha000_0000);before_checks=checked;lookup_one(address,h,answer);
      expected=evolve(h,inst,address,4,1);
      assert(answer.context_after==expected&&debug_state.speculative==expected)else $fatal(1,"PREDICTOR_MATRIX_RAS_ACTION");
      if((action_for(inst)==1||action_for(inst)==3)&&depth>0)
        assert(answer.next_pc==h.ras[depth-1])else $fatal(1,"PREDICTOR_MATRIX_RAS_TARGET");
      snapshot=h;walking=answer.context_after;
      for(int k=0;k<age;k++)begin lookup_one(address,walking,answer);walking=answer.context_after;end
      repair=1;repair_committed=1'(redirect);repair_context=snapshot;step();repair=0;repair_committed=0;
      assert(debug_state.speculative==(redirect!=0?committed_model:snapshot))else $fatal(1,"PREDICTOR_MATRIX_RAS_RESTORE");
      hit("CPU12-V007","ras_checkpoint",$sformatf("rd=%0d,rs1=%0d,depth=%0d,checkpoint_age=%0d,redirect=%0d",links[rd_index],links[rs_index],depth,age,redirect),before_checks);
    end
  endtask
  task automatic predictor_experiments;
    history_t h;branch_meta_t m;prediction_t answer;logic[31:0] inst;
    logic[63:0] address,target_value,truth;bit taken;int correct_static,correct_fast,correct_backing,before_checks;
    int unsigned random_state;
    for(int trace_id=0;trace_id<8;trace_id++)begin
      cold();correct_static=0;correct_fast=0;correct_backing=0;before_checks=checked;random_state=32'h91e10da5;
      for(int i=0;i<256;i++)begin
        random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
        h=committed_model;address=64'h8000_100c;inst=32'h0000_0463;target_value=64'h8000_2000;taken=0;
        case(trace_id)
          0:taken=i[0];
          1:taken=i%8!=7;
          2:taken=1;
          3:taken=random_state[7];
          4,5:begin
            int count;count=trace_id==4?8:65;inst=32'h0003_8067;taken=1;h.history=64'(i%count);target_value=64'h9000_0000+64'(i%count)*64'd32;
          end
          6:begin address+=64'(i%4)*64'd512;inst=32'h0000_006f;taken=1;target_value=address+128;end
          7:begin
            taken=1;
            if(i%2==0)begin inst=32'h0000_00ef;target_value=64'h8000_3010;end
            else begin inst=32'h0000_8067;target_value=h.ras_count!=0? h.ras[int'(h.ras_count)-1]:64'h8000_4000;end
          end
          default:begin end
        endcase
        truth=taken?target_value:address+4;lookup_one(address,h,answer);
        if(address+4==truth)correct_static++;
        if(saved_fast.next_pc==truth)correct_fast++;
        if(answer.next_pc==truth)correct_backing++;
        m=answer.branches[6]?answer.branch[6]:metadata(address,h);
        train_one(m,inst,4,taken,target_value);
      end
      $display("CPU12_PREDICTOR_EXPERIMENT trace=%0d predictions=256 static_correct=%0d fast_correct=%0d backing_correct=%0d checks=%0d allocations=%0d aging=%0d",trace_id,correct_static,correct_fast,correct_backing,checked-before_checks,debug_state.allocations,debug_state.aging);experiment_rows++;
    end
  endtask
  initial begin : campaign
    history_t h,other,snapshot,expected_context;
    branch_meta_t m,saved;
    logic[31:0] instruction;
    logic[63:0] address;
    int links[4];bit actual;
    negative_metadata=$test$plusargs("MATRIX_NEGATIVE=metadata");negative_restore=$test$plusargs("MATRIX_NEGATIVE=restore");
    repair_context='0;for(int k=0;k<4;k++)training[k]='0;reset_model();
    repeat(2)@(posedge clk);@(negedge clk);rst_n=1;step();h='0;
    // Natural sequence of committed updates fills each geometric table and
    // repeatedly disagrees with alternate/provider, reaching counter limits.
    address=64'h8000_0040;m=metadata(address,h);train_one(m,32'h0000_0463,4,1,address+8);
    for(int iteration=0;iteration<192;iteration++)begin
      lookup_one(address,h,captured);m=captured.branch[address[3:1]];
      actual=iteration<24?!m.predicted_taken:iteration<80?1:iteration<144?0:iteration[0];
      train_one(m,32'h0000_0463,4,actual,address+8);
    end
    // A real backing provider disagrees with the fast table after an alias
    // updates that fast index through a different tagged-history context.
    // Training the fast steering metadata must not misallocate when the saved
    // backing decision was correct.
    invalidate=1;reset_model();step();invalidate=0;h='0;address=64'h8000_1040;
    m=metadata(address,h);train_one(m,32'h0000_0463,4,1,address+8);
    lookup_one(address,h,captured);train_one(captured.branch[address[3:1]],32'h0000_0463,4,1,address+8);
    lookup_one(address,h,captured);train_one(captured.branch[address[3:1]],32'h0000_0463,4,0,address+8);
    lookup_one(address,h,captured);train_one(captured.branch[address[3:1]],32'h0000_0463,4,1,address+8);
    lookup_one(address,h,captured);train_one(captured.branch[address[3:1]],32'h0000_0463,4,1,address+8);
    other='0;other.history=5;
    m=metadata(address+128,other);train_one(m,32'h0000_0463,4,0,address+136);
    m=metadata(address+128,other);train_one(m,32'h0000_0463,4,0,address+136);
    lookup_one(address,h,captured);m=saved_fast.branch[address[3:1]];
    assert(m.provider==2&&!m.predicted_taken&&captured.branch[address[3:1]].predicted_taken)else $fatal(1,"PREDICTOR_BACKING_VS_FAST_PRECONDITION");
    train_one(m,32'h0000_0463,4,1,address+8);backing_context_checks++;
    assert(!debug_state.tagged_valid[2][m.index[2]])else $fatal(1,"PREDICTOR_FAST_MISS_MISALLOCATED_BACKING");
    // Lookup folds are checked for every raw history bit, including bits past
    // the longest table, and saved metadata trains after a different history.
    for(int bit_number=0;bit_number<64;bit_number++)begin
      h='0;h.history=64'b1<<bit_number;lookup_one(address,h,captured);saved=captured.branch[address[3:1]];
      other='0;other.history=~h.history;set_context(other);
      train_one(saved,32'h0000_0463,4,!saved.predicted_taken,address+8);saved_context_checks++;
      cv.sample(int'(saved.provider),int'(saved.used_alternate),0,0,1);
    end
    // Full PC tags distinguish colliding base/BTB indices and force tagged
    // replacement; a type change at one PC replaces BTB instruction metadata.
    for(int alias_index=1;alias_index<=20;alias_index++)begin
      h='0;address=64'h8000_0040+64'(alias_index*512);m=metadata(address,h);
      if(m.provider==0)tag_miss_seen=1;
      train_one(m,32'h0000_0463,4,!m.predicted_taken,address+8);lookup_one(address,h,captured);
      assert(captured.branch[address[3:1]].pc==address)else $fatal(1,"PREDICTOR_PC_TAG_ALIAS");
    end
    // All RISC-V link hint combinations crossed with every stack depth; stack
    // overflow discards the oldest value and empty-pop retains an empty stack.
    links[0]=0;links[1]=1;links[2]=5;links[3]=7;
    for(int rd_index=0;rd_index<4;rd_index++)for(int rs_index=0;rs_index<4;rs_index++)for(int depth=0;depth<=8;depth++)begin
      h='0;h.ras_count=4'(depth);for(int k=0;k<8;k++)h.ras[k]=64'h9000_0000+64'(k*16);
      address=64'h8000_0200;instruction=32'h0000_0067|(32'(links[rd_index])<<7)|(32'(links[rs_index])<<15);m=metadata(address,h);
      train_one(m,instruction,4,1,64'ha000_0000);lookup_one(address,h,captured);
      expected_context=evolve(h,instruction,address,4,1);
      assert(captured.context_after==expected_context&&debug_state.speculative==expected_context)else $fatal(1,"PREDICTOR_RAS_HINT depth=%0d instruction=%h",depth,instruction);
      if((action_for(instruction)==1||action_for(instruction)==3)&&depth>0)
        assert(captured.next_pc==h.ras[depth-1])else $fatal(1,"PREDICTOR_RETURN_TARGET");
      ras_cross_seen[action_for(instruction)*9+depth]=1;ras_actions_seen[action_for(instruction)]=1;ras_depth_seen[depth]=1;ras_checks++;
      cv.sample(int'(captured.branch[0].provider),int'(captured.branch[0].used_alternate),action_for(instruction),depth,0);
    end
    // Compressed call lengths, nested wrong-path calls and snapshot rollback.
    h='0;address=64'h8000_0400;m=metadata(address,h);train_one(m,32'h0000_00ef,2,1,address+32);
    lookup_one(address,h,captured);snapshot=captured.context_after;
    assert(snapshot.ras_count==1&&snapshot.ras[0]==address+2)else $fatal(1,"PREDICTOR_COMPRESSED_LINK");
    lookup_one(address,snapshot,captured);assert(captured.context_after.ras_count==2)else $fatal(1,"PREDICTOR_NESTED_CALL");
    set_context(snapshot);assert(debug_state.speculative==snapshot)else $fatal(1,"PREDICTOR_WRONG_PATH_RAS_REPAIR");
    repair=1;repair_committed=1;step();repair=0;repair_committed=0;
    assert(debug_state.speculative==committed_model)else $fatal(1,"PREDICTOR_EXCEPTION_COMMITTED_REPAIR");
    // History-tagged indirect targets: train two different histories at one
    // address; both survive, even though the BTB retains only the latest target.
    address=64'h8000_0600;instruction=32'h0003_8067;
    for(int context_number=0;context_number<8;context_number++)begin
      h='0;h.history=64'(context_number);m=metadata(address,h);
      train_one(m,instruction,4,1,64'hc000_0000+64'(context_number*32));
    end
    for(int context_number=0;context_number<8;context_number++)begin
      h='0;h.history=64'(context_number);lookup_one(address,h,captured);
      assert(captured.next_pc==64'hc000_0000+64'(context_number*32))else $fatal(1,"PREDICTOR_INDIRECT_CONTEXT");indirect_checks++;
    end
    // Multiple positions: three not-taken conditional slots precede a taken
    // compressed jump. Suffix branches must contribute neither path nor RAS.
    invalidate=1;reset_model();step();invalidate=0;h='0;address=64'h8000_0800;
    for(int slot=0;slot<8;slot++)begin
      m=metadata(address+64'(slot*2),h);instruction=slot==3?32'h0000_006f:32'h0000_0463;
      train_one(m,instruction,2,slot==3,address+64'(128+slot*2));
    end
    lookup_one(address,h,captured);
    assert(captured.branches==8'h0f&&captured.control_pc==address+6&&captured.next_pc==address+134&&captured.context_after.history==0)
      else $fatal(1,"PREDICTOR_EARLIEST_TAKEN_SUFFIX");multi_checks++;
    // Every halfword position can terminate a legal all-compressed branch
    // block. Not-taken prefixes shift history; the discarded suffix does not.
    for(int chosen=-1;chosen<8;chosen++)begin
      invalidate=1;reset_model();step();invalidate=0;h='0;address=64'h8000_0a00;
      for(int slot=0;slot<8;slot++)begin
        m=metadata(address+64'(slot*2),h);
        train_one(m,32'h0000_0463,2,slot==chosen,address+64'(128+slot*2));
      end
      lookup_one(address,h,captured);
      if(chosen<0)begin
        assert(captured.branches==8'hff&&!captured.taken&&captured.next_pc==address+16&&captured.context_after.history==0)else $fatal(1,"PREDICTOR_NOT_TAKEN_BLOCK");no_taken_seen=1;
      end else begin
        assert(captured.branches==8'((1<<(chosen+1))-1)&&captured.taken&&captured.control_pc==address+64'(chosen*2)&&
          captured.next_pc==address+64'(128+chosen*2)&&captured.context_after.history==1)else $fatal(1,"PREDICTOR_TAKEN_POSITION_SUFFIX");taken_position_seen[chosen]=1;
      end
      multi_checks++;
    end
    // Reset/invalidation with a backing lookup in flight removes that response.
    pc=address;lookup=1;accept=1;step();lookup=0;accept=0;invalidate=1;reset_model();step();invalidate=0;step();
    assert(!slow_valid&&!fast.hit&&committed=='0&&debug_state.speculative=='0)else $fatal(1,"PREDICTOR_INVALIDATION_PIPELINE");
    assert(providers_seen=='1&&allocated_seen=='1&&alternate_seen&&aging_seen&&tag_miss_seen&&tag_replacement_seen&&
      ras_actions_seen=='1&&ras_depth_seen=='1&&ras_cross_seen=='1&&counter_seen=='1&&usefulness_seen=='1&&backing_context_checks==1&&saved_context_checks==64&&indirect_checks==8&&multi_checks==10&&taken_position_seen=='1&&no_taken_seen)
      else $fatal(1,"PREDICTOR_COVERAGE_OPEN providers=%b allocated=%b alt=%b age=%b tags=%b%b counters=%b useful=%b",providers_seen,allocated_seen,alternate_seen,aging_seen,tag_miss_seen,tag_replacement_seen,counter_seen,usefulness_seen);
    matrix_campaign();predictor_experiments();
    assert(matrix_cells==1108&&experiment_rows==8)else $fatal(1,"PREDICTOR_MATRIX_INCOMPLETE cells=%0d rows=%0d",matrix_cells,experiment_rows);
    $display("CPU12_PREDICTOR_MATRIX_PASS matrix_cells=%0d experiment_rows=%0d checks=%0d",matrix_cells,experiment_rows,checked);
    $display("CPU12_PREDICTOR_PASS checks=%0d metadata=%0d saved_context=%0d ras=%0d indirect=%0d provider_mask=%0d counter_mask=%0d ras_cross_mask=%0d backing_context=%0d multi_cases=%0d taken_position_mask=%0d",checked,metadata_checks,saved_context_checks,ras_checks,indirect_checks,providers_seen,counter_seen,ras_cross_seen,backing_context_checks,multi_checks,taken_position_seen);
    $finish;
  end
  logic unused_observations;assign unused_observations=^{fast,debug_state,captured,saved_fast};
endmodule
