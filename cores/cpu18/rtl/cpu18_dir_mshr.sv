`timescale 1ns/1ps
// One independent serialization slot per home. The sequence never wraps
// within a reset epoch. Ack and dirty data retire independently.
module cpu18_dir_mshr(
  input logic clk_i,rst_ni,launch_i,grant_i,
  input cpu18_pkg::work_t plan_i,input cpu18_pkg::flow_t flow_i,
  input cpu18_pkg::packet_t replay_i,
  input cpu18_pkg::key_t echo_i[8],input cpu18_pkg::line_t snapshot_i[8],
  output logic busy_o,eligible_o,exhausted_o,output logic [17:0] sequence_o,
  output cpu18_pkg::work_t work_o,
  output logic discard_o,data_fire_o,output cpu18_pkg::mask_t probe_o,ack_o,waiting_o,
  output cpu18_pkg::line_t beat_o,home_data_o
);
  import cpu18_pkg::*;
  mask_t unsent;
  logic waiting_data;
  assign exhausted_o=&sequence_o;
  assign probe_o=unsent & flow_i.probe;
  assign eligible_o=busy_o && waiting_o==0 && !waiting_data && flow_i.grant;
  always_comb begin
    discard_o=0; ack_o=0; data_fire_o=0;
    beat_o=snapshot_i[work_o.source];
    if(replay_i.valid) begin
      // A replay occupies the return channel for one cycle. No credit or
      // data can be consumed before the corresponding probe was accepted.
      if(!busy_o || replay_i.key!=work_o.key || unsent[replay_i.agent]) discard_o=1;
      else if(replay_i.is_data) begin
        if(waiting_data && replay_i.agent==work_o.source) begin
          data_fire_o=1;
          beat_o=replay_i.data;
        end else discard_o=1;
      end else if(waiting_o[replay_i.agent]) ack_o[replay_i.agent]=1;
      else discard_o=1;
    end else if(busy_o) begin
      for(int i=0;i<8;i++) begin
        if(echo_i[i]==work_o.key && !unsent[i]) begin
          ack_o[i]=flow_i.ack[i] && waiting_o[i];
          if(flow_i.data && waiting_data && work_o.source==3'(i)) data_fire_o=1;
        end
      end
    end
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      busy_o<=0; waiting_o<=0; unsent<=0; waiting_data<=0;
      home_data_o<=0; sequence_o<=0; work_o<='0;
    end else if(launch_i) begin
      busy_o<=1;
      work_o<=plan_i; sequence_o<=sequence_o+1;
      unsent<=plan_i.probes; waiting_o<=plan_i.probes;
      waiting_data<=plan_i.need_data;
    end else if(busy_o) begin
      unsent<=unsent & ~probe_o;
      waiting_o<=waiting_o & ~ack_o;
      if(data_fire_o) begin
        waiting_data<=0;
        if(!work_o.direct) home_data_o<=beat_o;
      end
      if(grant_i) busy_o<=0;
    end
  end
`ifndef SYNTHESIS
  always @(posedge clk_i) if(rst_ni) begin
    assert(!launch_i || (!busy_o && !exhausted_o)) else $fatal(1,"C18_ALIAS");
    assert((ack_o & (unsent | ~waiting_o))==0 && (unsent & ~waiting_o)==0);
    assert(!grant_i || (busy_o && waiting_o==0 && !waiting_data)) else $fatal(1,"C18_EARLY_GRANT");
    assert(!discard_o || (ack_o==0 && !data_fire_o));
  end
`endif
endmodule
