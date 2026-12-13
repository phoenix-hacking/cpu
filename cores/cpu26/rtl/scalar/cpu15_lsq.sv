`timescale 1ns/1ps
// Bounded memory-candidate search. Exactly SEARCH_PORTS dynamically selected
// slots own byte-age comparison datapaths. The rotating window advances only
// on search opportunities, so downstream periodic stalls cannot starve slots.
// Recovery scans and fault/result selection remain separately provisioned.
module cpu15_lsq #(
  parameter int ENTRIES=8, SSIT_ENTRIES=16, AGING_INTERVAL=64, SEARCH_PORTS=2
)(
  input logic clk_i,rst_ni,
  input cpu11_pkg::memory_policy_t policy_i,
  input cpu11_pkg::live_t live_i[ENTRIES],
  input logic[ENTRIES-1:0] address_valid_i,store_data_valid_i,
  input logic[63:0] address_i[ENTRIES],store_data_i[ENTRIES],
  input logic barrier_valid_i,input logic[63:0] barrier_token_i,
  input logic value_prediction_query_valid_i,value_prediction_store_block_i,
  input logic[63:0] value_prediction_query_token_i,
  output cpu15_integration_pkg::prediction_candidate_t value_prediction_candidate_o,
  output logic value_prediction_order_valid_o,value_prediction_order_ok_o,
  output logic[63:0] value_prediction_order_token_o,
  input logic [3:0][20:0] writes_i,
  input logic snoop_valid_i,input logic[63:0] snoop_addr_i,
  output logic translate_valid_o,input logic translate_ready_i,
  output cpu11_pkg::translate_req_t translate_req_o,
  input logic translate_rsp_valid_i,output logic translate_rsp_ready_o,
  input cpu11_pkg::translate_rsp_t translate_rsp_i,
  output logic data_valid_o,input logic data_ready_i,output cpu11_pkg::data_req_t data_req_o,
  input logic data_rsp_valid_i,output logic data_rsp_ready_o,input cpu11_pkg::data_rsp_t data_rsp_i,
  output cpu08_pkg::result_t result_o,input logic result_ready_i,
  output logic issue_o,output logic[63:0] issue_token_o,
  output logic replay_valid_o,output logic[63:0] replay_token_o,replay_pc_o,
  output cpu11_pkg::memory_event_t event_o,completion_o,replay_o,translation_o,
  output cpu11_pkg::memory_debug_t debug_o,
  output logic search_active_o,output logic[ENTRIES-1:0] search_mask_o,
  output logic[15:0] search_cursor_o,
  output logic[63:0] search_cycles_o,search_candidates_o,search_limited_cycles_o
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  typedef struct packed {
    logic valid,store,va_valid,pa_valid,data_valid,xrequested,executed,completed,sent;
    logic fault,unknown_older;
    logic[63:0] token,va,pa,data,cause,tval,predicted_store;
    logic[2:0] size;
    logic[7:0] mask,forward_mask;
    logic[63:0] forwarded_word;
    logic[7:0][63:0] byte_source;
    uop_t uop;
    result_t completion;
  } entry_t;
  entry_t q[ENTRIES],d[ENTRIES];
  int unsigned search_cursor_q,search_cursor_d;
  logic[63:0] search_cycles_q,search_cycles_d,search_candidates_q,search_candidates_d,search_limited_q,search_limited_d;
  assign search_cursor_o=16'(search_cursor_q);
  assign search_cycles_o=search_cycles_q;
  assign search_candidates_o=search_candidates_q;
  assign search_limited_cycles_o=search_limited_q;
  logic[SSIT_ENTRIES-1:0] ssit_valid_q,ssit_valid_d;
  logic[63:0] ssit_pc_q[SSIT_ENTRIES],ssit_pc_d[SSIT_ENTRIES],lfst_q[SSIT_ENTRIES],lfst_d[SSIT_ENTRIES];
  int ssit_set_q[SSIT_ENTRIES],ssit_set_d[SSIT_ENTRIES];
  int age_q,age_d;
  translate_req_t xreq_q,xreq_d;
  logic xv_q,xv_d;
  data_req_t req_q,req_d;
  logic rv_q,rv_d;
  result_t result_q,result_d;
  memory_debug_t counters_q,counters_d;
  function automatic int index_for(input logic[63:0] pc);return int'((pc>>1)%64'(SSIT_ENTRIES));endfunction
  function automatic logic cacheable(input logic[63:0] pa);return (pa&64'hffff_ffff_8000_0000)==64'h8000_0000;endfunction
  assign translate_valid_o=xv_q;
  assign translate_req_o=xreq_q;
  assign translate_rsp_ready_o=1;
  assign data_valid_o=rv_q;
  assign data_req_o=req_q;
  assign data_rsp_ready_o=1;
  assign result_o=result_q;
  assign debug_o=counters_q;
  logic [ENTRIES-1:0] version_change;
  for(genvar r=0;r<ENTRIES;r++) begin: observe_order
    cpu22_core compare_order(.pa_i(q[r].pa),.writes_i,.snoop_i(snoop_valid_i),
      .snoop_addr_i,.conflict_o(version_change[r]));
  end
  logic[63:0] violation_store,violation_pc;
  always_comb begin : exact_recovery
    logic overlap;
    replay_valid_o=0;replay_token_o=0;replay_pc_o=0;violation_store=0;violation_pc=0;overlap=0;
    // A held request is conservatively considered executed on a resolving
    // address edge. It remains a transport obligation even if not accepted yet.
    // Translation/alignment faults complete without a physical observation and
    // must not be reclassified as readers by later stores or coherence probes.
    if(translate_rsp_valid_i&&!translate_rsp_i.fault)
      for(int st=0;st<ENTRIES;st++)if(q[st].valid&&q[st].store&&q[st].token==translate_rsp_i.token&&
        live_i[st].valid&&live_i[st].token==q[st].token&&!q[st].pa_valid)
        for(int ld=0;ld<ENTRIES;ld++)if(q[ld].valid&&!q[ld].store&&!q[ld].fault&&live_i[ld].valid&&live_i[ld].token==q[ld].token&&
          (q[ld].executed||(rv_q&&req_q.token==q[ld].token))&&q[ld].token>q[st].token&&
          q[ld].pa[63:3]==translate_rsp_i.pa[63:3])begin
          overlap=0;for(int by=0;by<8;by++)if(q[st].mask[by]&&q[st].token>q[ld].byte_source[by])overlap=1;
          if(overlap&&(!replay_valid_o||q[ld].token<replay_token_o))begin
            replay_valid_o=1;replay_token_o=q[ld].token;replay_pc_o=q[ld].uop.pc;
            violation_store=q[st].token;violation_pc=q[st].uop.pc;
          end
        end
    for(int ld=0;ld<ENTRIES;ld++)if(version_change[ld] && q[ld].valid&&!q[ld].store&&!q[ld].fault&&live_i[ld].valid&&live_i[ld].token==q[ld].token&&
      (q[ld].executed||(rv_q&&req_q.token==q[ld].token)))
      if(!replay_valid_o||q[ld].token<replay_token_o)begin
        replay_valid_o=1;replay_token_o=q[ld].token;replay_pc_o=q[ld].uop.pc;violation_store=0;
      end
  end
  // Translation, alignment, cacheability and a completed nonfaulting actual
  // head load qualify a positive order verdict, independently of commit-ready.
  // Later exact LSQ/coherence violation revokes even an already accepted value.
  always_comb begin : prediction_observations
    logic eligible,older_live;
    eligible=0;older_live=0;
    value_prediction_candidate_o='0;
    value_prediction_order_valid_o=0;value_prediction_order_ok_o=0;
    value_prediction_order_token_o=value_prediction_query_token_i;
    for(int i=0;i<ENTRIES;i++)begin
      eligible=q[i].valid&&live_i[i].valid&&live_i[i].token==q[i].token&&live_i[i].head&&
        !q[i].store&&q[i].uop.insn[6:0]==7'h03&&q[i].uop.insn[14:12]==3&&
        q[i].uop.destination_valid&&!q[i].uop.destination_fp&&q[i].uop.destination!=0&&
        q[i].va_valid&&q[i].pa_valid&&q[i].size==3&&q[i].mask==8'hff&&
        q[i].va[2:0]==0&&q[i].pa[2:0]==0&&cacheable(q[i].pa)&&!q[i].fault;
      if(eligible&&!q[i].completed)begin
        value_prediction_candidate_o.valid=1;value_prediction_candidate_o.token=q[i].token;
        value_prediction_candidate_o.pc=q[i].uop.pc;value_prediction_candidate_o.pa=q[i].pa;
      end
      older_live=0;
      for(int j=0;j<ENTRIES;j++)if(q[j].valid&&live_i[j].valid&&
        live_i[j].token==q[j].token&&q[j].token<q[i].token)older_live=1;
      if(value_prediction_query_valid_i&&q[i].token==value_prediction_query_token_i&&eligible&&
         q[i].executed&&q[i].completed&&!q[i].completion.fault&&!older_live)begin
        value_prediction_order_valid_o=1;value_prediction_order_ok_o=1;
      end
    end
    if(value_prediction_query_valid_i&&replay_valid_o&&replay_token_o==value_prediction_query_token_i)begin
      value_prediction_order_valid_o=1;value_prediction_order_ok_o=0;
    end
  end
  always_comb begin : transition
    int selected,match_slot,old_index,new_index,old_set,new_set,occupied;
    int candidate,pending_candidates;
    logic selected_unknown;
    logic[7:0] selected_forwarding;
    logic[63:0] selected_value;
    logic[7:0][63:0] selected_source;
    logic wait_load,unknown,legal,barrier,dependency_live;
    logic[7:0] forwarding;
    logic[63:0] value;
    logic[7:0][63:0] source;
    for(int i=0;i<ENTRIES;i++)d[i]=q[i];
    ssit_valid_d=ssit_valid_q;age_d=age_q;
    for(int i=0;i<SSIT_ENTRIES;i++)begin ssit_pc_d[i]=ssit_pc_q[i];ssit_set_d[i]=ssit_set_q[i];lfst_d[i]=lfst_q[i];end
    xreq_d=xreq_q;xv_d=xv_q;req_d=req_q;rv_d=rv_q;result_d=result_q;counters_d=counters_q;
    issue_o=0;issue_token_o=0;event_o='0;completion_o='0;replay_o='0;translation_o='0;
    selected=-1;match_slot=-1;old_index=0;new_index=0;old_set=0;new_set=0;occupied=0;
    wait_load=0;unknown=0;legal=0;barrier=0;dependency_live=0;
    forwarding=0;value=0;source='0;
    candidate=0;pending_candidates=0;selected_unknown=0;selected_forwarding=0;selected_value=0;selected_source='0;
    search_cursor_d=search_cursor_q;search_cycles_d=search_cycles_q;search_candidates_d=search_candidates_q;search_limited_d=search_limited_q;
    search_active_o=0;search_mask_o='0;
    if(xv_q&&translate_ready_i)xv_d=0;
    if(rv_q&&data_ready_i)begin
      rv_d=0;issue_o=1;issue_token_o=req_q.token;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].token==req_q.token)begin
        d[i].executed=1;
        event_o.valid=1;event_o.token=d[i].token;event_o.pc=d[i].uop.pc;event_o.pa=d[i].pa;
        event_o.store=d[i].store;event_o.kind=d[i].store?3'd1:3'd0;event_o.forwarded=d[i].forward_mask!=0;event_o.partial=d[i].forward_mask!=0&&d[i].forward_mask!=8'hff;
        event_o.unknown_older=d[i].unknown_older;event_o.mask=d[i].mask;event_o.forward_mask=d[i].forward_mask;
        event_o.byte_source=d[i].byte_source;event_o.value=d[i].store?req_q.request.wdata:64'b0;event_o.head=live_i[i].head;
        if(d[i].store)counters_d.store_services++;
        else begin
          counters_d.loads++;
          if(d[i].unknown_older)counters_d.unknown_bypasses++;
          if(d[i].forward_mask!=0)counters_d.forwarded++;
          if(event_o.partial)counters_d.partial_forwards++;
        end
      end
    end
    // Compact slots follow the wrapper's exact dynamic owner, never a reused index.
    for(int i=0;i<ENTRIES;i++)begin
      if(!live_i[i].valid||!ordinary_memory(live_i[i].uop)||d[i].token!=live_i[i].token)d[i].valid=0;
      if(live_i[i].valid&&ordinary_memory(live_i[i].uop)&&!d[i].valid)begin
        d[i]='0;d[i].valid=1;d[i].token=live_i[i].token;d[i].uop=live_i[i].uop;
        d[i].store=is_store(live_i[i].uop);d[i].size={1'b0,live_i[i].uop.insn[13:12]};
        legal=(live_i[i].uop.insn[6:0]==7'h07||live_i[i].uop.insn[6:0]==7'h27)?
          (live_i[i].uop.insn[14:12]==2||live_i[i].uop.insn[14:12]==3):
          (d[i].store?live_i[i].uop.insn[14:12]<=3:live_i[i].uop.insn[14:12]<=6);
        if(!legal)begin d[i].fault=1;d[i].cause=2;d[i].tval={32'b0,live_i[i].uop.raw};end
        counters_d.allocated++;if(d[i].store)counters_d.stores++;
        old_index=index_for(d[i].uop.pc);
        if(ssit_valid_d[old_index]&&ssit_pc_d[old_index]==d[i].uop.pc)begin
          old_set=ssit_set_d[old_index];
          if(lfst_d[old_set]<d[i].token)d[i].predicted_store=lfst_d[old_set];
          if(d[i].store&&d[i].token>lfst_d[old_set])lfst_d[old_set]=d[i].token;
        end
        age_d++;
        if(age_d>=AGING_INTERVAL)begin age_d=0;ssit_valid_d='0;for(int k=0;k<SSIT_ENTRIES;k++)lfst_d[k]=0;end
      end
      if(d[i].valid)begin
        occupied++;
        if(!d[i].va_valid&&address_valid_i[i])begin
          d[i].va=address_i[i];d[i].va_valid=1;
          d[i].mask=byte_mask(d[i].size,d[i].va[2:0]);
          if((d[i].va&((64'd1<<d[i].size)-1))!=0)begin
            d[i].fault=1;d[i].cause=d[i].store?64'd6:64'd4;d[i].tval=d[i].va;
          end
          if(d[i].store&&!d[i].data_valid&&!store_data_valid_i[i])counters_d.address_first++;
        end
        if(d[i].store&&!d[i].data_valid&&store_data_valid_i[i])begin
          d[i].data=store_data_i[i];d[i].data_valid=1;
          if(!d[i].va_valid)counters_d.data_first++;
        end
        if(d[i].predicted_store!=0)begin
          dependency_live=0;
          for(int j=0;j<ENTRIES;j++)if(live_i[j].valid&&live_i[j].token==d[i].predicted_store&&
            ordinary_memory(live_i[j].uop)&&is_store(live_i[j].uop))dependency_live=1;
          if(!dependency_live)begin d[i].predicted_store=0;counters_d.stale_predictions++;end
        end
      end
    end
    counters_d.occupancy=16'(occupied);if(occupied>int'(counters_q.max_occupancy))counters_d.max_occupancy=16'(occupied);
    if(occupied==ENTRIES)counters_d.full_stalls++;
    if(translate_rsp_valid_i)begin
      match_slot=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].token==translate_rsp_i.token)match_slot=i;
      if(match_slot>=0)begin
        d[match_slot].pa_valid=1;d[match_slot].pa=translate_rsp_i.pa;
        if(translate_rsp_i.fault)begin d[match_slot].fault=1;d[match_slot].cause=translate_rsp_i.cause;d[match_slot].tval=translate_rsp_i.tval;end
        counters_d.translations++;
        translation_o.valid=1;translation_o.kind=4;translation_o.token=d[match_slot].token;translation_o.pc=d[match_slot].uop.pc;
        translation_o.pa=translate_rsp_i.pa;translation_o.fault=translate_rsp_i.fault;translation_o.cause=translate_rsp_i.cause;translation_o.tval=translate_rsp_i.tval;translation_o.store=d[match_slot].store;translation_o.mask=d[match_slot].mask;
        translation_o.value=d[match_slot].data<<(int'(d[match_slot].va[2:0])*8);
      end else counters_d.stale_returns++;
    end
    if(!xv_d)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].va_valid&&!d[i].pa_valid&&!d[i].xrequested&&!d[i].fault)
        if(selected<0||d[i].token<d[selected].token)selected=i;
      if(selected>=0)begin
        xv_d=1;xreq_d.token=d[selected].token;xreq_d.va=d[selected].va;xreq_d.store=d[selected].store;xreq_d.size=d[selected].size;
        d[selected].xrequested=1;
      end
    end
    if(data_rsp_valid_i)begin
      match_slot=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].token==data_rsp_i.token)match_slot=i;
      if(match_slot>=0)begin
        d[match_slot].completed=1;d[match_slot].completion='0;d[match_slot].completion.valid=1;
        d[match_slot].completion.token=d[match_slot].token;
        d[match_slot].completion.next_pc=d[match_slot].uop.pc+64'(d[match_slot].uop.length);
        if(data_rsp_i.response.error)begin
          d[match_slot].completion.fault=1;d[match_slot].completion.cause=d[match_slot].store?64'd7:64'd5;d[match_slot].completion.tval=d[match_slot].va;
        end else begin
          value=byte_merge(data_rsp_i.response.rdata,d[match_slot].forwarded_word,d[match_slot].forward_mask);
          d[match_slot].completion.mem_valid=1;d[match_slot].completion.mem_addr=d[match_slot].pa;
          d[match_slot].completion.mem_write=d[match_slot].store;d[match_slot].completion.mem_mask=d[match_slot].mask;
          d[match_slot].completion.mem_rdata=d[match_slot].store?64'b0:value;
          d[match_slot].completion.mem_wdata=d[match_slot].data<<(int'(d[match_slot].pa[2:0])*8);
          d[match_slot].completion.value=d[match_slot].store?64'b0:extend_load(d[match_slot].uop,value,d[match_slot].pa[2:0]);
        end
      end else counters_d.stale_returns++;
    end
    if(replay_valid_o)begin
      counters_d.replays++;
      replay_o.valid=1;replay_o.kind=3;replay_o.token=replay_token_o;replay_o.pc=replay_pc_o;replay_o.related_token=violation_store;
      if(violation_store!=0)begin
        counters_d.violations++;counters_d.predictor_trains++;
        old_index=index_for(replay_pc_o);new_index=index_for(violation_pc);
        old_set=(ssit_valid_d[old_index]&&ssit_pc_d[old_index]==replay_pc_o)?ssit_set_d[old_index]:old_index;
        new_set=(ssit_valid_d[new_index]&&ssit_pc_d[new_index]==violation_pc)?ssit_set_d[new_index]:new_index;
        if(old_set!=new_set)begin
          for(int k=0;k<SSIT_ENTRIES;k++)if(ssit_valid_d[k]&&ssit_set_d[k]==new_set)ssit_set_d[k]=old_set;
          if(lfst_d[new_set]>lfst_d[old_set])lfst_d[old_set]=lfst_d[new_set];
          lfst_d[new_set]=0;counters_d.predictor_merges++;
        end
        ssit_valid_d[old_index]=1;ssit_pc_d[old_index]=replay_pc_o;ssit_set_d[old_index]=old_set;
        ssit_valid_d[new_index]=1;ssit_pc_d[new_index]=violation_pc;ssit_set_d[new_index]=old_set;
        if(violation_store>lfst_d[old_set])lfst_d[old_set]=violation_store;
      end else counters_d.snoop_replays++;
    end
    if(!rv_d&&!issue_o&&!replay_valid_o)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&!d[i].executed&&!d[i].fault&&d[i].pa_valid)pending_candidates++;
      search_active_o=1;
      search_cursor_d=(search_cursor_q+32'(SEARCH_PORTS))%32'(ENTRIES);
      if(pending_candidates!=0)search_cycles_d++;
      if(pending_candidates>SEARCH_PORTS)search_limited_d++;
      for(int lane=0;lane<SEARCH_PORTS;lane++)begin
        candidate=int'((search_cursor_q+32'(lane))%32'(ENTRIES));
        search_mask_o[candidate]=1;
        if(d[candidate].valid&&!d[candidate].executed&&!d[candidate].fault&&d[candidate].pa_valid)begin
        search_candidates_d++;
        wait_load=0;unknown=0;forwarding=0;value=0;source='0;
        barrier=barrier_valid_i&&barrier_token_i<d[candidate].token;
        // CPU15_MUTATION_ANCHOR_STORE_FORMATION: held rv_q is unchanged.
        if(d[candidate].store)wait_load=!live_i[candidate].head||!d[candidate].data_valid||value_prediction_store_block_i;
        else begin
          if(!cacheable(d[candidate].pa)&&!live_i[candidate].head)wait_load=1;
          for(int s=0;s<ENTRIES;s++)if(d[s].valid&&d[s].store&&d[s].token<d[candidate].token)begin
            if(!d[s].pa_valid)begin
              unknown=1;
              if(policy_i==MEM_CONSERVATIVE||(policy_i==MEM_STORE_SET&&d[candidate].predicted_store==d[s].token))begin
                wait_load=1;if(policy_i==MEM_STORE_SET)counters_d.predicted_waits++;
              end
            end else if(!d[s].fault&&d[s].pa[63:3]==d[candidate].pa[63:3])begin
              for(int b=0;b<8;b++)if(d[s].mask[b]&&d[s].token>source[b])begin
                source[b]=d[s].token;forwarding[b]=d[s].data_valid;
                value[b*8+:8]=8'(d[s].data>>(8*(b-int'(d[s].pa[2:0]))));
              end
            end
          end
          for(int b=0;b<8;b++)if(source[b]!=0&&!forwarding[b])begin wait_load=1;counters_d.data_waits++;end
        end
        if(!wait_load&&!barrier&&(selected<0||d[candidate].token<d[selected].token))begin
          selected=candidate;selected_forwarding=forwarding;selected_value=value;
          selected_source=source;selected_unknown=unknown;
        end
        end
      end
      if(selected>=0)begin
        // Select the metadata produced by the winning finite lane; no second
        // unbounded selected-load dependency/forwarding search is instantiated.
        forwarding=selected_forwarding;value=selected_value;
        source=selected_source;unknown=selected_unknown;
        d[selected].forward_mask=forwarding;d[selected].forwarded_word=value;d[selected].byte_source=source;d[selected].unknown_older=unknown;
        if(!d[selected].store&&forwarding==8'hff)begin
          d[selected].executed=1;d[selected].completed=1;issue_o=1;issue_token_o=d[selected].token;
          d[selected].completion='0;d[selected].completion.valid=1;d[selected].completion.token=d[selected].token;
          d[selected].completion.next_pc=d[selected].uop.pc+64'(d[selected].uop.length);
          d[selected].completion.value=extend_load(d[selected].uop,value,d[selected].pa[2:0]);
          d[selected].completion.mem_valid=1;d[selected].completion.mem_addr=d[selected].pa;
          d[selected].completion.mem_mask=d[selected].mask;d[selected].completion.mem_rdata=value;
          counters_d.loads++;counters_d.forwarded++;if(unknown)counters_d.unknown_bypasses++;
          event_o.valid=1;event_o.token=d[selected].token;event_o.pc=d[selected].uop.pc;event_o.pa=d[selected].pa;
          event_o.forwarded=1;event_o.mask=d[selected].mask;event_o.forward_mask=forwarding;event_o.byte_source=source;event_o.value=value;
          event_o.unknown_older=unknown;event_o.head=live_i[selected].head;
        end else begin
          rv_d=1;req_d='0;req_d.token=d[selected].token;req_d.request.addr=d[selected].pa;
          req_d.request.kind=d[selected].store?MEM_WRITE:MEM_READ;req_d.request.size=d[selected].size;
          req_d.request.wdata=d[selected].data<<(int'(d[selected].pa[2:0])*8);req_d.request.wstrb=d[selected].store?d[selected].mask:8'b0;
        end
      end
    end
    // Faults enter the same result/retirement machinery, with no external effect.
    if(!issue_o&&!replay_valid_o)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].fault&&!d[i].executed)
        if(selected<0||d[i].token<d[selected].token)selected=i;
      if(selected>=0)begin
        d[selected].executed=1;d[selected].completed=1;issue_o=1;issue_token_o=d[selected].token;
        d[selected].completion='0;d[selected].completion.valid=1;d[selected].completion.token=d[selected].token;
        d[selected].completion.fault=1;d[selected].completion.cause=d[selected].cause;d[selected].completion.tval=d[selected].tval;
        d[selected].completion.next_pc=d[selected].uop.pc;
      end
    end
    if(!result_d.valid)begin
      selected=-1;
      for(int i=0;i<ENTRIES;i++)if(d[i].valid&&d[i].completed&&!d[i].sent&&(!replay_valid_o||d[i].token<replay_token_o))
        if(selected<0||d[i].token<d[selected].token)selected=i;
      if(selected>=0)begin
        result_d=d[selected].completion;d[selected].sent=1;
        completion_o.valid=1;completion_o.kind=2;completion_o.token=d[selected].token;completion_o.pc=d[selected].uop.pc;
        completion_o.pa=d[selected].pa;completion_o.fault=d[selected].completion.fault;completion_o.cause=d[selected].completion.cause;completion_o.tval=d[selected].completion.tval;completion_o.store=d[selected].store;completion_o.mask=d[selected].completion.mem_mask;
        completion_o.forward_mask=d[selected].forward_mask;completion_o.byte_source=d[selected].byte_source;
        completion_o.forwarded=d[selected].forward_mask!=0;completion_o.partial=d[selected].forward_mask!=0&&d[selected].forward_mask!=8'hff;
        completion_o.value=d[selected].store?d[selected].completion.mem_wdata:d[selected].completion.mem_rdata;
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      for(int i=0;i<ENTRIES;i++)q[i]<='0;
      for(int i=0;i<SSIT_ENTRIES;i++)begin ssit_pc_q[i]<=0;ssit_set_q[i]<=i;lfst_q[i]<=0;end
      search_cursor_q<=0;search_cycles_q<=0;search_candidates_q<=0;search_limited_q<=0;
      ssit_valid_q<='0;age_q<=0;xreq_q<='0;xv_q<=0;req_q<='0;rv_q<=0;result_q<='0;counters_q<='0;
    end else begin
      for(int i=0;i<ENTRIES;i++)q[i]<=d[i];
      for(int i=0;i<SSIT_ENTRIES;i++)begin ssit_pc_q[i]<=ssit_pc_d[i];ssit_set_q[i]<=ssit_set_d[i];lfst_q[i]<=lfst_d[i];end
      search_cursor_q<=search_cursor_d;search_cycles_q<=search_cycles_d;search_candidates_q<=search_candidates_d;search_limited_q<=search_limited_d;
`ifndef SYNTHESIS
      assert($countones(search_mask_o)<=SEARCH_PORTS)else $fatal(1,"CPU14_SEARCH_QUOTA");
`endif
      ssit_valid_q<=ssit_valid_d;age_q<=age_d;xreq_q<=xreq_d;xv_q<=xv_d;req_q<=req_d;rv_q<=rv_d;result_q<=result_d;counters_q<=counters_d;
      if(result_q.valid&&result_ready_i)result_q.valid<=0;
`ifndef SYNTHESIS
      if(data_valid_o&&data_ready_i&&data_req_o.request.kind==MEM_WRITE)begin
        logic found;found=0;
        for(int i=0;i<ENTRIES;i++)if(live_i[i].valid&&live_i[i].head&&live_i[i].token==data_req_o.token)found=1;
        assert(found)else $fatal(1,"CPU14_MEMORY_STORE_HEAD");
      end
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)translate_valid_o&&!translate_ready_i|=>translate_valid_o&&$stable(translate_req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)data_valid_o&&!data_ready_i|=>data_valid_o&&$stable(data_req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)result_o.valid&&!result_ready_i|=>result_o.valid&&$stable(result_o));
  initial begin
    assert(ENTRIES>=2&&ENTRIES<=32&&SEARCH_PORTS>=1&&SEARCH_PORTS<=ENTRIES&&SSIT_ENTRIES>=2&&SSIT_ENTRIES<=64&&AGING_INTERVAL>=1)else $fatal(1,"CPU14_MEMORY_LSQ_CONFIGURATION");
  end
`endif
endmodule
