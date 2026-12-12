`timescale 1ns/1ps
// An explicit small TAGE-class teaching predictor: 64-entry base plus three
// tagged tables using 4/16/48 history bits. Lookup context, including RAS data,
// is immutable metadata. Training never substitutes current speculative state.
// CPU14 extends the ordered retirement-training vector to six entries; table
// geometry, prediction metadata and update rules retain the CPU12 reference.
module cpu14_predictor #(
  parameter int WIDTH=6,BACKING_LATENCY=2
)(
  input logic clk_i,rst_ni,invalidate_i,
  input logic lookup_valid_i,lookup_accept_i,
  input logic[63:0] lookup_pc_i,lookup_token_i,lookup_epoch_i,
  output cpu12_pkg::prediction_t fast_o,
  output logic slow_valid_o,output cpu12_pkg::prediction_t slow_o,
  input logic repair_i,repair_committed_i,input cpu12_pkg::history_t repair_context_i,
  input cpu12_pkg::train_t train_i[WIDTH],
  output cpu12_pkg::history_t committed_o,
  output cpu12_pkg::predictor_debug_t debug_o
);
  import cpu12_pkg::*;
  typedef struct packed {logic valid;logic[59:0] tag;logic[7:0] slot_valid;
    logic[7:0][31:0] instruction;logic[7:0][2:0] length;logic[7:0][63:0] target;} btb_t;
  typedef struct packed {logic valid;logic[9:0] tag;logic signed[2:0] counter;logic[1:0] useful;} tage_t;
  typedef struct packed {logic valid;logic[63:0] pc,target;logic[15:0] history_tag;logic[1:0] confidence;} indirect_t;
  btb_t btb_q[32],btb_d[32];
  tage_t table_q[3][64],table_d[3][64];
  indirect_t indirect_q[64],indirect_d[64];
  logic[1:0] base_q[64],base_d[64],fast_q[64],fast_d[64];
  history_t speculative_q,speculative_d,committed_q,committed_d;
  prediction_t pipeline_q[BACKING_LATENCY],pipeline_d[BACKING_LATENCY],slow_lookup;
  predictor_debug_t counters_q,counters_d;
  logic[63:0] trained_q,trained_d;

  function automatic prediction_t predict(input logic slow);
    prediction_t p;
    branch_meta_t m;
    history_t context_value;
    btb_t b;
    logic direction_value,stop,indirect_hit;
    int provider,alternate;
    logic[4:0] btb_index;logic[5:0] ix;logic unused_action;
    cpu07_pkg::ras_action_t action;
    p='0;p.valid=lookup_valid_i;p.token=lookup_token_i;p.epoch=lookup_epoch_i;
    p.pc=lookup_pc_i;p.next_pc={lookup_pc_i[63:4],4'b0}+16;p.context_before=speculative_q;
    context_value=speculative_q;stop=0;btb_index=lookup_pc_i[8:4];b=btb_q[btb_index];
    for(int slot=0;slot<8;slot++)begin
      if(!stop&&b.valid&&b.tag==lookup_pc_i[63:4]&&b.slot_valid[slot]&&
         {lookup_pc_i[63:4],4'b0}+64'(2*slot)>=lookup_pc_i)begin
        m=blank_meta({lookup_pc_i[63:4],4'b0}+64'(2*slot),context_value);
        m.instruction=b.instruction[slot];m.length=b.length[slot];m.target=b.target[slot];
        m.conditional=m.instruction[6:0]==7'h63;m.indirect=m.instruction[6:0]==7'h67;
        provider=0;alternate=0;
        for(int t=0;t<3;t++)if(table_q[t][m.index[t]].valid&&table_q[t][m.index[t]].tag==m.tag[t])begin alternate=provider;provider=t+1;end
        m.provider=2'(provider);m.alternate=2'(alternate);
        m.provider_direction=provider==0?base_q[m.base_index][1]:!table_q[provider-1][m.index[provider-1]].counter[2];
        m.alternate_direction=alternate==0?base_q[m.base_index][1]:!table_q[alternate-1][m.index[alternate-1]].counter[2];
        m.used_alternate=provider!=0&&table_q[provider-1][m.index[provider-1]].useful==0&&
          (table_q[provider-1][m.index[provider-1]].counter==0||table_q[provider-1][m.index[provider-1]].counter==-1);
        direction_value=!m.conditional||(slow?(m.used_alternate?m.alternate_direction:m.provider_direction):fast_q[m.base_index][1]);
        m.predicted_taken=direction_value;action=cpu07_pkg::ras_hint(m.instruction);
        if(m.indirect)begin
          ix=m.indirect_index;
          indirect_hit=indirect_q[ix].valid&&indirect_q[ix].pc==m.pc&&indirect_q[ix].history_tag==context_value.history[15:0];
          if(slow&&indirect_hit)m.target=indirect_q[ix].target;
          if(action[0]&&context_value.ras_count!=0)m.target=context_value.ras[int'(context_value.ras_count)-1];
        end
        p.hit=1;p.branches[slot]=1;p.branch[slot]=m;
        context_value=advance(context_value,m.instruction,m.pc,m.length,direction_value);
        if(direction_value)begin p.taken=1;p.control_pc=m.pc;p.next_pc=m.target;stop=1;end
      end
    end
    unused_action=^action;p.context_after=context_value;return p;
  endfunction
  function automatic logic[1:0] bump2(input logic[1:0] previous,input logic up);
    if(up)return previous==3?previous:previous+1;return previous==0?previous:previous-1;
  endfunction
  function automatic logic signed[2:0] bump3(input logic signed[2:0] previous,input logic up);
    if(up)return previous==3?previous:previous+1;return previous==-4?previous:previous-1;
  endfunction
  always_comb begin
    fast_o=predict(0);slow_lookup=predict(1);slow_valid_o=pipeline_q[BACKING_LATENCY-1].valid;slow_o=pipeline_q[BACKING_LATENCY-1];
    committed_o=committed_q;
  end
  always_comb begin : transition
    branch_meta_t m;
    cpu07_pkg::ras_action_t action;
    logic[5:0] index;int slot,provider;
    logic mispredicted,allocated,unused_metadata;
    speculative_d=speculative_q;committed_d=committed_q;counters_d=counters_q;trained_d=trained_q;
    for(int b=0;b<32;b++)btb_d[b]=btb_q[b];
    for(int j=0;j<64;j++)begin
      base_d[j]=base_q[j];fast_d[j]=fast_q[j];indirect_d[j]=indirect_q[j];
      for(int t=0;t<3;t++)table_d[t][j]=table_q[t][j];
    end
    for(int k=0;k<BACKING_LATENCY;k++)pipeline_d[k]=k==0?'0:pipeline_q[k-1];
    m='0;action=cpu07_pkg::RAS_NONE;index=0;slot=0;provider=0;allocated=0;mispredicted=0;
    if(lookup_valid_i&&lookup_accept_i&&!invalidate_i)begin
      speculative_d=fast_o.context_after;pipeline_d[0]=slow_lookup;counters_d.lookups++;
      if(fast_o.hit)counters_d.btb_hits++;
      for(int k=0;k<8;k++)if(slow_lookup.branches[k])begin
        m=slow_lookup.branch[k];counters_d.provider_hits[m.provider]++;
        if(m.provider!=0)counters_d.tagged_hits++;
        if(m.used_alternate)counters_d.alternate_uses++;
        if(m.indirect)begin
          index=m.indirect_index;
          if(indirect_q[index].valid&&indirect_q[index].pc==m.pc&&indirect_q[index].history_tag==m.context_before.history[15:0])counters_d.indirect_hits++;
          else counters_d.indirect_misses++;
        end
        action=cpu07_pkg::ras_hint(m.instruction);
        if(action[0]&&m.context_before.ras_count==0)counters_d.ras_underflows++;
        if(action[1]&&!action[0]&&m.context_before.ras_count==8)counters_d.ras_overflows++;
      end
    end
    for(int lane=0;lane<WIDTH;lane++)if(train_i[lane].valid&&!invalidate_i)begin
      m=train_i[lane].meta;index={1'b0,train_i[lane].pc[8:4]};slot=int'(train_i[lane].pc[3:1]);
      if(!btb_d[index[4:0]].valid||btb_d[index[4:0]].tag!=train_i[lane].pc[63:4])begin btb_d[index[4:0]]='0;btb_d[index[4:0]].valid=1;btb_d[index[4:0]].tag=train_i[lane].pc[63:4];end
      btb_d[index[4:0]].slot_valid[slot]=1;btb_d[index[4:0]].instruction[slot]=train_i[lane].instruction;
      btb_d[index[4:0]].length[slot]=train_i[lane].length;btb_d[index[4:0]].target[slot]=train_i[lane].target;
      committed_d=advance(committed_d,train_i[lane].instruction,train_i[lane].pc,train_i[lane].length,train_i[lane].taken);
      counters_d.training++;trained_d++;
      if(train_i[lane].instruction[6:0]==7'h63)begin
        fast_d[m.base_index]=bump2(fast_d[m.base_index],train_i[lane].taken);
        base_d[m.base_index]=bump2(base_d[m.base_index],train_i[lane].taken);
        provider=int'(m.provider);
        // Allocation assesses this backing predictor's original decision, even
        // when a fast prediction reached decode before a late override.
        mispredicted=(m.used_alternate?m.alternate_direction:m.provider_direction)!=train_i[lane].taken;
        if(provider!=0&&table_d[provider-1][m.index[provider-1]].valid&&table_d[provider-1][m.index[provider-1]].tag==m.tag[provider-1])begin
          table_d[provider-1][m.index[provider-1]].counter=bump3(table_d[provider-1][m.index[provider-1]].counter,train_i[lane].taken);
          if(m.provider_direction!=m.alternate_direction)
            table_d[provider-1][m.index[provider-1]].useful=bump2(table_d[provider-1][m.index[provider-1]].useful,m.provider_direction==train_i[lane].taken);
        end
        if(mispredicted&&provider<3)begin
          allocated=0;
          for(int t=0;t<3;t++)if(t>=provider&&!allocated&&table_d[t][m.index[t]].useful==0)begin
            table_d[t][m.index[t]].valid=1;table_d[t][m.index[t]].tag=m.tag[t];
            table_d[t][m.index[t]].counter=train_i[lane].taken?3'sd0:-3'sd1;table_d[t][m.index[t]].useful=0;
            allocated=1;counters_d.allocations++;
          end
          if(!allocated)for(int t=0;t<3;t++)if(t>=provider&&table_d[t][m.index[t]].useful!=0)table_d[t][m.index[t]].useful--;
        end
      end
      if(train_i[lane].instruction[6:0]==7'h67)begin
        index=m.indirect_index;
        if(indirect_d[index].valid&&indirect_d[index].pc==train_i[lane].pc&&indirect_d[index].target==train_i[lane].target)
          indirect_d[index].confidence=bump2(indirect_d[index].confidence,1);
        else indirect_d[index].confidence=0;
        indirect_d[index].valid=1;indirect_d[index].pc=train_i[lane].pc;indirect_d[index].history_tag=m.context_before.history[15:0];indirect_d[index].target=train_i[lane].target;
      end
      if(trained_d[5:0]==0)begin
        for(int t=0;t<3;t++)for(int j=0;j<64;j++)table_d[t][j].useful={1'b0,table_d[t][j].useful[1]};
        counters_d.aging++;
      end
    end
    if(repair_i)begin speculative_d=repair_committed_i?committed_d:repair_context_i;counters_d.rollbacks++;end
    if(invalidate_i)begin
      speculative_d='0;committed_d='0;
      for(int b=0;b<32;b++)btb_d[b]='0;
      for(int j=0;j<64;j++)begin
        indirect_d[j]='0;base_d[j]=1;fast_d[j]=1;
        for(int t=0;t<3;t++)table_d[t][j]='0;
      end
      for(int k=0;k<BACKING_LATENCY;k++)pipeline_d[k]='0;
    end
    unused_metadata=^m;
  end
  always_comb begin
    debug_o=counters_q;debug_o.speculative=speculative_q;debug_o.committed=committed_q;
    for(int j=0;j<64;j++)begin
      debug_o.base_counters[j]=base_q[j];debug_o.fast_counters[j]=fast_q[j];
      for(int t=0;t<3;t++)begin
        debug_o.tagged_valid[t][j]=table_q[t][j].valid;debug_o.tags[t][j]=table_q[t][j].tag;
        debug_o.counters[t][j]=table_q[t][j].counter;debug_o.usefulness[t][j]=table_q[t][j].useful;
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      speculative_q<='0;committed_q<='0;counters_q<='0;trained_q<=0;
      for(int b=0;b<32;b++)btb_q[b]<='0;
      for(int j=0;j<64;j++)begin
        base_q[j]<=1;fast_q[j]<=1;indirect_q[j]<='0;
        for(int t=0;t<3;t++)table_q[t][j]<='0;
      end
      for(int k=0;k<BACKING_LATENCY;k++)pipeline_q[k]<='0;
    end else begin
      speculative_q<=speculative_d;committed_q<=committed_d;counters_q<=counters_d;trained_q<=trained_d;
      for(int b=0;b<32;b++)btb_q[b]<=btb_d[b];
      for(int j=0;j<64;j++)begin
        base_q[j]<=base_d[j];fast_q[j]<=fast_d[j];indirect_q[j]<=indirect_d[j];
        for(int t=0;t<3;t++)table_q[t][j]<=table_d[t][j];
      end
      for(int k=0;k<BACKING_LATENCY;k++)pipeline_q[k]<=pipeline_d[k];
`ifndef SYNTHESIS
      assert(speculative_q.ras_count<=8&&committed_q.ras_count<=8)else $fatal(1,"CPU14_RAS_RANGE");
`endif
    end
  end
`ifndef SYNTHESIS
  initial assert(BACKING_LATENCY>=1&&BACKING_LATENCY<=8&&WIDTH>=1&&WIDTH<=6)else $fatal(1,"CPU14_PREDICTOR_PARAMETERS");
`endif
endmodule
