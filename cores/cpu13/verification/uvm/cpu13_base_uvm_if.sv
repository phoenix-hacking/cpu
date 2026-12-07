`timescale 1ns/1ps
interface cpu13_base_uvm_if(input logic clk);
  import cpu05_pkg::*;
  logic rst_n,active,done,commit_ready,prediction_enable;
  int stage,width,entries;
  logic fusion_enable,opcache_enable,single_step;
  cpu13_fusion_pkg::fusion_request_t fusion_issue;
  logic fusion_issue_ready;
  cpu08_pkg::result_t fusion_results[2];
  logic[1:0] fusion_result_ready;
  cpu13_fusion_pkg::fusion_debug_t fusion_debug;
  cpu13_decode_pkg::opcache_debug_t opcache_debug;
  cpu13_decode_pkg::opcache_event_t opcache_events[cpu13_decode_pkg::OPCACHE_EVENTS];
  logic[63:0] fused_operations;
  cpu11_pkg::memory_policy_t policy;
  cpu08_pkg::backend_debug_t debug;
  cpu08_pkg::allocation_t allocated[4];
  cpu11_pkg::live_t live[32];
  cpu08_pkg::issue_t issued[cpu08_pkg::FU_COUNT];
  cpu08_pkg::result_t completed[cpu08_pkg::FU_COUNT],memory_result;
  logic[cpu08_pkg::FU_COUNT-1:0] issue_ready,result_ready;
  logic memory_ready,memory_issue,recover_valid,recover_inclusive;
  logic[63:0] memory_token,recover_token,recover_pc;
  cpu11_pkg::memory_event_t memory_event,memory_completion,memory_replay,memory_translation;
  cpu11_pkg::memory_debug_t memory_debug;
  logic cache_offer_valid,cache_offer_ready;
  cpu11_pkg::data_req_t cache_offer;
  logic lower_offer_valid,lower_offer_ready,lower_response_valid,lower_response_ready;
  cpu11_pkg::data_req_t lower_offer;
  cpu11_pkg::data_rsp_t lower_response;
  cpu11_verif_pkg::front_sample_t front[32];
  logic[63:0] time_value;
  logic cvalid,cready,crvalid,crready,clear_res;
  mem_req_t creq,mreq;
  mem_rsp_t crsp,mrsp;
  logic mvalid,mready,mrvalid,mrready;
  retire_t retired[4];
  logic[63:0] retire_token[4];
  csr_state_t csrs;
  assert property(@(posedge clk)disable iff(!rst_n)cvalid&&!cready|=>cvalid&&$stable(creq))else $fatal(1,"CPU11_CORE_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n)mvalid&&!mready|=>mvalid&&$stable(mreq))else $fatal(1,"CPU11_MEMORY_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n)mrvalid&&!mrready|=>mrvalid&&$stable(mrsp))else $fatal(1,"CPU11_AGENT_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n)cache_offer_valid&&!cache_offer_ready|=>cache_offer_valid&&$stable(cache_offer))else $fatal(1,"CPU11_CACHE_OFFER_HOLD");
  assert property(@(posedge clk)disable iff(!rst_n)lower_offer_valid&&!lower_offer_ready|=>lower_offer_valid&&$stable(lower_offer))else $fatal(1,"CPU11_LOWER_OFFER_HOLD");
  for(genvar l=0;l<4;l++)begin: retirement_contract
    assert property(@(posedge clk)disable iff(!rst_n)retired[l].valid&&retired[l].trap|->
      !retired[l].rd_write&&!retired[l].fp_write&&!retired[l].mem_write&&retired[l].mem_mask==0)
      else $fatal(1,"CPU11_TRAP_EFFECT");
    if(l>0)begin: prefix
      assert property(@(posedge clk)disable iff(!rst_n)retired[l].valid|->retired[l-1].valid&&!retired[l-1].trap&&!retired[l].trap)
        else $fatal(1,"CPU11_RETIRE_PREFIX");
    end
  end
endinterface
