`timescale 1ns/1ps
module cpu15_selective_replay_plan_tb;
  localparam int N=16;
  logic replay,correct_reason,quiescent,other;
  logic [63:0] root;
  logic [N-1:0] valid,head,pure_int,unsafe;
  logic [N-1:0][63:0] token;
  logic [N-1:0][2:0] used;
  logic [N-1:0][2:0][63:0] src;
  logic selective;
  logic [N-1:0] replay_mask,retain_mask;
  logic [31:0] generator;
  cpu15_selective_replay_plan #(.N(N)) dut(.replay_i(replay),.root_value_mismatch_only_i(correct_reason),
    .quiescent_i(quiescent),.competing_redirect_i(other),.root_token_i(root),.valid_i(valid),
    .head_i(head),.pure_integer_i(pure_int),.unsafe_i(unsafe),.token_i(token),.source_used_i(used),
    .source_token_i(src),.selective_o(selective),.replay_mask_o(replay_mask),.retain_mask_o(retain_mask));
  function automatic int pick(input int limit);
    generator ^= generator << 13;
    generator ^= generator >> 17;
    generator ^= generator << 5;
    return int'(generator % 32'(limit));
  endfunction
  task automatic must_fallback(input int klass);
    #1;
    if(selective||replay_mask!='0||retain_mask!='0)
      $fatal(1,"CPU15_SELECTIVE_FAIL_CLOSED class=%0d",klass);
  endtask
  initial begin
    int edges, keep, repeat_edges, input_count, accepted, rejected;
    generator=32'h52262817;edges=0;keep=0;repeat_edges=0;input_count=0;accepted=0;rejected=0;
    for(int trial=0;trial<512;trial++)begin
      logic affected[N];
      logic[N-1:0] expected;
      int slot[N];
      int count;
      replay=1;correct_reason=1;quiescent=1;other=0;root=64'd1200;
      valid='0;head='0;pure_int='1;unsafe='0;token='0;used='0;src='0;expected='0;
      count=3+pick(N-2);
      for(int j=0;j<N;j++)slot[j]=j;
      for(int j=N-1;j>0;j--)begin
        logic[3:0] k; int t;
        k=4'(pick(j+1));t=slot[k];slot[k]=slot[j];slot[j]=t;
      end
      for(int j=0;j<count;j++)begin
        valid[slot[j]]=1;token[slot[j]]=root+64'(j*3);
        affected[j]=j==0;
        if(j==0)head[slot[j]]=1;
        for(int operand=0;operand<3;operand++)if(j>0&&pick(4)!=0)begin
          int source;
          used[slot[j]][operand]=1;input_count++;
          // Oracle assigns edges in known architectural age order, unrelated
          // to slot ID, and propagates once from already-known older owners.
          source=pick(j+2)-2;
          if(source>=0)begin
            src[slot[j]][operand]=root+64'(source*3);edges++;
            if(affected[source]&&source!=0)repeat_edges++;
            affected[j]|=affected[source];
          end else src[slot[j]][operand]=source==-1?64'd1197:0;
        end
        expected[slot[j]]=affected[j];
        if(!affected[j])keep++;
      end
      #1;
      if(!selective||replay_mask!=expected||retain_mask!=(valid&~expected))
        $fatal(1,"CPU15_SELECTIVE_GRAPH trial=%0d expected=%h replay=%h retained=%h",trial,expected,replay_mask,retain_mask);
      accepted++;
      quiescent=0;must_fallback(0);rejected++;quiescent=1;
      other=1;must_fallback(1);rejected++;other=0;
      correct_reason=0;must_fallback(2);rejected++;correct_reason=1;
      unsafe[slot[1]]=1;must_fallback(3);rejected++;unsafe[slot[1]]=0;
      pure_int[slot[1]]=0;must_fallback(4);rejected++;pure_int[slot[1]]=1;
      head[slot[1]]=1;must_fallback(5);rejected++;head[slot[1]]=0;
      token[slot[1]]=root;must_fallback(6);rejected++;token[slot[1]]=root+3;
      used[slot[1]][0]=1;src[slot[1]][0]=root+1;
      must_fallback(7);rejected++;
      src[slot[1]][0]=root+63;must_fallback(8);rejected++;
    end
    // Deepest chain in the reverse physical slot order.
    replay=1;correct_reason=1;quiescent=1;other=0;root=64'd3200;
    valid='1;head='0;head[N-1]=1;pure_int='1;unsafe='0;used='0;src='0;
    for(int age=0;age<N;age++)begin
      token[N-1-age]=root+64'(age);
      if(age>0)begin used[N-1-age][1]=1;src[N-1-age][1]=root+64'(age-1);end
    end
    #1;if(!selective||replay_mask!='1||retain_mask!='0)
      $fatal(1,"CPU15_SELECTIVE_MAX_DEPTH");
    $display("CHECKED_CPU15_SELECTIVE_PLAN_MAX_DEPTH entries=%0d",N);
    if(keep<512||edges<1000||repeat_edges<512||input_count<2000||accepted!=512||rejected!=4608)
      $fatal(1,"CPU15_SELECTIVE_CHECKER_DID_NOT_REACH_BINS");
    $display("CHECKED_CPU15_SELECTIVE_PLAN accepted=%0d rejected=%0d edges=%0d transitive_edges=%0d retained=%0d",
             accepted,rejected,edges,repeat_edges,keep);
    $finish;
  end
endmodule
