`timescale 1ns/1ps
// Transaction reference: unbounded architectural PCs/history and integer table
// counters. No DUT helper function computes an expected value in this test.
module cpu12_predictor_tb;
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
      expected=metadata(answer.branch[k].pc,answer.branch[k].context_before);slot=int'(answer.branch[k].pc[3:1]);
      assert(answer.branch[k].base_index==expected.base_index&&answer.branch[k].index==expected.index&&answer.branch[k].tag==expected.tag&&
        answer.branch[k].provider==expected.provider&&answer.branch[k].alternate==expected.alternate&&answer.branch[k].used_alternate==expected.used_alternate)
        else $fatal(1,"PREDICTOR_LOOKUP_METADATA slot=%0d",slot);
      if(answer.branch[k].conditional)assert(answer.branch[k].predicted_taken==expected.predicted_taken)else $fatal(1,"PREDICTOR_PROVIDER_SELECTION");
      unused_expected=^expected;metadata_checks++;providers_seen[expected.provider]=1;alternate_seen|=expected.used_alternate;
      cv.sample(int'(expected.provider),int'(expected.used_alternate),action_for(answer.branch[k].instruction),int'(answer.branch[k].context_before.ras_count),0);
    end
  endtask
  initial begin : campaign
    history_t h,other,snapshot,expected_context;
    branch_meta_t m,saved;
    logic[31:0] instruction;
    logic[63:0] address;
    int links[4];bit actual;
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
    $display("CPU12_PREDICTOR_PASS checks=%0d metadata=%0d saved_context=%0d ras=%0d indirect=%0d provider_mask=%0d counter_mask=%0d ras_cross_mask=%0d backing_context=%0d multi_cases=%0d taken_position_mask=%0d",checked,metadata_checks,saved_context_checks,ras_checks,indirect_checks,providers_seen,counter_seen,ras_cross_seen,backing_context_checks,multi_checks,taken_position_seen);
    $finish;
  end
  logic unused_observations;assign unused_observations=^{fast,debug_state,captured,saved_fast};
endmodule
