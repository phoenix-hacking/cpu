  int b3_kind,b3_stage,b3_pressure,b3_redirects,b3_killed,b3_faults,b3_oldwb,b3_stallwb,b3_cells;
  int b3_turnovers,b3_discarded,b3_requestheld,b3_datastall,b3_exstall,b3_idstall;
  logic [31:0] b3_branch_pc,b3_young_pc,b3_watch_pc;
  logic [4:0] b3_redirect_mask,b3_fault_mask;
  bit b3_gate_response,b3_gate_request,b3_release_response,b3_response_release_on_data;
  bit b3_active;
  int b3_states[32],b3_stalls[8];
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&b3_active)begin
    b3_states[int'(debug_data.stage_valid)]++;
    b3_stalls[int'({debug_data.mem_stall,debug_data.ex_stall,debug_data.id_stall})]++;
    if(d_rsp_valid&&d_rsp_ready)b3_release_response=1;
    if(debug_data.redirect&&debug_data.ex_pc==b3_branch_pc)begin
      b3_redirects++;b3_redirect_mask=debug_data.stage_valid;
      if(debug_data.id_stall||debug_data.ex_stall||debug_data.mem_stall)$fatal(1,"CPU02_B3_REDIRECT_STALL");
      case(b3_stage)
        0:if(debug_data.stage_valid[1]&&debug_data.id_pc==b3_young_pc)b3_killed++;
        1:if(debug_data.stage_valid[0]&&debug_data.if_pc==b3_young_pc)b3_killed++;
        2:if(i_pending&&i_saved_addr==b3_young_pc)b3_killed++;
        3:if(i_req_valid&&!i_req_ready&&i_req_addr==b3_young_pc)b3_killed++;
        default:b3_killed++;
      endcase
      if($test$plusargs("CORRUPT_KILL"))b3_killed=0;
    end
    if(debug_data.fetch_discard)begin
      b3_discarded++;
      if(i_req_valid&&i_req_ready)b3_turnovers++;
    end
    if(i_req_valid&&!i_req_ready)b3_requestheld++;
    if(d_req_valid&&!d_req_ready)b3_datastall++;
    if(debug_data.ex_stall&&debug_data.ex_pc==b3_watch_pc)begin
      b3_exstall++;if(debug_data.wb_fire)b3_stallwb++;
    end
    if(debug_data.id_stall)b3_idstall++;
    if(b3_faults==0&&((dut.mem_fault_now&&debug_data.mem_pc==b3_watch_pc)||
       (dut.ex_fault_now&&debug_data.ex_pc==b3_watch_pc)))begin
      b3_faults++;b3_oldwb=int'(debug_data.wb_fire);b3_fault_mask=debug_data.stage_valid;
    end
  end
  /* verilator lint_on BLKSEQ */
  /* verilator lint_on SYNCASYNCNET */
  task automatic b3_start(input string name,input int scenario);
    b3_active=0;begin_test(name,unsigned'(scenario));hazard_timing();
    b3_redirects=0;b3_killed=0;b3_faults=0;b3_oldwb=0;b3_stallwb=0;b3_redirect_mask=0;b3_fault_mask=0;
    b3_turnovers=0;b3_discarded=0;b3_requestheld=0;b3_datastall=0;b3_exstall=0;b3_idstall=0;
    b3_gate_response=0;b3_gate_request=0;b3_release_response=0;b3_response_release_on_data=0;
    b3_branch_pc=32'hffffffff;b3_young_pc=32'hffffffff;b3_watch_pc=32'hffffffff;b3_stage=4;
    foreach(b3_states[i])b3_states[i]=0;foreach(b3_stalls[i])b3_stalls[i]=0;b3_active=1;
  endtask
  task automatic b3_young(input int kind);
    case(kind)
      0:emit(enc_i(99,0,0,9));
      1:emit(enc_s(0,2,31,2));
      2:emit(32'hffffffff);
      3:begin fail_fetch=1;fail_fetch_addr=program_end;emit(enc_i(99,0,0,9));end
      default:emit(enc_b(8,0,0,0));
    endcase
  endtask
  task automatic b3_kill_case(input int branchkind,input int young,input int position,input int pressure);
    int f3;logic [31:0] a,b;
    b3_start("recovery_killed_class_stage",5);b3_stage=position;b3_pressure=pressure;
    li(30,32'h8000);li(31,32'h9000);emit(enc_i(55,0,0,2));put_word(32'h8000,32'd99);
    case(branchkind)
      0:begin f3=0;a=1;b=1;end
      1:begin f3=1;a=1;b=2;end
      2:begin f3=4;a=32'hffffffff;b=1;end
      3:begin f3=5;a=1;b=32'hffffffff;end
      4:begin f3=6;a=1;b=32'hffffffff;end
      default:begin f3=7;a=32'hffffffff;b=1;end
    endcase
    li(3,a);li(4,b);repeat(5)emit(enc_i(0,0,0,0));
    if(pressure!=0)begin
      if(pressure==1)begin hold_d_request=1;d_hold_addr=32'h8000;d_hold_left=13;end
      delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=pressure==2?17:0;
      emit(enc_i(0,30,2,6,3));
    end
    b3_branch_pc=program_end;emit(enc_b(16,4,3,f3));b3_young_pc=program_end;
    if(position==1)begin
      if(pressure==0)begin delay_i_at_addr=1;i_slow_addr=program_end;i_slow_cycles=1;end
      else begin b3_gate_response=1;b3_response_release_on_data=1;end
    end
    if(position==2)b3_gate_response=1;
    if(position==3)b3_gate_request=1;
    b3_young(young);emit(enc_s(0,2,31,2));emit(32'hffffffff);
    emit(enc_i(42,0,0,10));emit(32'h00100073);run_test(5000);b3_active=0;
    if(b3_redirects!=1||b3_killed!=1||d_requests!=32'(pressure!=0)||writes!=0||reference.regs[9]!=0||reference.regs[10]!=42)
      $fatal(1,"CPU02_B3_KILL position=%0d pressure=%0d observed=%0d mask=%b",position,pressure,b3_killed,b3_redirect_mask);
    $display("CPU02_B3_CELL matrix=kill kind=%0d young=%0d position=%0d pressure=%0d hits=1 mask=%0d",branchkind,young,position,pressure,b3_redirect_mask);b3_cells++;
  endtask
  task automatic b3_fault_case(input int kind,input int wb,input int young,input int latency);
    b3_start("precise_fault_older_younger",6);
    li(30,32'h8000);li(31,32'h9000);emit(enc_i(17,0,0,7));repeat(5)emit(enc_i(0,0,0,0));
    emit(enc_i(123,0,0,8));emit(enc_i(234,0,0,11));b3_watch_pc=program_end;
    if(kind==0)begin fail_data=1;fail_data_addr=32'h8000;delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=latency*19;end
    if(kind==1&&wb==0)begin delay_i_at_addr=1;i_slow_addr=program_end;i_slow_cycles=3;end
    emit(enc_i(kind==0?0:2,30,2,1,3));
    b3_young(young);emit(enc_s(4,7,31,2));emit(enc_i(99,0,0,7));emit(32'h00100073);
    run_test(5000);b3_active=0;
    if(b3_faults!=1||b3_oldwb!=wb||trap_pc!=b3_watch_pc||trap_cause!=32'(kind==0?5:4)||writes!=0||reference.regs[7]!=17||reference.regs[8]!=123||reference.regs[11]!=234)
      $fatal(1,"CPU02_B3_FAULT kind=%0d wb=%0d observed=%0d events=%0d mask=%b",kind,wb,b3_oldwb,b3_faults,b3_fault_mask);
    $display("CPU02_B3_CELL matrix=fault kind=%0d wb=%0d young=%0d latency=%0d hits=1 mask=%0d",kind,wb,young,latency,b3_fault_mask);b3_cells++;
  endtask
  bit b3_no_turnover;
  task automatic b3_late_case(input int held,input int error_mode,input int replace,input int latency);
    int loop_pc;
    b3_start("old_fetch_credit_replacement_reuse",8);b3_no_turnover=replace==0;
    emit(enc_i(3,0,0,2));emit(enc_i(0,0,0,1));loop_pc=int'(program_end);
    b3_branch_pc=program_end;emit(enc_b(16,0,0,0));b3_young_pc=program_end;
    if(held!=0)begin hold_i_request=1;i_hold_addr=program_end;i_hold_left=21;end
    delay_i_at_addr=1;i_slow_addr=program_end;i_slow_cycles=unsigned'(7+latency*12);
    if(error_mode!=0)begin fail_fetch=1;fail_fetch_addr=program_end;end
    emit(enc_s(0,1,0,2));emit(32'hffffffff);emit(32'hffffffff);
    emit(enc_i(1,1,0,1));emit(enc_b(loop_pc-int'(program_end),2,1,1));emit(32'h00100073);
    run_test(5000);b3_active=0;
    if(b3_redirects!=3||d_requests!=0||reference.regs[1]!=3||b3_discarded<3||
       (replace==0&&b3_turnovers!=0)||(replace!=0&&b3_turnovers<3)||
       (held!=0&&b3_requestheld<21))$fatal(1,"CPU02_B3_OWNER held=%0d error=%0d replace=%0d discards=%0d turnover=%0d",held,error_mode,replace,b3_discarded,b3_turnovers);
    $display("CPU02_B3_CELL matrix=owner held=%0d error=%0d replace=%0d latency=%0d hits=1 discards=%0d turnover=%0d",held,error_mode,replace,latency,b3_discarded,b3_turnovers);b3_cells++;
    b3_no_turnover=0;
  endtask
  task automatic b3_resource_case(input int owner_write,input int contender,input int pressure,input int wb);
    b3_start("memory_owner_ex_loser_wb_drain",9);
    li(30,32'h8000);li(31,32'h9000);put_word(32'h8000,32'd99);put_word(32'h9000,32'd77);emit(enc_i(55,0,0,2));repeat(5)emit(enc_i(0,0,0,0));
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=17;
    if((pressure&1)!=0)begin hold_d_request=1;d_hold_addr=32'h8000;d_hold_left=7;end
    emit(enc_i(41,0,0,8));
    if(owner_write!=0)emit(enc_s(0,2,30,2));else emit(enc_i(0,30,2,6,3));
    b3_watch_pc=program_end;
    if(wb==0)begin delay_i_at_addr=1;i_slow_addr=program_end;i_slow_cycles=3;end
    case(contender)
      0:emit(enc_r(0,8,8,0,9));
      1:emit(enc_i(0,31,2,9,3));
      2:emit(enc_s(0,8,31,2));
      3:begin emit(enc_j(8,9));emit(32'hffffffff);end
      default:begin emit(enc_b(8,8,8,0));emit(32'hffffffff);end
    endcase
    if((pressure&2)!=0)begin hold_i_request=1;i_hold_addr=program_end;i_hold_left=5;end
    emit(enc_i(123,0,0,10));emit(32'h00100073);run_test(5000);b3_active=0;
    if(b3_exstall==0||(wb!=0&&b3_stallwb!=1)||(wb==0&&b3_stallwb!=0)||
       ((pressure&1)!=0&&b3_datastall!=7)||((pressure&2)!=0&&b3_requestheld<5)||reference.regs[8]!=41||reference.regs[10]!=123)
      $fatal(1,"CPU02_B3_RESOURCE owner=%0d contender=%0d pressure=%0d wb=%0d actual=%0d",owner_write,contender,pressure,wb,b3_stallwb);
    $display("CPU02_B3_CELL matrix=resource owner=%0d contender=%0d pressure=%0d wb=%0d hits=1 exstall=%0d wbdrain=%0d",owner_write,contender,pressure,wb,b3_exstall,b3_stallwb);b3_cells++;
  endtask
  task automatic b3_metamorphic(input int mix,input int seed_id);
    int saved_end;int events;
    b3_start("timing_independent_baseline",11);program_rng=32'(seed_id+17);
    case(mix)
      0:begin for(int i=0;i<120;i++)emit(enc_i(i%31+1,i%31,0,(i+1)%31));emit(32'h00100073);end
      1:begin
        li(30,32'h8000);for(int i=0;i<40;i++)begin emit(enc_i(i+1,0,0,1));emit(enc_s((i%8)*4,1,30,2));emit(enc_i((i%8)*4,30,2,2,3));emit(enc_r(0,1,2,0,3));end
        emit(32'h00100073);
      end
      2:begin
        for(int i=0;i<40;i++)begin emit(enc_i(i,0,0,1));emit(enc_b(8,1,1,0));emit(32'hffffffff);emit(enc_j(8,2));emit(32'hffffffff);end
        emit(32'h00100073);
      end
      default:make_mixed_program(120);
    endcase
    foreach(memory[i])saved_image[i]=memory[i];saved_end=int'(program_end);baseline_trace.delete();metamorphic_mode=1;run_test(10000);b3_active=0;
    events=int'(baseline_trace.size());
    if(events<100||b3_states[0]==0)$fatal(1,"CPU02_B3_METAMORPHIC_BASE");
    $display("CPU02_B3_CELL matrix=timing mix=%0d seed=%0d schedule=0 hits=1 events=%0d empty=%0d full=%0d",mix,seed_id,events,b3_states[0],b3_states[31]);b3_cells++;
    for(int schedule=1;schedule<5;schedule++)begin
      b3_start("timing_identical_image",11);
      foreach(memory[i])begin memory[i]=saved_image[i];reference.memory[i]=saved_image[i];end
      program_end=unsigned'(saved_end);metamorphic_mode=2;random_stalls=1;max_delay=7;
      force_fast_i=schedule==2;force_fast_d=schedule==1;
      i_rng=32'h31415927^32'(seed_id);d_rng=32'h27182819^32'(seed_id);
      if(schedule==4)begin delay_i_at_addr=1;i_slow_addr=0;i_slow_cycles=17;delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=23;end
      run_test(30000);b3_active=0;
      if(metamorphic_index!=unsigned'(events)||b3_states[0]==0||(!force_fast_i&&i_request_stalls==0))$fatal(1,"CPU02_B3_METAMORPHIC");
      $display("CPU02_B3_CELL matrix=timing mix=%0d seed=%0d schedule=%0d hits=1 events=%0d empty=%0d full=%0d",mix,seed_id,schedule,events,b3_states[0],b3_states[31]);b3_cells++;
      random_stalls=0;
    end
  endtask

  bit b3_perf_active;
  int b3_perf_mix;
  task automatic b3_experiment(input int mix);
    int before_stalls;logic [63:0] started;
    b3_start("controlled_serial_issue_baseline",0);b3_perf_active=1;b3_perf_mix=mix;
    before_stalls=int'(memory_stalls);
    li(30,32'h8000);put_word(32'h8000,32'd17);emit(enc_i(7,0,0,1));
    for(int i=0;i<96;i++)begin
      case(mix)
        0:emit(enc_i(i+1,0,0,(i%28)+1));
        1:emit(enc_i(1,1,0,1));
        default:begin
          delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=13;
          if(i%3==0)emit(enc_i(0,30,2,2,3));else emit(enc_i(1,1,0,1));
        end
      endcase
    end
    emit(32'h00100073);run_test(20000);b3_active=0;b3_perf_active=0;
    if(instret!=99)$fatal(1,"CPU02_B3_EXPERIMENT_WORK");
    if(mix==2&&memory_stalls==unsigned'(before_stalls))$fatal(1,"CPU02_B3_EXPERIMENT_LIMIT");
    $display("CPU02_B3_EXPERIMENT mix=%0d committed=%0d cycles=%0d full=%0d memory_stalls=%0d gpr1=%0d",mix,instret,cycles,b3_states[31],memory_stalls-unsigned'(before_stalls),reference.regs[1]);
    b3_cells++;
  endtask

  initial begin
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;occupied_stages=0;double_match_rs1=0;double_match_rs2=0;
    checked_stall_holds=0;wb_operand_captures=0;fetch_turnovers=0;metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");b3_cells=0;b3_active=0;b3_perf_active=0;b3_no_turnover=0;random_stalls=0;
    i_rng=32'h31415927;d_rng=32'h27182819;program_rng=32'h101;
    if($test$plusargs("EXPERIMENT_ONLY"))begin
      for(int m=0;m<3;m++)b3_experiment(m);
      $display("CPU02_B3_EXPERIMENT_PASS cells=%0d compared=%0d",b3_cells,comparisons);$finish;
    end
    for(int k=0;k<6;k++)for(int y=0;y<4;y++)for(int s=0;s<4;s++)for(int p=0;p<3;p++)b3_kill_case(k,y,s,p);
    for(int k=0;k<2;k++)for(int wb=0;wb<(k==0?1:2);wb++)for(int y=0;y<5;y++)for(int l=0;l<(k==0?2:1);l++)b3_fault_case(k,wb,y,l);
    for(int h=0;h<2;h++)for(int e=0;e<2;e++)for(int r=0;r<2;r++)for(int l=0;l<2;l++)b3_late_case(h,e,r,l);
    for(int o=0;o<2;o++)for(int c=0;c<5;c++)for(int p=0;p<4;p++)for(int w=0;w<2;w++)b3_resource_case(o,c,p,w);
    for(int m=0;m<4;m++)for(int s=0;s<2;s++)b3_metamorphic(m,s);
    $display("CPU02_B3_PASS cells=%0d compared=%0d",b3_cells,comparisons);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU02_B3_TIMEOUT");end
endmodule
