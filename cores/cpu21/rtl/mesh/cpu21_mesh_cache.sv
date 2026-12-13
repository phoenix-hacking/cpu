`timescale 1ns/1ps
module cpu21_mesh_cache(
  input logic clk_i,rst_ni,input cpu21_mesh_pkg::config_t cfg_i,
  input logic valid_i,prefetch_i,
  input cpu21_mesh_pkg::line_t fetched_i,output cpu21_mesh_pkg::line_t victim_data_o,output logic victim_dirty_o,input cpu21_mesh_pkg::req_t req_i,
  output cpu21_mesh_pkg::event_t event_o,
  output cpu21_mesh_pkg::ages_t ages_o,output cpu21_mesh_pkg::meta_t [3:0] meta_o,
  output logic [15:0][1:0] table_o,output logic [15:0] resident_o
);
  import cpu21_mesh_pkg::*;
  line_t data[4],updated;
  logic [15:0] ghost;
  logic [3:0] valid,owners,eligible,matching;
  logic [1:0] victim,way,insertion;
  ages_t aged;
  meta_t old;
  logic hit,allocate,evict,training;
  for(genvar i=0;i<4;i++) begin: tags
    assign valid[i]=meta_o[i].valid;
    assign owners[i]=meta_o[i].domain;
    assign matching[i]=valid[i] && meta_o[i].tag==req_i.tag;
  end
  always_comb begin
    resident_o='0;
    for(int w=0;w<4;w++) if(valid[w]) resident_o[meta_o[w].tag]=1;
  end
  cpu21_mesh_partition partition(.partitioned_i(cfg_i.partitioned),.domain_i(req_i.domain),
    .quota0_i(cfg_i.quota0),.valid_i(valid),.owners_i(owners),.eligible_o(eligible));
  cpu21_mesh_rrip policy(.valid_i(valid),.eligible_i(eligible),.ages_i(ages_o),.victim_o(victim),.aged_o(aged));
  cpu21_mesh_ship ship(.clk_i,.rst_ni,.domain_i(req_i.domain),.signature_i(req_i.signature),
    .train_i(training),.origin_i(old),.insertion_o(insertion),.table_o);
  always_comb begin
    way=victim;
    for(int w=0;w<4;w++) if(matching[w]) way=2'(w);
    old=meta_o[way];
    hit=|matching;
    allocate=valid_i && !hit && !req_i.invalidate && |eligible;
    evict=(allocate && old.valid) || (valid_i && hit && req_i.invalidate);
    training=evict && allocate && cfg_i.ship && old.train;
    event_o='0;
    event_o.valid=valid_i;
    event_o.tag=req_i.tag;
    event_o.victim=old.tag;
    event_o.way=way;
    event_o.prefetch=prefetch_i;
    event_o.hit=hit;
    event_o.allocate=allocate;
    event_o.evict=evict;
    event_o.training=training;
    event_o.writeback=evict && old.dirty;
    victim_data_o=data[way];
    victim_dirty_o=old.valid && old.dirty;
    event_o.old_data=hit ? data[way] : fetched_i;
    event_o.useful=valid_i && !prefetch_i && hit && !req_i.invalidate && old.prefetched;
    event_o.unused=evict && old.prefetched;
    event_o.pollution=valid_i && !prefetch_i && !req_i.invalidate && !hit && ghost[req_i.tag];
    updated=event_o.old_data;
    for(int b=0;b<16;b++) if(req_i.mask[b]) updated[8*b+:8]=req_i.data[8*b+:8];
    if(req_i.add) updated[64*req_i.upper+:64]=event_o.old_data[64*req_i.upper+:64]+
                                             req_i.data[64*req_i.upper+:64];
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      meta_o<='0;
      ages_o<='0;
      ghost<='0;
    end else if(valid_i) begin
`ifndef SYNTHESIS
      assert($onehot0(matching));
`endif
      if(evict && prefetch_i && !old.prefetched) ghost[old.tag]<=1;
      if(allocate || !prefetch_i) ghost[req_i.tag]<=0;
      if(req_i.invalidate) begin
        if(hit) begin meta_o[way]<='0; ages_o[way]<=0; end
      end else if(allocate) begin
        meta_o[way]<='{1'b1,|req_i.mask,req_i.domain,1'b0,cfg_i.ship && !prefetch_i,
                       prefetch_i,req_i.signature,req_i.tag};
        data[way]<=updated;
        for(int w=0;w<4;w++)
          ages_o[w]<=way==2'(w) ? (prefetch_i ? 2'd3 : cfg_i.ship ? insertion : 2'd2) : aged[w];
      end else if(hit && !prefetch_i) begin
        ages_o[way]<=0;
        meta_o[way].dirty<=old.dirty || |req_i.mask;
        meta_o[way].prefetched<=0;
        meta_o[way].reused<=1;
        data[way]<=updated;
      end
    end
  end
endmodule
