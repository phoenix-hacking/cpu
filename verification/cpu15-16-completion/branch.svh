  // Collision stimulus for the existing consumer program. Disable branch
  // prediction to force a taken branch to request its own redirect.
  int delay_cycles;
  bit collision;
  always @(posedge clk) if (rst_n && active && admitted) begin
    for (int port=0;port<2;port++) begin
      if (dut.core.backend.provisional_accept[port] &&
          dut.core.backend.completion_offer[port].token==consumer_token &&
          consumer_token!=0 && !dut.core.backend.completion_offer[port].fault) begin
        for (int e=0;e<ENTRIES;e++) begin
          if (dut.core.backend.queue_q[e].valid && dut.core.backend.queue_q[e].token==consumer_token &&
              dut.core.backend.queue_q[e].uop.kind==OP_CONTROL &&
              dut.core.backend.queue_q[e].uop.predicted_pc!=dut.core.backend.completion_offer[port].next_pc) begin
            $display("BRANCH_OFFER delay=%0d cycle=%0d",delay_cycles,case_cycles);
            if (dut.core.backend.value_replay_valid) begin
              if (consumer_token<=victim_token || !recover_valid || !recover_inclusive ||
                  recover_token!=victim_token || recover_pc!=LOAD_PC ||
                  dut.core.backend.durable_accept_o[port]) $fatal(1,"BRANCH_AGE");
              collision=1;
              $display("COLLISION delay=%0d load=%0d branch=%0d",delay_cycles,victim_token,consumer_token);
            end
          end
        end
      end
    end
  end
  initial begin
    if (!$value$plusargs("DELAY=%d",delay_cycles)) $fatal(1,"DELAY_REQUIRED");
    if (!$value$plusargs("SEED=%d",seed)) seed=1;
    run_case(1,1,0,0);
    run_case(1,1,0,1);
    if (failed || completed!=2 || !collision) $fatal(1,"MISSING_COLLISION");
    $display("BRANCH_PASS width=%0d seed=%0d records=%0d comparisons=%0d",WIDTH,seed,records,comparisons);
    $finish;
  end
