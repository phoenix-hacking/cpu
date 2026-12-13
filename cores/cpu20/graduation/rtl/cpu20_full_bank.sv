`timescale 1ns/1ps
// A four-way, full-tag data cache behind each striped 16 MiB home.
// The home lock covers lookup through grant. Each store updates the
// cache and the backing mirror together. Dirty permission is private.
module cpu20_full_bank(
  input logic clk_i,rst_ni,rotate_i,adaptive_i,
  input logic [3:0] home_i,input logic free_i,accept_i,commit_i,
  input cpu20_net_pkg::msg_t incoming_i,job_i,
  input cpu20_pkg::line_t merged_i,ram_i,
  output logic [15:0] word_o,output cpu20_pkg::line_t old_o,
  output logic idle_o,output cpu20_pkg::pmu_t pmu_o
);
  import cpu20_pkg::*;
  wire [15:0] incoming={incoming_i.data[0][35:24],incoming_i.data[0][11:8]};
  wire [15:0] current={job_i.data[0][35:24],job_i.data[0][11:8]};
  wire incoming_load=incoming_i.hdr.kind==cpu20_net_pkg::READ && !incoming_i.data[0][41];
  wire normal=job_i.hdr.kind==cpu20_net_pkg::READ && !job_i.data[0][41];
  logic [11:0] page;
  wire change=accept_i && incoming[15:4]!=page;
  logic [15:0] resident;
  logic [1:0] pending;
  logic fill;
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
  cpu20_pointer pointer(.clk_i,.rst_ni,.flush_i(rotate_i || change),.enabled_i(adaptive_i),
    .read_i(commit_i && normal && same),.domain_i(job_i.hdr.hart),.home_i,
    .source_i(current[3:0]),.value_i({52'h80001,payload[11:0]}),.allowed_i('1),.version_i(0),
    .hint_o(hint),.continuation_o(),.cycle_o(),.exhausted_o());
  cpu20_prefetch manager(.clk_i,.rst_ni,.home_i,.cfg_i(cfg),.flush_i(rotate_i || change),
    // A lock prevents fills. Only an accepted operation may claim a
    // pending address. The receiver bus can change while backpressured.
    .service_i(free_i),.busy_i(accept_i),.demand_i(accept_i && incoming_load),
    .req_i(req),.hint_i(hint),.resident_i(resident),.fill_o(fill),.fill_req_o(fill_req),
    .feedback_o(feedback),.pending_o(pending));
  assign idle_o=pending==0;
  assign word_o=accept_i ? incoming : {page,fill_req.tag};

  line_t data[4];
  logic [11:0] high[4];
  meta_t [3:0] meta;
  ages_t ages,aged;
  logic [3:0] valid,owners,eligible,lookup,matching;
  logic [1:0] victim,way,insertion;
  wire [15:0] key=fill ? word_o : current;
  wire owner=fill ? fill_req.domain : job_i.hdr.hart;
  wire [3:0] signature=fill ? 4'd0 : job_i.hdr.src;
  always_comb begin
    resident=0;
    for(int w=0;w<4;w++) begin
      valid[w]=meta[w].valid;owners[w]=meta[w].domain;
      if(meta[w].valid && high[w]==page) resident[meta[w].tag]=1;
      lookup[w]=meta[w].valid && {high[w],meta[w].tag}==incoming;
    end
  end
  always_comb begin
    for(int w=0;w<4;w++) begin
      matching[w]=meta[w].valid && {high[w],meta[w].tag}==key;
    end
  end
  always_comb begin
    old_o=ram_i;way=victim;
    for(int w=0;w<4;w++) begin
      if(lookup[w]) old_o=data[w];
      if(matching[w]) way=2'(w);
    end
  end
  cpu20_partition split(.partitioned_i(cfg.partitioned),.domain_i(owner),.quota0_i(cfg.quota0),
    .valid_i(valid),.owners_i(owners),.eligible_o(eligible));
  cpu20_rrip rrip(.valid_i(valid),.eligible_i(eligible),.ages_i(ages),.victim_o(victim),.aged_o(aged));
  wire allocate=(fill || commit_i) && !(|matching) && |eligible;
  wire train=allocate && meta[victim].valid && meta[victim].train && cfg.ship;
  cpu20_ship ship(.clk_i,.rst_ni,.domain_i(owner),.signature_i(signature),.train_i(train),
    .origin_i(meta[victim]),.insertion_o(insertion),.table_o());
  /* verilator lint_on PINCONNECTEMPTY */
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin meta<='0;ages<=0;page<=0;pmu_o<='0;end
    else begin
      if(accept_i) page<=incoming[15:4];
      if(allocate) begin
        data[victim]<=fill ? ram_i : merged_i;high[victim]<=key[15:4];
        meta[victim]<='{1'b1,1'b0,owner,1'b0,cfg.ship && !fill,fill,signature,key[3:0]};
        for(int w=0;w<4;w++)
          ages[w]<=victim==2'(w) ? (fill ? 2'd3 : cfg.ship ? insertion : 2'd2) : aged[w];
        if(meta[victim].valid && meta[victim].prefetched) pmu_o.unused<=pmu_o.unused+1;
      end else if(commit_i && |matching) begin
        ages[way]<=0;data[way]<=merged_i;
        meta[way].reused<=1;meta[way].prefetched<=0;
        if(meta[way].prefetched) pmu_o.useful<=pmu_o.useful+1;
        pmu_o.hits<=pmu_o.hits+1;
      end
      if(commit_i) pmu_o.accesses<=pmu_o.accesses+1;
      if(train) pmu_o.trained<=pmu_o.trained+1;
      if(feedback.issued) pmu_o.issued<=pmu_o.issued+1;
      if(fill) pmu_o.installed<=pmu_o.installed+1;
      if(feedback.late) pmu_o.late<=pmu_o.late+1;
      pmu_o.canceled<=pmu_o.canceled+32'(feedback.canceled);
`ifndef SYNTHESIS
      if(!accept_i && !rotate_i && adaptive_i && (feedback.late || |feedback.canceled))
        $fatal(1,"G20_PHANTOM_CLAIM");
      if(accept_i && |lookup && old_o!=ram_i) $fatal(1,"G20_MIRROR");
      if(fill && (!free_i || commit_i || accept_i || !allocate || change)) $fatal(1,"G20_SPEC_CONFLICT");
      if(commit_i && !(|matching || allocate)) $fatal(1,"G20_ALLOCATE");
      if(!$onehot0(matching) || !$onehot0(lookup)) $fatal(1,"G20_TAG_ALIAS");
      if(pmu_o.installed!=pmu_o.useful+pmu_o.unused+
          32'(meta[0].prefetched)+32'(meta[1].prefetched)+32'(meta[2].prefetched)+32'(meta[3].prefetched))
        $fatal(1,"G20_FILL_DEBT");
      if(pmu_o.issued!=pmu_o.installed+pmu_o.canceled+pmu_o.late+$countones(pending))
        $fatal(1,"G20_PREFETCH_DEBT");
`endif
    end
  end
endmodule
