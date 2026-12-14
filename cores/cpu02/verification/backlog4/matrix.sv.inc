  // Finite observation of production pre-edge state. Endpoints are independently
  // gated; every eighth cycle releases all gates to retain bounded fairness.
  int matrix_tick,matrix_seed,matrix_profile,matrix_mode;
  bit matrix_active;
  bit matrix_block_iq,matrix_block_ir,matrix_block_dq,matrix_block_dr;
  int matrix_counts[2][32][16];
  int matrix_first[2][32][3][3];
  int reset_mask,reset_redirect,reset_i,reset_d,reset_seed,reset_profile,reset_tick;
  int reset_cases;
  bit matrix_mutate_reset;
  function automatic int matrix_i_state();
    if(i_req_valid&&i_req_ready)return 1;
    if(i_pending)return 2;
    return 0;
  endfunction
  function automatic int matrix_d_state();
    if(d_req_valid&&d_req_ready)return 1;
    if(d_pending)return 2;
    return 0;
  endfunction
  always_comb begin
    matrix_block_iq=0;matrix_block_ir=0;matrix_block_dq=0;matrix_block_dr=0;
    if(matrix_active && matrix_profile!=0 && matrix_tick%8!=7)begin
      matrix_block_iq=matrix_profile!=2 && (i_rng[3:0]<4'(matrix_profile+1));
      matrix_block_ir=matrix_profile!=1 && (i_rng[7:4]<4'(matrix_profile+1));
      matrix_block_dq=matrix_profile!=4 && (d_rng[3:0]<4'(matrix_profile+2));
      matrix_block_dr=matrix_profile!=3 && (d_rng[7:4]<4'(matrix_profile+2));
    end
  end
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&matrix_active)begin
    int stallv,mask,red,iq,dq;
    stallv=int'({debug_data.load_use_stall,debug_data.mem_stall,debug_data.ex_stall,debug_data.id_stall});
    mask=int'(debug_data.stage_valid);red=int'(debug_data.redirect);
    iq=matrix_i_state();dq=matrix_d_state();
    matrix_counts[red][mask][stallv]++;
    if(matrix_mode==0 && matrix_first[red][mask][iq][dq]==0)begin
      matrix_first[red][mask][iq][dq]=1;
      $display("CPU02_RESET_WITNESS redirect=%0d mask=%0d i=%0d d=%0d seed=%0d profile=%0d tick=%0d",red,mask,iq,dq,matrix_seed,matrix_profile,matrix_tick);
    end
    if(debug_data.redirect&&stallv!=0)$fatal(1,"CPU02_MATRIX_REDIRECT_STALL");
    if(dq!=0&&!debug_data.stage_valid[3])$fatal(1,"CPU02_MATRIX_DATA_OWNER");
    if(dq==2&&debug_data.stage_valid[4])$fatal(1,"CPU02_MATRIX_PENDING_WB");
    if(red!=0&&dq!=0)$fatal(1,"CPU02_MATRIX_REDIRECT_DATA");
    matrix_tick++;
  end
  /* verilator lint_on BLKSEQ */
  task automatic matrix_program(input int identity);
    program_rng=32'(identity+1)*32'h13579b;
    for(int r=1;r<29;r++)emit(enc_i(r,0,0,r));
    li(30,32'h8000);put_word(32'h8000,17);
    // Dense, independently meaningful hazard/control templates precede random
    // programs so full occupancy, taken redirects and load-use are nonvacuous.
    for(int n=0;n<64;n++)begin
      case((n+identity)%8)
        0:begin emit(enc_i(0,30,2,5,3));emit(enc_r(0,5,5,0,6));end
        1:begin emit(enc_s(0,6,30,2));emit(enc_b(8,1,1,0));emit(enc_s(4,6,30,2));end
        2:begin repeat(6)emit(enc_i(1,2,0,2));end
        3:begin emit(enc_b(8,1,1,0));emit(enc_i(1,3,0,3));end
        4:begin emit(enc_i(0,30,2,5,3));repeat(3)emit(enc_i(1,2,0,2));end
        5:begin emit(enc_i(0,30,2,5,3));emit(enc_b(8,1,1,0));emit(enc_i(1,3,0,3));end
        6:begin emit(enc_s(0,6,30,2));repeat(3)emit(enc_i(1,2,0,2));end
        default:begin emit(enc_i(0,30,2,5,3));emit(enc_s(0,5,30,2));end
      endcase
    end
    make_mixed_program(192);
  endtask
  task automatic matrix_start(input int identity,input int profile);
    matrix_active=0;begin_test("recovery_cross",7);
    matrix_seed=identity;matrix_profile=profile;matrix_tick=0;
    i_rng=32'h12345+32'(identity)*71;d_rng=32'hb3a91+32'(identity)*137;
    random_stalls=0;matrix_program(identity);
    if(identity>=96)begin fail_data=1;fail_data_addr=32'h8000;end
    matrix_active=1;
  endtask
  task automatic matrix_reset_case();
    bit found;
    int sampled_mask,sampled_red,sampled_i,sampled_d;
    matrix_start(reset_seed,reset_profile);prepare_access_plan();found=0;
    @(negedge clk);rst_n=1;
    // Replay the actual executable witness. Comparison runs before reset so
    // all already retired work is checked; the reset cancels both endpoints.
    for(int n=0;n<40000;n++)begin
      if(n!=0||reset_tick!=0)@(negedge clk);else #1;
      if(trace_data.valid)compare_event();
      if(matrix_tick==reset_tick)begin
        sampled_mask=int'(debug_data.stage_valid);sampled_red=int'(debug_data.redirect);
        sampled_i=matrix_i_state();sampled_d=matrix_d_state();
        // The witness names the upcoming pre-edge state, not the preceding
        // retirement. Stop before that edge so reset wins every contested effect.
        if(sampled_mask!=reset_mask||sampled_red!=reset_redirect||sampled_i!=reset_i||sampled_d!=reset_d)
          $fatal(1,"CPU02_RESET_REPLAY mask=%0d/%0d red=%0d/%0d i=%0d/%0d d=%0d/%0d tick=%0d",sampled_mask,reset_mask,sampled_red,reset_redirect,sampled_i,reset_i,sampled_d,reset_d,matrix_tick);
        foreach(memory[b])saved_image[b]=memory[b];
        found=1;matrix_active=0;#1;rst_n=0;#1;
        if(i_req_valid||d_req_valid||trace_data.valid||debug_data.stage_valid!=0||i_pending||d_pending||instret!=0)
          $fatal(1,"CPU02_RESET_CANCEL");
        repeat(2)@(negedge clk);
        foreach(memory[b])if(memory[b]!==saved_image[b])$fatal(1,"CPU02_RESET_MEMORY_EFFECT");
        break;
      end
    end
    if(!found)$fatal(1,"CPU02_RESET_MISSING_WITNESS");
    begin_test("post_reset_register_and_memory_oracle",12);
    random_stalls=0;
    // Read every architectural register before dirtying it again; the original
    // independent ISA oracle catches any survivor and any stale retirement.
    for(int r=1;r<32;r++)emit(enc_i(0,r,0,r));
    li(30,32'h8000);li(7,32'hc05ef00d);emit(enc_s(0,7,30,2));emit(enc_i(0,30,2,8,3));
    emit(32'h00100073);
    if(matrix_mutate_reset)begin
      // Corrupt only oracle memory in an intentional checker control.
      reference.put_word(0,enc_i(1,1,0,1));
    end
    run_test(5000);
    $display("CPU02_RESET_CELL redirect=%0d mask=%0d i=%0d d=%0d zero_gprs=31 replay_tick=%0d",reset_redirect,reset_mask,reset_i,reset_d,reset_tick);
    reset_cases++;
  endtask
  initial begin
    string witness_file;
    int fd,items,seeds;
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;occupied_stages=0;double_match_rs1=0;double_match_rs2=0;
    checked_stall_holds=0;wb_operand_captures=0;fetch_turnovers=0;metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");matrix_active=0;reset_cases=0;
    matrix_mutate_reset=$test$plusargs("MUTATE_RESET");matrix_mode=0;seeds=112;
    if($value$plusargs("SEEDS=%d",seeds))begin end
    if($value$plusargs("RESET_FILE=%s",witness_file))begin
      matrix_mode=1;fd=$fopen(witness_file,"r");if(fd==0)$fatal(1,"CPU02_RESET_FILE");
      while(!$feof(fd))begin
        items=$fscanf(fd,"%d %d %d %d %d %d %d\n",reset_redirect,reset_mask,reset_i,reset_d,reset_seed,reset_profile,reset_tick);
        if(items==7)matrix_reset_case();
        else if(items!=-1)$fatal(1,"CPU02_RESET_FORMAT");
      end
      $fclose(fd);$display("CPU02_RESET_PASS cases=%0d compared=%0d",reset_cases,comparisons);
    end else begin
      for(int s=0;s<seeds;s++)for(int p=0;p<7;p++)begin
        matrix_start(s,p);run_test(40000);matrix_active=0;
        $display("CPU02_MATRIX_RUN seed=%0d profile=%0d compared=%0d",s,p,comparisons);
      end
      foreach(matrix_counts[r,m,s])if(matrix_counts[r][m][s]>0)
        $display("CPU02_MATRIX_CELL redirect=%0d mask=%0d stall=%0d hits=%0d",r,m,s,matrix_counts[r][m][s]);
      $display("CPU02_MATRIX_PASS runs=%0d compared=%0d",tests,comparisons);
    end
    $finish;
  end
  initial begin #1000000000;$fatal(1,"CPU02_MATRIX_TIMEOUT");end
endmodule
