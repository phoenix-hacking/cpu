`timescale 1ns/1ps
module cpu21_mesh_prefetch(
  input logic clk_i,rst_ni,input logic [3:0] home_i,
  input cpu21_mesh_pkg::config_t cfg_i,input logic flush_i,service_i,
  input logic busy_i,demand_i,input cpu21_mesh_pkg::req_t req_i,
  input cpu21_mesh_pkg::hint_t hint_i,input logic [15:0] resident_i,
  output logic fill_o,output cpu21_mesh_pkg::req_t fill_req_o,
  output cpu21_mesh_pkg::event_t feedback_o,output logic [1:0] pending_o
);
  import cpu21_mesh_pkg::*;
  typedef struct packed {
    tag_t tag;
    logic domain;
    logic [1:0] kind;
    logic [7:0] version;
  } entry_t;
  entry_t slot[2];
  logic [1:0] turn;
  logic [7:0] version;
  logic stride,temporal,observe,reset_history;
  logic signed [4:0] step;
  tag_t target;
  logic [3:0] offer;
  logic [1:0] pick;
  logic [63:0] base,physical;
  logic signed [64:0] delta;
  logic domain,safe,current;
  tag_t candidate;
  logic [1:0] kill,late,live;
  logic index_sel,free_sel,duplicate,full,issue;
  function automatic logic admitted(logic owner);
    return !cfg_i.partitioned || (cfg_i.quota0<=4 && (owner ? cfg_i.quota0!=4 : cfg_i.quota0!=0));
  endfunction
  assign reset_history=flush_i || version!=cfg_i.version || cfg_i.engines==0;
  assign observe=demand_i && !req_i.invalidate && req_i.mask==0 && !reset_history;
  cpu21_mesh_predict predictor(.clk_i,.rst_ni,.observe_i(observe),.flush_i(reset_history),.req_i,
    .stride_o(stride),.temporal_o(temporal),.delta_o(step),.successor_o(target));
  always_comb begin
    offer={hint_i.valid,observe && temporal,observe && stride,observe} & cfg_i.engines;
    pick=turn;
    for(int i=3;i>=0;i--) if(offer[turn+2'(i)]) pick=turn+2'(i);
    domain=pick==3 ? hint_i.domain : req_i.domain;
    base={52'h80001,req_i.tag,home_i,4'b0};
    current=!reset_history;
    case(pick)
      1: delta=65'(step) <<< 8;
      2: delta=$signed({53'b0,target,home_i,4'b0})-$signed({53'b0,base[11:0]});
      3: begin
        // Helper addresses are untrusted. Use a fixed same-home anchor
        // different from the target even for a request for tag zero.
        base={52'h80001,~hint_i.address[11:8],home_i,4'b0};
        delta=$signed({1'b0,hint_i.address})-$signed({1'b0,base});
        current=current && hint_i.version==cfg_i.version;
      end
      default: delta=65'sd256;
    endcase
  end
  assign candidate=physical[11:8];
  cpu21_mesh_guard guard(.address_i(base),.delta_i(delta),.address_o(physical),
    .readable_i(cfg_i.readable[domain][candidate]),.normal_i(cfg_i.normal[domain][candidate]),
    .current_i(current),.safe_o(safe));
  always_comb begin
    duplicate=resident_i[candidate] || (busy_i && req_i.tag==candidate);
    for(int i=0;i<2;i++) begin
      kill[i]=pending_o[i] && (reset_history || !cfg_i.engines[slot[i].kind] ||
        slot[i].version!=cfg_i.version || !cfg_i.readable[slot[i].domain][slot[i].tag] ||
        !cfg_i.normal[slot[i].domain][slot[i].tag] || !admitted(slot[i].domain));
      late[i]=pending_o[i] && !kill[i] && busy_i && req_i.tag==slot[i].tag;
      live[i]=pending_o[i] && !kill[i] && !late[i];
      if(live[i] && slot[i].tag==candidate) duplicate=1;
    end
    // A speculative slot owns no demand, walk or response credit.
    index_sel=!live[0];
    fill_o=|live && !busy_i && service_i;
    fill_req_o='0;
    fill_req_o.tag=slot[index_sel].tag;
    fill_req_o.domain=slot[index_sel].domain;
    full=&live;
    free_sel=live[0];
    issue=|offer && safe && admitted(domain) && !duplicate && !full;
    feedback_o='0;
    feedback_o.candidate=candidate;
    feedback_o.producer=pick;
    feedback_o.issued=issue;
    feedback_o.unsafe_hint=|offer && (!safe || !admitted(domain));
    feedback_o.duplicate=|offer && safe && admitted(domain) && duplicate;
    feedback_o.blocked=|offer && safe && admitted(domain) && !duplicate && full;
    feedback_o.late=|late && demand_i && !req_i.invalidate;
    feedback_o.canceled=2'($countones(kill)) + 2'(|late && !feedback_o.late);
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin pending_o<=0;version<=0;turn<=0; end
    else begin
      version<=cfg_i.version;
      if(|offer) turn<=pick+1'b1;
      for(int i=0;i<2;i++) begin
        pending_o[i]<=live[i] && !(fill_o && index_sel==1'(i));
        if(issue && free_sel==1'(i)) begin
          pending_o[i]<=1;
          slot[i]<='{candidate,domain,pick,cfg_i.version};
        end
      end
`ifndef SYNTHESIS
      assert(!(fill_o && busy_i));
      assert(!(fill_o && resident_i[fill_req_o.tag]));
`endif
    end
  end
endmodule
