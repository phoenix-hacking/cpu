  // Observe actual pre-edge ownership. A schedule label never earns coverage.
  int timing_mode,timing_mix,timing_seed,timing_events,timing_runs,timing_cells;
  int timing_counts[3][8];
  bit timing_active,timing_injected;
  bit timing_block_ireq,timing_block_irsp,timing_block_dreq,timing_block_drsp;
  always_comb begin
    timing_block_ireq=timing_active&&!timing_injected&&
      ((timing_mode==1&&debug_data.stage_valid==0)||(timing_mode==3&&debug_data.stage_valid==31));
    timing_block_irsp=timing_active&&!timing_injected&&
      ((timing_mode==2&&debug_data.stage_valid==0)||(timing_mode==4&&debug_data.stage_valid==31));
    timing_block_dreq=timing_active&&!timing_injected&&timing_mode==5&&debug_data.stage_valid==31;
    timing_block_drsp=timing_active&&!timing_injected&&timing_mode==6&&debug_data.stage_valid!=0&&debug_data.stage_valid!=31;
  end
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&timing_active)begin
    int occupancy;
    occupancy=debug_data.stage_valid==0?0:debug_data.stage_valid==31?1:2;
    if(!(i_req_valid&&!i_req_ready)&&!(i_rsp_ready&&!i_rsp_valid)&&
       !(d_req_valid&&!d_req_ready)&&!(d_rsp_ready&&!d_rsp_valid)&&
       !debug_data.id_stall&&!debug_data.ex_stall&&!debug_data.mem_stall&&!debug_data.load_use_stall)
      timing_counts[occupancy][0]++;
    if(i_req_valid&&!i_req_ready)timing_counts[occupancy][1]++;
    if(i_rsp_ready&&!i_rsp_valid)timing_counts[occupancy][2]++;
    if(d_req_valid&&!d_req_ready)timing_counts[occupancy][3]++;
    if(d_rsp_ready&&!d_rsp_valid)timing_counts[occupancy][4]++;
    if(debug_data.id_stall)timing_counts[occupancy][5]++;
    if(debug_data.ex_stall)timing_counts[occupancy][6]++;
    if(debug_data.mem_stall)timing_counts[occupancy][7]++;
    if((timing_block_ireq&&i_req_valid&&!i_req_ready)||
       (timing_block_irsp&&i_rsp_ready&&!i_rsp_valid)||
       (timing_block_dreq&&d_req_valid&&!d_req_ready)||
       (timing_block_drsp&&d_rsp_ready&&!d_rsp_valid))timing_injected<=1;
  end
  /* verilator lint_on BLKSEQ */
  /* verilator lint_on SYNCASYNCNET */
  task automatic timing_program(input int mix,input int seed_id);
    li(30,32'h8000);li(1,32'(seed_id*3+1));li(2,32'h7ffffffd);put_word(32'h8000,32'd71+32'(seed_id));
    // A continuous initial stream establishes full occupancy before all four
    // instruction/data endpoint waits. Each image then contains its named mix.
    for(int i=0;i<24;i++)emit(enc_i(i+seed_id+1,1,0,5));
    emit(enc_i(0,30,2,20,3));emit(enc_r(0,1,20,0,21));
    emit(enc_s(4,21,30,2));emit(enc_i(4,30,2,22,3));
    for(int i=0;i<48;i++)begin
      case(mix)
        0:emit(enc_r(0,(i%2)+1,5,i%2==0?0:4,5));
        1:begin
          emit(enc_i(i+seed_id,1,0,6));emit(enc_s(8+(i%4)*4,6,30,2));emit(enc_i(8+(i%4)*4,30,2,7,3));
        end
        2:begin
          emit(enc_i(i+seed_id+1,1,0,6));
          // Taken and untaken branches with enough ordinary work between
          // redirects to make full occupancy reachable for this mixed image.
          emit(enc_b(8,1,1,i%2==0?0:1));emit(enc_i(1,5,0,5));
          repeat(6)emit(enc_i(1,6,0,6));
        end
        default:begin
          case((i+seed_id)%4)
            0:emit(enc_r(0,2,1,4,6));
            1:begin emit(enc_s(24,6,30,2));emit(enc_i(24,30,2,7,3));end
            2:begin emit(enc_b(8,1,1,0));emit(32'hffffffff);end
            default:emit(enc_i(i,7,0,8));
          endcase
        end
      endcase
    end
    emit(32'h00100073);
  endtask
  task automatic timing_run(input int mix,input int seed_id,input int mode);
    int expected_occupancy,expected_kind;
    timing_active=0;begin_test("actual_occupancy_stall_trace",11);
    random_stalls=0;timing_mix=mix;timing_seed=seed_id;timing_mode=mode;timing_injected=0;
    foreach(timing_counts[o,k])timing_counts[o][k]=0;
    timing_program(mix,seed_id);
    if(mode==0)begin baseline_trace.delete();metamorphic_mode=1;end
    else metamorphic_mode=2;
    timing_active=1;run_test(30000);timing_active=0;
    timing_events=int'(baseline_trace.size());
    if(mode!=0&&(metamorphic_index!=unsigned'(timing_events)||!timing_injected))
      $fatal(1,"CPU02_TIMING_NONVACUOUS mode=%0d events=%0d actual=%0d injected=%0d",mode,timing_events,metamorphic_index,timing_injected);
    expected_occupancy=mode<3?0:mode<6?1:2;
    case(mode)1,3:expected_kind=1;2,4:expected_kind=2;5:expected_kind=3;6:expected_kind=4;default:expected_kind=0;endcase
    if($test$plusargs("CORRUPT_WITNESS")&&mode==1)timing_counts[expected_occupancy][expected_kind]=0;
    if(timing_counts[expected_occupancy][expected_kind]==0)
      $fatal(1,"CPU02_TIMING_WITNESS mode=%0d occupancy=%0d kind=%0d",mode,expected_occupancy,expected_kind);
    if(mode==0&&timing_counts[1][0]==0)$fatal(1,"CPU02_TIMING_FULL");
    if(mode==5&&(timing_counts[1][5]==0||timing_counts[1][6]==0||timing_counts[1][7]==0))
      $fatal(1,"CPU02_TIMING_PIPE_STALL");
    // An empty pipeline cannot own data or a stalled ID/EX/MEM. Once MEM's
    // request has handshaken, WB drains unconditionally and cannot refill until
    // MEM completes; a delayed data response therefore cannot have all five
    // pipeline slots simultaneously valid. Enforce those exclusions dynamically.
    for(int k=3;k<8;k++)if(timing_counts[0][k]!=0)$fatal(1,"CPU02_TIMING_EMPTY_OWNER");
    if(timing_counts[1][4]!=0)$fatal(1,"CPU02_TIMING_FULL_RESPONSE");
    foreach(timing_counts[o,k])if(timing_counts[o][k]>0)
      $display("CPU02_TIMING_OBS mix=%0d seed=%0d mode=%0d occupancy=%0d location=%0d hits=%0d",mix,seed_id,mode,o,k,timing_counts[o][k]);
    $display("CPU02_TIMING_RUN mix=%0d seed=%0d mode=%0d events=%0d compared=%0d identical=%0d injected=%0d",mix,seed_id,mode,timing_events,mode==0?timing_events:metamorphic_index,mode==0?0:1,timing_injected);
    timing_runs++;
  endtask
  initial begin
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;occupied_stages=0;double_match_rs1=0;double_match_rs2=0;
    checked_stall_holds=0;wb_operand_captures=0;fetch_turnovers=0;metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");timing_active=0;timing_injected=0;timing_runs=0;random_stalls=0;
    i_rng=32'h31415927;d_rng=32'h27182819;program_rng=32'h101;
    for(int m=0;m<4;m++)for(int s=0;s<2;s++)for(int t=0;t<7;t++)timing_run(m,s,t);
    $display("CPU02_TIMING_PASS runs=%0d compared=%0d",timing_runs,comparisons);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU02_TIMING_TIMEOUT");end
endmodule
