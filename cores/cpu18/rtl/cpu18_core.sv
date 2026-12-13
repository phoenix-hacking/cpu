`timescale 1ns/1ps
// Coherence subsystem. A home can make progress without another home's
// response sink. One publication turn provides a single snoop per clock.
module cpu18_core(
  input logic clk_i,rst_ni,hash_i,input logic [15:0] epoch_i,
  input logic [7:0] valid_i,output logic [7:0] ready_o,input cpu18_pkg::req_t req_i[8],
  output logic [7:0] valid_o,input logic [7:0] ready_i,output cpu18_pkg::rsp_t rsp_o[8],
  input cpu18_pkg::flow_t flow_i[8],input cpu18_pkg::packet_t replay_i[8],
  output cpu18_pkg::event_t event_o[8],output cpu18_pkg::review_t review_o[8],
  output logic [7:0] pending_o,active_o,retry_o,busy_o,exhausted_o,
  output logic snoop_o,output logic [7:0] snoop_line_o,snoop_mask_o,
  output cpu18_pkg::pmu_t pmu_o
);
  import cpu18_pkg::*;
  logic hashed;
  logic [15:0] epoch;
  mask_t available,start,finish,launch,eligible,publish;
  logic [2:0] dest[8],turn[8],selected[8],pub_turn,winner;
  mask_t contenders[8];
  req_t head[8];
  rsp_t result[8],delivery[8];
  assign winner=choose(eligible,pub_turn);
  assign publish=(|eligible) ? (8'd1<<winner) : 0;
  for(genvar h=0;h<8;h++) begin: homes
    for(genvar t=0;t<8;t++) begin: match_tile
      assign contenders[h][t]=available[t] && dest[t]==h;
    end
    assign selected[h]=choose(contenders[h],turn[h]);
    assign launch[h]=rst_ni && (|contenders[h]) && !busy_o[h] && !exhausted_o[h];
    cpu18_directory #(.HOME(3'(h))) home(
      .clk_i,.rst_ni,.epoch_i(epoch),.launch_i(launch[h]),.grant_i(publish[h]),
      .requester_i(selected[h]),.req_i(head[selected[h]]),.flow_i(flow_i[h]),
      .replay_i(replay_i[h]),.busy_o(busy_o[h]),.eligible_o(eligible[h]),
      .exhausted_o(exhausted_o[h]),.result_o(result[h]),.event_o(event_o[h]),.review_o(review_o[h]));
  end
  for(genvar i=0;i<8;i++) begin: endpoints
    assign dest[i]=home_of(head[i].addr[11:4],hashed);
    assign start[i]=launch[dest[i]] && selected[dest[i]]==i;
    assign retry_o[i]=available[i] && !start[i] && (head[i].try_only || exhausted_o[dest[i]]);
    assign finish[i]=(|publish) && result[winner].key.src==i;
    always_comb begin
      delivery[i]=result[winner];
      if(retry_o[i]) begin
        delivery[i]='0;
        delivery[i].retry=1;
        delivery[i].key='{epoch,16'b0,2'b0,dest[i],3'(i),head[i].addr[11:4],head[i].tag,head[i].hart};
      end
    end
    cpu18_endpoint endpoint(.clk_i,.rst_ni,.valid_i(valid_i[i]),.ready_o(ready_o[i]),
      .req_i(req_i[i]),.valid_o(valid_o[i]),.ready_i(ready_i[i]),.rsp_o(rsp_o[i]),
      .pending_o(pending_o[i]),.available_o(available[i]),.active_o(active_o[i]),
      .head_o(head[i]),.start_i(start[i]),.retry_i(retry_o[i]),.finish_i(finish[i]),
      .result_i(delivery[i]));
  end
  event_t committing;
  assign committing=event_o[winner];
  // Upper L1s receive a conservative tile-local replay signal at publication.
  // The writer's sibling also has to invalidate any cached data on an M hit.
  assign snoop_o=|publish && (committing.work.req.op==GETM ||
                 (|committing.work.probes && !committing.work.downgrade));
  assign snoop_line_o=committing.work.target;
  assign snoop_mask_o=committing.work.probes |
    (committing.work.req.op==GETM ? (8'd1<<committing.work.key.src) : 0);
  int probes,forwards,invalidations;
  always_comb begin
    probes=0; forwards=0; invalidations=0;
    for(int h=0;h<8;h++) begin
      probes+=$countones(event_o[h].probe);
      forwards+=int'(event_o[h].got_data);
      if(!event_o[h].work.downgrade) invalidations+=$countones(event_o[h].probe);
    end
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      hashed<=hash_i; epoch<=epoch_i; pub_turn<=0; pmu_o<='0;
      for(int i=0;i<8;i++) turn[i]<=0;
    end else begin
      for(int h=0;h<8;h++) if(launch[h]) turn[h]<=selected[h]+1;
      if(|publish) pub_turn<=winner+1;
      pmu_o.grants<=pmu_o.grants+int'(|publish);
      pmu_o.probes<=pmu_o.probes+probes;
      pmu_o.transfers<=pmu_o.transfers+forwards;
      pmu_o.invalidations<=pmu_o.invalidations+invalidations;
      pmu_o.retries<=pmu_o.retries+$countones(retry_o);
      pmu_o.blocked<=pmu_o.blocked+$countones(pending_o & ~start & ~retry_o);
    end
  end
`ifndef SYNTHESIS
  always @(posedge clk_i) if(rst_ni) begin
    assert($onehot0(publish) && $countones(launch)==$countones(start));
    assert($countones(active_o)==$countones(busy_o)) else $fatal(1,"C18_RESOURCE_COUNT");
    assert((active_o & valid_o)==0);
    for(int i=0;i<8;i++) if(valid_o[i]) assert(rsp_o[i].key.src==3'(i));
  end
`endif
endmodule
