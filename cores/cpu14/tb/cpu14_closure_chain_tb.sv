`timescale 1ns/1ps
// Actual unit-port chains; source0 anchors placement and source1 carries data.
module cpu14_closure_chain_tb;
  import cpu08_pkg::*;
  cpu14_qualification_if controls();
  cpu14_closure_backend_harness #(.PREDICTIVE(1)) harness(controls);
  int seed=1,cases=0;
  function automatic op_kind_t unit_kind(input int port_id);
    case(port_id)
      FU_MDU:return OP_MDU;
      FU_FP:return OP_FP;
      FU_SERIAL:return OP_SERIAL;
      default:return OP_ALU;
    endcase
  endfunction
  task automatic chain_case(input int length,unit_id,remote_case,latency_class);
    uop_t u;
    int port_id,other_port,attempts,previous_register,queued_home[2];
    bit target_home,initial_home;
    longint unsigned target,before_remote,before_local;
    longint unsigned fillers[$];
    bit fillers_pending;
    @(negedge harness.clk);harness.rst_n=0;
    harness.local_latency=latency_class==0?1:2;
    harness.remote_latency=latency_class==0?2:5;
    harness.eligible_mask='1;harness.reset_machine();harness.random_timing=0;
    harness.send_pair(harness.operation(OP_MDU,3,0,0,0,-1,0,-1,0,71),
                      harness.operation(OP_FP,4,0,0,0,-1,0,-1,0,73));
    initial_home=harness.delivery_mode==2&&((unit_id==FU_ALU1||unit_id==FU_FP)^(remote_case!=0));
    harness.send_one(harness.operation(initial_home?OP_FP:OP_MDU,9,0,0,0,-1,0,-1,0,79));
    harness.drain();previous_register=9;
    before_remote=harness.fabric_state.remote_launches;before_local=harness.fabric_state.local_launches;
    for(int hop=0;hop<length;hop++)begin
      fillers.delete();
      port_id=unit_id;
      if(remote_case!=0&&hop%2!=0)begin
        if(unit_id<2)port_id=unit_id^1;
        else port_id=unit_id==FU_FP?FU_MDU:FU_FP;
      end
      target_home=harness.delivery_mode==2&&(port_id==FU_ALU1||port_id==FU_FP);
      attempts=0;
      while(harness.jobs[port_id].valid&&attempts<3000)begin harness.tick();attempts++;end
      harness.require(!harness.jobs[port_id].valid,"CPU14_CLOSURE_CHAIN_SERVICE","previous same-unit service did not drain");
      harness.eligible_mask=FU_COUNT'(1)<<port_id;
      if(harness.delivery_mode==2&&!harness.steering&&port_id<2)begin
        harness.force_issue_stall=1;other_port=target_home?FU_MDU:FU_FP;
        // Earlier opposite-home fillers remain genuinely queued. Recompute
        // their accepted ownership from the independent ledger before adding
        // enough work to make this hop's intended home strictly less loaded.
        do begin
          queued_home[0]=0;queued_home[1]=0;
          foreach(harness.active[i])if(!harness.ledger[harness.active[i]].issued&&
            !harness.ledger[harness.active[i]].completed)
              queued_home[int'(harness.ledger[harness.active[i]].cluster)]++;
          if(queued_home[int'(!target_home)]<=queued_home[int'(target_home)])begin
            harness.send_one(harness.operation(unit_kind(other_port),-1,0,0,0,-1,0,-1,0,3));
            fillers.push_back(harness.last_token);
          end
        end while(queued_home[int'(!target_home)]<=queued_home[int'(target_home)]);
      end
      u=harness.operation(unit_kind(port_id),10+hop,0,target_home?4:3,0,previous_register,0,-1,0,81+hop);
      if(port_id==FU_SERIAL)begin u.serializing=0;u.insn[20]=0;u.raw=u.insn;end
      harness.send_one(u);target=harness.last_token;harness.force_issue_stall=0;
      harness.require(harness.ledger[target].cluster==target_home,"CPU14_CLOSURE_CHAIN_HOME","target did not acquire intended execution home");
      attempts=0;
      while(!harness.ledger[target].issued&&attempts<3000)begin harness.tick();attempts++;end
      harness.require(harness.ledger[target].issued,"CPU14_CLOSURE_CHAIN_PROGRESS","ready chain did not reach selected unit");
      for(int port_index=0;port_index<FU_COUNT;port_index++)if(controls.issue_accept[port_index]&&controls.issues[port_index].token==target)
        harness.require(port_index==port_id,"CPU14_CLOSURE_CHAIN_UNIT","chain consumed through a different execution unit");
      previous_register=10+hop;
      // Release placement-only work after the target has demonstrably issued
      // through its selected unit. Otherwise six alternating hops can fill the
      // entire finite ROB with intentionally unserviced skew operations.
      harness.eligible_mask='1;attempts=0;
      do begin
        fillers_pending=0;
        foreach(fillers[i])fillers_pending|=!harness.ledger[fillers[i]].completed;
        if(fillers_pending)begin harness.tick();attempts++;end
        harness.require(attempts<1000,"CPU14_CLOSURE_CHAIN_FILLER","placement work did not receive fair unit service");
      end while(fillers_pending);
    end
    harness.eligible_mask='1;harness.drain();
    if(remote_case!=0)harness.require(harness.fabric_state.remote_launches-before_remote>=64'(length),
      "CPU14_CLOSURE_CHAIN_REMOTE","alternating chain did not cross homes at every link");
    else harness.require(harness.fabric_state.local_launches-before_local>=64'(length),
      "CPU14_CLOSURE_CHAIN_LOCAL","local chain did not physically deliver every link");
    cases++;
    $display("CPU14_CLOSURE_CELL kind=chain length=%0d unit=%0d remote=%0d latency=%0d checks=%0d",length,unit_id,remote_case,latency_class,harness.checks);
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));
    controls.command_valid=0;controls.command_kind=0;controls.accepted_width=0;controls.alias_kind=0;
    controls.shortage_kind=0;controls.fault_lane=-1;controls.ready_set=0;controls.capability_case=0;controls.skew=0;controls.chain=0;
    wait(controls.command_ready);
    for(int l=0;l<3;l++)for(int unit_id=0;unit_id<FU_COUNT;unit_id++)
      for(int remote_case=0;remote_case<(harness.delivery_mode==2?2:1);remote_case++)for(int latency_class=0;latency_class<2;latency_class++)
        chain_case(l==0?1:l==1?2:6,unit_id,remote_case,latency_class);
    harness.require(cases==(harness.delivery_mode==2?60:30),"CPU14_CLOSURE_CHAIN_INVENTORY","missing legal latency/unit chain product");
    $display("CPU14_CLOSURE_CHAIN_PASS seed=%0d cases=%0d mode=%0d checks=%0d",seed,cases,harness.delivery_mode,harness.checks);
    $finish;
  end
  initial begin #10000000;$fatal(1,"CPU14_CLOSURE_CHAIN_TIMEOUT");end
endmodule
