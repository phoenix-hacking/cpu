`timescale 1ns/1ps
// Replay controller with the production LSQ observation and policy equations.
// Controlled cutpoints for completed translation, ROB head and committed training.
module cpu15_access_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu11_pkg::*;
  import cpu15_integration_pkg::*;
  localparam int ENTRIES=2;
  localparam logic[63:0] PC=64'h8000_0020, PA=64'h8000_1000;
  bit clk, rst_n;
  always #5 clk=~clk;
  csr_state_t csr_state_o;
  cpu15_policy_pkg::policy_debug_t policy_state;
  logic[1:0] policy_effective_privilege;
  logic[15:0] policy_domain;
  logic policy_value_enable,policy_runahead_enable;
  wire value_prediction_enable_i=1,runahead_enable_i=1;
  live_t live_i[ENTRIES];
  logic translate_rsp_valid_i,snoop_valid_i;
  translate_rsp_t translate_rsp_i;
  wire[63:0] snoop_addr_i=PA;
  wire rv_q=0;
  data_req_t req_q;
  logic replay_valid_o,value_prediction_order_valid_o,value_prediction_order_ok_o;
  logic[63:0] replay_token_o,replay_pc_o,value_prediction_order_token_o;
  wire value_prediction_query_valid_i;
  wire[63:0] value_prediction_query_token_i;
  prediction_candidate_t value_prediction_candidate_o;
  prediction_head_t head;
  training_observation_t train;
  result_t actual;
  retire_t retired[1];
  logic[63:0] retired_token[1];
  wire can_retire,store_block,replay;
  wire[63:0] token,pc;
  speculative_value_t offer;
  value_prediction_debug_t dbg;
  `include "access.svh"

  cpu15_replay_control #(.WIDTH(1)) prediction(
    .clk_i(clk),.rst_ni(rst_n),.enable_i(policy_value_enable),.table_flush_i(1'b0),
    .domain_i(policy_domain),.head_i(head),.memory_candidate_i(value_prediction_candidate_o),
    .memory_result_i(actual),.memory_result_accepted_i(actual.valid),
    .order_valid_i(value_prediction_order_valid_o),.order_ok_i(value_prediction_order_ok_o),
    .order_token_i(value_prediction_order_token_o),.recover_valid_i(1'b0),.recover_inclusive_i(1'b0),
    .repair_ack_i(1'b0),.repair_value_safe_o(),.repair_actual_o(),.recover_token_i('0),.recover_pc_i('0),
    .retire_i(retired),.retire_token_i(retired_token),.training_i(train),.use_count_i('0),
    .value_offer_o(offer),.query_valid_o(value_prediction_query_valid_i),.query_token_o(value_prediction_query_token_i),
    .retirement_allow_o(can_retire),.store_block_o(store_block),.busy_o(),.replay_valid_o(replay),
    .replay_token_o(token),.replay_pc_o(pc),.debug_o(dbg));

  task automatic trial(input int relation, access_kind, cause, input bit enabled, changed);
    bit admit, revoked;
    rst_n=0; policy_state='0;policy_state.control=3;
    csr_state_o='0;csr_state_o.privilege=PRIV_M;
    head='0;train='0;actual='0;retired[0]='0;retired_token[0]=0;req_q='0;
    translate_rsp_i='0;translate_rsp_valid_i=0;snoop_valid_i=0;
    for(int i=0;i<ENTRIES;i++)begin q[i]='0;live_i[i]='0;end
    repeat(2)@(negedge clk);
    rst_n=1;
    repeat(2)@(negedge clk);
    train.valid=1;train.pc=PC;train.value=7;
    for(int i=1;i<=4;i++)begin train.token=64'(i);@(negedge clk);end
    train='0;
    // Same PC. Labels 0 and 17 fold to the same physical predictor slot.
    // Retain the old entry to test full tags even without a domain flush.
    policy_state.control[0]=enabled;
    case(relation)
      1:policy_state.label=12'h011;
      2:policy_state.label=12'h001;
      3:begin csr_state_o.mstatus[17]=1;csr_state_o.mstatus[12:11]=PRIV_U;policy_state.label=12'h003;end
      default:begin end
    endcase
    #1;
    if(policy_domain!=(relation==0?16'h3000:relation==1?16'h3011:relation==2?16'h3001:16'h0003))
      $fatal(1,"CPU15_DOMAIN_EFFECTIVE");
    head.valid=1;head.eligible=1;head.pc=PC;head.owner.domain=policy_domain;
    head.owner.token=9;head.owner.generation=9;head.owner.physical=33;
    live_i[0].valid=1;live_i[0].head=1;live_i[0].token=9;
    q[0].valid=1;q[0].token=9;q[0].uop.pc=PC;q[0].uop.insn=32'h0000_3083;
    q[0].uop.destination_valid=1;q[0].uop.destination=1;q[0].va_valid=1;q[0].pa_valid=1;
    q[0].size=3;q[0].mask=8'hff;q[0].va=PA;q[0].pa=PA;
    case(access_kind)
      1:q[0].pa=64'h1000_0000;
      2:q[0].fault=1;
      3:q[0].va=PA+1;
      4:q[0].pa=PA+1;
      5:q[0].pa_valid=0;
      6:q[0].store=1;
      7:q[0].mask=8'h0f;
      8:q[0].size=2;
      9:q[0].uop.destination_fp=1;
      10:q[0].uop.destination=0;
      11:live_i[0].head=0;
      12:q[0].va_valid=0;
      13:q[0].uop.insn[6:0]=7'h2f;
      14:q[0].completed=1;
      15:q[0].uop.insn[14:12]=2;
      default:begin end
    endcase
    #1;
    if(dbg.lookup_hit!=(enabled&&relation==0))$fatal(1,"CPU15_DOMAIN_TAG relation=%0d",relation);
    if(value_prediction_candidate_o.valid!=(access_kind==0))$fatal(1,"CPU15_ACCESS_CLASS kind=%0d",access_kind);
    admit=enabled&&relation==0&&access_kind==0;
    repeat(3)@(negedge clk);
    if(offer.valid!=admit||store_block!=admit||(admit&&offer.value!=7))$fatal(1,"CPU15_ACCESS_OFFER");
    if(!enabled)begin
      train.valid=1;train.pc=PC;train.token=11;train.value=9;
      #1;if(dbg.trained)$fatal(1,"CPU15_DISABLED_TRAIN");
      @(negedge clk);train='0;
    end
    if(admit&&cause!=0)begin
      q[0].executed=1;q[0].completed=1;
      actual.valid=1;actual.token=9;actual.value=changed?9:7;
      // 1 ordinary, 2 probe, 3 resolving alias, 4 disjoint resolving store.
      // An older live store alongside a predicted head is adversarial input
      // to the LSQ boundary. No claim of simultaneous ROB reachability.
      snoop_valid_i=cause==2;
      if(cause>=3)begin
        q[1].valid=1;q[1].store=1;q[1].token=8;q[1].mask=8'hff;
        live_i[1].valid=1;live_i[1].token=8;
        translate_rsp_valid_i=1;translate_rsp_i.token=8;
        translate_rsp_i.pa=cause==3?PA:PA+8;
      end
      #1;
      revoked=cause==2||cause==3;
      if(replay_valid_o!=revoked||dbg.order_revoked!=revoked||can_retire)$fatal(1,"CPU15_ACCESS_VERDICT cause=%0d",cause);
      @(negedge clk);
      actual='0;snoop_valid_i=0;translate_rsp_valid_i=0;
      #1;
      if(replay!=(revoked||changed)||(replay&&(pc!=PC||token!=9||dbg.replay_reason!=(revoked?2:1))))
        $fatal(1,"CPU15_ACCESS_REASON cause=%0d changed=%0d replay=%0d reason=%0d",cause,changed,replay,dbg.replay_reason);
      if(can_retire!=(cause==1&&!changed))$fatal(1,"CPU15_ACCESS_RETIRE");
      $display("CPU15_ORDER_CELL cause=%0d changed=%0d reason=%0d retire=%0d",cause,changed,dbg.replay_reason,can_retire);
    end else $display("CPU15_ACCESS_CELL relation=%0d access=%0d enabled=%0d admitted=%0d",relation,access_kind,enabled,offer.valid);
  endtask
  initial begin
    for(int rel=0;rel<4;rel++)for(int kind=0;kind<16;kind++)for(int en=0;en<2;en++)
      trial(rel,kind,0,1'(en),0);
    for(int why=1;why<=4;why++)for(int wrong=0;wrong<2;wrong++)trial(0,0,why,1,1'(wrong));
    $display("CPU15_ACCESS_PASS domains=128 order=8");
    $finish;
  end
endmodule
