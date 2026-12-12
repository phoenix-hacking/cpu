`timescale 1ns/1ps
// Per-producer queues decouple variable-latency units from durable completion.
// Both output offers are registered and retain their complete result metadata.
// Ingress acceptance is never permission to clear a physical register's busy bit.
module cpu14_completion_buffer #(
  parameter int INPUTS=8,OUTPUTS=2,DEPTH=2,ENTRIES=16
)(
  input logic clk_i,rst_ni,
  input cpu08_pkg::result_t result_i[INPUTS],
  output logic[INPUTS-1:0] ready_o,
  input cpu11_pkg::live_t live_i[ENTRIES],
  input logic flush_i,recover_i,recover_inclusive_i,
  input logic[63:0] recover_token_i,
  output cpu08_pkg::result_t offer_o[OUTPUTS],
  input logic[OUTPUTS-1:0] accept_i,
  output cpu14_completion_pkg::completion_debug_t debug_o
);
  import cpu08_pkg::*;
  import cpu14_completion_pkg::*;
  result_t queue_q[INPUTS][DEPTH],queue_d[INPUTS][DEPTH];
  result_t output_q[OUTPUTS],output_d[OUTPUTS];
  int unsigned count_q[INPUTS],count_d[INPUTS];
  completion_debug_t counters_q,counters_d;

  function automatic logic live_owner(input logic[63:0] token);
    logic found;
    found=0;
    for(int i=0;i<ENTRIES;i++)
      if(live_i[i].valid&&live_i[i].issued&&!live_i[i].done&&live_i[i].token==token)found=1;
    return found;
  endfunction
  function automatic logic killed(input logic[63:0] token);
    return flush_i||(recover_i&&(token>recover_token_i||(recover_inclusive_i&&token==recover_token_i)));
  endfunction

  for(genvar p=0;p<OUTPUTS;p++)begin: output_observation
    assign offer_o[p]=output_q[p];
  end
  always_comb begin : transition
    int kept,chosen,occupancy;
    logic duplicate,blocked;
    logic[63:0] oldest;
    kept=0;chosen=-1;occupancy=0;duplicate=0;blocked=0;oldest='1;
    ready_o='0;counters_d=counters_q;counters_d.cycles=counters_q.cycles+1;
    for(int p=0;p<OUTPUTS;p++)begin
      output_d[p]=output_q[p];
      if(output_q[p].valid)begin
        if(accept_i[p])begin output_d[p]='0;counters_d.durable++;end
        else if(!live_owner(output_q[p].token)||killed(output_q[p].token))begin
          output_d[p]='0;counters_d.discarded++;
        end
      end
    end
    for(int p=0;p<INPUTS;p++)begin
      kept=0;
      for(int d=0;d<DEPTH;d++)queue_d[p][d]='0;
      for(int d=0;d<DEPTH;d++)if(d<int'(count_q[p]))begin
        if(live_owner(queue_q[p][d].token)&&!killed(queue_q[p][d].token))begin
          queue_d[p][kept]=queue_q[p][d];kept++;
        end else counters_d.discarded++;
      end
      count_d[p]=kept;
    end
    // Oldest buffered producer heads fill empty retained output slots. New
    // ingress cannot bypass either registered stage in the same cycle.
    for(int p=0;p<OUTPUTS;p++)if(!output_d[p].valid)begin
      chosen=-1;oldest='1;
      for(int i=0;i<INPUTS;i++)if(count_d[i]!=0&&queue_d[i][0].token<oldest)begin
        chosen=i;oldest=queue_d[i][0].token;
      end
      if(chosen>=0)begin
        output_d[p]=queue_d[chosen][0];
        for(int d=0;d<DEPTH-1;d++)queue_d[chosen][d]=queue_d[chosen][d+1];
        queue_d[chosen][DEPTH-1]='0;count_d[chosen]--;
      end
    end
    for(int p=0;p<INPUTS;p++)begin
      duplicate=0;
      // Include the raw old offers, even one accepted on this edge: a repeated
      // producer result must not re-enter at its original durable-write edge.
      for(int o=0;o<OUTPUTS;o++)if(output_q[o].valid&&output_q[o].token==result_i[p].token)duplicate=1;
      for(int o=0;o<OUTPUTS;o++)if(output_d[o].valid&&output_d[o].token==result_i[p].token)duplicate=1;
      for(int i=0;i<INPUTS;i++)for(int d=0;d<DEPTH;d++)
        if(d<int'(count_d[i])&&queue_d[i][d].token==result_i[p].token)duplicate=1;
      ready_o[p]=count_d[p]<DEPTH||!live_owner(result_i[p].token)||killed(result_i[p].token)||duplicate;
      if(result_i[p].valid&&ready_o[p])begin
        counters_d.ingress++;
        if(!live_owner(result_i[p].token)||killed(result_i[p].token)||duplicate)counters_d.discarded++;
        else begin queue_d[p][count_d[p]]=result_i[p];count_d[p]++;end
      end
      if(result_i[p].valid&&!ready_o[p])blocked=1;
      occupancy+=int'(count_q[p]);
    end
    for(int p=0;p<OUTPUTS;p++)if(output_q[p].valid)occupancy++;
    if(blocked)counters_d.backpressure++;
    counters_d.occupancy=16'(occupancy);
    if(occupancy>int'(counters_q.max_occupancy))counters_d.max_occupancy=16'(occupancy);
    debug_o=counters_q;debug_o.occupancy=16'(occupancy);
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      counters_q<='0;
      for(int p=0;p<INPUTS;p++)begin
        count_q[p]<=0;
        for(int d=0;d<DEPTH;d++)queue_q[p][d]<='0;
      end
      for(int p=0;p<OUTPUTS;p++)output_q[p]<='0;
    end else begin
      counters_q<=counters_d;
      for(int p=0;p<INPUTS;p++)begin
        count_q[p]<=count_d[p];
        for(int d=0;d<DEPTH;d++)queue_q[p][d]<=queue_d[p][d];
      end
      for(int p=0;p<OUTPUTS;p++)output_q[p]<=output_d[p];
    end
  end
`ifndef SYNTHESIS
  initial assert(INPUTS>=1&&OUTPUTS>=1&&OUTPUTS<=2&&DEPTH>=1&&ENTRIES>=1)
    else $fatal(1,"CPU14_COMPLETION_CONFIGURATION");
  always_ff @(posedge clk_i)if(rst_ni)begin
    assert(counters_q.ingress==counters_q.durable+counters_q.discarded+64'(debug_o.occupancy))
      else $fatal(1,"CPU14_COMPLETION_CONSERVATION");
    for(int p=0;p<OUTPUTS;p++)if(output_q[p].valid&&!accept_i[p]&&live_owner(output_q[p].token)&&!killed(output_q[p].token))
      assert(output_d[p]==output_q[p])else $fatal(1,"CPU14_COMPLETION_HELD_VALUE");
    for(int p=0;p<INPUTS;p++)assert(count_q[p]<=DEPTH)else $fatal(1,"CPU14_COMPLETION_OVERFLOW");
    for(int p=0;p<OUTPUTS;p++)if(accept_i[p])
      assert(output_q[p].valid&&live_owner(output_q[p].token)&&!killed(output_q[p].token))
        else $fatal(1,"CPU14_COMPLETION_STALE_DURABLE");
  end
`endif
endmodule
