  // Passive observation of private predictor contents, including the
  // same-index case where the two harts train opposite branch directions.
  logic [31:0] trained[2],old_branch[2];
  for(genvar h=0;h<2;h++) begin: probes
    assign old_branch[h]=dut.hart_state[h].thread_state.frontend.predictor.btb_q[0].instruction[2];
    for(genvar j=0;j<32;j++) begin: entries
      assign trained[h][j]=dut.hart_state[h].thread_state.frontend.predictor.btb_q[j].valid;
    end
  end
  task automatic domain_image(int h,bit second,bit same_index);
    pc[h]=0;
    emit(h,32'h00000517);
    if(second && !same_index) for(int i=0;i<4;i++) emit(h,addi(3,0,i));
    emit(h,(bit'(h)^second) ? 32'h00001463 : 32'h00000463);
    emit(h,addi(2,0,5));
    emit(h,addi(1,0,second ? 77+h : 33+h));
    if(!second) emit(h,{12'h500,5'd10,3'd3,5'd7,7'h03});
    for(int i=0;i<24;i++) emit(h,addi(4,1,i));
    emit(h,WFI);
    mem[h]['h500/8]=64'h17;
  endtask
  task automatic domain_trial(bit old_smt,new_smt,with_owner,same_index);
    logic [1:0] observed;
    logic [1:0][15:0] target;
    bit scrub;
    pair_mode=0;
    reset(old_smt);
    hold_data=with_owner;
    for(int h=0;h<2;h++) domain_image(h,0,same_index);
    while(!trained[0][0] || (old_smt && !trained[1][0]) ||
          (with_owner ? !parked : (rv || valid || |dut.occupied))) step();
    if(!ready || epoch!=generation || domains!='0 || parked!=with_owner ||
       predictor[0].resolutions==0 || (old_smt && predictor[1].resolutions==0))
      $fatal(1,"CPU17_DOMAIN_INITIAL");
    if(old_branch[0]!=32'h00000463 || (old_smt && old_branch[1]!=32'h00001463))
      $fatal(1,"CPU17_DOMAIN_PREDICTOR_ALIAS");
    // A rejected sharing request and a non-advancing epoch are side-effect free.
    change='{valid:1,smt:1,domain:{16'd12,16'd11},epoch:generation+1};
    step();
    if(!reject || !ready || done || draining || domains!='0 || epoch!=generation ||
       !trained[0][0] || enabled!={old_smt,1'b1}) $fatal(1,"CPU17_DOMAIN_ISOLATION");
    change.smt=new_smt;
    change.epoch=generation;
    change.domain=0;
    step();
    if(!reject || !ready || draining || epoch!=generation) $fatal(1,"CPU17_DOMAIN_EPOCH");
    $display("CPU17_CELL V008.from%0b.to%0b.busy%0b.same%0b.allow0 1",old_smt,new_smt,with_owner,same_index);
    change='0;
    if(!with_owner) while(rv || valid || |dut.occupied) step();
    target={new_smt ? 16'd21 : 16'd22,16'd21};
    change='{valid:1,smt:new_smt,domain:target,epoch:generation+1};
    step();
    change='0;
    if(!draining || ready || reject) $fatal(1,"CPU17_DOMAIN_ADMISSION");
    if(with_owner) repeat(6) begin
      step();
      if(!parked || !draining || done || epoch!=generation || domains!='0)
        $fatal(1,"CPU17_DOMAIN_EARLY");
    end
    hold_data=0;
    scrub=0;
    while(!done) begin
      step();
      if(enabled==0) begin
        if(rv || valid || parked || |dut.occupied || counts[0]!='0 || counts[1]!='0)
          $fatal(1,"CPU17_DOMAIN_NOT_QUIET");
        scrub=1;
      end
      if(!done && epoch!=generation) $fatal(1,"CPU17_DOMAIN_ATOMIC");
    end
    if(!scrub || !ready || domains!=target || enabled!={new_smt,1'b1} || epoch!=generation+1)
      $fatal(1,"CPU17_DOMAIN_INSTALL");
    observed=0;
    for(int h=0;h<2;h++) begin
      if(trained[h]!='0 || predictor[h].resolutions!=0 || csr[h].minstret!=0 ||
         csr[h].privilege!=PRIV_M || stats[h]!='0 || busy[h] || vl[h]!=0 || vstart[h]!=0)
        $fatal(1,"CPU17_DOMAIN_SCRUB");
      domain_image(h,1,same_index);
    end
    while(observed!=enabled) begin
      step();
      for(int h=0;h<2;h++) for(int l=0;l<4;l++) if(trace[h][l].valid) begin
        if(!enabled[h] || trace[h][l].trap) $fatal(1,"CPU17_DOMAIN_TRACE");
        if(trace[h][l].rd_write && trace[h][l].rd==1) begin
          if(trace[h][l].rd_data!=64'(77+h) || observed[h]) $fatal(1,"CPU17_DOMAIN_OLD_CODE");
          observed[h]=1;
        end
      end
    end
    repeat(3) step();
    for(int h=0;h<2;h++) if(enabled[h]) begin
      if(!trained[h][same_index ? 0 : 1] || (!same_index && trained[h][0]))
        $fatal(1,"CPU17_DOMAIN_INDEX");
    end
    $display("CPU17_CELL V008.from%0b.to%0b.busy%0b.same%0b.allow1 1",old_smt,new_smt,with_owner,same_index);
  endtask
  task automatic switch_sweep();
    for(int n=0;n<16;n++) domain_trial(n[3],n[2],n[1],n[0]);
    $display("CPU17_SWITCH_PASS seed=%0d trials=16",seed);
  endtask
