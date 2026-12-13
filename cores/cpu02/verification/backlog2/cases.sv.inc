  // The surrounding endpoint, permission ledger and independent interpreter
  // are mechanically retained from cpu02_tb.sv. No DUT state is forced.
  int unsigned watched_pc, producer_pc, fire_count, watched_retirements;
  int unsigned observed_fwd1, observed_fwd2, observed_wait, observed_data_wait;
  int unsigned measured_cells;
  bit watch_active;
  bit corrupt_stage;

  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk) begin
    if (rst_n && watch_active) begin
      if (debug_data.stage_valid[2] && debug_data.ex_pc == watched_pc) begin
        if (debug_data.load_use_stall) observed_wait++;
        if (debug_data.ex_fire) begin
          fire_count++;
          observed_fwd1 = int'(debug_data.forward_rs1);
          observed_fwd2 = int'(debug_data.forward_rs2);
          if (corrupt_stage) observed_fwd1 ^= 1;
        end
      end
      if (d_pending && !d_rsp_valid) observed_data_wait++;
    end
  end
  /* verilator lint_on BLKSEQ */
  /* verilator lint_on SYNCASYNCNET */

  task automatic start_case(input string name, input int id);
    watch_active=0;
    begin_test(name, unsigned'(id));
    hazard_timing();
    watched_pc=0;producer_pc=0;fire_count=0;watched_retirements=0;
    observed_fwd1=0;observed_fwd2=0;observed_wait=0;observed_data_wait=0;
  endtask

  task automatic watch_here();
    watched_pc=program_end;watch_active=1;
  endtask

  task automatic finish_case();
    run_test(5000);
    if(fire_count!=1 || watched_retirements!=1)
      $fatal(1,"CPU02_BACKLOG2_FIRE: identified consumer did not execute exactly once");
    watch_active=0;
    measured_cells++;
  endtask

  function automatic bit [31:0] alu_instruction(input int operation, input int rs1, input int rs2, input int rd);
    int f3,f7;
    case(operation)
      0:begin f3=0;f7=0;end
      1:begin f3=0;f7=32;end
      2:begin f3=1;f7=0;end
      3:begin f3=2;f7=0;end
      4:begin f3=3;f7=0;end
      5:begin f3=4;f7=0;end
      6:begin f3=5;f7=0;end
      7:begin f3=5;f7=32;end
      8:begin f3=6;f7=0;end
      default:begin f3=7;f7=0;end
    endcase
    return enc_r(f7,rs2,rs1,f3,rd);
  endfunction

  task automatic alu_case(input int distance, input int stage, input int port_id,
                          input int producer_op, input int consumer_op, input int alias_id);
    int rd, actual;
    start_case("alu_source_distance_stage",1);
    li(3,32'h80ff1234);li(4,27);
    emit(enc_i(11,0,0,1));emit(enc_i(7,0,0,2));
    repeat(8) emit(enc_i(0,0,0,0));
    producer_pc=program_end;
    emit(alu_instruction(producer_op,3,4,1));
    for(int gap=1;gap<distance;gap++) emit(enc_i(gap,0,0,20+gap));
    watch_here();
    if(stage==0 || (stage==1 && distance==1)) begin
      hold_i_request=1;i_hold_addr=program_end;
      i_hold_left=stage==0 ? 5 : 1;
    end
    rd=alias_id==0 ? 5 : (alias_id==1 ? 1 : 2);
    emit(alu_instruction(consumer_op,port_id==0?1:2,port_id==0?2:1,rd));
    emit(enc_i(0,rd,0,10));emit(32'h00100073);
    finish_case();
    actual=int'(port_id==0 ? observed_fwd1 : observed_fwd2);
    if(actual!=stage)
      $fatal(1,"CPU02_BACKLOG2_STAGE: distance=%0d requested=%0d observed=%0d",distance,stage,actual);
    $display("CPU02_B2_ALU d=%0d stage=%0d port=%0d producer=%0d consumer=%0d alias=%0d fire=1",
      distance,stage,port_id,producer_op,consumer_op,alias_id);
  endtask

  task automatic load_case(input int kind, input int port_id, input int distance, input int latency);
    bit [31:0] loaded;
    start_case("load_consumer_latency_distance",3);
    li(30,32'h8000);emit(enc_i(77,0,0,2));
    loaded=(kind==2 || kind==3) ? 32'h8100 : 77;
    put_word(32'h8000,loaded);put_word(32'h8100,32'hfedcba98);
    repeat(8) emit(enc_i(0,0,0,0));
    delay_d_at_addr=1;d_slow_addr=32'h8000;d_slow_cycles=latency==0?0:13;
    producer_pc=program_end;emit(enc_i(0,30,2,1,7'h03));
    for(int gap=1;gap<distance;gap++)emit(enc_i(gap,0,0,20+gap));
    watch_here();
    case(kind)
      0:emit(enc_r(0,port_id==0?2:1,port_id==0?1:2,0,5));
      1:begin
        emit(enc_b(8,port_id==0?2:1,port_id==1?2:1,0));
        emit(32'hffffffff);
      end
      2:emit(enc_i(0,1,2,5,7'h03));
      3:emit(enc_s(0,2,1,2));
      default:emit(enc_s(256,1,30,2));
    endcase
    emit(32'h00100073);finish_case();
    if((latency!=0 && observed_data_wait<13) || (distance==1 && observed_wait==0))
      $fatal(1,"CPU02_BACKLOG2_LOAD_WAIT: missing actual load delay or interlock");
    $display("CPU02_B2_LOAD kind=%0d port=%0d d=%0d latency=%0d fire=1 waits=%0d datawait=%0d",
      kind,port_id,distance,latency,observed_wait,observed_data_wait);
  endtask

  task automatic store_case(input int a, input int d, input int pressure, input int width, input int lane);
    start_case("store_independent_producers",4);
    li(30,32'h8000);li(1,a==0?32'h8100:32'h8200);
    emit(enc_i(d==0?123:45,0,0,2));
    repeat(8)emit(enc_i(0,0,0,0));
    if(a==1)emit(enc_i(256,30,0,1));
    else if(d==1)emit(enc_i(123,0,0,2));
    if(a==2)emit(enc_i(256,30,0,1));
    else if(d==2)emit(enc_i(123,0,0,2));
    else if(a==1 || d==1)emit(enc_i(0,0,0,0));
    watch_here();emit(enc_s(lane,a==d && a!=0?1:2,1,width));emit(32'h00100073);
    if((pressure & 1)!=0)begin hold_d_request=1;d_hold_addr=32'h8100;i_hold_left=0;d_hold_left=7;end
    if((pressure & 2)!=0)begin delay_d_at_addr=1;d_slow_addr=32'h8100;d_slow_cycles=11;end
    finish_case();
    if(observed_fwd1!=unsigned'(a) || observed_fwd2!=unsigned'(d) || writes!=1 ||
       (((pressure&1)!=0) && d_request_stalls!=7) || (((pressure&2)!=0) && observed_data_wait<11))
      $fatal(1,"CPU02_BACKLOG2_STORE: missing exact independent forwarding or held transaction");
    $display("CPU02_B2_STORE address=%0d data=%0d pressure=%0d width=%0d lane=%0d fire=1 writes=1 shared=%0d",
      a,d,pressure,width,lane,a==d && a!=0);
  endtask

  task automatic branch_case(input int kind, input int producer, input int port_id,
                             input int taken, input int misaligned, input int latency);
    bit [31:0] a,b,value;
    int f3, dest;
    start_case("control_forwarded_branch",10);
    case(kind)
      0:begin f3=0;a=7;b=taken!=0?7:8;end
      1:begin f3=1;a=7;b=taken!=0?8:7;end
      2:begin f3=4;a=taken!=0?32'hffffffff:1;b=0;end
      3:begin f3=5;a=taken!=0?1:32'hffffffff;b=0;end
      4:begin f3=6;a=taken!=0?1:2;b=taken!=0?2:1;end
      default:begin f3=7;a=taken!=0?2:1;b=taken!=0?1:2;end
    endcase
    li(30,32'h8000);li(31,32'h8200);emit(enc_i(42,0,0,10));
    li(port_id==0?2:1,port_id==0?b:a);
    repeat(8)emit(enc_i(0,0,0,0));
    dest=port_id==0?1:2;value=port_id==0?a:b;
    if(producer==0)li(dest,value);
    else begin
      put_word(32'h8000,value);delay_d_at_addr=1;d_slow_addr=32'h8000;
      d_slow_cycles=latency==0?0:13;emit(enc_i(0,30,2,dest,7'h03));
    end
    watch_here();emit(enc_b(misaligned!=0?6:8,2,1,f3));
    emit(enc_s(0,10,31,2));emit(32'h00100073);finish_case();
    if((taken!=0 && misaligned!=0 && (trap_pc!=watched_pc || trap_cause!=0)) ||
       (!(taken!=0 && misaligned!=0) && trap_cause!=3) ||
       writes!=32'(taken==0))
      $fatal(1,"CPU02_BACKLOG2_CONTROL: wrong branch/link/precise misalignment outcome");
    $display("CPU02_B2_BRANCH kind=%0d producer=%0d port=%0d taken=%0d align=%0d latency=%0d fire=1 writes=%0d",
      kind,producer,port_id,taken,misaligned,latency,writes);
  endtask

  task automatic jalr_case(input int producer, input int low, input int link_kind, input int latency);
    bit [31:0] target;
    int dest;
    start_case("control_forwarded_jalr",10);
    li(30,32'h8000);li(31,32'h8200);emit(enc_i(42,0,0,10));
    repeat(8)emit(enc_i(0,0,0,0));
    target=program_end+(producer==0?8:4)+8+32'(low);
    if(producer==0)li(1,target);
    else begin
      put_word(32'h8000,target);delay_d_at_addr=1;d_slow_addr=32'h8000;
      d_slow_cycles=latency==0?0:13;emit(enc_i(0,30,2,1,7'h03));
    end
    dest=link_kind==1?0:(link_kind==2?1:5);
    watch_here();emit(enc_i(0,1,0,dest,7'h67));
    emit(enc_s(0,10,31,2));emit(32'h00100073);finish_case();
    if(((low&2)!=0 && (trap_pc!=watched_pc || trap_cause!=0)) ||
       ((low&2)==0 && trap_cause!=3) || writes!=0)
      $fatal(1,"CPU02_BACKLOG2_CONTROL: JALR mask/link/target fault differs");
    $display("CPU02_B2_JALR producer=%0d low=%0d link=%0d latency=%0d fire=1 writes=0",
      producer,low,link_kind,latency);
  endtask

  initial begin
    clk=0;rst_n=0;reference=new();watch_active=0;measured_cells=0;
    tests=0;comparisons=0;program_end=0;current_scenario=0;
    total_i_stalls=0;total_d_stalls=0;total_port_overlap=0;
    load_interlocks=0;memory_stalls=0;redirects=0;stale_fetches=0;
    forward_mem=0;forward_wb=0;redirect_held_fetch=0;pipeline_overlap=0;
    occupied_stages=0;double_match_rs1=0;double_match_rs2=0;checked_stall_holds=0;
    wb_operand_captures=0;fetch_turnovers=0;metamorphic_mode=0;metamorphic_index=0;metamorphic_events=0;
    mutation_done=0;mutate_trace=$test$plusargs("MUTATE_TRACE");
    corrupt_stage=$test$plusargs("CORRUPT_STAGE");
    random_stalls=0;i_rng=32'h31415927;d_rng=32'h27182819;program_rng=32'h101;
    foreach(scenario_hits[i])scenario_hits[i]=0;
    foreach(dependency_hits[i,j])dependency_hits[i][j]=0;
    foreach(dependency_cells[i,j,k,l,m])dependency_cells[i][j][k][l][m]=0;
    foreach(reset_hits[i])reset_hits[i]=0;
    for(int distance=1;distance<=4;distance++)
      for(int stage=0;stage<3;stage++)
        if((distance==1) || (distance==2 && stage!=2) || (distance>=3 && stage==0))
          for(int port_id=0;port_id<2;port_id++)
            for(int p=0;p<10;p++)for(int c=0;c<10;c++)for(int a=0;a<3;a++)
              alu_case(distance,stage,port_id,p,c,a);
    for(int kind=0;kind<5;kind++)for(int port_id=0;port_id<3;port_id++)
      if((kind==0 && port_id<2) || kind==1 || ((kind==2 || kind==3) && port_id==0) || (kind==4 && port_id==1))
        for(int distance=1;distance<=4;distance++)for(int latency=0;latency<2;latency++)
          load_case(kind,port_id,distance,latency);
    for(int a=0;a<3;a++)for(int d=0;d<3;d++)
      for(int pressure=0;pressure<4;pressure++)for(int width=0;width<3;width++)
        for(int lane=0;lane<4;lane++)if((lane % (1<<width))==0)
          store_case(a,d,pressure,width,lane);
    for(int kind=0;kind<6;kind++)for(int p=0;p<2;p++)for(int port_id=0;port_id<2;port_id++)
      for(int t=0;t<2;t++)for(int a=0;a<2;a++)for(int l=0;l<(p==0?1:2);l++)branch_case(kind,p,port_id,t,a,l);
    for(int p=0;p<2;p++)for(int low=0;low<4;low++)for(int z=0;z<3;z++)for(int l=0;l<(p==0?1:2);l++)jalr_case(p,low,z,l);
    if(measured_cells!=4696)$fatal(1,"CPU02_BACKLOG2_COUNT: incomplete interaction inventory %0d",measured_cells);
    $display("CPU02_BACKLOG2_PASS cells=%0d compared=%0d",measured_cells,comparisons);
    $finish;
  end
endmodule
