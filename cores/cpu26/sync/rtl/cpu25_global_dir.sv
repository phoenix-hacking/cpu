`timescale 1ns/1ps
// A home locks a complete RRIP set through recall, writeback and refill.
// Global metadata names domains only. Modified data resides in the local
// directory until its last private acknowledgement returns.
module cpu25_global_dir import cpu22_pkg::*; #(
  parameter int T=64,parameter int HOME=0,parameter bit BROADCAST=0
)(
  input logic clk,rst_n,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,
  output logic corrected_o,stop_o,output line_id_t error_line_o,input logic valid_i,output logic free_o,
  input packet_t packet_i,input logic sc_ok_i,
  output logic probe_valid_o,input logic probe_ready_i,probe_arrived_i,
  output cpu25_pkg::probe_t probe_o,input cpu25_pkg::probe_t probe_i,
  output logic supply_valid_o,input logic supply_ready_i,supply_arrived_i,
  output cpu25_pkg::supply_t supply_o,input cpu25_pkg::supply_t supply_i,
  input logic flush_i,output logic flushed_o,
  input logic [3:0] progress_i,return_i,input logic turn_i,
  output logic [T-1:0] snoop_o,output line_id_t snoop_line_o,
  output logic mem_valid_o,input logic mem_ready_i,output transfer_t mem_o,
  input logic reply_i,input line_t data_i,
  output event_t event_o,output counters_t pmu_o,
  output logic [3:0] pending_o,acks_o,dirty_o,
  output logic [T-1:0] copies_o,output logic probing_o
);
  localparam int W=T/4;
  typedef enum logic [3:0] {IDLE,ROUTE,LOOK,START,RECALL,WRITEBACK,WAIT_W,
                            READ,WAIT_R,INSTALL,SCAN,NEXT_SLOT,FINISH} phase_t;
  phase_t state;
  packet_t job;
  line_id_t tags[16];
  logic [143:0] clean[16],selected;
  line_t decoded,current,merged;
  logic [15:0] tag_par,domains_par;
  logic job_par,ce,ue,poisoned,bad_tag,metadata_bad;
  logic [3:0] local_bad;
  logic [3:0] domains[16],slot,scan,matching,valid;
  logic [1:0] location[16],way,victim;
  logic [15:0] resident,changed;
  cpu21_mesh_pkg::ages_t ages[4],aged;
  logic [3:0] owed,notice,dirty,found;
  logic [143:0] payload[4];
  logic [3:0] available;
  logic in_flight;
  assign probe_valid_o=state==START && notice!=0;
  assign probe_o='{notice,invalidate,slot,tags[slot]};
  // A local directory keeps its dirty bytes and permission until the
  // matching aggregate has crossed the return channel.
  always_comb begin
    supply_o.mask=available & return_i & owed;
    supply_o.dirty=supply_o.mask & dirty;
    supply_o.line=tags[slot];
    supply_o.data='0;
    for(int k=0;k<4;k++) if(supply_o.dirty[k]) supply_o.data=payload[k];
    supply_valid_o=state==RECALL && !in_flight && |supply_o.mask;
  end
  always_ff @(posedge clk) begin
    if(!rst_n) in_flight<=0;
    else if(supply_arrived_i) in_flight<=0;
    else if(supply_valid_o && supply_ready_i) in_flight<=1;
  end
  logic sweep,evict,hit,failed,forwarded;
  wire [1:0] set_id=job.req.payload.addr[7:6];
  wire [19:0] line=job.req.payload.addr[23:4];
  wire write_op=writes(job.req.payload);
  wire grant=state==INSTALL && !failed && !stop_o;
  wire from_owner=state==RECALL && |(acks_o & dirty);
  wire from_home=state==START && dirty==0 && (notice==0 || probe_ready_i);
  // The home copy may be stale. Decode exactly the version the
  // protocol consumes, on its handoff edge and before dropping authority.
  always_comb begin
    selected=clean[slot];
    for(int d=0;d<4;d++) if(acks_o[d] && dirty[d]) selected=supply_i.data;
    selected[71:0]^=code_xor_i;
    bad_tag=0;
    for(int i=0;i<16;i++) begin
      bad_tag|=tag_par[i]!=^{resident[i],tags[i],location[i]};
      bad_tag|=domains_par[i]!=^domains[i];
    end
  end
  cpu26_line read_path(.encoded_i(selected),.data_o(decoded),.ce_o(ce),.ue_o(ue));
  assign metadata_bad=(bad_tag ^ parity_xor_i[0]) || ((|local_bad) ^ parity_xor_i[1]) ||
    (job_par!=((^job)^parity_xor_i[2]));
  assign stop_o=rst_n && (poisoned || metadata_bad || ((from_home || from_owner) && ue));
  assign corrected_o=rst_n && !stop_o && (from_home || from_owner) && ce;
  assign error_line_o=metadata_bad ? '0 : tags[slot];
  always_ff @(posedge clk) poisoned<=rst_n && stop_o;
  wire invalidate=evict || write_op;
  wire [T-1:0] requester=T'(1)<<job.tile;
  assign free_o=state==IDLE && !stop_o;
  assign flushed_o=state==FINISH;
  assign probing_o=state==RECALL;
  assign pending_o=owed;
  assign snoop_line_o=tags[slot];
  assign dirty_o=dirty;
  assign notice=(evict || write_op || |dirty) ? (BROADCAST ? 4'hf : domains[slot]) : 0;
  assign merged=write_op ? update_line(current,job.req.payload) : current;
  assign mem_valid_o=!stop_o && (state==READ || state==WRITEBACK);
  always_comb begin
    mem_o='{job.mc,1'b0,line,128'b0};
    if(state==WRITEBACK) mem_o='{location[slot],1'b1,tags[slot],current};
    for(int i=0;i<4;i++) begin
      valid[i]=resident[{set_id,2'(i)}];
      matching[i]=valid[i] && tags[{set_id,2'(i)}]==line;
    end
    way=victim;
    for(int i=0;i<4;i++) if(matching[i]) way=2'(i);
    event_o='0;
    event_o.valid=state==INSTALL && !stop_o;
    event_o.pkt=job;
    event_o.before_data=failed ? '0 : current;
    event_o.after_data=failed ? '0 : merged;
    event_o.write=write_op && !failed && !stop_o;
    event_o.evict=evict;
    event_o.failed=failed;
    event_o.holders=64'(copies_o);
    event_o.domains=domains[slot];
  end
  cpu21_mesh_rrip policy(.valid_i(valid),.eligible_i('1),.ages_i(ages[set_id]),.victim_o(victim),.aged_o(aged));
  for(genvar d=0;d<4;d++) begin: cluster
    assign found[d]=|copies_o[W*d+:W];
    cpu25_local_dir #(.W(W)) local_directory(.clk,.rst_n,.slot_i(slot),
      .request_i(probe_arrived_i && probe_i.mask[d]),.invalidate_i(probe_i.invalidate),
      .step_i(turn_i && progress_i[d]),.available_o(available[d]),.return_i(supply_arrived_i && supply_i.mask[d]),
      .install_i(grant && job.src==2'(d)),.exclusive_i(write_op),
      .bit_i(requester[W*d+:W]),.line_i(merged),.holders_o(copies_o[W*d+:W]),
      .snoop_o(snoop_o[W*d+:W]),.ack_o(acks_o[d]),.dirty_o(dirty[d]),.data_o(payload[d]),.bad_o(local_bad[d]),.stop_i(stop_o));
  end
  // Logical link bytes count request/response headers (16 each), write
  // payload (8), line grant (16), probe/ack (8 each) and dirty supply (16).
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      tag_par<=0;domains_par<=0;job_par<=0;state<=IDLE;job<='0;slot<=0;scan<=0;resident<=0;changed<=0;owed<=0;
      evict<=0;sweep<=0;failed<=0;hit<=0;current<=0;pmu_o<='0;forwarded<=0;
      for(int i=0;i<16;i++) begin domains[i]<=0;tags[i]<=0;location[i]<=0;end
      for(int i=0;i<4;i++) ages[i]<=0;
    end else if(!stop_o) begin
      if(state!=IDLE) pmu_o.busy_cycles<=pmu_o.busy_cycles+1;
      case(state)
        IDLE: if(flush_i) begin state<=SCAN;sweep<=1;scan<=0;end
        else if(valid_i) begin
          job<=packet_i;job_par<=^packet_i;
          failed<=packet_i.denied || (packet_i.req.payload.kind==cpu05_pkg::MEM_SC && !sc_ok_i);
          state<=packet_i.src==2'(HOME) ? LOOK : ROUTE;
          sweep<=0;evict<=0;forwarded<=0;
        end
        ROUTE: state<=LOOK;
        LOOK: begin
          hit<=|matching;
          slot<={set_id,way};
          evict<=!(|matching) && valid[way];
          if(failed) state<=INSTALL;
          else begin
            if(!( |matching)) begin
              ages[set_id]<=aged;
              pmu_o.misses<=pmu_o.misses+1;
            end
            state<=valid[way] ? START : READ;
          end
        end
        SCAN: begin
          slot<=scan;evict<=1;
          state<=resident[scan] ? START : NEXT_SLOT;
        end
        START: if(notice==0 || probe_ready_i) begin
          current<=dirty==0 ? decoded : 0;owed<=notice;
          pmu_o.probes<=pmu_o.probes+$countones(notice);
          pmu_o.bytes_sent<=pmu_o.bytes_sent+16*$countones(notice & ~(4'd1<<HOME));
          if(evict) pmu_o.recalls<=pmu_o.recalls+1;
          state<=RECALL;
        end
        RECALL: begin
          owed<=owed & ~acks_o;
          if(invalidate) begin
            domains[slot]<=domains[slot] & ~acks_o;
            domains_par[slot]<=^(domains[slot] & ~acks_o);
          end
          for(int d=0;d<4;d++) if(acks_o[d] && dirty[d]) begin
            current<=decoded;
            if(d!=HOME) pmu_o.bytes_sent<=pmu_o.bytes_sent+16;
            if(!evict && job.src!=2'(d)) forwarded<=1;
          end
          if(owed==0) begin
            if(evict) begin
              resident[slot]<=0;tag_par[slot]<=^{tags[slot],location[slot]};
              state<=changed[slot] ? WRITEBACK : (sweep ? NEXT_SLOT : READ);
            end else state<=INSTALL;
          end
        end
        WRITEBACK: if(mem_ready_i) begin state<=WAIT_W;pmu_o.writebacks<=pmu_o.writebacks+1;end
        WAIT_W: if(reply_i) begin changed[slot]<=0;state<=sweep ? NEXT_SLOT : READ;end
        READ: if(mem_ready_i) state<=WAIT_R;
        WAIT_R: if(reply_i) begin current<=data_i;changed[slot]<=0;state<=INSTALL;end
        INSTALL: begin
          if(!failed) begin
            tag_par[slot]<=^{1'b1,line,job.mc};
            domains_par[slot]<=^(domains[slot] | (4'd1<<job.src));
            resident[slot]<=1;tags[slot]<=line;location[slot]<=job.mc;
            ages[set_id][slot[1:0]]<=hit ? 0 : 2;
            domains[slot]<=domains[slot] | (4'd1<<job.src);
            // While modified the home clean copy is deliberately stale.
            if(write_op) changed[slot]<=1;
            else clean[slot]<=cpu26_ecc_pkg::protect(current);
            if(forwarded) pmu_o.forwarded<=pmu_o.forwarded+1;
          end
          if(job.req.payload.kind==cpu05_pkg::MEM_AMO) pmu_o.atomic_ops<=pmu_o.atomic_ops+1;
          if(job.src==job.mc) pmu_o.nearby<=pmu_o.nearby+1;
          else pmu_o.remote<=pmu_o.remote+1;
          if(job.src!=2'(HOME)) pmu_o.bytes_sent<=pmu_o.bytes_sent+48+(write_op ? 8 : 0);
          state<=IDLE;
        end
        NEXT_SLOT: begin scan<=scan+1'b1;state<=&scan ? FINISH : SCAN;end
        FINISH: if(!flush_i) state<=IDLE;
        default: state<=IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk) if(rst_n) begin
    if(probe_arrived_i) assert(state==RECALL && probe_i==probe_o) else $fatal(1,"PROBE_ROUTE");
    if(supply_arrived_i) begin
      assert(in_flight && supply_i.line==tags[slot] && acks_o==supply_i.mask &&
             supply_i.dirty==(dirty & acks_o)) else $fatal(1,"SUPPLY_ROUTE");
      for(int k=0;k<4;k++) if(supply_i.dirty[k]) assert(supply_i.data==payload[k]);
    end
    assert(found==domains[slot]) else $fatal(1,"DOMAIN_CONSERVATION");
    assert($onehot0(dirty) && (dirty==0 || $onehot(copies_o))) else $fatal(1,"SWMR");
    assert(!( |(acks_o & ~owed))) else $fatal(1,"ACK_LEDGER");
    if(grant && write_op) assert(!(|copies_o) && owed==0) else $fatal(1,"EARLY_EXCLUSIVE");
    if(grant && hit) assert(tags[slot]==line && location[slot]==job.mc) else $fatal(1,"HOME_TAG");
    if(reply_i) assert(state==WAIT_R || state==WAIT_W) else $fatal(1,"UNEXPECTED_REPLY");
  end
`endif
endmodule
