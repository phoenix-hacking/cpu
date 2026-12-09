  function automatic bit reset_target(input int target);
    bit partial_store;
    partial_store=0;
    for(int e=0;e<ENTRIES;e++)if(live[e].valid&&(live[e].uop.insn[6:0] inside {7'h23,7'h27})&&
      live[e].source_ready[0]&&!live[e].source_ready[1])partial_store=1;
    case(target)
      0:return fabric_state.captured_sources>0&&fabric_state.pending_routes>0;
      1:begin
        for(int e=0;e<ENTRIES;e++)for(int k=0;k<3;k++)if(launch_events[e][k].valid&&
          launch_events[e][k].home!=launch_events[e][k].cluster)return 1;
        return 0;
      end
      2:return completion_state.occupancy>0;
      3:return memory_busy&&pending.kind==MEM_READ&&pending.addr>=DATA;
      4:return memory_busy&&pending.kind==MEM_WRITE;
      5:return partial_store;
      6:return csrs.mie[7]&&csrs.mstatus[3]&&backend.occupancy>0;
      7:return prediction_state.pending>0;
      8:return occupied[4]&&capacity.translation_occupancy>0;
      9:return memory_busy&&pending.kind==MEM_READ&&pending.addr<DATA;
      10:return closure_snoop&&occupied[7];
      default:return 0;
    endcase
  endfunction
  task automatic reset_case(input int mode_value,input int target,input bit do_reset,input int age_class,policy);
    longint unsigned old_stale;
    int irq_before,wait_edges,hold_edges;
    @(negedge clk);rst_n=0;active=0;done=0;quiesce=0;warm_reset=0;external_coherent_idle=1;
    closure_snoop=0;inject_stale=0;hold_writeback=target==2;hold_commit=0;irq_lines=0;irq_before=irq_blocked_checks;
    workload=0;case_mode=mode_value;case_steering=policy;case_stall=0;
    delivery_mode=2'(mode_value);steering=1'(policy);read_port_limit=1;write_port_limit=1;remote_port_limit=1;
    local_latency=3;remote_latency=5;fusion_enable=1;opcache_enable=1;
    recording=0;trace_index=0;cycles=0;case_fused=0;time_value=0;
    expected_capacity='0;token_cluster.delete();case_wide_dispatch=0;case_wide_retire=0;
    case_peak_dispatch=0;case_peak_retire=0;initial_pressure_released=0;
    make_program();physical=new();foreach(image.bytes[a])physical.bytes[a]=image.bytes[a];
    model=new(image,null);model.reset(BASE,0);
    repeat(4)@(negedge clk);rst_n=1;active=1;
    if(target==10)begin
      while(backend.occupancy==0&&cycles<10000)@(negedge clk);
      closure_snoop=1;#2;
    end
    wait_edges=0;
    while(!reset_target(target)&&!done&&wait_edges<10000)begin @(negedge clk);#2;wait_edges++;end
    require(reset_target(target),"CPU14_W3_CORE_RESET_TARGET","declared occupied structure was never observed");
    observed_occupied|=occupied;
    // The peer's coherent barrier stays owned while the local core drains.
    quiesce=1;warm_reset=do_reset;external_coherent_idle=0;hold_commit=1;
    if(target==6)irq_lines[7]=1;
    hold_edges=age_class==0?1:age_class==1?8:32;
    repeat(hold_edges)begin @(negedge clk);#2;
      require(!$test$plusargs("MUTATE_RESET_BARRIER"),"CPU14_CLOSURE_RESET_BARRIER","injected observation of an early reset acknowledgment");
      require(core_reset&&!quiescent&&!warm_done,"CPU14_W3_CORE_RESET_EARLY","reset ignored peer barrier or occupied work");
    end
    closure_snoop=0;hold_commit=0;hold_writeback=0;external_coherent_idle=1;wait_edges=0;
    while(!(do_reset?warm_done:quiescent)&&wait_edges<10000)begin @(negedge clk);#2;wait_edges++;end
    require(do_reset?warm_done:quiescent,"CPU14_W3_CORE_RESET_TIMEOUT","drain did not reach qualified reset/quiescence");
    require(!memory_busy&&!reset_state.outstanding&&occupied==0,
      "CPU14_W3_CORE_RESET_DRAIN","quiescence retained physical or internal ownership");
    if(target==6)require(irq_blocked_checks>irq_before,"CPU14_W3_CORE_RESET_IRQ_EMPTY","no real IRQ offer was blocked at the stopped admission boundary");
    irq_lines=0;
    require(reset_state.accepted==reset_state.completed,"CPU14_W3_CORE_RESET_DRAIN","accepted transport lacked exactly one response");
    if(do_reset)begin
      require(reset_state.warm_resets==1,"CPU14_W3_CORE_RESET_COUNT","warm reset was lost or repeated");warm_cases++;
    end else pause_cases++;
    for(int k=0;k<128;k++)require(physical.get8(DATA+64'(k))==model.memory.get8(DATA+64'(k)),
      "CPU14_W3_CORE_RESET_MEMORY","drained physical store bytes differ from architectural prefix");
    // A delayed response with a genuine earlier external ID must be consumed
    // by the retained guard, without reaching a reused core-local ID.
    require(reset_state.allocated_tags>0,"CPU14_W3_CORE_RESET_EMPTY","case accepted no physical transfer");
    stale_id=16'(reset_state.allocated_tags-1);old_stale=reset_state.stale;inject_stale=1;
    @(negedge clk);#2;@(negedge clk);#2;inject_stale=0;
    require(reset_state.stale>old_stale,"CPU14_W3_CORE_RESET_STALE","old response was not discarded at retained tag boundary");
    @(negedge clk);#2;warm_reset=0;quiesce=0;wait_edges=0;
    while(!done&&wait_edges<10000)begin @(negedge clk);#2;wait_edges++;end
    require(done&&trace_index==248,"CPU14_W3_CORE_RESET_RESTART","resume/restart failed independent architectural execution");
    for(int k=0;k<128;k++)require(physical.get8(DATA+64'(k))==model.memory.get8(DATA+64'(k)),
      "CPU14_W3_CORE_RESET_MEMORY","resumed program changed surviving memory image");
    reset_cases++;
    $display("CPU14_CLOSURE_CELL kind=reset mode=%0d policy=%0d target=%0d reset=%0d age=%0d checks=%0d",mode_value,policy,target,int'(do_reset),age_class,bus_checks);
    active=0;
  endtask
