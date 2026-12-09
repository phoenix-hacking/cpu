`timescale 1ns/1ps
// Recovery intersects actual backend promises or actual launched data routes.
module cpu14_closure_prediction_recovery_tb;
  import cpu08_pkg::*;
  cpu14_qualification_if controls();
  cpu14_closure_backend_harness #(.PREDICTIVE(1)) harness(controls);
  int seed=1,cases=0;
  task automatic recovery_case(input int recovery_kind,phase);
    uop_t head;
    longint unsigned head_token,consumer_token,before_cancel,before_route_cancel,new_token;
    int attempts;
    harness.eligible_mask='1;harness.reset_machine();harness.random_timing=0;
    harness.force_commit_stall=1;harness.force_issue_stall=1;
    head=harness.operation(OP_MDU,-1,0,0,0,-1,0,-1,0,517);
    if(recovery_kind==0)begin head.fault=1;head.cause=13;head.tval=64'h1234;end
    harness.send_one(head);head_token=harness.last_token;
    // Three real, withheld fixed-home FP owners keep both ALUs locally in the
    // balanced profile even while the nonfaulting head occupies cluster zero.
    // They are killed by the same recovery boundary.
    harness.send_pair(harness.operation(OP_FP,-1,0,0,0,-1,0,-1,0,7),
                      harness.operation(OP_FP,-1,0,0,0,-1,0,-1,0,9));
    harness.send_one(harness.operation(OP_FP,-1,0,0,0,-1,0,-1,0,11));
    harness.send_pair(harness.operation(OP_ALU,5,0,0,0,-1,0,-1,0,31),
                      harness.operation(OP_ALU,6,0,5,0,-1,0,-1,0,37));
    consumer_token=harness.last_token;
    harness.eligible_mask=FU_COUNT'(3);harness.force_issue_stall=0;
    attempts=0;
    while(harness.prediction_state.pending==0&&attempts<3000)begin harness.tick();attempts++;end
    harness.require(harness.prediction_state.pending>0&&!harness.ledger[consumer_token].issued,
      "CPU14_CLOSURE_RECOVERY_PROMISE","recovery target never acquired an actual accepted-producer promise");
    before_cancel=harness.prediction_state.cancelled;before_route_cancel=harness.fabric_state.cancellations;
    if(phase!=0)begin
      harness.tick();
      harness.require(harness.fabric_state.pending_routes>0&&!harness.ledger[consumer_token].issued,
        "CPU14_CLOSURE_RECOVERY_ROUTE","recovery did not overlap retained launched data");
    end
    case(recovery_kind)
      0:harness.force_commit_stall=0;
      1:begin harness.replay_valid=1;harness.replay_token=head_token;harness.replay_pc=64'h80001000;end
      2:harness.flush=1;
    endcase
    harness.tick();harness.replay_valid=0;harness.flush=0;
    if(phase==0)harness.require(harness.prediction_state.cancelled>before_cancel,
      "CPU14_CLOSURE_RECOVERY_CANCEL","accepted prediction lacked its exact cancellation");
    else harness.require(harness.fabric_state.cancellations>before_route_cancel,
      "CPU14_CLOSURE_RECOVERY_CANCEL","accepted data route lacked its exact cancellation");
    harness.eligible_mask='1;harness.force_commit_stall=0;harness.drain();
    harness.require(!harness.ledger[consumer_token].alive&&!harness.ledger[consumer_token].issued&&
      harness.prediction_state.pending==0&&harness.fabric_state.pending_routes==0,
      "CPU14_CLOSURE_RECOVERY_LEAK","killed consumer issued or retained a promise/data route");
    harness.send_pair(harness.operation(OP_ALU,5,0,0,0,-1,0,-1,0,113),
                      harness.operation(OP_ALU,6,0,5,0,-1,0,-1,0,127));
    new_token=harness.last_token;harness.drain();
    harness.require(new_token>consumer_token&&harness.ledger[new_token].retired,
      "CPU14_CLOSURE_RECOVERY_REUSE","new owner failed checked physical/collector reuse");
    cases++;
    $display("CPU14_CLOSURE_CELL kind=prediction_recovery recovery=%0d phase=%0d checks=%0d",recovery_kind,phase,harness.checks);
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    controls.command_valid=0;controls.command_kind=0;controls.accepted_width=0;controls.alias_kind=0;
    controls.shortage_kind=0;controls.fault_lane=-1;controls.ready_set=0;controls.capability_case=0;controls.skew=0;controls.chain=0;
    wait(controls.command_ready);
    for(int kind=0;kind<3;kind++)for(int phase=0;phase<2;phase++)recovery_case(kind,phase);
    harness.require(cases==6,"CPU14_CLOSURE_RECOVERY_INVENTORY","missing recovery/promise/data overlap");
    $display("CPU14_CLOSURE_PREDICTION_RECOVERY_PASS seed=%0d cases=%0d mode=%0d checks=%0d",seed,cases,harness.delivery_mode,harness.checks);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU14_CLOSURE_RECOVERY_TIMEOUT");end
endmodule
