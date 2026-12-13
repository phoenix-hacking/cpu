`timescale 1ns/1ps
// Each tile owns an injection slot and a dedicated completion register.
// There are four independent home queues, one locked transaction per
// home, reserved snoop slots and dedicated aggregate returns per domain.
module cpu25_numa import cpu22_pkg::*; #(
  parameter int T=64,parameter bit HASH=0,BROADCAST=0,parameter int WIDTH=256,LATENCY=2,DEPTH=4,EXTRA=12,GAP=4
)(
  input logic io_clk,input cpu25_pkg::control_t ctl_i[6],
  output cpu25_pkg::health_t health_o[6],output cpu25_pkg::tiers_t tiers_o,
  input logic clk,rst_n,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,input logic [1:0] test_home_i,
  output logic [3:0] corrected_o,poison_o,output line_id_t error_line_o[4],
  input logic [T-1:0] valid_i,output logic [T-1:0] ready_o,
  input cpu17_pkg::request_t request_i[T],
  output logic [T-1:0] valid_o,input logic [T-1:0] ready_i,
  output cpu17_pkg::response_t response_o[T],
  input logic [2*T-1:0] clear_i,
  output logic [T-1:0] snoop_o,output logic [63:0] address_o,
  input logic [3:0] progress_i,return_i,
  input logic manage_i,restart_i,remove_i,readonly_i,
  input logic [11:0] page_i,input logic [1:0] dest_i,
  output logic manage_ready_o,done_o,reject_o,stop_o,
  output logic [T-1:0] shoot_o,input logic [T-1:0] ack_i,input logic [15:0] ack_gen_i,
  output logic [15:0] generation_o,output logic [31:0] moves_o,
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  output logic idle_o,fault_o,
  output event_t event_o[4],output counters_t pmu_o[4]
);
  localparam int W=T/4;
  localparam int H=2*T;
  localparam int TW=$clog2(T);
  logic [T-1:0] waiting,occupied;
  cpu17_pkg::request_t pending[T];
  logic [3:0] free_home,start,sc_ok,flushed,probing;
  logic [3:0] debts[4],acks[4],modified[4];
  logic [T-1:0] snoops[4],holders[4];
  line_id_t snoop_line[4];
  logic [1:0] turn;
  logic [TW-1:0] first[4],winner[4];
  logic [H-1:0] reserved;
  logic [26:0] reservation[H];
  packet_t launched[4];
  mapping_t [15:0] map;
  logic flush,mem_idle;
  transfer_t mem_req[5];
  line_t mem_data[5];
  logic [4:0] mem_valid,mem_ready,reply;
  logic [5:0] empty,bad;
  logic mc_fault;
  for(genvar c=0;c<6;c++) begin: health
    assign empty[c]=health_o[c].empty;
    assign bad[c]=health_o[c].poison || ctl_i[c].lost_state;
  end
  assign fault_o=mc_fault || |bad || |poison_o;
  assign idle_o=mem_idle && occupied==0 && &free_home && &empty && !fault_o;
  logic [T-1:0] offered,taken;
  logic [$bits(cpu17_pkg::request_t)-1:0] source[T];
  cpu17_pkg::request_t accepted[T],incoming;
  logic arrived;
  logic [TW-1:0] tile_id;
  for(genvar t=0;t<T;t++) begin: pack_request assign source[t]=accepted[t];end
  cpu25_bridge #(.N(T),.W($bits(incoming)),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) requests(
    .clk,.rst_n,.control_i(ctl_i[0]),.valid_i(offered),.ready_o(taken),.data_i(source),
    .valid_o(arrived),.ready_i(1'b1),.index_o(tile_id),.data_o(incoming),.health_o(health_o[0]));
  logic [3:0] queued,sent,probe_valid,probe_ready,supply_valid,supply_ready;
  logic [1:0] sender,probe_home,supply_home;
  logic complete,probe_arrived,supply_arrived;
  cpu25_pkg::completion_t completion;
  cpu25_pkg::probe_t probe;
  cpu25_pkg::supply_t supply;
  logic [$bits(completion)-1:0] outgoing[4];
  logic [$bits(probe)-1:0] probes[4];
  logic [$bits(supply)-1:0] supplies[4];
  cpu25_bridge #(.W($bits(completion)),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) responses(
    .clk,.rst_n,.control_i(ctl_i[1]),.valid_i(queued),.ready_o(sent),.data_i(outgoing),
    .valid_o(complete),.ready_i(1'b1),.index_o(sender),.data_o(completion),.health_o(health_o[1]));
  cpu25_bridge #(.W($bits(probe)),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) recalls(
    .clk,.rst_n,.control_i(ctl_i[2]),.valid_i(probe_valid),.ready_o(probe_ready),.data_i(probes),
    .valid_o(probe_arrived),.ready_i(1'b1),.index_o(probe_home),.data_o(probe),.health_o(health_o[2]));
  cpu25_bridge #(.W($bits(supply)),.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH)) supplies_link(
    .clk,.rst_n,.control_i(ctl_i[3]),.valid_i(supply_valid),.ready_o(supply_ready),.data_i(supplies),
    .valid_o(supply_arrived),.ready_i(1'b1),.index_o(supply_home),.data_o(supply),.health_o(health_o[3]));

  assign ready_o={T{rst_n && !stop_o && !fault_o}} & ~occupied;
  assign address_o={40'h80,snoop_line[turn],4'b0};
  assign snoop_o=snoops[turn];
  cpu25_migrate #(.T(T)) manager(.clk,.rst_n,.contain_i(fault_o),.request_i(manage_i),.restart_i,.remove_i,.readonly_i,
    .page_i,.dest_i,.ready_o(manage_ready_o),.done_o,.reject_o,.stop_o,.flush_o(flush),
    .idle_i(idle_o),.flushed_i(&flushed),.shoot_o,.ack_i,.ack_gen_i,.generation_o,.moves_o,.map_o(map),
    .valid_o(mem_valid[4]),.accept_i(mem_ready[4]),.req_o(mem_req[4]),
    .reply_i(reply[4]),.data_i(mem_data[4]));
  cpu25_tier_mgr #(.WIDTH(WIDTH),.LATENCY(LATENCY),.DEPTH(DEPTH),.EXTRA(EXTRA),.GAP(GAP))
    controllers(.clk,.rst_n,.io_clk,.req_ctl(ctl_i[4]),.rsp_ctl(ctl_i[5]),
    .req_status(health_o[4]),.rsp_status(health_o[5]),.tiers_o,.valid_i(mem_valid),.ready_o(mem_ready),.req_i(mem_req),
    .reply_o(reply),.data_o(mem_data),.cmd_o,.rd_i,.fault_o(mc_fault),.idle_o(mem_idle));
  for(genvar d=0;d<4;d++) begin: homes
    mapping_t route;
    logic [TW:0] id;
    always_comb begin
      winner[d]=0;start[d]=0;
      for(int i=T-1;i>=0;i--) begin
        logic [TW-1:0] k;
        k=first[d]+TW'(i);
        if(waiting[k] && home_of(pending[k].payload.addr[23:4],HASH)==2'(d)) begin
          winner[d]=k;start[d]=free_home[d] && !queued[d] && !fault_o;
        end
      end
      route=placement(pending[winner[d]].payload.addr[23:12],map);
      launched[d].req=pending[winner[d]];
      launched[d].tile=6'(winner[d]);
      launched[d].home=2'(d);
      launched[d].mc=route.dest;
      launched[d].src=2'(int'(winner[d])/W);
      launched[d].generation=generation_o;
      launched[d].denied=pending[winner[d]].payload.addr[63:24]!=40'h80 ||
        (writes(pending[winner[d]].payload) && route.readonly);
      id={winner[d],pending[winner[d]].owner.hart};
      sc_ok[d]=reserved[id] && !clear_i[id] &&
               reservation[id]=={pending[winner[d]].payload.addr[23:0],pending[winner[d]].payload.size};
    end
    cpu25_global_dir #(.T(T),.HOME(d),.BROADCAST(BROADCAST)) directory(
      .code_xor_i(test_home_i==2'(d) ? code_xor_i : '0),
      .parity_xor_i(test_home_i==2'(d) ? parity_xor_i : '0),
      .corrected_o(corrected_o[d]),.stop_o(poison_o[d]),.error_line_o(error_line_o[d]),
      .clk,.rst_n,.valid_i(start[d]),.free_o(free_home[d]),.packet_i(launched[d]),.sc_ok_i(sc_ok[d]),
      .probe_valid_o(probe_valid[d]),.probe_ready_i(probe_ready[d]),.probe_o(probes[d]),
      .probe_arrived_i(probe_arrived && probe_home==2'(d)),.probe_i(probe),
      .supply_valid_o(supply_valid[d]),.supply_ready_i(supply_ready[d]),.supply_o(supplies[d]),
      .supply_arrived_i(supply_arrived && supply_home==2'(d)),.supply_i(supply),
      .flush_i(flush),.flushed_o(flushed[d]),.progress_i,.return_i,.turn_i(turn==2'(d)),
      .snoop_o(snoops[d]),.snoop_line_o(snoop_line[d]),.mem_valid_o(mem_valid[d]),
      .mem_ready_i(mem_ready[d]),.mem_o(mem_req[d]),.reply_i(reply[d]),.data_i(mem_data[d]),
      .event_o(event_o[d]),.pmu_o(pmu_o[d]),.pending_o(debts[d]),.acks_o(acks[d]),
      .dirty_o(modified[d]),.copies_o(holders[d]),.probing_o(probing[d]));
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      offered<=0;queued<=0;
      for(int t=0;t<T;t++) accepted[t]<='0;
      for(int d=0;d<4;d++) outgoing[d]<='0;
      turn<=0;occupied<=0;waiting<=0;valid_o<=0;reserved<=0;
      for(int d=0;d<4;d++) first[d]<=0;
      for(int t=0;t<T;t++) begin pending[t]<='0;response_o[t]<='0;end
    end else begin
      if(arrived && !fault_o) begin
        waiting[tile_id]<=1;pending[tile_id]<=incoming;
      end
      if(complete && !fault_o) begin
        valid_o[TW'(completion.tile)]<=1;
        response_o[TW'(completion.tile)]<=completion.response;
      end
      // Do not skip an owed domain on its only service edge. A periodic
      // stall can otherwise phase-lock to the same home forever. Service
      // and aggregate returns remain independent while this slot repeats.
      if((debts[turn] & ~progress_i)==0) turn<=turn+1'b1;
      for(int t=0;t<T;t++) begin
        if(taken[t]) offered[t]<=0;
        if(valid_i[t] && ready_o[t]) begin
          offered[t]<=1;occupied[t]<=1;accepted[t]<=request_i[t];
        end
        if(valid_o[t] && ready_i[t]) begin occupied[t]<=0;valid_o[t]<=0;end
      end
      for(int h=0;h<H;h++) if(clear_i[h] || flush) reserved[h]<=0;
      for(int d=0;d<4;d++) begin
        if(sent[d]) queued[d]<=0;
        if(start[d]) begin
          waiting[winner[d]]<=0;first[d]<=winner[d]+1'b1;
        end
        if(event_o[d].valid) begin
          logic [TW-1:0] t;
          logic [TW:0] h;
          cpu17_pkg::request_t req;
          t=TW'(event_o[d].pkt.tile); req=event_o[d].pkt.req;
          h={t,req.owner.hart};
          queued[d]<=1;
          outgoing[d]<={event_o[d].pkt.tile,event_o[d].pkt.generation,req.owner,
            event_o[d].before_data[64*req.payload.addr[3]+:64],event_o[d].pkt.denied,
            req.payload.kind==cpu05_pkg::MEM_SC && !event_o[d].failed,req.owner.local_id};
          if(req.payload.kind==cpu05_pkg::MEM_SC) reserved[h]<=0;
          if(event_o[d].write) begin
            for(int j=0;j<H;j++)
              if(reservation[j][26:7]==req.payload.addr[23:4]) reserved[j]<=0;
          end
        end
      end
      // A simultaneous LR to a different home supersedes any invalidation
      // of that hart's old reservation. Equal lines serialize at one home.
      for(int d=0;d<4;d++) if(event_o[d].valid && event_o[d].pkt.req.payload.kind==cpu05_pkg::MEM_LR) begin
        logic [TW:0] h;
        h={TW'(event_o[d].pkt.tile),event_o[d].pkt.req.owner.hart};
        reserved[h]<=!clear_i[h] && !event_o[d].failed;
        reservation[h]<={event_o[d].pkt.req.payload.addr[23:0],event_o[d].pkt.req.payload.size};
      end
    end
  end
`ifndef SYNTHESIS
  for(genvar i=0;i<T;i++) begin: hold
    assert property (@(posedge clk) disable iff(!rst_n)
      valid_o[i] && !ready_i[i] |=> valid_o[i] && $stable(response_o[i]));
  end
  always_ff @(posedge clk) if(rst_n) begin
    if(arrived) assert(occupied[tile_id] && incoming==accepted[tile_id]) else $fatal(1,"REQUEST_ID");
    if(complete) begin
      assert(completion.generation==generation_o && occupied[TW'(completion.tile)] &&
        sender==home_of(accepted[TW'(completion.tile)].payload.addr[23:4],HASH) &&
        completion.response.owner==accepted[TW'(completion.tile)].owner) else $fatal(1,"RESPONSE_ID");
    end
    assert((T==4 || T==8 || T==16 || T==32 || T==64) && !(|(valid_o & waiting)));
    for(int d=0;d<4;d++) if(event_o[d].valid) begin
      assert(event_o[d].pkt.generation==generation_o &&
        event_o[d].pkt.req==pending[TW'(event_o[d].pkt.tile)]) else $fatal(1,"FULL_ID");
    end
  end
`endif
endmodule
