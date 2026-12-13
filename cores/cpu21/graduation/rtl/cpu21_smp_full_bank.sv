`timescale 1ns/1ps
// One reservation covers lookup, dirty eviction, fill and the grant.
// The directory cannot admit the next job during that interval.
module cpu21_smp_full_bank(
  input logic clk_i,rst_ni,rotate_i,adaptive_i,
  input logic [3:0] home_i,input logic free_i,accept_i,commit_i,
  input cpu21_smp_net_pkg::msg_t incoming_i,job_i,
  input cpu21_mesh_pkg::line_t merged_i,
  output logic available_o,done_o,fault_o,
  output logic mem_valid_o,input logic mem_ready_i,output cpu21_pkg::req_t mem_req_o,
  input logic mem_reply_i,input cpu21_pkg::rsp_t mem_rsp_i,
  output cpu21_mesh_pkg::line_t old_o,
  output logic idle_o,output cpu21_mesh_pkg::pmu_t pmu_o
);
  import cpu21_mesh_pkg::*;
  typedef enum logic [2:0] {EMPTY,LOOKUP,EVICT,WAIT_WB,FETCH,WAIT_RD,HOLD,INSTALL} phase_t;
  phase_t phase;
  logic speculative,owner;
  logic [15:0] key;
  logic [3:0] signature;
  logic [23:0] ticket;
  wire fill=phase==INSTALL;
  wire [15:0] incoming={incoming_i.data[0][35:24],incoming_i.data[0][11:8]};
  wire [15:0] current={job_i.data[0][35:24],job_i.data[0][11:8]};
  wire incoming_load=incoming_i.hdr.kind==cpu21_smp_net_pkg::READ && !incoming_i.data[0][41];
  wire normal=job_i.hdr.kind==cpu21_smp_net_pkg::READ && !job_i.data[0][41];
  logic [11:0] page;
  wire change=accept_i && incoming[15:4]!=page;
  logic [15:0] resident;
  logic [1:0] pending;
  logic claim;
  req_t req,fill_req;
  hint_t hint;
  config_t cfg;
  event_t feedback;
  wire [63:0] payload=merged_i[64*job_i.data[0][3]+:64];
  // Only permit a physical pointer into this exact RAM page. Normalize
  // its page number for the common 4 KiB helper and restore it on fill.
  wire same=payload[63:12]=={40'h80,page};
  always_comb begin
    cfg='0;cfg.engines=adaptive_i ? 4'b1111 : 0;
    cfg.readable='1;cfg.normal='1;cfg.ship=adaptive_i;
    cfg.partitioned=adaptive_i;cfg.quota0=2;
    req='0;req.tag=incoming[3:0];req.domain=incoming_i.hdr.hart;
    req.signature=incoming_i.hdr.src;
  end
  /* verilator lint_off PINCONNECTEMPTY */
  cpu21_smp_pointer pointer(.clk_i,.rst_ni,.flush_i(rotate_i || change),.enabled_i(adaptive_i),
    .read_i(commit_i && normal && same),.domain_i(job_i.hdr.hart),.home_i,
    .source_i(current[3:0]),.value_i({52'h80001,payload[11:0]}),.allowed_i('1),.version_i(0),
    .hint_o(hint),.continuation_o(),.cycle_o(),.exhausted_o());
  cpu21_mesh_prefetch manager(.clk_i,.rst_ni,.home_i,.cfg_i(cfg),.flush_i(rotate_i || change),
    // A lock prevents fills. Only an accepted operation may claim a
    // pending address. The receiver bus can change while backpressured.
    .service_i(free_i && available_o),.busy_i(accept_i),.demand_i(accept_i && incoming_load),
    .req_i(req),.hint_i(hint),.resident_i(resident),.fill_o(claim),.fill_req_o(fill_req),
    .feedback_o(feedback),.pending_o(pending));
  assign available_o=phase==EMPTY;
  assign idle_o=pending==0 && available_o;
  assign done_o=phase==HOLD;

  line_t data[4];
  logic [11:0] high[4];
  meta_t [3:0] meta;
  ages_t ages,aged;
  logic [3:0] valid,owners,eligible,matching;
  logic [1:0] victim,way,insertion;
  always_comb begin
    resident=0;
    for(int w=0;w<4;w++) begin
      valid[w]=meta[w].valid;owners[w]=meta[w].domain;
      if(meta[w].valid && high[w]==page) resident[meta[w].tag]=1;
      matching[w]=meta[w].valid && {high[w],meta[w].tag}==key;
    end
    way=victim;
    for(int w=0;w<4;w++) if(matching[w]) way=2'(w);
  end
  // Replacement state is stable throughout both DRAM round trips.
  wire [15:0] old_key={high[victim],meta[victim].tag};
  always_comb begin
    mem_valid_o=phase==EVICT || phase==FETCH;
    mem_req_o='0;
    mem_req_o.write=phase==EVICT || phase==WAIT_WB;
    mem_req_o.key.hart={2'b0,home_i};
    mem_req_o.key.domain=mem_req_o.write ? 2'd2 : {1'b0,speculative};
    mem_req_o.key.generation=ticket[23:8];
    mem_req_o.key.tid=ticket[7:0];
    mem_req_o.addr={8'h80,mem_req_o.write ? old_key : key,home_i,4'b0};
    mem_req_o.mask='1;mem_req_o.len=16;
    if(mem_req_o.write) mem_req_o.data=data[victim];
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      phase<=EMPTY;speculative<=0;owner<=0;signature<=0;key<=0;
      old_o<=0;ticket<=0;fault_o<=0;
    end else begin
      if(mem_reply_i) begin
        if(!(phase inside {WAIT_RD,WAIT_WB}) || mem_rsp_i.error ||
           mem_rsp_i.key!=mem_req_o.key || &ticket) fault_o<=1;
        ticket<=ticket+1'b1;
      end
      if((rotate_i && !idle_o) || (commit_i && !done_o) || (accept_i && !available_o)) fault_o<=1;
      case(phase)
        EMPTY: if(accept_i || claim) begin
          speculative<=claim;
          owner<=claim ? fill_req.domain : incoming_i.hdr.hart;
          signature<=claim ? 0 : incoming_i.hdr.src;
          key<=claim ? {page,fill_req.tag} : incoming;
          phase<=LOOKUP;
        end
        LOOKUP: if(|matching) begin
          if(speculative) fault_o<=1;
          old_o<=data[way];phase<=HOLD;
        end else phase<=meta[victim].valid && meta[victim].dirty ? EVICT : FETCH;
        EVICT: if(mem_ready_i) phase<=WAIT_WB;
        WAIT_WB: if(mem_reply_i) phase<=FETCH;
        FETCH: if(mem_ready_i) phase<=WAIT_RD;
        WAIT_RD: if(mem_reply_i) begin
          old_o<=mem_rsp_i.data;phase<=speculative ? INSTALL : HOLD;
        end
        HOLD: if(commit_i) phase<=EMPTY;
        INSTALL: phase<=EMPTY;
        default: fault_o<=1;
      endcase
    end
  end
  cpu21_mesh_partition split(.partitioned_i(cfg.partitioned),.domain_i(owner),.quota0_i(cfg.quota0),
    .valid_i(valid),.owners_i(owners),.eligible_o(eligible));
  cpu21_mesh_rrip rrip(.valid_i(valid),.eligible_i(eligible),.ages_i(ages),.victim_o(victim),.aged_o(aged));
  wire allocate=(fill || commit_i) && !(|matching) && |eligible;
  wire train=allocate && meta[victim].valid && meta[victim].train && cfg.ship;
  cpu21_mesh_ship ship(.clk_i,.rst_ni,.domain_i(owner),.signature_i(signature),.train_i(train),
    .origin_i(meta[victim]),.insertion_o(insertion),.table_o());
  /* verilator lint_on PINCONNECTEMPTY */
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin meta<='0;ages<=0;page<=0;pmu_o<='0;end
    else begin
      if(accept_i) page<=incoming[15:4];
      if(allocate) begin
        data[victim]<=fill ? old_o : merged_i;high[victim]<=key[15:4];
        meta[victim]<='{1'b1,!fill && job_i.data[0][20],owner,1'b0,cfg.ship && !fill,fill,signature,key[3:0]};
        for(int w=0;w<4;w++)
          ages[w]<=victim==2'(w) ? (fill ? 2'd3 : cfg.ship ? insertion : 2'd2) : aged[w];
        if(meta[victim].valid && meta[victim].prefetched) pmu_o.unused<=pmu_o.unused+1;
      end else if(commit_i && |matching) begin
        if(job_i.data[0][20]) meta[way].dirty<=1;
        ages[way]<=0;data[way]<=merged_i;
        meta[way].reused<=1;meta[way].prefetched<=0;
        if(meta[way].prefetched) pmu_o.useful<=pmu_o.useful+1;
        pmu_o.hits<=pmu_o.hits+1;
      end
      if(commit_i) pmu_o.accesses<=pmu_o.accesses+1;
      if(mem_ready_i && phase==EVICT) pmu_o.writebacks<=pmu_o.writebacks+1;
      if(train) pmu_o.trained<=pmu_o.trained+1;
      if(feedback.issued) pmu_o.issued<=pmu_o.issued+1;
      if(fill) pmu_o.installed<=pmu_o.installed+1;
      if(feedback.late) pmu_o.late<=pmu_o.late+1;
      pmu_o.canceled<=pmu_o.canceled+32'(feedback.canceled);
`ifndef SYNTHESIS
      if(!accept_i && !rotate_i && adaptive_i && (feedback.late || |feedback.canceled))
        $fatal(1,"G21_PHANTOM_CLAIM");
      if(commit_i && current!=key) $fatal(1,"G21_LOCK");
      if(fill && (!free_i || commit_i || accept_i || !allocate || change)) $fatal(1,"G21_SPEC_CONFLICT");
      if(commit_i && !(|matching || allocate)) $fatal(1,"G21_ALLOCATE");
      if(!$onehot0(matching)) $fatal(1,"G21_TAG_ALIAS");
      if(pmu_o.installed!=pmu_o.useful+pmu_o.unused+
          32'(meta[0].prefetched)+32'(meta[1].prefetched)+32'(meta[2].prefetched)+32'(meta[3].prefetched))
        $fatal(1,"G21_FILL_DEBT");
      if(pmu_o.issued!=pmu_o.installed+pmu_o.canceled+pmu_o.late+$countones(pending)+32'(speculative && phase!=EMPTY))
        $fatal(1,"G21_PREFETCH_DEBT");
`endif
    end
  end
endmodule
