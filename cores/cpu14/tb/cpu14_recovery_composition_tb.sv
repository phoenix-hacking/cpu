`timescale 1ns/1ps
// Actual instruction backend, routed register operands, bounded LSQ/DTLB,
// banked nonblocking cache, service and coherent fabric. Functional units are
// independently checked boundary responders; no memory/recovery result is
// injected into the backend. Every memory replay comes from the actual LSQ.
module cpu14_recovery_composition_tb;
  /* verilator lint_off BLKSEQ */ // Independent ordered verification ledgers.
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu14_scalable_pkg::*;import cpu14_memory_pkg::*;
  localparam int E=16,W=6,R=48,L=8,A=2,S=1;
  localparam logic[63:0] PA=64'h80000100,PC=64'h80001000;
  typedef enum int {BASE=1,VALUE,HEAD,LATE,STORE,LOAD_A,LOAD_B,MISS_C,MERGE_C,BRANCH,DUMMY} role_t;
  logic clk,rst_n=0;initial clk=0;always #5 clk=~clk;
  logic[W-1:0] dispatch_valid,dispatch_ready;uop_t dispatch[W];allocation_t allocated[W];
  logic[FU_COUNT-1:0] issue_ready,result_ready;issue_t issued[FU_COUNT];result_t results[FU_COUNT],jobs[FU_COUNT];
  live_t live[E];retire_t retired[W];logic[63:0] retired_token[W],x[32],f[32];
  logic commit_ready,writeback_enable,release_address,release_branch,redirect,redirect_inclusive,empty;
  logic[63:0] redirect_token,redirect_pc;backend_debug_t backend_debug;
  logic[1:0] mode,port_limit;logic steering;logic[7:0] remote_latency;
  result_t durable[2];logic[1:0] durable_accept;cpu14_completion_pkg::completion_debug_t completion_debug;
  route_event_t launches[E][3],arrivals[E][3],cancels[E][3];fabric_wait_event_t waits[E][3];fabric_write_event_t writes[2];fabric_debug_t fabric_debug;
  logic[63:0] route_checks;logic[15:0] pending_routes;logic[1:0] replica_reads;
  logic[W-1:0] allocation_cluster;logic[FU_COUNT-1:0] issue_cluster;
  logic tx_valid,tx_ready,tx_rsp_valid,tx_rsp_ready,dtlb_rsp_valid,dtlb_rsp_ready;
  translate_req_t tx;translate_rsp_t tx_rsp;
  logic dtlb_lower_valid,dtlb_lower_ready,dtlb_lower_rsp_valid,dtlb_lower_rsp_ready;
  translate_req_t dtlb_lower;translate_rsp_t dtlb_lower_rsp;
  logic data_valid,data_ready,cache_ready,cache_rsp_valid,cache_rsp_ready,data_rsp_valid,data_rsp_ready;
  data_req_t data;data_rsp_t data_rsp;
  logic lower_valid,lower_ready,service_lower_ready,lower_rsp_valid,lower_rsp_ready,service_lower_rsp_valid,service_lower_rsp_ready;
  data_req_t lower;data_rsp_t lower_rsp;
  logic memory_issue,memory_result_ready,replay,snoop;logic[63:0] memory_token,replay_token,replay_pc,snoop_addr;
  result_t memory_result;memory_event_t event_record,completion,replay_record,translation;
  memory_debug_t memory_debug;capacity_debug_t capacity;stage_event_t agu[A],store_data[S],xenqueue,xaccept,caccept;
  logic[63:0] hits,misses,merges,stale;logic[15:0] mshr,max_mshr;
  logic search_active;logic[L-1:0] search_mask;logic[15:0] search_cursor;logic[63:0] search_cycles,search_candidates,search_limited;
  logic dtlb_lookup,dtlb_fill,dtlb_denied,dtlb_walk;logic[1:0] dtlb_responses;
  logic[63:0] dtlb_accepted,dtlb_hits,dtlb_misses,dtlb_fills,dtlb_faults,dtlb_port_stalls,dtlb_walk_stalls,dtlb_under_walk,dtlb_flushes;
  logic[3:0] demand_bank,refill_bank,denied_bank;logic[63:0] bank_conflicts,bank_reads,bank_writes;
  logic cache_invalidate,reservation_clear;csr_state_t csr;
  logic bus_valid,bus_ready,bus_rsp_valid,bus_rsp_ready;mem_req_t bus_req;mem_rsp_t bus_rsp;
  logic peer_valid,peer_ready,peer_rsp_valid;mem_req_t peer_req;mem_rsp_t peer_rsp;
  bit translation_response_gate,cache_gate,cache_response_gate,lower_gate,lower_response_gate;
  int checks,cycles,cells,seed=1,physical_pending,lower_pending,translation_pending,peer_pending,physical_writes,authorized_writes,physical_accepts,physical_returns,retire_count;
  int next_serial;role_t role[128];uop_t program_uop[128];logic[63:0] expected_value[128];
  bit known[128],was_issued[128],ingressed[128],completed[128],was_retired[128],killed[128];
  logic[63:0] committed_x[32];
  logic[63:0] base_token,value_token,head_token,late_token,store_token,a_token,b_token,c_token,merge_token,branch_token,last_allocated;
  bit mutate_priority,mutate_arch;
  assign tx_rsp_valid=dtlb_rsp_valid&&translation_response_gate;
  assign dtlb_rsp_ready=tx_rsp_ready&&translation_response_gate;
  assign data_ready=cache_ready&&cache_gate;
  assign data_rsp_valid=cache_rsp_valid&&cache_response_gate;
  assign cache_rsp_ready=data_rsp_ready&&cache_response_gate;
  assign lower_ready=service_lower_ready&&lower_gate;
  assign lower_rsp_valid=service_lower_rsp_valid&&lower_response_gate;
  assign service_lower_rsp_ready=lower_rsp_ready&&lower_response_gate;
  assign snoop=fabric.ev.valid&&fabric.ev.master==1&&fabric.ev.request.kind==MEM_WRITE&&!fabric.ev.response.error;
  assign snoop_addr=fabric.ev.request.addr;
  always_comb begin
    for(int p=0;p<FU_COUNT;p++)begin
      issue_ready[p]=!jobs[p].valid;results[p]=jobs[p];
      if(jobs[p].valid)begin
        if(role[int'(jobs[p].token)]==LATE&&!release_address)results[p].valid=0;
        if(role[int'(jobs[p].token)]==BRANCH&&!release_branch)results[p].valid=0;
      end
    end
  end
  cpu14_qualified_backend #(.WIDTH(W),.ENTRIES(E),.INTEGER_REGS(R),.FP_REGS(R),.BANKS(4)) backend(
    .clk_i(clk),.rst_ni(rst_n),.predictive_enable_i(1'b0),.prediction_o(),.prediction_cancel_o(),.prediction_debug_o(),
    .mode_i(mode),.steering_i(steering),.writeback_enable_i(writeback_enable),.read_port_limit_i(port_limit),.write_port_limit_i(port_limit),.remote_port_limit_i(port_limit),
    .local_latency_i(8'd1),.remote_latency_i(remote_latency),.durable_result_o(durable),.durable_accept_o(durable_accept),.completion_debug_o(completion_debug),
    .launch_event_o(launches),.arrival_event_o(arrivals),.cancel_event_o(cancels),.wait_event_o(waits),.write_event_o(writes),.fabric_debug_o(fabric_debug),
    .allocation_cluster_o(allocation_cluster),.issue_cluster_o(issue_cluster),.dispatch_valid_i(dispatch_valid),.dispatch_i(dispatch),.dispatch_ready_o(dispatch_ready),
    .issue_ready_i(issue_ready),.issue_o(issued),.result_i(results),.result_ready_o(result_ready),.commit_ready_i(commit_ready),.flush_i(1'b0),
    .fusion_enable_i(1'b0),.single_step_i(1'b0),.fusion_issue_o(),.fusion_issue_ready_i(1'b0),.fusion_result_i('{default:'0}),.fusion_result_ready_o(),.fusion_debug_o(),
    .memory_issue_i(memory_issue),.memory_token_i(memory_token),.memory_result_i(memory_result),.memory_result_ready_o(memory_result_ready),
    .replay_valid_i(replay),.replay_token_i(replay_token),.replay_pc_i(replay_pc),.live_o(live),.retire_o(retired),.retire_token_o(retired_token),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.redirect_token_o(redirect_token),.redirect_inclusive_o(redirect_inclusive),.empty_o(empty),
    .x_o(x),.f_o(f),.allocation_o(allocated),.debug_o(backend_debug));
  cpu14_fabric_monitor #(.ENTRIES(E),.REGS(R),.BANKS(4)) route_oracle(
    .clk_i(clk),.rst_ni(rst_n),.mode_i(mode),.read_port_limit_i(port_limit),.remote_port_limit_i(port_limit),.local_latency_i(8'd1),.remote_latency_i(remote_latency),
    .flush_i(1'b0),.recover_i(redirect),.recover_inclusive_i(redirect_inclusive),.recover_token_i(redirect_token),.live_i(live),
    .launch_i(launches),.arrival_i(arrivals),.cancel_i(cancels),.wait_i(waits),.write_i(writes),.debug_i(fabric_debug),.checks_o(route_checks),.pending_o(pending_routes),.replica_reads_o(replica_reads));
  cpu14_memory_pipeline_bounded #(.ROB_ENTRIES(E),.LSQ_ENTRIES(L),.AGU_PORTS(A),.STORE_DATA_PORTS(S),.XLATE_DEPTH(4),.SEARCH_PORTS(2)) pipeline(
    .clk_i(clk),.rst_ni(rst_n),.policy_i(MEM_BLIND),.live_i(live),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(memory_result),.result_ready_i(memory_result_ready),.issue_o(memory_issue),.issue_token_o(memory_token),.replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_record),.completion_o(completion),.replay_o(replay_record),.translation_o(translation),.debug_o(memory_debug),
    .agu_event_o(agu),.store_data_event_o(store_data),.translation_enqueue_o(xenqueue),.translation_accept_o(xaccept),.cache_accept_o(caccept),.capacity_o(capacity),
    .search_active_o(search_active),.search_mask_o(search_mask),.search_cursor_o(search_cursor),.search_cycles_o(search_cycles),.search_candidates_o(search_candidates),.search_limited_cycles_o(search_limited));
  cpu14_banked_dcache #(.ENTRIES(E),.LINES(8),.MSHRS(4),.DATA_BANKS(4),.DATA_PORTS(1)) cache(
    .clk_i(clk),.rst_ni(rst_n),.live_i(live),.invalidate_i(cache_invalidate),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_i(data_valid&&cache_gate),.req_ready_o(cache_ready),.req_i(data),.rsp_valid_o(cache_rsp_valid),.rsp_ready_i(cache_rsp_ready),.rsp_o(data_rsp),
    .mem_valid_o(lower_valid),.mem_ready_i(lower_ready),.mem_req_o(lower),.mem_rsp_valid_i(lower_rsp_valid),.mem_rsp_ready_o(lower_rsp_ready),.mem_rsp_i(lower_rsp),
    .hits_o(hits),.misses_o(misses),.merges_o(merges),.stale_o(stale),.occupancy_o(mshr),.max_occupancy_o(max_mshr),
    .demand_bank_o(demand_bank),.refill_bank_o(refill_bank),.denied_bank_o(denied_bank),.bank_conflicts_o(bank_conflicts),.bank_reads_o(bank_reads),.bank_writes_o(bank_writes));
  cpu14_dtlb #(.PORTS(1)) dtlb(
    .clk_i(clk),.rst_ni(rst_n),.csr_i(csr),.invalidate_i(cache_invalidate),.req_valid_i(tx_valid),.req_ready_o(tx_ready),.req_i(tx),
    .rsp_valid_o(dtlb_rsp_valid),.rsp_ready_i(dtlb_rsp_ready),.rsp_o(tx_rsp),.lower_valid_o(dtlb_lower_valid),.lower_ready_i(dtlb_lower_ready),.lower_req_o(dtlb_lower),
    .lower_rsp_valid_i(dtlb_lower_rsp_valid),.lower_rsp_ready_o(dtlb_lower_rsp_ready),.lower_rsp_i(dtlb_lower_rsp),
    .lookup_o(dtlb_lookup),.fill_o(dtlb_fill),.port_denied_o(dtlb_denied),.walk_busy_o(dtlb_walk),.response_occupancy_o(dtlb_responses),
    .accepted_o(dtlb_accepted),.hits_o(dtlb_hits),.misses_o(dtlb_misses),.fills_o(dtlb_fills),.faults_o(dtlb_faults),.port_stalls_o(dtlb_port_stalls),.walk_stalls_o(dtlb_walk_stalls),.hits_under_walk_o(dtlb_under_walk),.context_flushes_o(dtlb_flushes));
  cpu11_service #(.WIDTH(W)) service(
    .clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(64'(cycles)),.fetch_valid_i(1'b0),.fetch_ready_o(),.fetch_req_i(fetch_req_t'('0)),.fetch_rsp_valid_o(),.fetch_rsp_ready_i(1'b1),.fetch_rsp_o(),
    .translate_valid_i(dtlb_lower_valid),.translate_ready_o(dtlb_lower_ready),.translate_req_i(dtlb_lower),.translate_rsp_valid_o(dtlb_lower_rsp_valid),.translate_rsp_ready_i(dtlb_lower_rsp_ready),.translate_rsp_o(dtlb_lower_rsp),
    .data_valid_i(lower_valid&&lower_gate),.data_ready_o(service_lower_ready),.data_req_i(lower),.data_rsp_valid_o(service_lower_rsp_valid),.data_rsp_ready_i(service_lower_rsp_ready),.data_rsp_o(lower_rsp),
    .serial_issue_i(issue_t'('0)),.serial_ready_o(),.serial_result_o(),.serial_result_ready_i(1'b1),.retire_i(retired),.retire_token_i(retired_token),.retire_o(),.retire_token_o(),.csr_state_o(csr),
    .irq_pending_o(),.wake_o(),.sleep_o(),.irq_cause_o(),.redirect_valid_o(),.redirect_pc_o(),.invalidate_o(),.cache_invalidate_o(cache_invalidate),.reservation_clear_o(reservation_clear),
    .req_valid_o(bus_valid),.req_ready_i(bus_ready),.req_o(bus_req),.rsp_valid_i(bus_rsp_valid),.rsp_ready_o(bus_rsp_ready),.rsp_i(bus_rsp),.service_requests_o(),.translations_o(),.prefetch_drops_o());
  cpu11_serial_fabric_model fabric(
    .clk,.rst_n,.core_valid(bus_valid),.core_ready(bus_ready),.core_req(bus_req),.core_rsp_valid(bus_rsp_valid),.core_rsp_ready(bus_rsp_ready),.core_rsp(bus_rsp),
    .peer_valid,.peer_ready,.peer_req,.peer_rsp_valid,.peer_rsp_ready(1'b1),.peer_rsp,.core_reservation_clear(reservation_clear));
  task automatic require(input bit ok,input string id,input string detail="");checks++;if(!ok)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);endtask
  function automatic bit token_live(input logic[63:0] token);
    bit found;found=0;for(int i=0;i<E;i++)if(live[i].valid&&live[i].token==token)found=1;return found;
  endfunction
  function automatic bit token_done(input logic[63:0] token);
    bit found;found=0;for(int i=0;i<E;i++)if(live[i].valid&&live[i].token==token&&live[i].done)found=1;return found;
  endfunction
  task automatic tick;
    logic[63:0] token;int t;
    #1;
    if(rst_n)begin
      for(int lane=0;lane<W;lane++)if(allocated[lane].valid)begin
        t=int'(allocated[lane].token);require(t>0&&t<128&&!known[t],"CPU14_RECOVERY_ALLOCATION_OWNER");
        known[t]=1;program_uop[t]=allocated[lane].uop;role[t]=role_t'(int'((allocated[lane].uop.pc-PC)>>2));
        case(role[t])BASE,LATE:expected_value[t]=PA;VALUE:expected_value[t]=291;HEAD:expected_value[t]=7;DUMMY:expected_value[t]=13;LOAD_A,LOAD_B:expected_value[t]=fabric.model_word(PA);default:expected_value[t]=0;endcase
        if(ordinary_memory(allocated[lane].uop))begin
          require(allocated[lane].source_token[0]==(role[t]==STORE?late_token:64'd0),"CPU14_RECOVERY_RENAME_ADDRESS_OWNER");
          if(role[t]==STORE)require(allocated[lane].source_token[1]==0,"CPU14_RECOVERY_RENAME_STORE_OWNER");
        end
        if(role[t]==DUMMY)require(allocated[lane].source_token[0]==head_token,"CPU14_RECOVERY_RENAME_DEPENDENT_OWNER");
        last_allocated=allocated[lane].token;
      end
      for(int p=0;p<FU_COUNT;p++)begin
        if(results[p].valid&&result_ready[p])begin
          token=results[p].token;require(known[int'(token)]&&!ingressed[int'(token)],"CPU14_RECOVERY_FU_RESPONSE_OWNER");ingressed[int'(token)]=1;
        end
        if(issued[p].valid&&issue_ready[p])begin
          t=int'(issued[p].token);require(known[t]&&!was_issued[t]&&!ordinary_memory(issued[p].uop),"CPU14_RECOVERY_FU_ISSUE_OWNER");was_issued[t]=1;
          if(issued[p].uop.source_used[0])require(issued[p].operand[0]==7,"CPU14_RECOVERY_FU_OPERAND");
        end
      end
      // ROB dependency token zero denotes an already committed producer;
      // physical route generations independently retain that producer's ID.
      for(int i=0;i<E;i++)for(int source=0;source<3;source++)if(launches[i][source].valid)begin
        t=int'(launches[i][source].consumer_token);
        if(role[t]==STORE)require(launches[i][source].generation==(source==0?late_token:value_token),"CPU14_RECOVERY_ROUTE_STORE_GENERATION");
        else if(ordinary_memory(program_uop[t]))require(launches[i][source].generation==base_token,"CPU14_RECOVERY_ROUTE_LOAD_GENERATION");
        else if(role[t]==DUMMY)require(launches[i][source].generation==head_token,"CPU14_RECOVERY_ROUTE_DEPENDENT_GENERATION");
      end
      for(int p=0;p<A;p++)if(agu[p].valid)begin
        t=int'(agu[p].token);
        require(known[t]&&agu[p].source_token==(role[t]==STORE?late_token:64'd0)&&
          agu[p].address==(role[t]==MISS_C||role[t]==MERGE_C?PA+64:PA),"CPU14_RECOVERY_CAPTURED_ADDRESS_ORACLE");
      end
      for(int p=0;p<S;p++)if(store_data[p].valid)require(store_data[p].token==store_token&&
        store_data[p].source_token==0&&store_data[p].value==291,"CPU14_RECOVERY_CAPTURED_STORE_ORACLE");
      if(translation.valid)begin
        t=int'(translation.token);require(known[t]&&!translation.fault&&translation.pa==
          (role[t]==MISS_C||role[t]==MERGE_C?PA+64:PA),"CPU14_RECOVERY_TRANSLATED_OWNER_ORACLE");
      end
      if(memory_issue)begin t=int'(memory_token);require(known[t]&&!was_issued[t],"CPU14_RECOVERY_MEMORY_ISSUE_OWNER");was_issued[t]=1;end
      if(memory_result.valid&&memory_result_ready)begin
        t=int'(memory_result.token);require(known[t]&&!ingressed[t],"CPU14_RECOVERY_MEMORY_RESULT_OWNER");ingressed[t]=1;
        require(!memory_result.fault&&memory_result.value==expected_value[t]&&memory_result.mem_addr==(role[t]==MISS_C||role[t]==MERGE_C?PA+64:PA),"CPU14_RECOVERY_MEMORY_VALUE_ORACLE");
      end
      if(memory_result.valid&&memory_result_ready)begin
        t=int'(memory_result.token);
        require(memory_result.mem_mask==8'hff&&memory_result.mem_write==(role[t]==STORE),"CPU14_RECOVERY_MEMORY_METADATA_ORACLE");
        if(role[t]==STORE)require(memory_result.mem_wdata==291,"CPU14_RECOVERY_STORE_METADATA_ORACLE");
        else require(memory_result.mem_rdata==expected_value[t],"CPU14_RECOVERY_LOAD_METADATA_ORACLE");
      end
      for(int p=0;p<2;p++)if(durable[p].valid&&durable_accept[p])begin
        t=int'(durable[p].token);require(known[t]&&!killed[t]&&!completed[t],"CPU14_RECOVERY_DURABLE_OWNER");
        require(durable[p].value==expected_value[t],"CPU14_RECOVERY_DURABLE_VALUE");completed[t]=1;
      end
      if(event_record.valid&&event_record.store)begin
        require(event_record.token==store_token&&event_record.head&&event_record.pa==PA&&event_record.value==291,"CPU14_RECOVERY_STORE_AUTHORIZATION");authorized_writes++;
      end
      if(bus_valid&&bus_ready)begin
        physical_pending++;physical_accepts++;
        if(bus_req.kind==MEM_WRITE)begin
          require(authorized_writes==1&&physical_writes==0&&bus_req.addr==PA&&bus_req.wdata==291&&bus_req.wstrb==8'hff,"CPU14_RECOVERY_PHYSICAL_STORE_ORACLE");physical_writes++;
        end
      end
      if(bus_rsp_valid&&bus_rsp_ready)begin physical_pending--;physical_returns++;end
      if(lower_valid&&lower_ready)lower_pending++;
      if(lower_rsp_valid&&lower_rsp_ready)lower_pending--;
      if(tx_valid&&tx_ready)translation_pending++;
      if(tx_rsp_valid&&tx_rsp_ready)translation_pending--;
      if(peer_valid&&peer_ready)peer_pending++;
      if(peer_rsp_valid)peer_pending--;
      require(physical_pending>=0&&lower_pending>=0&&translation_pending>=0&&peer_pending>=0,"CPU14_RECOVERY_TRANSPORT_LEDGER");
      for(int lane=0;lane<W;lane++)if(retired[lane].valid)begin
        t=int'(retired_token[lane]);require(known[t]&&!killed[t]&&!was_retired[t]&&completed[t],"CPU14_RECOVERY_RETIRE_OWNER");
        require(!retired[lane].trap&&retired[lane].pc==program_uop[t].pc,"CPU14_RECOVERY_RETIRE_METADATA");
        if(retired[lane].rd_write)begin require(retired[lane].rd_data==expected_value[t],"CPU14_RECOVERY_RETIRE_VALUE");committed_x[int'(retired[lane].rd)]=expected_value[t];end
        was_retired[t]=1;retire_count++;
      end
      if(redirect)for(int i=1;i<128;i++)if(known[i]&&!was_retired[i]&&(64'(i)>redirect_token||(redirect_inclusive&&64'(i)==redirect_token)))killed[i]=1;
    end
    @(posedge clk);#1;cycles++;
    // Capture the accepted issue payload at the next falling edge via the
    // pre-edge snapshots below. Tasks never manufacture a backend owner.
    @(negedge clk);
    for(int a=0;a<32;a++)require(x[a]==committed_x[a],"CPU14_RECOVERY_ARCH_ORACLE");
  endtask
  issue_t accepted_issue[FU_COUNT];logic[FU_COUNT-1:0] accepted_result;
  always @(posedge clk)begin
    for(int p=0;p<FU_COUNT;p++)begin
      accepted_issue[p]=issued[p];accepted_issue[p].valid=issued[p].valid&&issue_ready[p]&&rst_n;
      accepted_result[p]=results[p].valid&&result_ready[p]&&rst_n;
    end
  end
  always @(negedge clk)if(rst_n)begin
    for(int p=0;p<FU_COUNT;p++)begin
      if(accepted_result[p])jobs[p]='0;
      if(accepted_issue[p].valid)begin
        jobs[p]='0;jobs[p].valid=1;jobs[p].token=accepted_issue[p].token;
        jobs[p].value=expected_value[int'(accepted_issue[p].token)];
        jobs[p].next_pc=accepted_issue[p].uop.pc+(accepted_issue[p].uop.kind==OP_CONTROL?64'd64:64'd4);
      end
    end
  end
  task automatic idle(input int n);repeat(n)tick();endtask
  task automatic send(input role_t which,input int rd,input int source0,input int source1,output logic[63:0] token);
    uop_t u;int n;bit accepted_dispatch;
    u='0;u.pc=PC+64'(which)*4;u.predicted_pc=u.pc+4;u.length=4;u.privilege=PRIV_M;
    u.kind=which==BRANCH?OP_CONTROL:(which==STORE||which==LOAD_A||which==LOAD_B||which==MISS_C||which==MERGE_C?OP_SERIAL:OP_ALU);
    u.destination_valid=rd>=0;u.destination=5'(rd);u.source_used[0]=source0>=0;u.source_reg[0]=5'(source0);u.source_used[1]=source1>=0;u.source_reg[1]=5'(source1);
    u.insn=which==STORE?32'h3023:(u.kind==OP_SERIAL?32'h3003:32'h13);
    if(which==MISS_C||which==MERGE_C)u.insn|=32'd64<<20;
    u.raw=u.insn;dispatch[0]=u;dispatch_valid=1;n=0;accepted_dispatch=0;
    while(!accepted_dispatch)begin #1;accepted_dispatch=dispatch_ready[0];tick();n++;require(n<200,"CPU14_RECOVERY_DISPATCH_TIMEOUT");end
    dispatch_valid=0;token=last_allocated;
  endtask
  task automatic initialize(input int profile,ports,latency);
    @(negedge clk);rst_n=0;dispatch_valid=0;commit_ready=0;writeback_enable=1;release_address=0;release_branch=0;
    mode=profile<2?2'(profile):2'd2;steering=profile==3;port_limit=2'(ports);remote_latency=8'(latency);
    translation_response_gate=1;cache_gate=1;cache_response_gate=1;lower_gate=1;lower_response_gate=1;peer_valid=0;peer_req='0;
    physical_pending=0;lower_pending=0;translation_pending=0;peer_pending=0;physical_writes=0;authorized_writes=0;physical_accepts=0;physical_returns=0;retire_count=0;last_allocated=0;next_serial=0;
    for(int p=0;p<FU_COUNT;p++)jobs[p]='0;
    for(int p=0;p<W;p++)dispatch[p]='0;
    for(int i=0;i<128;i++)begin known[i]=0;was_issued[i]=0;ingressed[i]=0;completed[i]=0;was_retired[i]=0;killed[i]=0;role[i]=BASE;program_uop[i]='0;expected_value[i]=0;end
    for(int a=0;a<32;a++)committed_x[a]=0;
    idle(3);rst_n=1;tick();fabric.max_delay=3;fabric.seed=seed;
  endtask
  task automatic matrix_cell(input int profile,ports,delay,branch_older,done_mask,pressure,probe);
    int n,before_checks;logic[63:0] temp,old_merges,old_misses,expected_cutoff,observed_cutoff;bit found_branch;
    before_checks=checks;initialize(profile,ports,delay==0?2:5);commit_ready=1;
    send(BASE,1,-1,-1,base_token);send(VALUE,2,-1,-1,value_token);n=0;
    while(!empty)begin tick();n++;require(n<300,"CPU14_RECOVERY_PRIME_DRAIN");end
    commit_ready=0;send(HEAD,3,-1,-1,head_token);send(LATE,4,-1,-1,late_token);send(STORE,-1,4,2,store_token);
    if(branch_older!=0)send(BRANCH,-1,-1,-1,branch_token);
    lower_gate=0;cache_response_gate=0;
    send(LOAD_A,10,1,-1,a_token);n=0;
    // Establish a deterministic first waiter through accepted handshakes;
    // cluster placement may otherwise deliver the younger operand first.
    while(!was_issued[int'(a_token)])begin tick();n++;require(n<600,"CPU14_RECOVERY_FIRST_WAITER_ACCEPT");end
    send(LOAD_B,11,1,-1,b_token);
    n=0;while(merges<1)begin tick();n++;require(n<600,"CPU14_RECOVERY_TWO_LOAD_MERGE");end
    require(was_issued[int'(a_token)]&&was_issued[int'(b_token)]&&!was_issued[int'(store_token)],"CPU14_RECOVERY_PRECISE_LOAD_OWNERS");
    lower_gate=1;n=0;while(!cache_rsp_valid||data_rsp.token!=a_token)begin tick();n++;require(n<600,"CPU14_RECOVERY_LOAD_RETURN_SETUP",$sformatf("valid=%b token=%0d expected=%0d mshr=%0d",cache_rsp_valid,data_rsp.token,a_token,mshr));end
    if(done_mask!=0)begin
      cache_response_gate=1;tick();cache_response_gate=0;n=0;
      while(!token_done(a_token))begin tick();n++;require(n<200,"CPU14_RECOVERY_COMPLETED_LOAD_SETUP");end
      n=0;while(!cache_rsp_valid||data_rsp.token!=b_token)begin tick();n++;require(n<200,"CPU14_RECOVERY_SECOND_RETURN_SETUP");end
    end
    lower_response_gate=0;send(MISS_C,12,1,-1,c_token);n=0;
    while(!was_issued[int'(c_token)])begin tick();n++;require(n<600,"CPU14_RECOVERY_OUTSTANDING_MISS_SETUP");end
    cache_gate=0;send(MERGE_C,13,1,-1,merge_token);
    if(branch_older==0)send(BRANCH,-1,-1,-1,branch_token);
    n=0;while(!data_valid||data.token!=merge_token)begin tick();n++;require(n<600,"CPU14_RECOVERY_NEW_MERGE_OFFER");end
    translation_response_gate=0;release_address=1;n=0;
    while(!dtlb_rsp_valid||tx_rsp.token!=store_token)begin tick();n++;require(n<600,"CPU14_RECOVERY_STORE_TRANSLATION_SETUP");end
    require(token_done(head_token)&&token_done(late_token)&&!token_done(store_token),"CPU14_RECOVERY_HEAD_AND_STORE_SETUP");
    writeback_enable=0;release_branch=1;n=0;found_branch=0;
    while(!found_branch)begin
      for(int p=0;p<2;p++)if(durable[p].valid&&durable[p].token==branch_token)found_branch=1;
      if(!found_branch)begin tick();n++;require(n<200,"CPU14_RECOVERY_BRANCH_OFFER_SETUP");end
    end
    if(pressure!=0)begin
      for(int i=0;i<5;i++)send(DUMMY,15+i,3,-1,temp);
      idle(18);require(backend_debug.occupancy>=13&&completion_debug.occupancy>=2,"CPU14_RECOVERY_QUEUE_PRESSURE");
    end
    if(probe!=0)begin
      peer_req='0;peer_req.kind=MEM_WRITE;peer_req.addr=PA+72;peer_req.wdata=64'h55aa;peer_req.wstrb=8'hff;peer_req.size=3;peer_req.id=16'hf001;peer_valid=1;n=0;
      #1;while(!peer_ready)begin tick();n++;require(n<600,"CPU14_RECOVERY_PEER_READY");end
      tick();peer_valid=0;n=0;while(!snoop)begin tick();n++;require(n<600,"CPU14_RECOVERY_PEER_PROBE");end
    end
    old_merges=merges;old_misses=misses;expected_cutoff=branch_older!=0?branch_token:a_token;
    translation_response_gate=1;cache_response_gate=1;cache_gate=1;writeback_enable=1;commit_ready=1;#1;
    require(tx_rsp_valid&&tx_rsp.token==store_token&&data_rsp_valid&&data_rsp.token==(done_mask!=0?b_token:a_token)&&data_valid&&data_ready&&data.token==merge_token,"CPU14_RECOVERY_SIMULTANEOUS_MEMORY");
    require(replay&&replay_token==a_token&&redirect&&redirect_inclusive==(branch_older==0),"CPU14_RECOVERY_SIMULTANEOUS_CONTROL");
    observed_cutoff=redirect_token;if(mutate_priority)observed_cutoff++;
    require(observed_cutoff==expected_cutoff&&redirect_pc==(branch_older!=0?program_uop[int'(branch_token)].pc+64:program_uop[int'(a_token)].pc),"CPU14_RECOVERY_PRIORITY_ORACLE");
    require(!retired[0].valid&&commit_ready&&token_done(head_token)&&physical_writes==0,"CPU14_RECOVERY_COMMIT_SUPPRESSION");
    found_branch=0;for(int p=0;p<2;p++)if(durable[p].valid&&durable[p].token==branch_token)begin found_branch=1;require(durable_accept[p]==(branch_older!=0),"CPU14_RECOVERY_BRANCH_DURABILITY");end
    require(found_branch&&(probe==0||snoop)&&token_done(a_token)==(done_mask!=0),"CPU14_RECOVERY_EDGE_POPULATION");
    $display("CPU14_RECOVERY_EDGE cycle=%0d store=%0d return=%0d merge=%0d branch=%0d head=%0d cutoff=%0d inclusive=%0d commit_ready=%0d probe=%0d",cycles,store_token,data_rsp.token,merge_token,branch_token,head_token,redirect_token,redirect_inclusive,commit_ready,probe);
    tick();
    require(merges-old_merges==64'(probe==0)&&misses-old_misses==64'(probe!=0),"CPU14_RECOVERY_MERGE_GENERATION_ORACLE");
    require(token_live(head_token)&&token_live(store_token)&&!token_live(a_token)&&!token_live(b_token)&&!token_live(c_token)&&!token_live(merge_token),"CPU14_RECOVERY_SURVIVOR_ORACLE");
    lower_response_gate=1;release_address=1;release_branch=1;n=0;
    while(!empty||mshr!=0||physical_pending!=0||lower_pending!=0||translation_pending!=0||peer_pending!=0||dtlb_walk||dtlb_responses!=0||completion_debug.occupancy!=0||fabric_debug.pending_routes!=0)begin tick();n++;require(n<1600,"CPU14_RECOVERY_FINAL_DRAIN");end
    require(physical_writes==1&&authorized_writes==1&&fabric.model_word(PA)==291,"CPU14_RECOVERY_STORE_DRAIN_ORACLE");
    require(physical_accepts==3&&physical_returns==3&&dtlb_accepted==5&&dtlb_misses==3&&dtlb_faults==0,"CPU14_RECOVERY_COMPLETE_TRANSACTION_INVENTORY");
    for(int p=0;p<FU_COUNT;p++)require(!jobs[p].valid,"CPU14_RECOVERY_EXECUTION_DRAIN");
    for(int t=1;t<128;t++)if(known[t]&&was_issued[t]&&!ordinary_memory(program_uop[t]))require(ingressed[t],"CPU14_RECOVERY_EXECUTION_OWNER_LEDGER");
    require(x[1]==PA&&x[2]==291&&x[3]==7&&x[4]==PA,"CPU14_RECOVERY_SURVIVING_ARCH");
    for(int r=10;r<20;r++)begin
      observed_cutoff=x[r];if(mutate_arch&&r==10)observed_cutoff^=1;
      require(observed_cutoff==0,"CPU14_RECOVERY_ARCH_ORACLE");
    end
    require(retire_count==5+branch_older&&backend_debug.free_integer==16&&backend_debug.free_fp==16&&pending_routes==0,"CPU14_RECOVERY_REGISTER_LIFETIME");
    $display("CPU14_RECOVERY_CELL profile=%0d ports=%0d delay=%0d branch_older=%0d completed=%0d pressure=%0d probe=%0d checks=%0d",profile,ports,delay,branch_older,done_mask,pressure,probe,checks-before_checks);cells++;
  endtask
  initial begin
    int focus;checks=0;cycles=0;cells=0;focus=0;void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("FOCUS=%d",focus));
    mutate_priority=$test$plusargs("MUTATE_PRIORITY");mutate_arch=$test$plusargs("MUTATE_ARCH");
    for(int profile=0;profile<4;profile++)for(int ports=1;ports<=2;ports++)for(int delay=0;delay<2;delay++)
      for(int older=0;older<2;older++)for(int done_mask=0;done_mask<2;done_mask++)for(int pressure=0;pressure<2;pressure++)for(int probe=0;probe<2;probe++)begin
        matrix_cell(profile,ports,delay,older,done_mask,pressure,probe);
        if(focus!=0)begin $display("CPU14_RECOVERY_DEBUG_ONLY");$finish;end
      end
    require(cells==256,"CPU14_RECOVERY_INVENTORY");
    $display("CPU14_RECOVERY_COMPOSITION_PASS seed=%0d cells=%0d checks=%0d cycles=%0d",seed,cells,checks,cycles);$finish;
  end
  initial begin #20000000;$fatal(1,"CPU14_RECOVERY_WATCHDOG");end
endmodule
