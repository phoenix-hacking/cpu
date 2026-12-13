`timescale 1ns/1ps
// One directory home, one bank of each tile's L2, and one LLC slice.
// Only launch reads stable permissions. Publication waits for all probes,
// independent data transfer, and a globally available snoop turn.
module cpu18_directory #(
  parameter logic [2:0] HOME=0, parameter bit LARGE=0
)(
  input logic clk_i,rst_ni,rotate_i,reduced_i,input logic [15:0] epoch_i,
  input logic launch_i,grant_i,input logic [2:0] requester_i,input cpu18_pkg::req_t req_i,
  input cpu18_pkg::flow_t flow_i,input cpu18_pkg::packet_t replay_i,
  output logic busy_o,eligible_o,exhausted_o,
  output cpu18_pkg::rsp_t result_o,output cpu18_pkg::event_t event_o,
  output cpu18_pkg::review_t review_o
);
  import cpu18_pkg::*;
  meta_t directory[4],prior,updated;
  work_t plan,job;
  logic [17:0] serial;
  logic [19:0] line,review_line;
  logic [1:0] idx;
  logic match,needs,fetch,exclusive,hit,evict,install,wb,fill,drop,valid_review;
  mask_t self,probe,ack,waiting;
  logic data_fire,discard;
  key_t echo[8];
  line_t snapshot[8],routed[8],home_data,beat,latest,previous,final_line,backing,clean;
  copy_t current[8];
  assign line=busy_o ? job.key.line : req_i.addr[23:4];
  assign idx=cache_slot(line,reduced_i);
  assign prior=directory[idx];
  assign self=8'd1<<requester_i;
  assign match=prior.valid && prior.line==line;
  assign needs=req_i.op inside {GETS,GETM};

  always_comb begin
    plan='0;
    plan.req=req_i;
    plan.key='{epoch_i,serial[17:2],serial[1:0],HOME,requester_i,line,req_i.tag,req_i.hart};
    plan.target=line;
    plan.source=prior.owner;
    if(prior.valid && !match && needs) begin
      plan.replace_line=1;
      plan.target=prior.line;
      plan.probes=prior.copies;
    end else if(match) case(req_i.op)
      GETS: if(prior.modified && prior.owner!=requester_i) begin
        plan.probes=prior.copies;
        plan.downgrade=1;
      end
      GETM: plan.probes=prior.copies & ~self;
      PUTS,PUTM: plan.probes=prior.copies & self;
      RECALL: plan.probes=prior.copies;
      default: ;
    endcase
    plan.need_data=prior.modified && plan.probes[prior.owner];
    plan.direct=plan.need_data && !plan.replace_line && needs && req_i.direct;
  end

  cpu18_dir_mshr transient(
    .clk_i,.rst_ni(rst_ni && !rotate_i),.launch_i,.grant_i,.plan_i(plan),.flow_i,.replay_i,
    .echo_i(echo),.snapshot_i(snapshot),.busy_o,.eligible_o,.exhausted_o,
    .sequence_o(serial),.work_o(job),.discard_o(discard),.data_fire_o(data_fire),
    .probe_o(probe),.ack_o(ack),.waiting_o(waiting),.beat_o(beat),.home_data_o(home_data));
  assign fetch=job.req.op inside {GETS,GETM};
  assign exclusive=job.req.op==GETM;
  assign evict=job.req.op inside {PUTM,PUTS,RECALL};
  assign latest=job.direct ? routed[job.key.src] : home_data;
  always_comb begin
    previous=hit ? clean : backing;
    if(job.need_data && !job.replace_line) previous=latest;
    else if(match && prior.copies[job.key.src]) previous=current[job.key.src].data;
    final_line=exclusive ? written(previous,job.req) : previous;
    updated=prior;
    if(fetch) begin
      if(!match) updated='0;
      updated.valid=1;
      updated.line=line;
      if(exclusive) begin
        updated.copies=8'd1<<job.key.src;
        updated.modified=1;
        updated.owner=job.key.src;
      end else begin
        updated.copies[job.key.src]=1;
        if(job.downgrade) updated.modified=0;
      end
    end else if(evict && match) begin
      updated.copies=prior.copies & ~job.probes;
      if(job.need_data) updated.modified=0;
      if(job.req.op==RECALL) updated='0;
    end
    if(!updated.modified) updated.owner=0;
    result_o='0;
    result_o.key=job.key;
    result_o.sc_success=exclusive && job.req.atomic && job.req.funct==3;
    if(fetch) result_o.data=job.req.atomic ? previous : final_line;
  end
  // Modified-to-modified transfer keeps backing memory stale. A downgrade,
  // replacement or owner withdrawal restores it before the next lookup.
  assign wb=grant_i && job.need_data && (job.replace_line || !exclusive);
  // A write allocates a non-authoritative backing snapshot. Its data can
  // be dropped independently while the modified owner remains tracked.
  assign fill=grant_i && ((fetch && (!updated.modified || exclusive)) ||
              (match && job.req.op inside {PUTS,PUTM} && job.need_data));
  assign drop=grant_i && (match && job.req.op inside {DROP_DATA,RECALL});
  assign install=grant_i && fetch;
  cpu18_llc_slice #(.LARGE(LARGE)) slice(.clk_i,.rst_ni,.reduced_i,.lookup_i(line),.review_i(review_line),
    .write_line_i(job.target),.write_i(wb),.fill_i(fill),.drop_i(drop),
    .write_data_i(latest),.fill_data_i(exclusive ? backing : previous),.backing_o(backing),
    .hit_data_o(clean),.hit_o(hit),.review_hit_o(review_o.llc_valid),
    .review_data_o(review_o.llc),.review_backing_o(review_o.backing));
  for(genvar i=0;i<8;i++) begin: private_banks
    cpu18_l2_private bank(.clk_i,.rst_ni,.set_i(idx),.review_set_i(cache_slot(review_line,reduced_i)),
      .probe_i(probe[i]),.downgrade_i(job.downgrade),.key_i(job.key),
      .install_i(install && job.key.src==i),.dirty_i(updated.modified),.line_i(final_line),
      .direct_i(data_fire && job.direct && job.key.src==i),.transfer_i(beat),
      .echo_o(echo[i]),.snapshot_o(snapshot[i]),.forward_o(routed[i]),
      .current_o(current[i]),.review_o(review_o.l2[i]));
  end
  assign review_o.valid=valid_review;
  assign review_o.meta=directory[cache_slot(review_line,reduced_i)];
  always_comb begin
    event_o='0;
    event_o.start=launch_i; event_o.busy=busy_o; event_o.grant=grant_i;
    event_o.discard=discard; event_o.got_data=data_fire; event_o.forward=data_fire && job.direct;
    event_o.eligible=eligible_o;
    event_o.work=busy_o ? job : plan;
    event_o.probe=probe; event_o.ack=ack; event_o.waiting=waiting;
    event_o.received=beat; event_o.before_state=prior; event_o.llc_hit=hit;
    event_o.old_mem=backing;
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      for(int i=0;i<4;i++) directory[i]<='0;
      valid_review<=0; review_line<=0;
    end else begin
      valid_review<=grant_i;
      if(grant_i) begin
        directory[idx]<=updated;
        review_line<=line;
      end
    end
  end
`ifndef SYNTHESIS
  always @(posedge clk_i) if(rst_ni) begin
    if(launch_i && !LARGE) assert(req_i.addr[23:12]==0);
    if(launch_i && prior.modified)
      assert(prior.copies==(8'd1<<prior.owner)) else $fatal(1,"C18_SINGLE_WRITER");
    for(int i=0;i<8;i++) if(probe[i])
      assert(current[i].valid && current[i].line==job.target) else $fatal(1,"C18_FALSE_PROBE");
  end
`endif
endmodule
