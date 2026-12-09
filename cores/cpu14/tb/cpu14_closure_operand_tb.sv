`timescale 1ns/1ps
// Boundary-focused oracle: public owners, accepted durable writes, and transfer
// events are its only inputs. It never reads the fabric's private state.
module cpu14_closure_operand_tb #(parameter int BANKS=4);
  import cpu14_scalable_pkg::*;
  localparam int ENTRIES=8,REGS=32;
  logic clk,rst_n=0;
  initial clk=0;
  always #5 clk=~clk;
  logic[1:0] mode,read_ports,remote_ports;
  logic[7:0] local_latency,remote_latency;
  scalable_owner_t owners[2][REGS];
  scalable_consumer_t consumers[ENTRIES];
  scalable_write_t writes[2];
  logic flush=0,recover=0,inclusive=0;
  logic[63:0] cutoff=0;
  logic[2:0] ready[ENTRIES];
  logic[2:0][63:0] operands[ENTRIES];
  logic[63:0] snapshot[2][REGS];
  route_event_t launches[ENTRIES][3],arrivals[ENTRIES][3],cancellations[ENTRIES][3];
  fabric_wait_event_t waits[ENTRIES][3];
  fabric_write_event_t write_events[2];
  fabric_debug_t debug;
  cpu14_predictive_fabric #(.ENTRIES(ENTRIES),.REGS(REGS),.BANKS(BANKS)) dut(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1'b0),.producer_i('{default:'0}),.producer_accept_i('0),.producer_result_i('{default:'0}),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),.mode_i(mode),.read_port_limit_i(read_ports),
    .remote_port_limit_i(remote_ports),.local_latency_i(local_latency),.remote_latency_i(remote_latency),
    .owner_i(owners),.consumer_i(consumers),.write_i(writes),.flush_i(flush),
    .recover_i(recover),.recover_inclusive_i(inclusive),.recover_token_i(cutoff),
    .source_ready_o(ready),.source_value_o(operands),.snapshot_o(snapshot),
    .launch_event_o(launches),.arrival_event_o(arrivals),.cancel_event_o(cancellations),
    .wait_event_o(waits),.write_event_o(write_events),.debug_o(debug));

  scalable_consumer_t model_consumer[ENTRIES];
  logic[2:0] model_ready[ENTRIES];
  logic[2:0][63:0] model_value[ENTRIES];
  route_event_t pending[ENTRIES][3];
  logic[63:0] history_value[2][2][2][REGS],history_generation[2][2][2][REGS];
  fabric_debug_t expected;
  longint unsigned checks=0,total_reads=0,total_bypass=0,total_arrivals=0,total_cancel=0;
  int cells=0,partial_checked=0,reuse_checked=0,resets=0,replica_one_reads=0;
  int unsigned seed=1,random_state=1;
  bit mutate_value=0,mutate_timing=0,mutation_fired=0;

  task automatic require(input bit okay,input string id,input string detail);
    checks++;
    if(!okay)$fatal(1,"%s cycle=%0d %s",id,expected.cycles,detail);
  endtask
  function automatic int unsigned random_word();
    random_state^=random_state<<13;random_state^=random_state>>17;random_state^=random_state<<5;
    return random_state;
  endfunction
  function automatic logic[63:0] data_value(input bit fp,input int physical,input logic[63:0] generation);
    return (generation*64'hda942042e4dd58b5)^(64'(physical)*64'h9e3779b97f4a7c15)^
           (fp?64'h6a09e667f3bcc909:64'hbb67ae8584caa73b)^64'(seed);
  endfunction
  function automatic bit killed(input logic[63:0] token);
    return flush||(recover&&(token>cutoff||(inclusive&&token==cutoff)));
  endfunction
  function automatic bit all_ready();
    for(int e=0;e<ENTRIES;e++)if(consumers[e].valid&&!(&ready[e]))return 0;
    return 1;
  endfunction
  function automatic bit same_route(input route_event_t observed,input route_event_t promised);
    route_event_t comparison;
    comparison=observed;comparison.cycle=promised.cycle;
    return comparison==promised;
  endfunction

  task automatic monitor_edge();
    int bank_reads[2][2][BANKS],remote_count[2];
    logic[1:0] replica_mask[2][2][BANKS];
    bit keep,new_owner,constant_source,matched,is_remote;
    bit ns,h;
    int p,b,r;
    route_event_t observed;
    if(!rst_n)begin
      expected='0;
      for(int e=0;e<ENTRIES;e++)begin
        model_consumer[e]='0;model_ready[e]='0;model_value[e]='0;
        for(int s=0;s<3;s++)pending[e][s]='0;
      end
      for(int home=0;home<2;home++)for(int replica=0;replica<2;replica++)
        for(int n=0;n<2;n++)for(int physical=0;physical<REGS;physical++)begin
          history_value[home][replica][n][physical]=0;
          history_generation[home][replica][n][physical]=0;
        end
      return;
    end
    for(int home=0;home<2;home++)begin
      remote_count[home]=0;
      for(int n=0;n<2;n++)for(int bank=0;bank<BANKS;bank++)begin
        bank_reads[home][n][bank]=0;replica_mask[home][n][bank]=0;
      end
    end
    for(int e=0;e<ENTRIES;e++)begin
      keep=consumers[e].valid&&model_consumer[e].valid&&
           consumers[e].token==model_consumer[e].token&&!killed(consumers[e].token);
      new_owner=consumers[e].valid&&!killed(consumers[e].token)&&!keep;
      for(int s=0;s<3;s++)begin
        constant_source=new_owner&&consumers[e].source[s].used&&
                        !consumers[e].source[s].fp&&consumers[e].source[s].physical==0;
        if(pending[e][s].valid)begin
          if(!keep)begin
            require(cancellations[e][s].valid&&same_route(cancellations[e][s],pending[e][s])&&
                    cancellations[e][s].cycle==expected.cycles,"CPU14_W3_FABRIC_CANCEL","lost owner has no exact cancellation");
            pending[e][s]='0;expected.cancellations++;total_cancel++;
          end else if(pending[e][s].due_cycle==expected.cycles)begin
            require(arrivals[e][s].valid&&same_route(arrivals[e][s],pending[e][s])&&
                    arrivals[e][s].cycle==expected.cycles,"CPU14_W3_FABRIC_ARRIVAL","promised arrival changed or vanished");
            model_ready[e][s]=1;model_value[e][s]=pending[e][s].value;
            pending[e][s]='0;expected.arrivals++;total_arrivals++;
          end else begin
            require(pending[e][s].due_cycle>expected.cycles&&!arrivals[e][s].valid,
                    "CPU14_W3_FABRIC_ARRIVAL","early or overdue arrival");
          end
        end else begin
          require(!cancellations[e][s].valid,"CPU14_W3_FABRIC_CANCEL","cancellation has no promised route");
          if(!constant_source)require(!arrivals[e][s].valid,"CPU14_W3_FABRIC_ARRIVAL","arrival has no promised route");
        end
        if(keep)require(!cancellations[e][s].valid,"CPU14_W3_FABRIC_CANCEL","live owner was canceled");
        if(constant_source)begin
          require(arrivals[e][s].valid&&arrivals[e][s].kind==ROUTE_CONSTANT&&
                  arrivals[e][s].value==0&&arrivals[e][s].consumer_token==consumers[e].token&&
                  arrivals[e][s].source_index==2'(s)&&arrivals[e][s].cycle==expected.cycles&&
                  arrivals[e][s].due_cycle==expected.cycles,
                  "CPU14_W3_FABRIC_CONSTANT","integer x0 did not capture without a PRF route");
          expected.constant_captures++;
        end
      end
      if(!keep)begin
        model_consumer[e]='0;model_ready[e]='0;model_value[e]='0;
        if(new_owner)begin
          model_consumer[e]=consumers[e];
          for(int s=0;s<3;s++)if(!consumers[e].source[s].used||
             (!consumers[e].source[s].fp&&consumers[e].source[s].physical==0))model_ready[e][s]=1;
        end
      end
      for(int s=0;s<3;s++)if(launches[e][s].valid)begin
        observed=launches[e][s];
        if(!mutation_fired&&observed.kind==ROUTE_PRF&&(mutate_value||mutate_timing))begin
          if(mutate_value)observed.value^=64'h1;
          if(mutate_timing)observed.due_cycle++;
          mutation_fired=1;
        end
        ns=observed.fp;p=int'(observed.physical);h=observed.home;
        b=p%BANKS;r=int'(observed.replica);
        require(keep&&!model_ready[e][s]&&!pending[e][s].valid&&model_consumer[e].source[s].used,
                "CPU14_W3_FABRIC_LAUNCH_OWNER","launch lacks an unresolved owned source");
        require(observed.consumer_token==model_consumer[e].token&&observed.source_index==2'(s)&&
                observed.fp==model_consumer[e].source[s].fp&&observed.physical==model_consumer[e].source[s].physical&&
                observed.generation==model_consumer[e].source[s].generation&&observed.home==model_consumer[e].source[s].home&&
                observed.cluster==model_consumer[e].cluster&&int'(observed.bank)==b,
                "CPU14_W3_FABRIC_ROUTE_IDENTITY","route crossed a namespace, generation, or consumer");
        is_remote=mode==MODE_CLUSTERED&&observed.home!=observed.cluster;
        require(observed.cycle==expected.cycles&&observed.due_cycle==expected.cycles+
                64'(is_remote?remote_latency:local_latency),"CPU14_W3_FABRIC_PROMISE_TIMING","route promised the wrong exact cycle");
        require(owners[ns][p].valid&&owners[ns][p].token==observed.generation&&owners[ns][p].cluster==observed.home,
                "CPU14_W3_FABRIC_LAUNCH_OWNER","launch used another physical lifetime");
        if(observed.kind==ROUTE_PRF)begin
          require(r<2&&!owners[ns][p].busy,"CPU14_W3_FABRIC_READ_OWNER","PRF read used an unavailable register");
          require(observed.value==history_value[h][r][ns][p]&&observed.generation==history_generation[h][r][ns][p],
                  "CPU14_W3_FABRIC_READ_VALUE","PRF read differs from independent durable-write history");
          if(mode!=MODE_CENTRAL)begin
            require(!replica_mask[h][ns][b][r],"CPU14_W3_FABRIC_READ_CAPACITY","one replica served two reads in a bank");
            replica_mask[h][ns][b][r]=1;
          end else require(r==0,"CPU14_W3_FABRIC_READ_CAPACITY","central reference read uses a nonexistent port");
          bank_reads[h][ns][b]++;expected.prf_reads++;total_reads++;
          if(r==1)replica_one_reads++;
        end else begin
          matched=0;
          for(int w=0;w<2;w++)if(writes[w].valid&&writes[w].fp==observed.fp&&
              writes[w].physical==observed.physical&&writes[w].token==observed.generation&&
              writes[w].cluster==observed.home&&writes[w].value==observed.value)matched=1;
          require(observed.kind==ROUTE_BYPASS&&matched,"CPU14_W3_FABRIC_BYPASS","forwarding preceded durable acceptance");
          expected.bypass_launches++;total_bypass++;
        end
        if(is_remote)begin remote_count[h]++;expected.remote_launches++;end
        else expected.local_launches++;
        pending[e][s]=observed;
      end
    end
    for(int home=0;home<2;home++)begin
      require(remote_count[home]<=int'(remote_ports),"CPU14_W3_FABRIC_REMOTE_CAPACITY","link exceeded admission capacity");
      for(int n=0;n<2;n++)for(int bank=0;bank<BANKS;bank++)if(mode!=MODE_CENTRAL)
        require(bank_reads[home][n][bank]<=int'(read_ports),"CPU14_W3_FABRIC_READ_CAPACITY","bank exceeded physical read ports");
    end
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)if(waits[e][s].valid)begin
      require(!launches[e][s].valid&&model_consumer[e].valid&&!model_ready[e][s]&&!pending[e][s].valid&&
              waits[e][s].consumer_token==model_consumer[e].token&&waits[e][s].source_index==2'(s)&&
              waits[e][s].cycle==expected.cycles,"CPU14_W3_FABRIC_WAIT","wait is not an unresolved source-cycle");
      case(waits[e][s].kind)
        WAIT_OWNER:expected.owner_waits++;
        WAIT_BANK:begin
          require(bank_reads[waits[e][s].home][waits[e][s].fp][int'(waits[e][s].bank)]==int'(read_ports),
                  "CPU14_W3_FABRIC_WAIT","bank wait without saturated bank");expected.bank_waits++;
        end
        WAIT_REMOTE:begin
          require(remote_count[waits[e][s].home]==int'(remote_ports),"CPU14_W3_FABRIC_WAIT","link wait without saturated link");
          expected.remote_waits++;
        end
        default:require(0,"CPU14_W3_FABRIC_WAIT","unknown reason");
      endcase
    end
    for(int w=0;w<2;w++)begin
      require(write_events[w].valid==writes[w].valid,"CPU14_W3_FABRIC_DURABLE","accepted durable write disappeared");
      if(writes[w].valid)begin
        require(write_events[w].fp==writes[w].fp&&write_events[w].token==writes[w].token&&
                write_events[w].physical==writes[w].physical&&write_events[w].cluster==writes[w].cluster&&
                write_events[w].value==writes[w].value&&write_events[w].replicas==2'b11&&
                write_events[w].cycle==expected.cycles&&int'(write_events[w].bank)==int'(writes[w].physical)%BANKS,
                "CPU14_W3_FABRIC_DURABLE","durable write did not atomically cover both replicas");
        for(int replica=0;replica<2;replica++)begin
          history_value[writes[w].cluster][replica][writes[w].fp][int'(writes[w].physical)]=writes[w].value;
          history_generation[writes[w].cluster][replica][writes[w].fp][int'(writes[w].physical)]=writes[w].token;
        end
        expected.durable_writes++;expected.replica_writes+=2;
      end
    end
    expected.cycles++;expected.pending_routes=0;expected.captured_sources=0;
    for(int e=0;e<ENTRIES;e++)for(int s=0;s<3;s++)begin
      if(pending[e][s].valid)expected.pending_routes++;
      if(model_consumer[e].valid&&model_consumer[e].source[s].used&&model_ready[e][s])expected.captured_sources++;
    end
  endtask

  task automatic check_after_edge();
    logic[2:0] observed_ready;
    require(debug==expected,"CPU14_W3_FABRIC_COUNTERS","event ledger differs from registered counts or occupancy");
    for(int e=0;e<ENTRIES;e++)begin
      if(consumers[e].valid&&model_consumer[e].valid&&consumers[e].token==model_consumer[e].token)begin
        observed_ready=ready[e];
        if($test$plusargs("MUTATE_COLLECTOR_LOST")&&!mutation_fired&&model_ready[e]!=0&&model_ready[e]!=7)begin
          for(int src=0;src<3;src++)if(observed_ready[src]&&!mutation_fired&&model_consumer[e].source[src].used&&
              (model_consumer[e].source[src].fp||model_consumer[e].source[src].physical!=0))begin observed_ready[src]=0;mutation_fired=1;end
          require(observed_ready==model_ready[e],"CPU14_W3_COLLECTOR_LOST","injected loss of one independently retained source");
        end
        require(observed_ready==model_ready[e],"CPU14_W3_FABRIC_CAPTURE","partial source-ready mask differs");
        for(int s=0;s<3;s++)if(model_ready[e][s])
          require(operands[e][s]==model_value[e][s],"CPU14_W3_FABRIC_CAPTURE","retained source value changed");
      end else require(ready[e]==0,"CPU14_W3_FABRIC_CAPTURE","a new owner inherited old readiness");
    end
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)
      require(snapshot[n][p]==((n==0&&p==0)?64'd0:history_value[owners[n][p].cluster][0][n][p]),
              "CPU14_W3_FABRIC_SNAPSHOT","observation port differs from durable value history");
  endtask
  task automatic step();
    @(posedge clk);monitor_edge();#1;check_after_edge();@(negedge clk);
  endtask
  task automatic clear_consumers();
    for(int e=0;e<ENTRIES;e++)consumers[e]='0;
    step();
  endtask
  task automatic drain();
    int cycles;
    cycles=0;
    while(!all_ready()&&cycles<2000)begin step();cycles++;end
    require(all_ready(),"CPU14_W3_FABRIC_PROGRESS","eligible retained consumer failed to progress");
  endtask
  task automatic new_consumer(input int entry_index,input logic[63:0] token,input bit cluster);
    require(entry_index>=0&&entry_index<ENTRIES,"CPU14_W3_FABRIC_TEST_PROFILE","consumer outside test profile");
    consumers[entry_index]='0;consumers[entry_index].valid=1;
    consumers[entry_index].token=token;consumers[entry_index].cluster=cluster;
  endtask
  task automatic source(input int e,input int s,input bit fp,input int physical);
    require(e>=0&&e<ENTRIES&&physical>=0&&physical<REGS,"CPU14_W3_FABRIC_TEST_PROFILE","source outside test profile");
    consumers[e].source[s].used=1;consumers[e].source[s].fp=fp;
    consumers[e].source[s].physical=8'(physical);
    consumers[e].source[s].generation=owners[fp][physical].token;
    consumers[e].source[s].home=owners[fp][physical].cluster;
  endtask
  task automatic seed_register(input bit fp,input int physical,input bit home,input logic[63:0] token);
    owners[fp][physical]='{valid:1,busy:1,token:token,cluster:home};
    writes[0]='{valid:1,fp:fp,physical:8'(physical),token:token,cluster:home,value:data_value(fp,physical,token)};
    step();writes[0]='0;owners[fp][physical].busy=0;
  endtask
  task automatic initialize_owners();
    for(int n=0;n<2;n++)for(int p=0;p<REGS;p++)owners[n][p]='{valid:1,busy:0,token:64'd0,cluster:0};
  endtask

  int collector_points=0,bank_points=0,replica_points=0;
  longint unsigned matrix_serial=0;
  task automatic restart();
    rst_n=0;flush=0;recover=0;inclusive=0;cutoff=0;
    for(int e=0;e<ENTRIES;e++)consumers[e]='0;
    for(int w=0;w<2;w++)writes[w]='0;
    initialize_owners();step();step();resets++;rst_n=1;
  endtask
  task automatic partial_case(input int captured_mask,wait_class,generation_case,squash_case,pressure_class,broadcast_class);
    int wait_cycles,attempts,first_captured,first_wait;
    bit all_partial;
    logic[63:0] original[3];
    restart();matrix_serial++;
    for(int src=0;src<3;src++)begin
      seed_register(src==1,src+1,0,64'(10000+src));original[src]=data_value(src==1,src+1,64'(10000+src));
      if((captured_mask&(1<<src))==0)owners[src==1][src+1].busy=1;
    end
    for(int e=0;e<(pressure_class==0?1:ENTRIES);e++)begin
      new_consumer(e,64'(20000+e)+matrix_serial*16,mode==MODE_CLUSTERED);
      for(int src=0;src<3;src++)source(e,src,src==1,src+1);
    end
    step();attempts=0;all_partial=0;
    while(!all_partial&&attempts<2000)begin
      step();attempts++;all_partial=1;
      for(int e=0;e<(pressure_class==0?1:ENTRIES);e++)all_partial&=ready[e]==3'(captured_mask);
    end
    require(all_partial,"CPU14_W3_COLLECTOR_MATRIX","requested partial masks were never physically captured");
    first_captured=-1;first_wait=-1;
    for(int src=0;src<3;src++)begin
      if((captured_mask&(1<<src))!=0)begin if(first_captured<0)first_captured=src;end
      else if(first_wait<0)first_wait=src;
    end
    wait_cycles=wait_class==0?1:wait_class==1?8:32;
    // Simultaneous accepted durable traffic must leave partial collectors intact.
    for(int w=0;w<(broadcast_class==0?1:2);w++)begin
      owners[w][30]='{valid:1,busy:1,token:64'(70000+w)+matrix_serial*2,cluster:0};
      writes[w]='{valid:1,fp:1'(w),physical:8'd30,token:owners[w][30].token,cluster:0,value:data_value(1'(w),30,owners[w][30].token)};
    end
    step();
    for(int w=0;w<2;w++)begin writes[w]='0;owners[w][30].busy=0;end
    repeat(wait_cycles)begin
      step();require(ready[0]==3'(captured_mask),"CPU14_W3_COLLECTOR_MATRIX","partial state changed while all missing producers were unavailable");
      for(int src=0;src<3;src++)if((captured_mask&(1<<src))!=0)
        require(operands[0][src]==original[src],"CPU14_W3_COLLECTOR_MATRIX","captured source changed during wait");
    end
    if(generation_case!=0)begin
      // Recycle a producer physical index after its value is retained in the
      // collector. Its new replica data must not overwrite this old consumer.
      seed_register(first_captured==1,first_captured+1,mode==MODE_CLUSTERED,
                    64'(11000+first_captured));
      require(operands[0][first_captured]==original[first_captured],
              "CPU14_W3_COLLECTOR_GENERATION","new owner overwrote an old captured operand");
    end
    if(squash_case==0)begin
      for(int src=0;src<3;src++)if((captured_mask&(1<<src))==0)begin
        writes[0]='{valid:1,fp:(src==1),physical:8'(src+1),token:64'(10000+src),cluster:0,value:original[src]};
        step();writes[0]='0;owners[src==1][src+1].busy=0;
      end
      drain();
      for(int src=0;src<3;src++)require(operands[0][src]==original[src],"CPU14_W3_COLLECTOR_GENERATION","completed collector changed a source lifetime");
      clear_consumers();
    end else begin
      writes[0]='{valid:1,fp:(first_wait==1),physical:8'(first_wait+1),token:64'(10000+first_wait),cluster:0,value:original[first_wait]};
      step();writes[0]='0;owners[first_wait==1][first_wait+1].busy=0;
      attempts=0;while(!pending[0][first_wait].valid&&attempts<2000)begin step();attempts++;end
      require(pending[0][first_wait].valid,"CPU14_W3_COLLECTOR_CANCEL","squash must intersect an actual pending transfer");
      if(squash_case==1)begin recover=1;inclusive=1;cutoff=consumers[0].token;end
      else flush=1;
      step();recover=0;inclusive=0;flush=0;for(int e=0;e<ENTRIES;e++)consumers[e]='0;step();
      require(!pending[0][first_wait].valid&&ready[0]==0,"CPU14_W3_COLLECTOR_CANCEL","squash retained an owned source or transfer");
    end
    // A replacement collector gets current owner values, never the old mask.
    for(int src=0;src<3;src++)if(owners[src==1][src+1].busy)
      seed_register(src==1,src+1,0,64'(10000+src));
    new_consumer(0,64'(30000)+matrix_serial,0);
    for(int src=0;src<3;src++)source(0,src,src==1,src+1);
    step();drain();
    for(int src=0;src<3;src++)require(operands[0][src]==data_value(src==1,src+1,owners[src==1][src+1].token),
       "CPU14_W3_COLLECTOR_REPLACEMENT","reused slot inherited a previous consumer's captured state");
    $display("CPU14_CLOSURE_CELL kind=collector mask=%0d wait=%0d generation=%0d squash=%0d pressure=%0d broadcast=%0d checks=%0d",captured_mask,wait_class,generation_case,squash_case,pressure_class,broadcast_class,checks);
    collector_points++;clear_consumers();
  endtask

  task automatic bank_case(input int degree_class,namespace_case,remote_case,source_case,retry_class);
    int degree,p;
    logic[63:0] waits_before,remote_waits_before,reads_before,bypass_before;
    bit target_cluster;
    restart();degree=1<<degree_class;target_cluster=mode==MODE_CLUSTERED&&remote_case!=0;
    for(int src=0;src<3;src++)begin
      p=source_case==1?src+1:1+BANKS*src;
      seed_register(namespace_case!=0,p,0,64'(40000+src));
      if(source_case==2)owners[namespace_case][p].busy=1;
    end
    waits_before=debug.bank_waits;remote_waits_before=debug.remote_waits;
    reads_before=debug.prf_reads;bypass_before=debug.bypass_launches;
    for(int e=0;e<degree;e++)begin
      new_consumer(e,64'(50000+e),target_cluster);
      if(source_case==3)begin source(e,0,0,0);source(e,2,namespace_case!=0,1);end
      else for(int src=0;src<3;src++)source(e,src,namespace_case!=0,source_case==1?src+1:1+BANKS*src);
    end
    step();
    if(source_case==2)begin
      repeat(retry_class==0?1:retry_class==1?8:32)step();
      require(debug.prf_reads==reads_before&&debug.bypass_launches==bypass_before,
              "CPU14_W3_BANK_UNAVAILABLE","variable-latency sources were read or promised before data existed");
      for(int src=0;src<3;src++)begin
        p=1+BANKS*src;writes[0]='{valid:1,fp:(namespace_case!=0),physical:8'(p),token:64'(40000+src),cluster:0,value:data_value(namespace_case!=0,p,64'(40000+src))};
        step();writes[0]='0;owners[namespace_case][p].busy=0;
      end
    end
    drain();
    if(source_case==0&&degree>=2&&mode!=MODE_CENTRAL)begin
      // A remote link admitted before the PRF can be the limiting resource.
      // With no more link slots than bank ports, excess same-bank reads must
      // visibly retry at that link; local/wider-link cases expose bank loss.
      if(target_cluster&&remote_ports<=read_ports)
        require(debug.remote_waits>remote_waits_before,"CPU14_W3_BANK_NONVACUOUS","same-bank remote demand did not actually retry at the limiting link");
      else require(debug.bank_waits>waits_before,"CPU14_W3_BANK_NONVACUOUS","same-bank degree did not actually cause bank arbitration retry");
    end
    require(debug.prf_reads>reads_before||debug.bypass_launches>bypass_before,
            "CPU14_W3_BANK_NONVACUOUS","directed data sources never used actual admitted traffic");
    if(source_case==2)require(debug.bypass_launches>bypass_before,"CPU14_W3_BANK_NONVACUOUS","late write never launched bypass traffic");
    $display("CPU14_CLOSURE_CELL kind=bank degree=%0d namespace=%0d remote=%0d source=%0d retry=%0d checks=%0d",degree_class,namespace_case,remote_case,source_case,retry_class,checks);
    bank_points++;clear_consumers();
  endtask

  task automatic replica_case(input int bank,ns,collision_case,remote_case);
    int p;
    logic[63:0] generation;
    bit home,target;
    restart();p=bank==0?BANKS:bank;home=mode==MODE_CLUSTERED&&remote_case!=0;target=0;
    seed_register(ns!=0,p,home,64'd60000);
    if(collision_case==0)begin
      new_consumer(0,61000,target);source(0,0,ns!=0,p);step();drain();
      clear_consumers();
    end
    generation=collision_case==2?64'd60001:64'd60000;
    owners[ns][p].token=generation;owners[ns][p].busy=1;
    for(int e=0;e<2;e++)begin new_consumer(e,64'(62000+e),target);source(e,0,ns!=0,p);end
    step();
    writes[0]='{valid:1,fp:(ns!=0),physical:8'(p),token:generation,cluster:home,value:data_value(ns!=0,p,generation)};
    step();writes[0]='0;owners[ns][p].busy=0;drain();
    for(int e=0;e<2;e++)require(operands[e][0]==data_value(ns!=0,p,generation),"CPU14_W3_REPLICA_COLLISION","write/read collision delivered a different visible generation");
    clear_consumers();
    // Both read replicas receive a real post-write read when two bank ports
    // are enabled. A single-port profile legally reads only replica zero.
    for(int e=0;e<2;e++)begin new_consumer(e,64'(63000+e),target);source(e,0,ns!=0,p);end
    step();drain();
    $display("CPU14_CLOSURE_CELL kind=replica bank=%0d namespace=%0d collision=%0d remote=%0d checks=%0d",bank,ns,collision_case,remote_case,checks);
    replica_points++;clear_consumers();
  endtask

  initial begin : campaign
    int argument,wait_cycles;
    bit remote_cluster;
    logic[63:0] old_value,before_cancel,before_wait;
    mode=MODE_CLUSTERED;read_ports=1;remote_ports=1;local_latency=1;remote_latency=3;
    if($value$plusargs("SEED=%d",argument))seed=32'(argument);
    random_state=seed==0?1:seed;
    if($value$plusargs("MODE=%d",argument))mode=2'(argument);
    if($value$plusargs("READ_PORTS=%d",argument))read_ports=2'(argument);
    if($value$plusargs("REMOTE_PORTS=%d",argument))remote_ports=2'(argument);
    if($value$plusargs("LOCAL_LATENCY=%d",argument))local_latency=8'(argument);
    if($value$plusargs("REMOTE_LATENCY=%d",argument))remote_latency=8'(argument);
    if($value$plusargs("MUTATE_ROUTE_VALUE=%d",argument))mutate_value=argument!=0;
    if($value$plusargs("MUTATE_ROUTE_TIMING=%d",argument))mutate_timing=argument!=0;
    require(BANKS==1||BANKS==4,"CPU14_W3_FABRIC_TEST_PROFILE","focused campaign requires one or four banks");
    for(int e=0;e<ENTRIES;e++)consumers[e]='0;
    for(int w=0;w<2;w++)writes[w]='0;
    initialize_owners();step();step();resets++;rst_n=1;
    remote_cluster=mode==MODE_CLUSTERED;

    // Integer x0 is constant; FP f0 and equal-numbered integer/FP names are not.
    seed_register(0,1,0,11);seed_register(1,1,remote_cluster,12);seed_register(1,0,remote_cluster,13);
    new_consumer(0,100,0);source(0,0,0,0);source(0,1,1,0);source(0,2,1,1);
    new_consumer(1,101,remote_cluster);source(1,0,0,1);
    step();drain();
    require(operands[0][0]==0&&operands[0][1]==data_value(1,0,13)&&
            operands[1][0]==data_value(0,1,11),"CPU14_W3_FABRIC_NAMESPACE","x0 and f0 or equal namespaces aliased");cells++;
    clear_consumers();

    // All three sources contend on one bank, independently in both namespaces.
    for(int n=0;n<2;n++)for(int i=0;i<6;i++)seed_register(1'(n),1+BANKS*i,0,64'(1000+n*10+i));
    before_wait=debug.bank_waits;
    for(int e=0;e<ENTRIES;e++)begin
      new_consumer(e,64'(200+e),remote_cluster&&1'(e));
      for(int s=0;s<3;s++)source(e,s,1'(e+s),1+BANKS*int'(random_word()%6));
    end
    step();drain();
    if(mode!=MODE_CENTRAL)require(debug.bank_waits>before_wait,"CPU14_W3_FABRIC_TEST_COVERAGE","bank contention was not exercised");
    if(mode!=MODE_CENTRAL&&read_ports==2)require(replica_one_reads>0,"CPU14_W3_FABRIC_TEST_COVERAGE","second replica was not read");cells++;
    clear_consumers();

    // Address can arrive while store-data remains unavailable. No route promise
    // is emitted for that variable-latency producer until durable data exists.
    owners[1][3]='{valid:1,busy:1,token:64'd3000,cluster:0};
    new_consumer(0,300,remote_cluster);source(0,0,0,2);source(0,1,1,3);
    step();wait_cycles=0;
    while(!ready[0][0]&&wait_cycles<300)begin step();wait_cycles++;end
    require(ready[0][0]&&!ready[0][1]&&!pending[0][1].valid,"CPU14_W3_FABRIC_PARTIAL","late operand blocked partial capture or promised nonexistent data");
    partial_checked++;
    repeat(3)step();
    writes[0]='{valid:1,fp:1,physical:8'd3,token:64'd3000,cluster:0,value:data_value(1,3,3000)};
    step();writes[0]='0;owners[1][3].busy=0;drain();
    require(total_bypass>0&&operands[0][1]==data_value(1,3,3000),"CPU14_W3_FABRIC_BYPASS","durable late source was not delivered");cells++;
    clear_consumers();

    // A launched route owns its sampled old value even if the source physical
    // index is reallocated, rewritten, and moved to another home during transit.
    seed_register(0,4,0,4000);old_value=data_value(0,4,4000);
    new_consumer(0,400,remote_cluster);source(0,0,0,4);step();step();
    require(pending[0][0].valid,"CPU14_W3_FABRIC_TEST_COVERAGE","reuse did not overlap a route");
    seed_register(0,4,remote_cluster,4001);drain();
    require(operands[0][0]==old_value,"CPU14_W3_FABRIC_REUSE","in-flight route reread a new physical lifetime");
    new_consumer(1,401,0);source(1,0,0,4);step();drain();
    require(operands[1][0]==data_value(0,4,4001),"CPU14_W3_FABRIC_REUSE","new lifetime observed old replica data");reuse_checked++;cells++;
    clear_consumers();

    // Cancellation wins at the exact due edge; older exclusive survivors keep
    // their route and inclusive replay also removes its cutoff owner.
    before_cancel=total_cancel;
    new_consumer(0,500,remote_cluster);source(0,0,0,6);
    new_consumer(1,501,remote_cluster);source(1,0,0,7);step();
    while(!pending[1][0].valid)step();
    recover=1;inclusive=0;cutoff=500;step();recover=0;consumers[1]='0;drain();
    require(total_cancel>before_cancel&&ready[0][0],"CPU14_W3_FABRIC_RECOVERY","exclusive cut lost survivor or retained younger route");
    clear_consumers();new_consumer(0,600,remote_cluster);source(0,0,0,8);step();step();
    recover=1;inclusive=1;cutoff=600;step();recover=0;inclusive=0;consumers[0]='0;step();cells++;

    // Reusing a collector slot cancels its old token instead of delivering that
    // token's delayed operand into the replacement descriptor.
    new_consumer(0,700,remote_cluster);source(0,0,0,7);step();step();
    new_consumer(0,701,0);source(0,0,0,8);step();drain();
    require(operands[0][0]==0&&model_consumer[0].token==701,"CPU14_W3_FABRIC_REUSE","collector token reuse inherited an operand");reuse_checked++;cells++;
    clear_consumers();

    // Reset is a new token epoch and clears pending routes, all replicas, and
    // every counter; newly reused tokens must observe reset data only.
    new_consumer(0,800,remote_cluster);source(0,0,0,9);step();step();
    require(pending[0][0].valid,"CPU14_W3_FABRIC_TEST_COVERAGE","reset did not overlap a route");
    rst_n=0;for(int e=0;e<ENTRIES;e++)consumers[e]='0;
    initialize_owners();step();resets++;rst_n=1;
    new_consumer(0,100,0);source(0,0,0,0);source(0,1,1,0);source(0,2,0,1);step();drain();
    require(operands[0]=='0,"CPU14_W3_FABRIC_RESET","reset reused a stale value or response");cells++;
    require(cells==7&&checks>=200&&total_reads>=30&&total_bypass>=1&&total_cancel>=1&&
            partial_checked>=1&&reuse_checked>=1&&resets>=2,"CPU14_W3_FABRIC_TEST_COVERAGE","focused campaign missed an advertised boundary");
    require(!(mutate_value||mutate_timing)||mutation_fired,"CPU14_W3_FABRIC_MUTATION_INERT","requested checker mutation did not reach a transfer");
    for(int mask_value=1;mask_value<7;mask_value++)for(int wait_class=0;wait_class<3;wait_class++)
      for(int generation_case=0;generation_case<2;generation_case++)for(int squash_case=0;squash_case<3;squash_case++)
        for(int pressure=0;pressure<2;pressure++)for(int broadcast_case=0;broadcast_case<2;broadcast_case++)
          partial_case(mask_value,wait_class,generation_case,squash_case,pressure,broadcast_case);
    for(int degree=0;degree<4;degree++)for(int ns=0;ns<2;ns++)
      for(int remote_case=0;remote_case<(mode==MODE_CLUSTERED?2:1);remote_case++)for(int kind=0;kind<4;kind++)
        for(int retry_class=0;retry_class<3;retry_class++)bank_case(degree,ns,remote_case,kind,retry_class);
    for(int bank=0;bank<BANKS;bank++)for(int ns=0;ns<2;ns++)for(int collision=0;collision<3;collision++)
      for(int remote_case=0;remote_case<(mode==MODE_CLUSTERED?2:1);remote_case++)replica_case(bank,ns,collision,remote_case);
    require(collector_points==432&&bank_points==(mode==MODE_CLUSTERED?192:96)&&replica_points==BANKS*6*(mode==MODE_CLUSTERED?2:1),
            "CPU14_W3_OPERAND_MATRIX_INVENTORY","one or more checked legal operand matrix points did not finish");
    require(!$test$plusargs("MUTATE_COLLECTOR_LOST"),"CPU14_W3_COLLECTOR_MUTATION_INERT","requested checker mutation was not rejected");
    $display("CPU14_W3_OPERAND_MATRIX collectors=%0d banks=%0d replicas=%0d",collector_points,bank_points,replica_points);
    $display("CPU14_CLOSURE_OPERAND_PASS seed=%0d mode=%0d read_ports=%0d remote_ports=%0d cells=%0d checks=%0d reads=%0d bypass=%0d arrivals=%0d cancellations=%0d partial=%0d reuse=%0d resets=%0d collector_points=%0d bank_points=%0d replica_points=%0d",
      seed,mode,read_ports,remote_ports,cells,checks,total_reads,total_bypass,total_arrivals,total_cancel,partial_checked,reuse_checked,resets,collector_points,bank_points,replica_points);
    $finish;
  end
  initial begin #100000000;$fatal(1,"CPU14_W3_FABRIC_TIMEOUT");end
endmodule
