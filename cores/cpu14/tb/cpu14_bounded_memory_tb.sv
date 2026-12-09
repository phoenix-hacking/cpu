`timescale 1ns/1ps
// Actual operand routes -> CPU14 compact LSQ -> CPU11 clean cache/service ->
// coherent MSI fabric. Recipes own expected addresses/bytes and producer IDs;
// no DUT return is used to construct the expected value. Warm reset touches
// only the CPU domain; the coherent fabric and reset transport ledger survive.
module cpu14_bounded_memory_tb #(parameter int SEARCH_PORTS=2,DTLB_PORTS=1,DATA_PORTS=1);
  /* verilator lint_off BLKSEQ */ // Ordered verification ledgers, not clocked RTL.
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  import cpu14_memory_pkg::*;import cpu14_scalable_pkg::*;
  localparam int E=8,R=32,L=4,A=2,S=1,X=2;
  localparam logic[63:0] VA=64'h40000000,PA=64'h80010000,PT=64'h80002000;
  logic clk,cold_n=0,local_n;initial clk=0;always #5 clk=~clk;
  live_t raw_live[E],live[E];
  scalable_owner_t owners[2][R];scalable_consumer_t consumers[E];scalable_write_t writes[2];
  logic[2:0] source_ready[E];logic[2:0][63:0] source_value[E];
  logic[63:0] snapshot[2][R];route_event_t launches[E][3],arrivals[E][3],cancels[E][3];
  fabric_wait_event_t waits[E][3];fabric_write_event_t write_events[2];fabric_debug_t delivery_debug;
  logic[63:0] fabric_checks;logic[15:0] fabric_pending;logic[1:0] replica_reads;
  logic[7:0] remote_latency;
  logic tx_valid,tx_ready,tx_service_ready,tx_rsp_valid,tx_rsp_ready,service_tx_rsp_valid,service_tx_rsp_ready;
  translate_req_t tx;translate_rsp_t tx_rsp;
  logic dtlb_lower_valid,dtlb_lower_ready,dtlb_lower_rsp_valid,dtlb_lower_rsp_ready,dtlb_service_rsp_valid,dtlb_service_rsp_ready;
  translate_req_t dtlb_lower;translate_rsp_t dtlb_lower_rsp;
  logic search_active;logic[L-1:0] search_mask;logic[15:0] search_cursor;
  logic[63:0] search_cycles,search_candidates,search_limited;
  logic dtlb_lookup,dtlb_fill,dtlb_denied,dtlb_walk;logic[1:0] dtlb_responses;
  logic[63:0] dtlb_accepted,dtlb_hits,dtlb_misses,dtlb_fills,dtlb_faults,dtlb_port_stalls,dtlb_walk_stalls,dtlb_under_walk,dtlb_flushes;
  logic[3:0] demand_bank,refill_bank,denied_bank;
  logic[63:0] bank_conflicts,bank_reads,bank_writes;
  logic service_lower_rsp_valid,service_lower_rsp_ready;
  bit dtlb_response_gate,lower_response_gate;

  logic data_valid,data_ready,cache_ready,cache_rsp_valid,cache_rsp_ready,data_rsp_valid,data_rsp_ready;
  data_req_t data;data_rsp_t data_rsp;
  logic lower_valid,lower_ready,service_lower_ready,lower_rsp_valid,lower_rsp_ready;
  data_req_t lower;data_rsp_t lower_rsp;
  logic result_ready,issue,replay,snoop;logic[63:0] issue_token,replay_token,replay_pc,snoop_addr;
  result_t result;memory_event_t event_record,completion,replay_record,translation;
  memory_debug_t memory_debug;capacity_debug_t capacity;
  stage_event_t agu[A],store_data[S],xenqueue,xaccept,caccept;
  logic[63:0] hits,misses,merges,cache_stale;logic[15:0] mshr,max_mshr;
  logic serial_ready,serial_busy,cache_invalidate,reservation_clear;
  issue_t serial_issue;result_t serial_result;uop_t serial_decoded;logic[31:0] serial_raw;
  csr_state_t csr;retire_t serial_retire[2];logic[63:0] serial_retire_token[2];
  logic core_valid,core_ready,core_rsp_valid,core_rsp_ready;
  mem_req_t core_req;mem_rsp_t core_rsp;
  logic bus_valid,bus_ready,bus_rsp_valid,bus_rsp_ready,fabric_rsp_valid,fabric_rsp_ready;
  mem_req_t bus_req;mem_rsp_t bus_rsp,fabric_rsp;
  logic peer_valid,peer_ready,peer_rsp_valid;mem_req_t peer_req;mem_rsp_t peer_rsp;
  logic response_hold,inject_stale;mem_rsp_t stale_response;
  logic quiesce,warm,external_idle,stop,quiet,reset_done,transport_busy,tag_exhausted;
  logic[7:0] occupied;logic[63:0] accepted,completed,stale,warm_resets;logic[16:0] tags;
  bit translation_gate,cache_gate,lower_gate,cache_response_gate,head_enable,retire_enable,operands_gate,translation_response_gate;
  int tx_pending,data_pending,lower_pending,peer_pending;
  bit data_owners[longint unsigned];
  int walk_reads;
  int checks,cycles,cells,split_cells,resource_cells,protection_cells,reset_cells,recovery_cells,replay_count,route_count;
  int agu_checks,store_checks,result_checks,physical_writes,stale_injections;
  int focus_resource=-1;
  int unsigned seed=1;bit mutate_memory,mutate_permission;bit mutation_fired;
  longint unsigned next_token;
  typedef struct packed {
    bit present,alive,store,done,addressed,data_captured,translated,issued,fault,fp;
    logic[63:0] token,va,pa,value,expected_word,cause;
    logic[2:0] size;
    logic[7:0] expected_forward;
  } recipe_t;
  recipe_t recipes[longint unsigned];
  always_comb begin
    logic[63:0] oldest;
    oldest='1;
    for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token<oldest)oldest=raw_live[i].token;
    for(int i=0;i<E;i++)begin
      live[i]=raw_live[i];live[i].source_ready=operands_gate?source_ready[i]:3'b000;live[i].operand=source_value[i];
      live[i].head=head_enable&&raw_live[i].valid&&raw_live[i].token==oldest;
    end
    occupied='0;
    for(int i=0;i<E;i++)occupied[0]|=raw_live[i].valid;
    occupied[1]=delivery_debug.pending_routes!=0;
    occupied[2]=tx_valid||tx_pending!=0||tx_rsp_valid;
    occupied[3]=data_valid||data_pending!=0||cache_rsp_valid;
    occupied[4]=lower_valid||lower_pending!=0||lower_rsp_valid||mshr!=0;
    occupied[5]=result.valid;occupied[6]=serial_busy||serial_issue.valid||serial_result.valid;
    occupied[7]=fabric_pending!=0;
  end
  assign external_idle=peer_pending==0&&!peer_valid;
  assign dtlb_lower_rsp_valid=dtlb_service_rsp_valid&&dtlb_response_gate;
  assign dtlb_service_rsp_ready=dtlb_lower_rsp_ready&&dtlb_response_gate;
  assign lower_rsp_valid=service_lower_rsp_valid&&lower_response_gate;
  assign service_lower_rsp_ready=lower_rsp_ready&&lower_response_gate;
  assign tx_ready=translation_gate&&tx_service_ready;
  assign tx_rsp_valid=service_tx_rsp_valid&&translation_response_gate;
  assign service_tx_rsp_ready=tx_rsp_ready&&translation_response_gate;
  assign data_ready=cache_gate&&cache_ready;
  assign data_rsp_valid=cache_rsp_valid&&cache_response_gate;
  assign cache_rsp_ready=data_rsp_ready&&cache_response_gate;
  assign lower_ready=service_lower_ready&&lower_gate;
  assign bus_rsp_valid=inject_stale?1'b1:fabric_rsp_valid&&!response_hold;
  assign bus_rsp=inject_stale?stale_response:fabric_rsp;
  assign fabric_rsp_ready=bus_rsp_ready&&!inject_stale&&!response_hold;
  // A public coherent serialization event drives the CPU's snoop input.
  assign snoop=fabric.ev.valid&&fabric.ev.master==1&&fabric.ev.request.kind==MEM_WRITE&&!fabric.ev.response.error;
  assign snoop_addr=fabric.ev.request.addr;
  cpu14_delivery_fabric #(.ENTRIES(E),.REGS(R),.BANKS(4)) delivery(
    .clk_i(clk),.rst_ni(local_n),.mode_i(2'd2),.read_port_limit_i(2'd1),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(remote_latency),.owner_i(owners),.consumer_i(consumers),.write_i(writes),
    .flush_i(1'b0),.recover_i(replay),.recover_inclusive_i(1'b1),.recover_token_i(replay_token),
    .source_ready_o(source_ready),.source_value_o(source_value),.snapshot_o(snapshot),.launch_event_o(launches),
    .arrival_event_o(arrivals),.cancel_event_o(cancels),.wait_event_o(waits),.write_event_o(write_events),.debug_o(delivery_debug));
  cpu14_fabric_monitor #(.ENTRIES(E),.REGS(R),.BANKS(4)) route_oracle(
    .clk_i(clk),.rst_ni(local_n),.mode_i(2'd2),.read_port_limit_i(2'd1),.remote_port_limit_i(2'd1),
    .local_latency_i(8'd1),.remote_latency_i(remote_latency),.flush_i(1'b0),.recover_i(replay),.recover_inclusive_i(1'b1),
    .recover_token_i(replay_token),.live_i(live),.launch_i(launches),.arrival_i(arrivals),.cancel_i(cancels),.wait_i(waits),
    .write_i(write_events),.debug_i(delivery_debug),.checks_o(fabric_checks),.pending_o(fabric_pending),.replica_reads_o(replica_reads));
  cpu14_memory_pipeline_bounded #(.ROB_ENTRIES(E),.LSQ_ENTRIES(L),.AGU_PORTS(A),.STORE_DATA_PORTS(S),.XLATE_DEPTH(X),.SEARCH_PORTS(SEARCH_PORTS)) pipeline(
    .clk_i(clk),.rst_ni(local_n),.policy_i(MEM_BLIND),.live_i(live),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .translate_valid_o(tx_valid),.translate_ready_i(tx_ready),.translate_req_o(tx),.translate_rsp_valid_i(tx_rsp_valid),.translate_rsp_ready_o(tx_rsp_ready),.translate_rsp_i(tx_rsp),
    .data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data),.data_rsp_valid_i(data_rsp_valid),.data_rsp_ready_o(data_rsp_ready),.data_rsp_i(data_rsp),
    .result_o(result),.result_ready_i(result_ready),.issue_o(issue),.issue_token_o(issue_token),.replay_valid_o(replay),.replay_token_o(replay_token),.replay_pc_o(replay_pc),
    .event_o(event_record),.completion_o(completion),.replay_o(replay_record),.translation_o(translation),.debug_o(memory_debug),
    .agu_event_o(agu),.store_data_event_o(store_data),.translation_enqueue_o(xenqueue),.translation_accept_o(xaccept),.cache_accept_o(caccept),.capacity_o(capacity),
    .search_active_o(search_active),.search_mask_o(search_mask),.search_cursor_o(search_cursor),.search_cycles_o(search_cycles),.search_candidates_o(search_candidates),.search_limited_cycles_o(search_limited));
  cpu14_banked_dcache #(.ENTRIES(E),.LINES(4),.MSHRS(2),.DATA_BANKS(4),.DATA_PORTS(DATA_PORTS)) cache(
    .clk_i(clk),.rst_ni(local_n),.live_i(live),.invalidate_i(cache_invalidate),.snoop_valid_i(snoop),.snoop_addr_i(snoop_addr),
    .req_valid_i(data_valid&&cache_gate),.req_ready_o(cache_ready),.req_i(data),.rsp_valid_o(cache_rsp_valid),.rsp_ready_i(cache_rsp_ready),.rsp_o(data_rsp),
    .mem_valid_o(lower_valid),.mem_ready_i(lower_ready),.mem_req_o(lower),.mem_rsp_valid_i(lower_rsp_valid),.mem_rsp_ready_o(lower_rsp_ready),.mem_rsp_i(lower_rsp),
    .hits_o(hits),.misses_o(misses),.merges_o(merges),.stale_o(cache_stale),.occupancy_o(mshr),.max_occupancy_o(max_mshr),
    .demand_bank_o(demand_bank),.refill_bank_o(refill_bank),.denied_bank_o(denied_bank),
    .bank_conflicts_o(bank_conflicts),.bank_reads_o(bank_reads),.bank_writes_o(bank_writes));
  cpu14_dtlb #(.ENTRIES(8),.PORTS(DTLB_PORTS)) dtlb(
    .clk_i(clk),.rst_ni(local_n),.csr_i(csr),.invalidate_i(cache_invalidate),
    .req_valid_i(tx_valid&&translation_gate),.req_ready_o(tx_service_ready),.req_i(tx),
    .rsp_valid_o(service_tx_rsp_valid),.rsp_ready_i(service_tx_rsp_ready),.rsp_o(tx_rsp),
    .lower_valid_o(dtlb_lower_valid),.lower_ready_i(dtlb_lower_ready),.lower_req_o(dtlb_lower),
    .lower_rsp_valid_i(dtlb_lower_rsp_valid),.lower_rsp_ready_o(dtlb_lower_rsp_ready),.lower_rsp_i(dtlb_lower_rsp),
    .lookup_o(dtlb_lookup),.fill_o(dtlb_fill),.port_denied_o(dtlb_denied),.walk_busy_o(dtlb_walk),.response_occupancy_o(dtlb_responses),
    .accepted_o(dtlb_accepted),.hits_o(dtlb_hits),.misses_o(dtlb_misses),.fills_o(dtlb_fills),.faults_o(dtlb_faults),
    .port_stalls_o(dtlb_port_stalls),.walk_stalls_o(dtlb_walk_stalls),.hits_under_walk_o(dtlb_under_walk),.context_flushes_o(dtlb_flushes));
  cpu08_decode serial_decoder(.raw_i(serial_raw),.pc_i(64'h80000000),.csr_i(csr),.uop_o(serial_decoded));
  cpu11_service #(.WIDTH(2)) service(
    .clk_i(clk),.rst_ni(local_n),.irq_i(12'b0),.time_i(64'(cycles)),
    .fetch_valid_i(1'b0),.fetch_ready_o(),.fetch_req_i(fetch_req_t'('0)),.fetch_rsp_valid_o(),.fetch_rsp_ready_i(1'b1),.fetch_rsp_o(),
    .translate_valid_i(dtlb_lower_valid),.translate_ready_o(dtlb_lower_ready),.translate_req_i(dtlb_lower),.translate_rsp_valid_o(dtlb_service_rsp_valid),.translate_rsp_ready_i(dtlb_service_rsp_ready),.translate_rsp_o(dtlb_lower_rsp),
    .data_valid_i(lower_valid&&lower_gate),.data_ready_o(service_lower_ready),.data_req_i(lower),.data_rsp_valid_o(service_lower_rsp_valid),.data_rsp_ready_i(service_lower_rsp_ready),.data_rsp_o(lower_rsp),
    .serial_issue_i(serial_issue),.serial_ready_o(serial_ready),.serial_result_o(serial_result),.serial_result_ready_i(1'b1),
    .retire_i(serial_retire),.retire_token_i(serial_retire_token),.retire_o(),.retire_token_o(),.csr_state_o(csr),
    .irq_pending_o(),.wake_o(),.sleep_o(),.irq_cause_o(),.redirect_valid_o(),.redirect_pc_o(),.invalidate_o(),.cache_invalidate_o(cache_invalidate),.reservation_clear_o(reservation_clear),
    .req_valid_o(core_valid),.req_ready_i(core_ready),.req_o(core_req),.rsp_valid_i(core_rsp_valid),.rsp_ready_o(core_rsp_ready),.rsp_i(core_rsp),
    .service_requests_o(),.translations_o(),.prefetch_drops_o());
  cpu14_reset_guard guard(
    .clk_i(clk),.cold_rst_ni(cold_n),.quiesce_i(quiesce),.warm_reset_i(warm),.occupied_i(occupied),.external_coherent_idle_i(external_idle),.recycle_request_o(),.recycle_ack_i(1'b0),
    .admission_stop_o(stop),.local_rst_no(local_n),.quiescent_o(quiet),.reset_done_o(reset_done),
    .core_req_valid_i(core_valid),.core_req_ready_o(core_ready),.core_req_i(core_req),.core_rsp_valid_o(core_rsp_valid),.core_rsp_ready_i(core_rsp_ready),.core_rsp_o(core_rsp),
    .req_valid_o(bus_valid),.req_ready_i(bus_ready),.req_o(bus_req),.rsp_valid_i(bus_rsp_valid),.rsp_ready_o(bus_rsp_ready),.rsp_i(bus_rsp),
    .outstanding_o(transport_busy),.tag_exhausted_o(tag_exhausted),.accepted_o(accepted),.completed_o(completed),.stale_o(stale),.warm_resets_o(warm_resets),.recycles_o(),.allocated_tags_o(tags));
  cpu11_serial_fabric_model fabric(
    .clk,.rst_n(cold_n),.core_valid(bus_valid),.core_ready(bus_ready),.core_req(bus_req),.core_rsp_valid(fabric_rsp_valid),.core_rsp_ready(fabric_rsp_ready),.core_rsp(fabric_rsp),
    .peer_valid,.peer_ready,.peer_req,.peer_rsp_valid,.peer_rsp_ready(1'b1),.peer_rsp,.core_reservation_clear(reservation_clear));

  task automatic require(input bit ok,input string id,input string detail="");checks++;if(!ok)$fatal(1,"%s cycle=%0d %s",id,cycles,detail);endtask
  function automatic logic[63:0] source_expected(input int slot,input int source);
    return source==0?recipes[raw_live[slot].token].va:recipes[raw_live[slot].token].value;
  endfunction
  function automatic logic[63:0] mapped(input logic[63:0] va_value);
    return csr.satp[63:60]==8?PA+(va_value-VA):va_value;
  endfunction
  task automatic expected_load(input logic[63:0] token,output logic[63:0] word,output logic[7:0] fm);
    recipe_t l,s;logic[63:0] by,provider;
    l=recipes[token];word=fabric.model_word(l.pa);fm=0;
    for(int b=0;b<8;b++)begin
      by=(l.pa&~64'd7)+64'(b);provider=0;
      foreach(recipes[t])begin
        s=recipes[t];
        if(s.alive&&s.store&&s.translated&&s.data_captured&&!s.fault&&t<token&&t>provider&&by>=s.pa&&by<s.pa+(64'd1<<s.size))begin
          provider=t;word[b*8+:8]=8'(s.value>>(8*int'(by-s.pa)));fm[b]=1;
        end
      end
    end
  endtask
  task automatic monitor_before_edge;
    logic[63:0] t,expected_word,observed,cutoff;logic[7:0] forward;
    if(!local_n)return;
    require($countones(search_mask)<=SEARCH_PORTS,"CPU14_BMEM_SEARCH_QUOTA");
    for(int p=0;p<A;p++)if(agu[p].valid)begin
      t=agu[p].token;require(recipes.exists(t)&&recipes[t].alive&&!recipes[t].addressed,"CPU14_QMEM_AGU_OWNER");
      require(agu[p].address==recipes[t].va&&agu[p].source_token==t*2,"CPU14_QMEM_AGU_VALUE");recipes[t].addressed=1;agu_checks++;
    end
    for(int p=0;p<S;p++)if(store_data[p].valid)begin
      t=store_data[p].token;require(recipes.exists(t)&&recipes[t].alive&&recipes[t].store&&!recipes[t].data_captured,"CPU14_QMEM_STORE_OWNER");
      require(store_data[p].value==recipes[t].value&&store_data[p].source_token==t*2+1,"CPU14_QMEM_STORE_VALUE");recipes[t].data_captured=1;store_checks++;
    end
    if(translation.valid)begin
      t=translation.token;require(recipes.exists(t)&&recipes[t].alive,"CPU14_QMEM_TRANSLATION_OWNER");
      if(recipes[t].fault)require(translation.fault&&(translation.cause^(mutate_permission?64'd1:64'd0))==recipes[t].cause&&translation.tval==recipes[t].va,"CPU14_BMEM_TRANSLATION_FAULT_ORACLE");
      else require(translation.pa==recipes[t].pa&&!translation.fault,"CPU14_QMEM_TRANSLATION_VALUE",$sformatf("token=%0d va=%h pa=%h expected=%h fault=%b",t,recipes[t].va,translation.pa,recipes[t].pa,translation.fault));recipes[t].translated=1;
    end
    if(event_record.valid)begin
      t=event_record.token;require(recipes.exists(t)&&recipes[t].alive&&!recipes[t].issued,"CPU14_QMEM_ISSUE_OWNER");recipes[t].issued=1;
      if(!recipes[t].store)begin
        expected_load(t,expected_word,forward);recipes[t].expected_word=expected_word;recipes[t].expected_forward=forward;
        require(event_record.forward_mask==forward,"CPU14_QMEM_FORWARD_MASK");
      end else require(event_record.head&&head_enable,"CPU14_QMEM_STORE_HEAD");
    end
    if(result.valid&&result_ready&&(!replay||result.token<replay_token))begin
      t=result.token;require(recipes.exists(t)&&recipes[t].alive&&!recipes[t].done,"CPU14_QMEM_RESULT_OWNER");
      if(recipes[t].fault)require(result.fault&&result.cause==recipes[t].cause&&result.tval==recipes[t].va&&!result.mem_valid,"CPU14_BMEM_RESULT_FAULT_ORACLE");
      else require(!result.fault&&result.mem_valid&&result.mem_addr==recipes[t].pa&&result.mem_write==recipes[t].store,"CPU14_QMEM_RESULT_METADATA");
      if(!recipes[t].store&&!recipes[t].fault)begin
        observed=result.value;
        if(mutate_memory&&!mutation_fired)begin observed^=1;mutation_fired=1;end
        require(observed==recipes[t].expected_word,"CPU14_QMEM_LOAD_VALUE",$sformatf("token=%0d got=%h expected=%h",t,observed,recipes[t].expected_word));
      end
      recipes[t].done=1;result_checks++;
    end
    if(replay)begin
      cutoff='1;
      if(snoop)foreach(recipes[t])if(recipes[t].alive&&!recipes[t].store&&(recipes[t].issued||(data_valid&&data.token==t))&&recipes[t].pa[63:4]==snoop_addr[63:4]&&t<cutoff)cutoff=t;
      if(translation.valid&&recipes[translation.token].store)foreach(recipes[t])
        if(recipes[t].alive&&!recipes[t].store&&(recipes[t].issued||(data_valid&&data.token==t))&&t>translation.token&&recipes[t].pa[63:3]==translation.pa[63:3]&&t<cutoff)cutoff=t;
      require(cutoff==replay_token,"CPU14_QMEM_REPLAY_AGE",$sformatf("got=%0d expected=%0d",replay_token,cutoff));replay_count++;
    end
    for(int i=0;i<E;i++)for(int s=0;s<3;s++)if(launches[i][s].valid)route_count++;
  endtask
  always @(posedge clk)begin
    if(!cold_n)peer_pending=0;
    else begin
      if(peer_valid&&peer_ready)peer_pending++;
      if(peer_rsp_valid)peer_pending--;
      require(peer_pending>=0&&peer_pending<=1,"CPU14_QMEM_PEER_LEDGER");
      if(bus_valid&&bus_ready&&bus_req.kind==MEM_WRITE)physical_writes++;
      if(bus_valid&&bus_ready&&bus_req.kind==MEM_READ&&bus_req.addr>=PT&&bus_req.addr<PT+64'h3000)walk_reads++;
    end
    if(!local_n)begin tx_pending=0;data_pending=0;lower_pending=0;data_owners.delete();end
    else begin
      if(tx_valid&&tx_ready)tx_pending++;
      if(tx_rsp_valid&&tx_rsp_ready)tx_pending--;
      if(data_valid&&data_ready)data_owners[data.token]=1;
      if(data_rsp_valid&&data_rsp_ready)data_owners.delete(data_rsp.token);
      foreach(data_owners[t])if(recipes.exists(t)&&!recipes[t].alive&&!recipes[t].store)data_owners.delete(t);
      data_pending=data_owners.num();
      if(lower_valid&&lower_ready)lower_pending++;
      if(lower_rsp_valid&&lower_rsp_ready)lower_pending--;
      require(tx_pending>=0&&data_pending>=0&&lower_pending>=0,"CPU14_QMEM_STAGE_LEDGER");
    end
  end
  task automatic perform_tick;
    bit recover_now;logic[63:0] cutoff,oldest;int slot;
    #1;monitor_before_edge();recover_now=replay;cutoff=replay_token;
    @(posedge clk);#1;cycles++;
    @(negedge clk);
    if(recover_now)for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token>=cutoff)begin
      recipes[raw_live[i].token].alive=0;raw_live[i]='0;consumers[i]='0;
    end
    if(retire_enable)begin
      oldest='1;slot=-1;
      for(int i=0;i<E;i++)if(raw_live[i].valid&&raw_live[i].token<oldest)begin oldest=raw_live[i].token;slot=i;end
      if(slot>=0&&recipes[oldest].done)begin recipes[oldest].alive=0;raw_live[slot]='0;consumers[slot]='0;end
    end
  endtask
  mailbox #(bit) steps=new(1),acks=new(1);
  initial forever begin bit b;steps.get(b);perform_tick();acks.put(b);end
  task automatic tick;bit b;steps.put(1);acks.get(b);endtask
  task automatic idle(input int n);repeat(n)tick();endtask
  task automatic initialize(input int latency=3);
    @(negedge clk);cold_n=0;quiesce=0;warm=0;remote_latency=8'(latency);
    translation_gate=1;translation_response_gate=1;dtlb_response_gate=1;lower_response_gate=1;cache_gate=1;lower_gate=1;cache_response_gate=1;operands_gate=1;head_enable=0;retire_enable=0;result_ready=1;
    serial_issue='0;serial_raw=0;serial_busy=0;peer_valid=0;peer_req='0;response_hold=0;inject_stale=0;stale_response='0;
    for(int i=0;i<E;i++)begin raw_live[i]='0;consumers[i]='0;end
    for(int ns=0;ns<2;ns++)for(int p=0;p<R;p++)owners[ns][p]='0;
    for(int w=0;w<2;w++)writes[w]='0;
    for(int n=0;n<2;n++)begin serial_retire[n]='0;serial_retire_token[n]=0;end
    recipes.delete();next_token=1;idle(3);cold_n=1;tick();fabric.max_delay=3;fabric.seed=seed;
  endtask
  task automatic add(input int slot,input bit writing,input int size,input logic[63:0] address,value,
    input bit address_home,data_home,consumer_home,fp=0);
    recipe_t r;logic[63:0] token;
    require(!stop&&!raw_live[slot].valid,"CPU14_QMEM_DRIVER_ADMISSION");
    token=next_token++;r='0;r.present=1;r.alive=1;r.token=token;r.store=writing;r.va=address;r.pa=mapped(address);r.value=value;r.size=3'(size);r.fp=fp;recipes[token]=r;
    raw_live[slot]='0;raw_live[slot].valid=1;raw_live[slot].token=token;raw_live[slot].uop.pc=64'h80000000+token*4;
    raw_live[slot].uop.length=4;raw_live[slot].uop.kind=OP_SERIAL;
    raw_live[slot].uop.insn=(writing?(fp?32'h27:32'h23):32'h03)|(32'(size)<<12);
    raw_live[slot].uop.raw=raw_live[slot].uop.insn;raw_live[slot].uop.source_used=writing?3'b011:3'b001;
    raw_live[slot].uop.source_fp[1]=fp;raw_live[slot].source_token[0]=token*2;raw_live[slot].source_token[1]=token*2+1;
    consumers[slot]='0;consumers[slot].valid=1;consumers[slot].token=token;consumers[slot].cluster=consumer_home;
    for(int s=0;s<2;s++)begin
      bit ns,home;int p;ns=s==1&&fp;home=s==0?address_home:data_home;p=slot*2+s+1;
      consumers[slot].source[s].used=s==0||writing;consumers[slot].source[s].fp=ns;consumers[slot].source[s].physical=8'(p);
      consumers[slot].source[s].generation=token*2+64'(s);consumers[slot].source[s].home=home;
      owners[ns][p].valid=1;owners[ns][p].busy=1;owners[ns][p].token=token*2+64'(s);owners[ns][p].cluster=home;
    end
  endtask
  task automatic publish(input int slot,input int source,input int port=0);
    int p;bit ns;logic[63:0] t;p=slot*2+source+1;ns=source==1&&recipes[raw_live[slot].token].fp;t=raw_live[slot].token;
    writes[port]='0;writes[port].valid=1;writes[port].fp=ns;writes[port].physical=8'(p);writes[port].token=t*2+64'(source);
    writes[port].cluster=owners[ns][p].cluster;writes[port].value=source_expected(slot,source);
  endtask
  task automatic publish_edge;
    tick();for(int p=0;p<2;p++)if(writes[p].valid)begin owners[writes[p].fp][int'(writes[p].physical)].busy=0;writes[p]='0;end
  endtask
  task automatic wait_done(input logic[63:0] token);
    int n;n=0;while(!recipes[token].done&&recipes[token].alive)begin tick();n++;require(n<1200,"CPU14_QMEM_DONE_TIMEOUT",$sformatf("token=%0d tx=%b data=%b result=%b mshr=%0d",token,tx_valid,data_valid,result.valid,mshr));end
  endtask
  task automatic drain;
    int n;head_enable=1;retire_enable=1;dtlb_response_gate=1;lower_response_gate=1;translation_response_gate=1;translation_gate=1;cache_gate=1;lower_gate=1;cache_response_gate=1;result_ready=1;response_hold=0;
    n=0;do begin tick();n++;require(n<2000,"CPU14_QMEM_DRAIN_TIMEOUT",$sformatf("occupied=%h tx=%0d data=%0d lower=%0d",occupied,tx_pending,data_pending,lower_pending));end while(occupied!=0||transport_busy||peer_pending!=0);
  endtask
  task automatic peer_write(input logic[63:0] address,value);
    int n;peer_req='0;peer_req.addr=address;peer_req.wdata=value;peer_req.wstrb=8'hff;peer_req.kind=MEM_WRITE;peer_req.size=3;peer_req.id=16'hf001;peer_valid=1;
    n=0;#1;while(!peer_ready)begin tick();n++;require(n<1000,"CPU14_QMEM_PEER_READY");end
    tick();peer_valid=0;n=0;while(peer_pending!=0)begin tick();n++;require(n<1000,"CPU14_QMEM_PEER_RETURN");end
  endtask
  task automatic split_matrix;
    logic[63:0] st,second_st,ld,second_ld,base,store_address,expected_final;
    int before_replay,before_writes,store_size,offset;
    logic[7:0] fm,expected_mask;logic[63:0] word;
    for(int ah=0;ah<2;ah++)for(int dh=0;dh<2;dh++)for(int home=0;home<2;home++)
      for(int order=0;order<3;order++)for(int overlap=0;overlap<7;overlap++)for(int probe=0;probe<3;probe++)begin
        initialize();base=64'h80000100;before_replay=replay_count;before_writes=physical_writes;second_st=0;second_ld=0;
        store_size=3;offset=0;expected_mask=8'hff;
        case(overlap)
          1:begin store_size=0;expected_mask=8'h01;end
          2:begin offset=16;expected_mask=0;end
          3:begin store_size=0;offset=7;expected_mask=8'h80;end
          4:begin store_size=1;offset=2;expected_mask=8'h0c;end
          5:begin store_size=2;offset=4;expected_mask=8'hf0;end
          default:;
        endcase
        store_address=base+64'(offset);
        add(0,1,store_size,store_address,64'h88776655443322aa,1'(ah),1'(dh),1'(home),order==1&&store_size==3);
        st=raw_live[0].token;tick();
        if(order==0)begin publish(0,0);publish_edge();idle(10);require(recipes[st].addressed&&!recipes[st].data_captured,"CPU14_QMEM_ADDRESS_FIRST");publish(0,1);publish_edge();end
        else if(order==1)begin publish(0,1);publish_edge();idle(10);require(recipes[st].data_captured&&!recipes[st].addressed,"CPU14_QMEM_DATA_FIRST");publish(0,0);publish_edge();end
        else begin publish(0,0);publish(0,1,1);publish_edge();end
        while(!recipes[st].translated||!recipes[st].data_captured)tick();
        if(overlap==6)begin
          add(2,1,1,base+2,64'hbeef,1'(1-ah),1'(1-dh),1'(home));second_st=raw_live[2].token;
          publish(2,0);publish(2,1,1);publish_edge();
          while(!recipes[second_st].translated||!recipes[second_st].data_captured)tick();
        end
        add(1,0,3,base,0,1'(1-home),0,1'(home));ld=raw_live[1].token;publish(1,0);publish_edge();wait_done(ld);
        if(overlap==6)begin
          add(3,0,3,base,0,1'(home),0,1'(1-home));second_ld=raw_live[3].token;publish(3,0);publish_edge();wait_done(second_ld);
          require(recipes[second_ld].expected_word==64'h88776655beef22aa,"CPU14_BMEM_YOUNGEST_BYTE_POPULATION");
        end
        expected_load(ld,word,fm);require(recipes[ld].expected_word==word&&fm==expected_mask,"CPU14_QMEM_OVERLAP");
        require(physical_writes==before_writes&&!recipes[st].issued,"CPU14_QMEM_SPECULATIVE_STORE");
        if(probe!=0)begin
          peer_write(base+(probe==1?64'd8:64'd0),64'h1020304050607080);
          require(replay_count==before_replay+1&&!recipes[ld].alive,"CPU14_QMEM_COHERENT_REPLAY");
          if(second_ld!=0)require(!recipes[second_ld].alive,"CPU14_BMEM_PROBE_POPULATION");
        end
        expected_final=byte_merge(fabric.model_word(store_address),
          recipes[st].value<<(int'(store_address[2:0])*8),byte_mask(recipes[st].size,store_address[2:0]));
        if(second_st!=0)expected_final=byte_merge(expected_final,64'hbeef<<16,8'h0c);
        drain();require(fabric.model_word(store_address)==expected_final,"CPU14_QMEM_COMMITTED_STORE");
        require(physical_writes-before_writes==(second_st!=0?2:1),"CPU14_BMEM_AUTHORIZED_STORE_POPULATION");
        $display("CPU14_BMEM_SPLIT address_home=%0d data_home=%0d consumer=%0d readiness=%0d overlap=%0d probe=%0d",ah,dh,home,order,overlap,probe);split_cells++;cells++;
      end
  endtask
  task automatic serial_command(input logic[31:0] raw,input logic[63:0] value);
    int n;serial_busy=1;serial_raw=raw;#1;serial_issue='0;serial_issue.valid=1;serial_issue.token=64'h1000+64'(cycles);serial_issue.uop=serial_decoded;serial_issue.operand[0]=value;
    n=0;#1;while(!serial_ready)begin tick();n++;require(n<200,"CPU14_QMEM_SERIAL_READY");end
    tick();serial_issue.valid=0;n=0;
    while(!serial_result.valid)begin tick();n++;require(n<200,"CPU14_QMEM_SERIAL_RESULT_TIMEOUT");end
    require(!serial_result.fault&&serial_result.token==serial_issue.token,"CPU14_QMEM_SERIAL_RESULT");
    serial_retire[0]='0;serial_retire[0].valid=1;serial_retire[0].pc=64'h80000000;serial_retire[0].insn=raw;serial_retire[0].length=4;serial_retire[0].next_pc=64'h80000000;
    serial_retire_token[0]=serial_issue.token;tick();serial_retire[0]='0;serial_retire_token[0]=0;tick();serial_busy=0;
  endtask
  task automatic csr_write(input logic[11:0] address,input logic[63:0] value);
    serial_command({address,5'd1,3'b001,5'd0,7'h73},value);
  endtask
  task automatic table_word(input logic[63:0] address,value);
    // Initialize the external physical image and its independent coherence
    // oracle before any request uses this word. This is test-program input.
    for(int b=0;b<8;b++)begin fabric.physical[address+64'(b)]=value[b*8+:8];fabric.architectural[address+64'(b)]=value[b*8+:8];end
  endtask
  task automatic configure_sv39(input logic[63:0] protection_top=64'h3fffffffffffff,input logic[63:0] protection_config=64'h0f);
    table_word(PT+8,(((PT+64'h1000)>>12)<<10)|1);
    table_word(PT+64'h1000,(((PT+64'h2000)>>12)<<10)|1);
    for(int page=0;page<9;page++)table_word(PT+64'h2000+64'(page*8),(((PA+64'(page*4096))>>12)<<10)|64'hc7);
    csr_write(12'h3b0,protection_top);csr_write(12'h3a0,protection_config);
    csr_write(12'h180,64'h8000000000000000|(PT>>12));csr_write(12'h300,64'h800);csr_write(12'h341,VA);
    serial_command(32'h30200073,0);require(csr.privilege==PRIV_S&&csr.satp[63:60]==8,"CPU14_QMEM_SV39_SETUP");
  endtask
  task automatic warm_translation(input logic[63:0] address);
    logic[63:0] t;add(0,0,3,address,0,0,0,0);t=raw_live[0].token;publish(0,0);publish_edge();wait_done(t);drain();head_enable=0;retire_enable=0;
  endtask
  task automatic resource_matrix;
    int n,before_walk,before_checks;logic[63:0] base,tokens[E],before_ports;
    bit writing,all_translated;
    // Each physical bound is crossed independently under both populations,
    // warm/cold Sv39 pages and retained short/long retries. Warm response-slot
    // pressure requires real hits; a cold-page label would be contradictory.
    for(int resource=0;resource<9;resource++)for(int mix=0;mix<2;mix++)
      for(int page_miss=0;page_miss<2;page_miss++)for(int delay=0;delay<2;delay++)if((resource!=5||page_miss==0)&&(focus_resource<0||focus_resource==resource))begin
      initialize(delay==0?2:5);configure_sv39();before_checks=checks;
      warm_translation(VA);before_walk=walk_reads;
      if(resource==7||resource==8)begin
        if(resource==7)dtlb_response_gate=0;
        else begin lower_gate=0;lower_response_gate=0;end
        base=VA+(page_miss!=0?64'd4096:64'd32);
        add(0,0,3,base,0,0,0,1);tokens[0]=raw_live[0].token;publish(0,0);publish_edge();
        n=0;
        if(resource==7)begin
          while(!dtlb_walk)begin tick();n++;require(n<700,"CPU14_BMEM_DTLB_OWNER_SETUP");end
          translation_gate=0;
        end else begin
          while(!recipes[tokens[0]].issued)begin tick();n++;require(n<700,"CPU14_BMEM_BANK_MISS_SETUP");end
          cache_gate=0;
        end
        for(int slot=1;slot<E;slot++)begin
          writing=mix!=0&&slot%3==2;
          base=slot==1?VA:VA+(page_miss!=0?(64'(slot)+1)*4096:64'(slot*8));
          add(slot,writing,3,base,64'h9182736455aa0000+64'(slot),1'(slot%2),1'((slot+1)%2),1'((slot+1)%2));tokens[slot]=raw_live[slot].token;
          publish(slot,0);if(writing)publish(slot,1,1);publish_edge();
        end
        n=0;
        if(resource==7)begin
          while(!dtlb_service_rsp_valid||!tx_valid||tx.token!=tokens[1])begin tick();n++;require(n<1400,"CPU14_BMEM_DTLB_COLLISION_SETUP");end
          idle(delay==0?5:19);before_ports=dtlb_port_stalls;
          translation_gate=1;dtlb_response_gate=1;#1;
          require(dtlb_fill&&dtlb_denied==(DTLB_PORTS==1)&&tx_ready==(DTLB_PORTS==2),"CPU14_BMEM_DTLB_PORT_BOUND");
          require(dtlb_responses==0,"CPU14_BMEM_DTLB_PORT_ISOLATION");tick();
          if(DTLB_PORTS==1)begin #1;require(tx_ready,"CPU14_BMEM_DTLB_PORT_RELEASE");tick();end
          require(dtlb_port_stalls-before_ports==64'(DTLB_PORTS==1),"CPU14_BMEM_DTLB_PORT_ACCOUNTING");
        end else begin
          while(!data_valid||data.token!=tokens[1])begin tick();n++;require(n<1400,"CPU14_BMEM_BANK_DEMAND_SETUP");end
          idle(delay==0?5:19);lower_gate=1;n=0;
          while(!service_lower_rsp_valid)begin tick();n++;require(n<1400,"CPU14_BMEM_BANK_REFILL_SETUP");end
          before_ports=bank_conflicts;cache_gate=1;lower_response_gate=1;#1;
          require(refill_bank!=0&&denied_bank==(DATA_PORTS==1?refill_bank:4'b0)&&data_ready==(DATA_PORTS==2),"CPU14_BMEM_CACHE_BANK_BOUND");
          require(!cache_rsp_valid&&mshr<=2,"CPU14_BMEM_BANK_PORT_ISOLATION");tick();
          if(DATA_PORTS==1)begin #1;require(data_ready,"CPU14_BMEM_CACHE_BANK_RELEASE");tick();end
          require(bank_conflicts-before_ports==64'(DATA_PORTS==1),"CPU14_BMEM_CACHE_BANK_ACCOUNTING");
        end
      end else begin
        cache_gate=resource!=4&&resource!=6;lower_gate=resource!=4&&resource!=6;
        if(resource==2)translation_gate=0;
        if(resource==3)response_hold=1;
        if(resource==5)cache_response_gate=0;
        operands_gate=0;
        for(int slot=0;slot<E;slot++)begin
          base=VA+(page_miss!=0?(64'(slot)+64'd1)*64'd4096:64'(slot*8));
          writing=mix!=0&&slot%3==2;
          if(resource==5)base=writing?VA+8:VA;
          add(slot,writing,3,base,64'h9182736455aa0000+64'(slot),1'(slot%2),1'((slot+1)%2),1'((slot+1)%2));tokens[slot]=raw_live[slot].token;
          publish(slot,0);if(writing)publish(slot,1,1);publish_edge();
        end
        idle(25);operands_gate=1;
        if(resource==4||resource==6)begin
          n=0;all_translated=0;while(!all_translated)begin
            all_translated=1;for(int k=0;k<L;k++)all_translated&=recipes[tokens[k]].translated;
            if(!all_translated)begin tick();n++;require(n<1600,"CPU14_QMEM_MSHR_TRANSLATE");end
          end
          cache_gate=1;
        end
        idle(delay==0?55:75);
        case(resource)
          0:require(capacity.agu_contention_cycles>0,"CPU14_QMEM_AGU_SATURATION");
          1:require(capacity.lsq_occupancy==16'(L)&&capacity.lsq_full_cycles>0&&capacity.unadmitted>0,"CPU14_QMEM_LSQ_SATURATION");
          2:require(capacity.translation_occupancy==16'(X)&&capacity.translation_full_cycles>0&&capacity.translation_service_stall_cycles>0,"CPU14_QMEM_XQUEUE_SATURATION");
          3:begin
            require(transport_busy&&dtlb_walk&&((dtlb_lower_valid&&!dtlb_lower_ready)||(tx_valid&&!tx_ready)),"CPU14_QMEM_MMU_SERVICE_SATURATION",$sformatf("transport=%b lower_offer=%b lower_ready=%b upper_offer=%b upper_ready=%b",transport_busy,dtlb_lower_valid,dtlb_lower_ready,tx_valid,tx_ready));
            if(page_miss!=0)require(walk_reads>before_walk,"CPU14_QMEM_REAL_PAGE_WALK");
          end
          4:require(mshr==2&&capacity.cache_stall_cycles>0,"CPU14_QMEM_MSHR_SATURATION");
          5:require(cache_rsp_valid&&!cache_rsp_ready&&capacity.cache_stall_cycles>0&&mshr==0,"CPU14_QMEM_CACHE_PORT_SATURATION");
          6:require(search_limited>0&&search_candidates>0,"CPU14_BMEM_SEARCH_SATURATION");
          default:$fatal(1,"CPU14_QMEM_RESOURCE_ID");
        endcase
      end
      drain();for(int slot=0;slot<E;slot++)require(recipes[tokens[slot]].done,"CPU14_QMEM_RESOURCE_LOST_OWNER");
      if(page_miss!=0&&resource!=5)require(walk_reads>=before_walk+3,"CPU14_QMEM_TRANSLATED_RESOURCE");
      if(page_miss==0)require(walk_reads==before_walk,"CPU14_QMEM_TLB_HIT_RESOURCE");
      $display("CPU14_BMEM_RESOURCE resource=%0d mix=%0d page_miss=%0d retry=%0d search_ports=%0d dtlb_ports=%0d data_ports=%0d checks=%0d",resource,mix,page_miss,delay,SEARCH_PORTS,DTLB_PORTS,DATA_PORTS,checks-before_checks);resource_cells++;cells++;
    end
  endtask
  task automatic protection_matrix;
    int n,before_walk,before_checks,before_writes,before_replay;logic[63:0] bad,good,prime,cause;
    for(int kind=0;kind<3;kind++)for(int warm_page=0;warm_page<2;warm_page++)for(int retry=0;retry<2;retry++)begin
      initialize(retry==0?2:5);before_checks=checks;before_writes=physical_writes;before_replay=replay_count;
      if(kind==0)configure_sv39((PA+4)>>2,64'h0f);
      else if(kind==1)configure_sv39(64'h3fffffffffffff,64'h09);
      else begin configure_sv39();table_word(PT+64'h2000,((PA>>12)<<10)|64'h43);end
      if(warm_page!=0)begin
        add(0,0,0,VA,0,0,0,1);prime=raw_live[0].token;publish(0,0);publish_edge();wait_done(prime);drain();head_enable=0;retire_enable=0;
      end
      before_walk=walk_reads;translation_response_gate=0;
      cause=kind==0?64'd5:kind==1?64'd7:64'd15;
      add(0,kind!=0,3,VA,64'h9182736455aa0011,0,1,1);bad=raw_live[0].token;recipes[bad].fault=1;recipes[bad].cause=cause;
      publish(0,0);if(kind!=0)publish(0,1,1);publish_edge();
      add(1,0,0,VA,0,1,0,0);good=raw_live[1].token;publish(1,0);publish_edge();n=0;
      while(dtlb_faults!=1)begin tick();n++;require(n<1200,"CPU14_BMEM_PROTECTION_RETAINED_RESPONSE");end
      idle(retry==0?5:19);require(physical_writes==before_writes&&!recipes[bad].issued,"CPU14_BMEM_FAULT_NO_EFFECT");
      translation_response_gate=1;wait_done(bad);wait_done(good);drain();
      require(recipes[bad].done&&recipes[good].done&&physical_writes==before_writes&&replay_count==before_replay,"CPU14_BMEM_FAULT_OWNER_DRAIN");
      if(warm_page!=0)require(walk_reads==before_walk,"CPU14_BMEM_PROTECTION_WARM_PAGE");
      else require(walk_reads>before_walk,"CPU14_BMEM_PROTECTION_COLD_WALK");
      $display("CPU14_BMEM_PROTECTION kind=%0d warm=%0d retry=%0d cause=%0d checks=%0d",kind,warm_page,retry,cause,checks-before_checks);protection_cells++;cells++;
    end
  endtask
  task automatic recovery_matrix;
    int n,before_replays;logic[63:0] st,a,b,survivor;
    for(int older=0;older<2;older++)for(int completed_mask=0;completed_mask<2;completed_mask++)for(int probe=0;probe<2;probe++)begin
      initialize();before_replays=replay_count;lower_gate=0;cache_response_gate=0;
      survivor=0;
      if(older!=0)begin add(3,0,3,64'h80000140,0,0,0,1);survivor=raw_live[3].token;publish(3,0);publish_edge();end
      add(0,1,3,64'h80000100,64'h8877665544332211,0,1,0);st=raw_live[0].token;
      publish(0,1);publish_edge();
      add(1,0,3,64'h80000100,0,1,0,0);a=raw_live[1].token;publish(1,0);publish_edge();
      add(2,0,3,64'h80000100,0,0,0,1);b=raw_live[2].token;publish(2,0);publish_edge();
      n=0;while(merges==0)begin tick();n++;require(n<300,"CPU14_QMEM_MERGE_SETUP");end
      require(recipes[a].issued&&recipes[b].issued&&!recipes[st].addressed&&mshr==16'(older+1),"CPU14_QMEM_MERGE_OWNERS");
      translation_response_gate=0;publish(0,0);publish_edge();n=0;
      while(!service_tx_rsp_valid||tx_rsp.token!=st)begin tick();n++;require(n<200,"CPU14_QMEM_RESOLVING_STORE");end
      lower_gate=1;
      if(older!=0)begin
        n=0;while(!cache_rsp_valid||data_rsp.token!=survivor)begin tick();n++;require(n<500,"CPU14_QMEM_SURVIVOR_RETURN");end
        cache_response_gate=1;tick();cache_response_gate=0;wait_done(survivor);
      end
      n=0;while(!cache_rsp_valid||data_rsp.token!=a)begin tick();n++;require(n<500,"CPU14_QMEM_MERGED_RETURN");end
      if(completed_mask!=0)begin
        cache_response_gate=1;tick();cache_response_gate=0;wait_done(a);
        n=0;while(!cache_rsp_valid||data_rsp.token!=b)begin tick();n++;require(n<200,"CPU14_QMEM_SECOND_MERGED_RETURN");end
      end
      require(recipes[a].done==(completed_mask!=0)&&!recipes[b].done,"CPU14_QMEM_COMPLETED_MASK");
      if(probe!=0)begin
        peer_req='0;peer_req.kind=MEM_WRITE;peer_req.addr=64'h80000108;peer_req.wdata=64'h66778899;peer_req.wstrb=8'hff;peer_req.size=3;peer_req.id=16'hf004;peer_valid=1;
        n=0;#1;while(!peer_ready)begin tick();n++;require(n<300,"CPU14_QMEM_RECOVERY_PEER_READY");end
        tick();peer_valid=0;n=0;
        while(!snoop)begin tick();n++;require(n<500,"CPU14_QMEM_RECOVERY_PROBE");end
      end
      translation_response_gate=1;cache_response_gate=1;#1;
      require(tx_rsp_valid&&data_rsp_valid&&replay&&replay_token==a,"CPU14_QMEM_COMBINED_RECOVERY",$sformatf("tx=%b data=%b replay=%b cutoff=%0d expected=%0d",tx_rsp_valid,data_rsp_valid,replay,replay_token,a));
      if(probe!=0)require(snoop,"CPU14_QMEM_COMBINED_PROBE");
      tick();require(!recipes[a].alive&&!recipes[b].alive&&recipes[st].alive,"CPU14_QMEM_RECOVERY_CUTOFF");
      if(older!=0)require(recipes[survivor].alive&&recipes[survivor].done,"CPU14_QMEM_RECOVERY_SURVIVOR");
      drain();require(replay_count==before_replays+1&&fabric.model_word(64'h80000100)==64'h8877665544332211,"CPU14_QMEM_RECOVERY_DRAIN");
      $display("CPU14_W3_CELL id=CPU14-V012 group=memory_recovery older_survivor=%0d completed_mask=%0d probe=%0d",older,completed_mask,probe);recovery_cells++;cells++;
    end
  endtask
  task automatic reset_matrix;
    int n,before_stale;logic[63:0] t,old_write_count;logic[15:0] old_tag;
    // Actual routed operands, staged translations, cache/MSHR transport and a
    // committed write are kept outside reset until their accepted work drains.
    for(int stage=0;stage<5;stage++)for(int writing=0;writing<2;writing++)for(int peer_overlap=0;peer_overlap<2;peer_overlap++)begin
      initialize(5);old_write_count=64'(physical_writes);
      head_enable=writing!=0;
      if(stage==1)translation_gate=0;
      if(stage==2)cache_gate=0;
      if(stage==3)response_hold=1;
      if(stage==4)result_ready=0;
      add(0,writing!=0,3,64'h80000100,64'h1122334455667788,0,1,1);t=raw_live[0].token;
      publish(0,0);if(writing!=0)publish(0,1,1);publish_edge();
      n=0;
      case(stage)
        0:while(delivery_debug.pending_routes==0)begin tick();n++;require(n<50,"CPU14_QMEM_RESET_ROUTE");end
        1:while(!tx_valid)begin tick();n++;require(n<100,"CPU14_QMEM_RESET_TRANSLATION");end
        2:while(!data_valid)begin tick();n++;require(n<200,"CPU14_QMEM_RESET_CACHE_OFFER");end
        3:while(!transport_busy)begin tick();n++;require(n<250,"CPU14_QMEM_RESET_TRANSPORT");end
        4:while(!result.valid)begin tick();n++;require(n<300,"CPU14_QMEM_RESET_COMPLETION");end
      endcase
      warm=1;idle(3);require(stop&&local_n&&warm_resets==0,"CPU14_QMEM_RESET_WAIT_OCCUPIED");
      if(peer_overlap!=0)begin
        // A peer request accepted before the external barrier remains a real
        // coherent obligation. It writes another line, preserving this load.
        peer_req='0;peer_req.kind=MEM_WRITE;peer_req.addr=64'h80000200;peer_req.wdata=64'h778899;peer_req.wstrb=8'hff;peer_req.size=3;peer_req.id=16'hf009;peer_valid=1;
        n=0;#1;while(!peer_ready)begin tick();n++;if(n>20)response_hold=0;require(n<500,"CPU14_QMEM_RESET_PEER_READY");end
        tick();peer_valid=0;require(peer_pending!=0,"CPU14_QMEM_RESET_PEER_ACCEPTED");
      end
      drain();n=0;
      while(!reset_done)begin tick();n++;require(n<50,"CPU14_QMEM_RESET_DRAIN_DONE");end
      require(warm_resets==1&&accepted==completed&&!transport_busy,"CPU14_QMEM_RESET_COMPLETE_LEDGER");
      require(physical_writes==int'(old_write_count)+(writing!=0?1:0),"CPU14_QMEM_RESET_WRITE_ONCE");
      if(writing!=0)require(fabric.model_word(64'h80000100)==64'h1122334455667788,"CPU14_QMEM_RESET_COMMITTED_BYTES");
      if(peer_overlap!=0)require(fabric.model_word(64'h80000200)==64'h778899,"CPU14_QMEM_RESET_PEER_BYTES");
      old_tag=16'(tags-1);warm=0;idle(3);
      // Reuse the first local dynamic token and service ID after warm reset.
      // External replay of the previously accepted response must be rejected.
      next_token=1;head_enable=0;retire_enable=0;before_stale=int'(stale);
      add(0,0,3,64'h80000108,0,1,0,0);t=raw_live[0].token;publish(0,0);publish_edge();
      inject_stale=1;stale_response='0;stale_response.id=old_tag;stale_response.rdata=64'hbadbadbad;
      tick();inject_stale=0;stale_injections++;
      require(stale==64'(before_stale+1),"CPU14_QMEM_RESET_STALE_OLD_TAG");
      wait_done(t);drain();require(recipes[t].done,"CPU14_QMEM_RESET_NEW_TOKEN");
      $display("CPU14_W3_CELL id=CPU14-V014 group=integrated_reset stage=%0d write=%0d peer=%0d",stage,writing,peer_overlap);reset_cells++;cells++;
    end
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));mutate_memory=$test$plusargs("MUTATE_MEMORY_VALUE");mutate_permission=$test$plusargs("MUTATE_PERMISSION");
    checks=0;cycles=0;cells=0;split_cells=0;resource_cells=0;reset_cells=0;recovery_cells=0;protection_cells=0;replay_count=0;route_count=0;
    agu_checks=0;store_checks=0;result_checks=0;physical_writes=0;stale_injections=0;walk_reads=0;mutation_fired=0;
    if($value$plusargs("FOCUS_RESOURCE=%d",focus_resource))begin
      require(focus_resource>=0&&focus_resource<10,"CPU14_BMEM_DEBUG_RESOURCE");if(focus_resource==9)protection_matrix();else resource_matrix();
      $display("CPU14_BMEM_DEBUG_ONLY resource=%0d cells=%0d",focus_resource,resource_cells);$finish;
    end
    split_matrix();resource_matrix();protection_matrix();recovery_matrix();reset_matrix();
    require(split_cells==504&&resource_cells==68&&protection_cells==12&&reset_cells==20&&recovery_cells==8&&replay_count>=80&&stale_injections==20&&walk_reads>0,"CPU14_QMEM_INVENTORY");
    if(mutate_memory)$fatal(1,"CPU14_QMEM_MUTATION_NOT_REACHED");
    $display("CPU14_BOUNDED_MEMORY_PASS seed=%0d search_ports=%0d dtlb_ports=%0d data_ports=%0d cells=%0d split=%0d resources=%0d protection=%0d resets=%0d recovery=%0d checks=%0d cycles=%0d replay=%0d routes=%0d agu=%0d store=%0d results=%0d writes=%0d stale=%0d walks=%0d",seed,SEARCH_PORTS,DTLB_PORTS,DATA_PORTS,cells,split_cells,resource_cells,protection_cells,reset_cells,recovery_cells,checks,cycles,replay_count,route_count,agu_checks,store_checks,result_checks,physical_writes,stale_injections,walk_reads);$finish;
  end
  initial begin #20000000;$fatal(1,"CPU14_QMEM_WATCHDOG");end
endmodule
