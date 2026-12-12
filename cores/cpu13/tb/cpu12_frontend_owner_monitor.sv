`timescale 1ns/1ps
// Independent public-protocol ledger. This checker never reads the DUT's FTQ,
// owner table, request slots, predictor helpers, or reference counters.
module cpu12_frontend_owner_monitor #(parameter int HART=0,WIDTH=4,FTQ_LIMIT=8,parameter bit REQUIRE_FENCE=1)(
  input logic clk_i,rst_ni,
  input cpu12_pkg::front_event_t events_i[cpu12_pkg::FRONT_EVENTS],
  input cpu05_pkg::retire_t retire_i[WIDTH],input logic[63:0] retire_token_i[WIDTH],
  output logic drained_o,
  output logic[63:0] checks_o,allocations_o,releases_o,dispatches_o,commits_o,retires_o,
  output logic[63:0] interrupts_o,fences_o,queue_flushes_o,requests_o,responses_o,killed_o
);
  import cpu12_pkg::*;
  typedef struct packed {bit active,cancelled;logic[63:0] epoch;int queued,owned;} region_model_t;
  typedef struct packed {bit live,committed;logic[63:0] region,pc;} token_model_t;
  typedef struct packed {bit live,prefetch;logic[63:0] region,epoch,address;} request_model_t;
  region_model_t regions[logic[63:0]];
  token_model_t tokens[logic[63:0]];
  request_model_t requests[logic[63:0]];
  int live_regions,live_tokens,live_requests;
  logic[63:0] last_region,last_token,last_request,transport_epoch;
  logic[63:0] decoded,queued_killed,committed_survivals,drains_with_owners;
  /* verilator lint_off BLKSEQ */
  assign drained_o=live_regions==0&&live_tokens==0&&live_requests==0;
  task automatic require(input bit condition,input string detail);
    checks_o++;
    if(!condition)$fatal(1,"CPU12_SMP_FRONT_OWNER hart=%0d %s",HART,detail);
  endtask
  task automatic check_final;
    require(drained_o,"all region/token/accepted-transport owners drained");
    require(allocations_o>0&&allocations_o==releases_o,"all allocated FTQ lifetimes were released");
    require(commits_o>0&&commits_o==retires_o,"every commitment reached registered retirement release");
    require(dispatches_o+interrupts_o==retires_o+killed_o,"dispatch/IRQ ownership conserved across retirement and recovery");
    require(decoded==dispatches_o+queued_killed,"decoded queue ownership conserved");
    require(requests_o>0&&requests_o==responses_o,"all accepted instruction transactions drained");
    if(REQUIRE_FENCE)require(fences_o>0,"actual context/code synchronization observed");
    foreach(regions[id])require(!regions[id].active&&regions[id].queued==0&&regions[id].owned==0,"no remaining FTQ reference");
    foreach(tokens[token])require(!tokens[token].live,"no remaining instruction owner");
    foreach(requests[token])require(!requests[token].live,"no remaining request owner");
  endtask
  always @(posedge clk_i)begin : observe
    front_event_t e;
    int retired_count,commit_count,lane_match;
    logic[WIDTH-1:0] released_lanes;
    logic[63:0] committed_token[WIDTH],committed_pc[WIDTH];
    bit killed;logic unused_event;
    if(!rst_ni)begin
      regions.delete();tokens.delete();requests.delete();live_regions=0;live_tokens=0;live_requests=0;
      last_region=0;last_token=0;last_request=0;transport_epoch=0;decoded=0;queued_killed=0;committed_survivals=0;drains_with_owners=0;
      checks_o=0;allocations_o=0;releases_o=0;dispatches_o=0;commits_o=0;retires_o=0;
      interrupts_o=0;fences_o=0;queue_flushes_o=0;requests_o=0;responses_o=0;killed_o=0;
    end else begin
      retired_count=0;commit_count=0;released_lanes=0;lane_match=-1;e='0;killed=0;
      for(int lane=0;lane<WIDTH;lane++)begin committed_token[lane]=0;committed_pc[lane]=0;end
      for(int n=0;n<FRONT_EVENTS;n++)if(events_i[n].valid)begin
        e=events_i[n];
        case(e.kind)
          FRONT_ALLOC:begin
            require(e.id!=0&&e.id>last_region&&(!regions.exists(e.id)||!regions[e.id].active),"nonzero monotonic FTQ allocation without reuse");
            require(e.epoch==transport_epoch,"new prediction uses current fetch epoch");
            regions[e.id]='0;regions[e.id].active=1;regions[e.id].epoch=e.epoch;
            last_region=e.id;live_regions++;allocations_o++;
          end
          FRONT_DECODE:begin
            require(regions.exists(e.id)&&regions[e.id].active&&!regions[e.id].cancelled&&regions[e.id].epoch==e.epoch,"decode retains live original metadata");
            regions[e.id].queued++;decoded++;
          end
          FRONT_DISPATCH,FRONT_IRQ:begin
            require(e.token!=0&&e.token>last_token&&!tokens.exists(e.token),"unique monotonic backend token");
            if(e.kind==FRONT_IRQ)begin require(e.id==0,"IRQ injection has no FTQ byte owner");interrupts_o++;end
            else begin
              require(regions.exists(e.id)&&regions[e.id].active&&!regions[e.id].cancelled&&regions[e.id].epoch==e.epoch&&regions[e.id].queued>0,"dispatch transfers a queued reference");
              regions[e.id].queued--;regions[e.id].owned++;dispatches_o++;
            end
            tokens[e.token]='0;tokens[e.token].live=1;tokens[e.token].region=e.id;tokens[e.token].pc=e.pc;
            last_token=e.token;live_tokens++;
          end
          FRONT_COMMIT:begin
            require(tokens.exists(e.token)&&tokens[e.token].live&&!tokens[e.token].committed&&tokens[e.token].region==e.id&&tokens[e.token].pc==e.pc,"commit protects an exact pending owner");
            if(e.id!=0)require(regions[e.id].active&&regions[e.id].epoch==e.epoch,"commit retains original allocation epoch");
            require(commit_count<WIDTH,"commit event width");
            committed_token[commit_count]=e.token;committed_pc[commit_count]=e.pc;commit_count++;
            tokens[e.token].committed=1;commits_o++;
          end
          FRONT_RETIRE:begin
            require(tokens.exists(e.token)&&tokens[e.token].live&&tokens[e.token].committed&&tokens[e.token].region==e.id&&tokens[e.token].pc==e.pc,"retirement releases exact protected owner");
            lane_match=-1;
            for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid&&retire_token_i[lane]==e.token)lane_match=lane;
            require(lane_match>=0,"retire event agrees with registered architectural token");
            if(lane_match>=0)begin
              require(!released_lanes[lane_match]&&retire_i[lane_match].pc==e.pc&&retire_i[lane_match].next_pc==e.next_pc,"unique registered architectural retirement");
              released_lanes[lane_match]=1;
            end
            if(e.id!=0)begin
              require(regions.exists(e.id)&&regions[e.id].active&&regions[e.id].epoch==e.epoch&&regions[e.id].owned>0,"retire retains original FTQ epoch and reference");
              regions[e.id].owned--;
            end
            tokens[e.token].live=0;live_tokens--;retires_o++;
          end
          FRONT_DEMAND,FRONT_PREFETCH:begin
            require(e.token!=0&&e.token>last_request&&!requests.exists(e.token),"unique instruction transport lifetime");
            requests[e.token]='0;requests[e.token].live=1;requests[e.token].prefetch=e.kind==FRONT_PREFETCH;
            requests[e.token].region=e.id;requests[e.token].epoch=e.epoch;requests[e.token].address=e.pc;
            last_request=e.token;live_requests++;requests_o++;
          end
          FRONT_REFILL,FRONT_STALE,FRONT_DROP:begin
            if(!(e.kind==FRONT_STALE&&e.late)&&e.token!=0)begin
              require(requests.exists(e.token)&&requests[e.token].live&&requests[e.token].epoch==e.epoch&&requests[e.token].address==e.pc,"response matches exact accepted request");
              require(requests[e.token].prefetch==e.prefetch,"response retains binding/nonbinding class");
              require(e.id==0||requests[e.token].region==e.id,"response retains its original FTQ identity");
              if(e.kind==FRONT_REFILL)require(e.epoch==transport_epoch&&regions.exists(e.id)&&regions[e.id].active&&!regions[e.id].cancelled,"obsolete bytes cannot become executable");
              if(e.kind==FRONT_DROP)require(requests[e.token].prefetch,"nonbinding drop belongs to prefetch");
              requests[e.token].live=0;live_requests--;responses_o++;
            end
          end
          FRONT_OVERRIDE,FRONT_DECODE_CORRECT:begin
            require(regions.exists(e.id)&&regions[e.id].active,"correction retains its FTQ owner");
            if(e.kind==FRONT_OVERRIDE)require(regions[e.id].queued==0&&regions[e.id].owned==0&&!regions[e.id].cancelled,"late backing correction cannot overwrite consumed metadata");
            foreach(regions[id])if(regions[id].active&&id>e.id)begin
              require(regions[id].queued==0&&regions[id].owned==0,"internal correction cancels only undelivered younger regions");regions[id].cancelled=1;
            end
            transport_epoch=e.epoch+1;
          end
          FRONT_RECOVER,FRONT_FENCE:begin
            if(e.kind==FRONT_FENCE)fences_o++;
            if(e.late)begin queue_flushes_o++;if(live_tokens>0)drains_with_owners++;end
            foreach(regions[id])if(regions[id].active)begin
              queued_killed+=64'(regions[id].queued);regions[id].queued=0;regions[id].cancelled=1;
            end
            foreach(tokens[token])if(tokens[token].live)begin
              killed=!e.late&&!tokens[token].committed&&(e.fault||token>e.token||(e.taken&&token==e.token));
              if(killed)begin
                if(tokens[token].region!=0)begin
                  require(regions[tokens[token].region].owned>0,"recovery owns the removed FTQ reference");regions[tokens[token].region].owned--;
                end
                tokens[token].live=0;live_tokens--;killed_o++;
              end else if(tokens[token].committed)committed_survivals++;
            end
            transport_epoch=e.epoch+1;
          end
          FRONT_FREE:begin
            require(regions.exists(e.id)&&regions[e.id].active&&regions[e.id].epoch==e.epoch&&regions[e.id].queued==0&&regions[e.id].owned==0,"FTQ release waits for all metadata consumers");
            regions[e.id].active=0;live_regions--;releases_o++;
          end
          default:;
        endcase
      end
      unused_event=^e;
      for(int lane=0;lane<WIDTH;lane++)if(retire_i[lane].valid)begin retired_count++;require(released_lanes[lane],"every registered retirement released metadata");end
      require(retired_count==$countones(released_lanes),"retirement event count agrees with architectural observation");
      require(live_regions>=0&&live_regions<=FTQ_LIMIT&&live_tokens>=0&&live_requests>=0,"owner conservation bounds");
      // These pre-edge COMMIT observations must become the service's registered
      // architectural retirements at this edge, in the same prefix order.
      #1;
      for(int lane=0;lane<WIDTH;lane++)begin
        require(retire_i[lane].valid==(lane<commit_count),"raw commitment and registered retirement prefixes agree");
        if(lane<commit_count)require(retire_token_i[lane]==committed_token[lane]&&retire_i[lane].pc==committed_pc[lane],"raw commitment preserves exact registered identity");
      end
    end
  end
  logic unused_observations;assign unused_observations=^{committed_survivals,drains_with_owners};
endmodule
