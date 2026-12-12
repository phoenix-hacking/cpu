`timescale 1ns/1ps
// A warm reset is a drain protocol, not an asynchronous erasure of ownership.
// This module is in the cold-reset domain. Its external transport tags are not
// reused by warm reset; the old core-local ID is restored only on a matching
// response. Exhaustion is fail-closed until an explicit provider epoch barrier
// acknowledges that no old response can ever recur. Cold reset requires the
// whole external reset domain. Occupied core requests may wait through recycle.
module cpu14_reset_guard #(
  parameter int OCCUPIED=8,IDLE_CYCLES=2,RESET_CYCLES=2,MAX_TAGS=65536
)(
  input logic clk_i,cold_rst_ni,
  input logic quiesce_i,warm_reset_i,
  input logic[OCCUPIED-1:0] occupied_i,
  input logic external_coherent_idle_i,
  // ACK closes every old provider/duplicate-response epoch. It is not merely
  // an indication that the local core currently has no requests.
  output logic recycle_request_o,input logic recycle_ack_i,
  output logic admission_stop_o,local_rst_no,quiescent_o,reset_done_o,
  input logic core_req_valid_i,output logic core_req_ready_o,
  input cpu05_pkg::mem_req_t core_req_i,
  output logic core_rsp_valid_o,input logic core_rsp_ready_i,
  output cpu05_pkg::mem_rsp_t core_rsp_o,
  output logic req_valid_o,input logic req_ready_i,
  output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,
  input cpu05_pkg::mem_rsp_t rsp_i,
  output logic outstanding_o,tag_exhausted_o,
  output logic[63:0] accepted_o,completed_o,stale_o,warm_resets_o,recycles_o,
  output logic[16:0] allocated_tags_o
);
  import cpu05_pkg::*;
  typedef enum logic[1:0] {RUN,DRAIN,QUIET,RESET_LOCAL} state_t;
  state_t state_q;
  logic reset_pending_q,warm_seen_q,active_q,recycle_hold_q;
  logic[15:0] local_id_q,external_id_q;
  logic[16:0] next_tag_q;
  int unsigned quiet_count_q,reset_count_q;
  logic accepted,matched,returned,stale,all_idle,new_reset;
  assign new_reset=warm_reset_i&&!warm_seen_q;
  assign admission_stop_o=quiesce_i||warm_reset_i||state_q!=RUN||tag_exhausted_o||recycle_hold_q;
  assign local_rst_no=cold_rst_ni&&state_q!=RESET_LOCAL;
  assign outstanding_o=active_q;
  assign tag_exhausted_o=next_tag_q>=17'(MAX_TAGS);
  assign allocated_tags_o=next_tag_q;
  // A waiting core offer owns no external tag yet and may remain held while
  // this transport-only barrier runs. Requiring an empty ROB here would
  // deadlock the last requests already accepted into the core.
  assign recycle_request_o=cold_rst_ni&&tag_exhausted_o&&!active_q&&!rsp_valid_i&&
    external_coherent_idle_i&&!recycle_hold_q&&state_q!=RESET_LOCAL;
  assign req_valid_o=local_rst_no&&state_q!=QUIET&&!active_q&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;
  assign core_req_ready_o=local_rst_no&&state_q!=QUIET&&!active_q&&!tag_exhausted_o&&!recycle_hold_q&&req_ready_i;
  assign accepted=req_valid_o&&req_ready_i;
  assign matched=active_q&&rsp_i.id==external_id_q;
  assign core_rsp_valid_o=local_rst_no&&rsp_valid_i&&matched;
  // Stale/duplicate responses are consumed at the cold-domain boundary. They
  // must not occupy a current core response slot, including under backpressure.
  assign rsp_ready_o=cold_rst_ni&&(!matched||local_rst_no&&core_rsp_ready_i);
  assign returned=core_rsp_valid_o&&core_rsp_ready_i;
  assign stale=rsp_valid_i&&rsp_ready_o&&!matched;
  always_comb begin
    req_o=core_req_i;req_o.id=next_tag_q[15:0];
    core_rsp_o=rsp_i;core_rsp_o.id=local_id_q;
  end
  assign all_idle=!(|occupied_i)&&external_coherent_idle_i&&!active_q&&!core_req_valid_i&&!rsp_valid_i;
  assign quiescent_o=cold_rst_ni&&state_q==QUIET&&all_idle;
  always_ff @(posedge clk_i)begin
    if(!cold_rst_ni)begin
      state_q<=RUN;reset_pending_q<=0;warm_seen_q<=0;active_q<=0;recycle_hold_q<=0;
      local_id_q<=0;external_id_q<=0;next_tag_q<=0;quiet_count_q<=0;reset_count_q<=0;
      reset_done_o<=0;accepted_o<=0;completed_o<=0;stale_o<=0;warm_resets_o<=0;recycles_o<=0;
    end else begin
      reset_done_o<=0;
      if(recycle_hold_q&&!recycle_ack_i)recycle_hold_q<=0;
      if(recycle_ack_i&&!recycle_hold_q)begin
`ifndef SYNTHESIS
        assert(recycle_request_o)else $fatal(1,"CPU14_RESET_RECYCLE_ACK_WITHOUT_BARRIER");
`endif
        next_tag_q<=0;recycle_hold_q<=1;recycles_o<=recycles_o+1;
      end
      if(!warm_reset_i)warm_seen_q<=0;
      if(new_reset)begin warm_seen_q<=1;reset_pending_q<=1;end
      if(accepted)begin
        active_q<=1;local_id_q<=core_req_i.id;external_id_q<=next_tag_q[15:0];
        next_tag_q<=next_tag_q+1'b1;accepted_o<=accepted_o+1;
      end
      if(returned)begin active_q<=0;completed_o<=completed_o+1;end
      if(stale)stale_o<=stale_o+1;
      case(state_q)
        RUN:begin
          quiet_count_q<=0;
          if(quiesce_i||new_reset)state_q<=DRAIN;
        end
        DRAIN:begin
          if(all_idle)begin
            if(quiet_count_q==IDLE_CYCLES-1)begin
              quiet_count_q<=0;
              if(reset_pending_q||new_reset)begin state_q<=RESET_LOCAL;reset_count_q<=0;end
              else state_q<=QUIET;
            end else quiet_count_q<=quiet_count_q+1;
          end else quiet_count_q<=0;
          if(!quiesce_i&&!warm_reset_i&&!reset_pending_q&&!new_reset)begin state_q<=RUN;quiet_count_q<=0;end
        end
        QUIET:begin
          if(!all_idle)begin state_q<=DRAIN;quiet_count_q<=0;end
          else if(reset_pending_q||new_reset)begin state_q<=RESET_LOCAL;reset_count_q<=0;end
          else if(!quiesce_i&&!warm_reset_i)state_q<=RUN;
        end
        RESET_LOCAL:begin
`ifndef SYNTHESIS
          assert(!active_q&&!(|occupied_i)&&external_coherent_idle_i)
            else $fatal(1,"CPU14_RESET_LIVE_OBLIGATION");
`endif
          if(reset_count_q==RESET_CYCLES-1)begin
            reset_pending_q<=0;reset_done_o<=1;warm_resets_o<=warm_resets_o+1;
            state_q<=QUIET;reset_count_q<=0;
          end else reset_count_q<=reset_count_q+1;
        end
        default:state_q<=RUN;
      endcase
`ifndef SYNTHESIS
      assert(completed_o<=accepted_o&&accepted_o-completed_o==64'(active_q))
        else $fatal(1,"CPU14_RESET_TRANSPORT_LEDGER");
      assert(!accepted||!active_q)else $fatal(1,"CPU14_RESET_DUPLICATE_TRANSPORT");
      assert(!returned||matched)else $fatal(1,"CPU14_RESET_RESPONSE_OWNER");
      assert(!tag_exhausted_o||!accepted)else $fatal(1,"CPU14_RESET_TAG_REUSE");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!cold_rst_ni)req_valid_o&&!req_ready_i|=>req_valid_o&&$stable(req_o));
  assert property(@(posedge clk_i)disable iff(!cold_rst_ni)core_rsp_valid_o&&!core_rsp_ready_i|=>core_rsp_valid_o&&$stable(core_rsp_o));
  initial begin
    assert(OCCUPIED>0&&IDLE_CYCLES>=2&&RESET_CYCLES>=1&&MAX_TAGS>=1&&MAX_TAGS<=65536)
      else $fatal(1,"CPU14_RESET_CONFIGURATION");
  end
`endif
endmodule
