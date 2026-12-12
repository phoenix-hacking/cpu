// Module-scope driver for cpu12_frontend_owner_matrix_tb.
// Only predictor-table contents are prepared. Every cached byte, FTQ slot,
// queued instruction, backend owner and retirement is created through the
// same public handshakes and independent ledgers as the other owner cases.
task automatic consumed_warm_tables;
  int index_value;
  logic [63:0] pc_value;
  logic [31:0] instruction_value;
  for (int k=0;k<FTQ;k++) begin
    pc_value=BASE+64'(16*k);index_value=int'(pc_value[8:4]);
    instruction_value=k==0?32'h0001_0067:encode_jal(k==FTQ-1?-16*(FTQ-1):16);
    dut.predictor.btb_q[index_value]='0;
    dut.predictor.btb_q[index_value].valid=1;
    dut.predictor.btb_q[index_value].tag=pc_value[63:4];
    dut.predictor.btb_q[index_value].slot_valid=1;
    dut.predictor.btb_q[index_value].instruction[0]=instruction_value;
    dut.predictor.btb_q[index_value].length[0]=4;
    dut.predictor.btb_q[index_value].target[0]=k==FTQ-1?BASE:pc_value+16;
  end
endtask

task automatic consumed_prepare(input int release_count,input bit release_immediately);
  int index_value;
  initialize();owner_nop_program();prediction=1;prefetch=1;
  fetch_ready_override=1;exact_response_delay=1;response_delay=1+(owner_seed%2);
  response_order_mode=0;retire_delay=0;retire_limit=4;
  hold_retirement=1;ready_limit=4;indirect_target=BASE+16;
  for(int k=0;k<FTQ;k++)
    put32(16*k,k==0?32'h0001_0067:encode_jal(k==FTQ-1?-16*(FTQ-1):16));
  @(negedge clk);consumed_warm_tables();tick(1);
  for(int n=0;n<600&&!owner_all_resolved();n++)tick();
  assert(owner_all_resolved()&&ledger_live==FTQ&&transport_epoch==0)
    else $fatal(1,"CPU12_CONSUMED_REAL_WARM_OWNERS");
  for(int k=0;k<FTQ;k++)begin
    index_value=(2*k)%16;
    assert(cache_shadow_valid[index_value]&&cache_shadow_address[index_value]==BASE+64'(16*k)&&
      cache_shadow_epoch[index_value]==0&&cache_shadow_authorized[index_value]==4'b1111)
      else $fatal(1,"CPU12_CONSUMED_ACCEPTED_WARM_BYTES");
  end
  // A real retirement prefix creates exactly the desired free positions.
  // The last warmup jump already predicted BASE; no redirect or epoch change
  // is needed to revisit its authorized bytes.
  owner_retire_prefix(release_count);
  // Prefix preparation caps retirement at its exact requested count. Restore
  // the four-lane limit before the subsequent live retirement/reuse wave.
  retire_limit=4;
  owner_pc=BASE;owner_branch_pc=BASE;owner_branch_target=BASE+2048;
  owner_fast_next=BASE+16;owner_slow_next=BASE+2048;
  hold_issue=1;ready_limit=owner_reuse!=0?4:0;sleeping=0;
  hold_retirement=!release_immediately;
  @(negedge clk);
  // These unconditional jumps do not shift conditional history, so the
  // independent legal indirect-table context is history zero and index zero.
  dut.predictor.indirect_q[0]='0;dut.predictor.indirect_q[0].valid=1;
  dut.predictor.indirect_q[0].pc=BASE;dut.predictor.indirect_q[0].history_tag=0;
  dut.predictor.indirect_q[0].target=BASE+2048;dut.predictor.indirect_q[0].confidence=3;
  tick(1);
  assert(owner_id!=0&&owner_accept_cycle==cycle&&!owner_return_seen&&owner_epoch==0)
    else $fatal(1,"CPU12_CONSUMED_ACCEPTED_TARGET_REQUIRED");
endtask

task automatic consumed_one(input int reuse_value,input int younger_value);
  int before_checks,before_returns,before_preserved,before_recoveries,before_corrections;
  int decode_cycle,retire_start,retire_at_accept,owner_retire_cycle;
  logic [63:0] architectural_token,replacement_id,replacement_pc,replacement_next;
  bit found;
  before_checks=positive_checks;before_returns=owner_return_checks;
  before_preserved=owner_preserved_checks;
  owner_class=4;owner_reuse=reuse_value;owner_younger=younger_value;
  // With one free slot, an in-order four-lane retirement wave can leave
  // older reference-free FTQ entries pending one-at-a-time reclamation.
  // The target's physical slot zero is then genuinely freed and reused.
  retire_start=reuse_value!=0?6-(younger_value==7?6:younger_value):0;
  consumed_prepare(reuse_value!=0?1:younger_value+1,reuse_value!=0&&retire_start==0);
  before_recoveries=recoveries;before_corrections=decode_corrections;
  retire_at_accept=retired;decode_cycle=-1;owner_retire_cycle=-1;architectural_token=0;
  replacement_id=0;replacement_pc=0;replacement_next=0;
  for(int n=0;n<BACKING+2&&!owner_return_seen;n++)begin
    if(reuse_value!=0)begin
      hold_retirement=cycle+1<owner_accept_cycle+retire_start;
      // Issue the target at its earliest actual backend opportunity, then
      // hold younger controls unresolved so their FTQ references survive.
      hold_issue=cycle+1!=owner_accept_cycle+3;
      if(BACKING==8&&younger_value<7&&cycle>=owner_accept_cycle+6)sleeping=1;
    end
    tick();
    if(decode_cycle<0&&ftq_queued[int'(owner_id)]+ftq_owned[int'(owner_id)]>0)decode_cycle=cycle;
    for(int k=0;k<backend.size();k++)if(token_region[int'(backend[k].token)]==owner_id)begin
      if(architectural_token!=0)assert(architectural_token==backend[k].token)
        else $fatal(1,"CPU12_CONSUMED_DUPLICATE_BACKEND_OWNER");
      architectural_token=backend[k].token;
      assert(backend[k].uop.pc==BASE&&backend[k].uop.raw==32'h0001_0067&&
        backend[k].uop.predicted_pc==BASE+16&&backend[k].actual==BASE+16)
        else $fatal(1,"CPU12_CONSUMED_BACKEND_TARGET");
    end
    if(architectural_token!=0&&!token_live[int'(architectural_token)]&&owner_retire_cycle<0)
      owner_retire_cycle=cycle;
    if(reuse_value!=0)for(int e=0;e<FRONT_EVENTS;e++)
      if(sampled_events[e].valid&&sampled_events[e].kind==FRONT_ALLOC&&
        sampled_events[e].value==64'(owner_slot)&&sampled_events[e].id>owner_id)begin
        assert(replacement_id==0&&sampled_events[e].pc==BASE+64'd16*64'(younger_value==7?6:younger_value)&&
          sampled_events[e].next_pc==sampled_events[e].pc+16)
          else $fatal(1,"CPU12_CONSUMED_REPLACEMENT_ALLOCATION_VALUE");
        replacement_id=sampled_events[e].id;replacement_pc=sampled_events[e].pc;
        replacement_next=sampled_events[e].next_pc;
      end
    assert(recoveries==before_recoveries&&decode_corrections==before_corrections&&transport_epoch==owner_epoch)
      else $fatal(1,"CPU12_CONSUMED_MUST_NOT_USE_RECOVERY");
  end
  assert(owner_return_seen&&owner_return_checks==before_returns+1&&decode_cycle==owner_accept_cycle+1&&
    decode_cycle<owner_return_cycle&&owner_preserved_checks>before_preserved)
    else $fatal(1,"CPU12_CONSUMED_STALE_CAUSALITY");
  if(reuse_value==0)begin
    assert(ftq_live[int'(owner_id)]&&ftq_queued[int'(owner_id)]>0&&
      ftq_owned[int'(owner_id)]==0&&retired==retire_at_accept)
      else $fatal(1,"CPU12_CONSUMED_QUEUED_REFERENCE_SURVIVES");
    // The stale backing disagreement must not change the queued fast target.
    ready_limit=1;tick();found=0;
    for(int k=0;k<backend.size();k++)if(token_region[int'(backend[k].token)]==owner_id)begin
      assert(!found&&backend[k].uop.pc==BASE&&backend[k].uop.raw==32'h0001_0067&&
        backend[k].uop.predicted_pc==BASE+16&&backend[k].actual==BASE+16)
        else $fatal(1,"CPU12_CONSUMED_POST_RETURN_DISPATCH");
      found=1;
    end
    assert(found&&ftq_owned[int'(owner_id)]==1)
      else $fatal(1,"CPU12_CONSUMED_DISPATCH_REFERENCE_REQUIRED");
  end else begin
    assert(architectural_token!=0&&owner_retire_cycle==owner_accept_cycle+6&&
      owner_retire_cycle<owner_return_cycle&&!ftq_live[int'(owner_id)]&&
      !token_live[int'(architectural_token)]&&owner_observed_reuse&&
      physical_live[owner_slot]&&physical_id[owner_slot]>owner_id)
      else $fatal(1,"CPU12_CONSUMED_RETIRED_SLOT_REPLACEMENT");
    assert(replacement_id==physical_id[owner_slot]&&replacement_id>owner_id)
      else $fatal(1,"CPU12_CONSUMED_REPLACEMENT_EVENT_REQUIRED");
    // Consume the replacement after the old return. Its actual decoded and
    // accepted target must still equal its own independently observed lookup,
    // never the old token's intentionally different backing prediction.
    sleeping=0;hold_retirement=1;hold_issue=1;ready_limit=4;found=0;
    for(int n=0;n<12&&!found;n++)begin
      for(int k=0;k<backend.size();k++)if(token_region[int'(backend[k].token)]==replacement_id)begin
        assert(!found&&backend[k].uop.pc==replacement_pc&&backend[k].uop.raw==encode_jal(16)&&
          backend[k].uop.predicted_pc==replacement_next&&backend[k].actual==replacement_next)
          else $fatal(1,"CPU12_CONSUMED_REPLACEMENT_DISPATCH_VALUE");
        found=1;
      end
      if(!found)tick();
    end
    assert(found&&ftq_live[int'(replacement_id)]&&ftq_owned[int'(replacement_id)]==1)
      else $fatal(1,"CPU12_CONSUMED_REPLACEMENT_REFERENCE_SURVIVES");
  end
  // Cleanup follows the checked return. Its recovery cannot explain or
  // manufacture the consumed-stale classification already observed above.
  sleeping=0;hold_retirement=1;manual_recover_token=0;flush_to(BASE+4096,0);owner_drain_stale();
  $display("CPU12_MATRIX id=CPU12-V003 group=backing-l%0d cell=class=consumed-stale,latency=%0d,reuse=%0d,younger=%0d checks=%0d",
    BACKING,BACKING,reuse_value,younger_value,
    positive_checks-before_checks+owner_preserved_checks-before_preserved+owner_return_checks-before_returns);
  matrix_cells++;
endtask

task automatic consumed_stale_matrix;
  int before_cells,expected;
  before_cells=matrix_cells;
  if(BACKING>=2)for(int younger=0;younger<FTQ&&younger<BACKING;younger++)consumed_one(0,younger);
  if(BACKING>=7)for(int younger=2;younger<FTQ&&younger<BACKING;younger++)consumed_one(1,younger);
  expected=(BACKING>=2?BACKING:0)+(BACKING>=7?BACKING-2:0);
  assert(matrix_cells-before_cells==expected)else $fatal(1,"CPU12_CONSUMED_MATRIX_INVENTORY");
endtask
