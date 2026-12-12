`timescale 1ns/1ps
// Adversarial inputs at the completion, replay, fault, interrupt and
// physical-return boundaries. No forced architectural retirements.
module cpu15_coincidence_tb;
  localparam int ENTRIES=16, WRITE_PORTS=2;
  localparam bit OP_CONTROL=1;
  typedef struct packed { logic kind,destination_fp; logic[63:0] predicted_pc; } uop_t;
  typedef struct packed { logic[63:0] next_pc; logic fault,serial_flush; } metadata_t;
  typedef struct packed {
    logic valid,issued,done,destination_valid,cluster; logic[5:0] destination_physical; logic[63:0] token; uop_t uop; metadata_t metadata;
  } slot_t;
  typedef struct packed { logic[63:0] token,next_pc; logic valid,fault; } offer_t;
  slot_t queue_q[ENTRIES], queue_d[ENTRIES];
  offer_t completion_offer[WRITE_PORTS],durable_result_o[WRITE_PORTS];
  logic[1:0] provisional_accept,durable_accept_o;
  int head_q,head_d,tail_d,count_d,removed;
  function automatic int age_slot(int head, int count);
    return (head+count)%ENTRIES;
  endfunction
  logic replay_valid_i,value_replay_valid,effective_replay_valid,value_prediction_query_valid_o;
  logic[63:0] replay_token_i,replay_pc_i,value_replay_token,value_replay_pc,
    effective_replay_token,effective_replay_pc,value_prediction_query_token_o;
  logic flush_i,retiring_flush,selective_wait,selective_fire,redirect_valid_o,redirect_inclusive_o;
  logic[63:0] redirect_pc_o,redirect_token_o;
  wire backend_redirect=redirect_valid_o,backend_inclusive=redirect_inclusive_o;
  wire[63:0] backend_pc=redirect_pc_o,backend_token=redirect_token_o;
  logic service_redirect,ra_redirect;
  logic[63:0] service_pc,ra_redirect_pc,ra_redirect_token;
  wire recover_valid_o,recover_inclusive_o;
  wire[63:0] recover_pc_o,recover_token_o;
  wire recover=flush_i||redirect_valid_o,retire_flush=retiring_flush;
  wire[63:0] branch_token=redirect_token_o;
  wire recovery_inclusive=redirect_inclusive_o;
  localparam int BANKS=4;
  int retire_plan;
  wire writeback_enable_i=1,commit_ready_i=1,value_retirement_allow=1;
  wire[1:0] write_port_limit_i=2,mode_i=0;
  wire[7:0] count_q=16;
  typedef struct packed { logic valid,trap; logic[63:0] next_pc; } record_t;
  record_t retire_i[1];
  wire serial_retirement=0;
  metadata_t serial_result_q,serial_result_o;
  wire[63:0] trap_target=64'h180;
  always_comb begin
    retire_i[0]='0;
    retire_i[0].valid=retire_plan!=0;
    retire_i[0].trap=queue_q[head_q].metadata.fault;
  end
  logic irq_pending_i,empty_i,interrupt_offer;
  wire irq_drain_q=1,interrupt_sent_q=0;
  logic clk,ra_active,ra_restore,ra_trigger_q;
  wire ra_trigger;
  typedef struct packed { logic valid; logic[1:0] class_id; logic[63:0] owner; } physical_t;
  physical_t runahead_response_o;
  wire[63:0] ra_physical_owner_q=64'd43;
  `include "coincident.svh"

  int pairs[5][5][2], all_cases[2],cases,checks,latched;
  // br, vp and fault have ROB ages. IRQ is a pending line and a retained
  // physical reply has its own owner. Neither has a fabricated ROB age.
  task automatic trial(input int head,br,vp,ex,input bit[4:0] mask);
    int keep;
    bit valid,incl;
    logic[63:0] pc,token;
    head_q=head;
    for(int a=0;a<ENTRIES;a++)begin
      queue_q[age_slot(head,a)]='0;
      queue_q[age_slot(head,a)].valid=1;
      queue_q[age_slot(head,a)].issued=1;
      queue_q[age_slot(head,a)].token=64'(a+1);
      queue_q[age_slot(head,a)].uop.kind=mask[0]&&a==br;
      queue_q[age_slot(head,a)].done=mask[2]&&a==ex;
      queue_q[age_slot(head,a)].metadata.fault=mask[2]&&a==ex;
    end
    completion_offer[0]='{valid:mask[0],token:64'(br+1),next_pc:64'hb0,default:'0};
    completion_offer[1]='0;
    value_replay_valid=mask[1]; value_replay_token=64'(vp+1);value_replay_pc=64'hc0;
    irq_pending_i=mask[3];empty_i=0;
    runahead_response_o='{valid:mask[4],class_id:0,owner:43};
    #1;clk=1;#1;clk=0;#1;
    if(ra_trigger_q||ra_trigger) $fatal(1,"CPU15_LATE_REARM");
    if(interrupt_offer) $fatal(1,"CPU15_IRQ_BEFORE_DRAIN");
    keep=ENTRIES;valid=0;incl=0;token=0;pc=0;
    // Live replay blocks retirement. A fault is precise only at the head.
    // A branch keeps its own identity. Replay drops the failed load too.
    if(mask[2] && ex==0 && !mask[1]) begin
      keep=0;valid=1;incl=1;pc=64'h180;
    end else for(int a=0;a<ENTRIES;a++) if(!valid)begin
      if(mask[1]&&a==vp) begin keep=a;valid=1;incl=1;pc=64'hc0;token=64'(a+1);end
      if(mask[0]&&a==br) begin keep=a+1;valid=1;pc=64'hb0;token=64'(a+1);end
    end
    if({recover_valid_o,recover_pc_o,recover_token_o,recover_inclusive_o}!=={valid,pc,token,incl})
      $fatal(1,"CPU15_COINCIDENT_RESTART mask=%b br=%d vp=%d ex=%d",mask,br,vp,ex);
    if(count_d!=keep||tail_d!=age_slot(head,keep)||
       durable_accept_o!={1'b0,mask[0]&&br<keep}) $fatal(1,"CPU15_COINCIDENT_ACCEPT");
    for(int a=0;a<ENTRIES;a++)begin
      if(queue_d[age_slot(head,a)].valid!=(a<keep)) $fatal(1,"CPU15_CANCELED_IDENTITY");
      checks++;
    end
    for(int i=0;i<5;i++)for(int j=i+1;j<5;j++)
      if(mask==((5'b1<<i)|(5'b1<<j))) pairs[i][j][head==0?0:1]++;
    if(&mask)all_cases[head==0?0:1]++;
    cases++;
  endtask
  initial begin
    clk=0;replay_valid_i=0;replay_token_i=0;replay_pc_i=0;value_prediction_query_valid_o=0;
    value_prediction_query_token_o=0;selective_wait=0;selective_fire=0;flush_i=0;
    ra_redirect=0;ra_redirect_pc=0;ra_redirect_token=0;ra_restore=0;ra_active=0;
    serial_result_q='0;
    for(int h=0;h<=15;h+=15)
      for(int b=0;b<16;b++)for(int p=0;p<16;p++)if(p!=b)
        for(int e=0;e<16;e++)if(e!=b&&e!=p)
          for(int m=0;m<32;m++)if($countones(m)==2||m==31)trial(h,b,p,e,5'(m));
    for(int k=0;k<2;k++)begin
      if(all_cases[k]!=3360)$fatal(1,"CPU15_ALL_EVENTS_MISSING");
      for(int i=0;i<5;i++)for(int j=i+1;j<5;j++)
        if(pairs[i][j][k]!=3360)$fatal(1,"CPU15_PAIR_MISSING");
    end
    // Exercise both IRQ levels, both return classes, a stale physical owner,
    // the last active cycle, restore and a return outside the active episode.
    for(int m=0;m<64;m++)begin
      ra_active=m[0];ra_restore=m[1];irq_pending_i=m[2];empty_i=m[3];
      runahead_response_o='{valid:1,class_id:{1'b0,m[4]},owner:m[5]?64'd43:64'd44};
      #1;clk=1;#1;clk=0;#1;
      if(ra_trigger!=(m[0]&&!m[1]&&!m[4]&&m[5])) $fatal(1,"CPU15_TRIGGER_OWNER");
      if(interrupt_offer!=(m[2]&&m[3])) $fatal(1,"CPU15_IRQ_OFFER");
      if(ra_trigger)latched++;
    end
    if(latched!=4||cases!=73920||checks!=1182720)$fatal(1,"CPU15_COINCIDENCE_INVENTORY");
    $display("CPU15_COINCIDENCE_PASS cases=%0d pairs=10 five_way=6720 placements=3360 heads=2 identities=%0d trigger_irq=64 matched=%0d",cases,checks,latched);
    $finish;
  end
endmodule
