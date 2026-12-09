`timescale 1ns/1ps
// Bounded, reordering response transport around the unchanged real coherent
// fabric. Every returned byte comes from an accepted fabric transaction.
module cpu15_runahead_memory_model #(
  parameter int CAPACITY=16
)(
  input logic clk,rst_n,
  input logic request_valid_i,output logic request_ready_o,
  input cpu05_pkg::mem_req_t request_i,
  output logic response_valid_o,input logic response_ready_i,
  output cpu05_pkg::mem_rsp_t response_o,
  input logic reservation_clear_i,
  input logic hold_trigger_i,hold_prefetch_i,
  input logic release_trigger_now_i,
  input logic[63:0] trigger_address_i,prefetch_address_i,
  input logic[31:0] seed_i,
  input logic peer_valid_i,output logic peer_ready_o,input cpu05_pkg::mem_req_t peer_request_i,
  output logic peer_response_valid_o,output cpu05_pkg::mem_rsp_t peer_response_o,
  output logic trigger_buffered_o,prefetch_buffered_o,
  output logic[15:0] outstanding_o,
  output logic[63:0] accepted_o,returned_o,reordered_o
);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;
  typedef struct packed {
    mem_req_t request;
    mem_rsp_t response;
    logic[31:0] release_cycle;
    logic[63:0] ordinal;
  } response_record_t;
  mem_req_t requests[$],inflight_request;
  response_record_t responses[$];
  mem_req_t accepted_by_id[int unsigned];
  logic[63:0] ordinal_by_id[int unsigned];
  bit inflight,held;
  mem_req_t held_request;
  logic fabric_valid,fabric_ready,fabric_response_valid;
  mem_req_t fabric_request;
  mem_rsp_t fabric_response;
  logic normal_response_valid;
  mem_rsp_t normal_response;
  int immediate_index;
  logic[31:0] cycle;
  logic[63:0] returned_ordinal;

  cpu11_serial_fabric_model fabric(
    .clk,.rst_n,.core_valid(fabric_valid),.core_ready(fabric_ready),.core_req(fabric_request),
    .core_rsp_valid(fabric_response_valid),.core_rsp_ready(1'b1),.core_rsp(fabric_response),
    .peer_valid(peer_valid_i),.peer_ready(peer_ready_o),.peer_req(peer_request_i),
    .peer_rsp_valid(peer_response_valid_o),.peer_rsp_ready(1'b1),.peer_rsp(peer_response_o),
    .core_reservation_clear(reservation_clear_i));

  always_comb begin
    request_ready_o=rst_n&&accepted_by_id.num()<CAPACITY&&((cycle+seed_i)%7!=3);
    fabric_valid=rst_n&&!inflight&&requests.size()!=0;
    fabric_request='0;
    if(requests.size()!=0)fabric_request=requests[0];
    outstanding_o=16'(accepted_by_id.num());
    trigger_buffered_o=0;prefetch_buffered_o=0;immediate_index=-1;
    foreach(responses[n])begin
      if(!responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&responses[n].request.addr==trigger_address_i)
        trigger_buffered_o=1;
      if(release_trigger_now_i&&!normal_response_valid&&immediate_index<0&&
        !responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&responses[n].request.addr==trigger_address_i)
        immediate_index=n;
      if(!responses[n].request.instruction&&(responses[n].request.addr==prefetch_address_i||
        responses[n].request.addr==prefetch_address_i+64'h40))
        prefetch_buffered_o=1;
    end
    response_valid_o=normal_response_valid||(rst_n&&immediate_index>=0);
    response_o=normal_response;
    if(immediate_index>=0)response_o=responses[immediate_index].response;
  end

  always @(posedge clk)begin
    if(!rst_n)begin
      requests.delete();responses.delete();accepted_by_id.delete();ordinal_by_id.delete();
      inflight=0;inflight_request='0;held=0;held_request='0;cycle=0;
      accepted_o=0;returned_o=0;reordered_o=0;returned_ordinal=0;
      normal_response_valid<=0;normal_response<='0;
    end else begin
      cycle++;
      if(held)begin
        if(!request_valid_i||request_i!==held_request)
          $fatal(1,"CPU15_W3_TRANSPORT_STABILITY physical request changed under backpressure");
      end
      held=request_valid_i&&!request_ready_o;
      if(held)held_request=request_i;
      if(response_valid_o&&response_ready_i)begin
        if(!accepted_by_id.exists(int'(response_o.id)))
          $fatal(1,"CPU15_W3_TRANSPORT_OWNER response without an accepted physical owner");
        accepted_by_id.delete(int'(response_o.id));ordinal_by_id.delete(int'(response_o.id));
        returned_o++;normal_response_valid<=0;
        if(immediate_index>=0)responses.delete(immediate_index);
      end
      if(fabric_response_valid)begin
        response_record_t item;
        if(!inflight||fabric_response.id!=inflight_request.id||
          !accepted_by_id.exists(int'(fabric_response.id)))
          $fatal(1,"CPU15_W3_TRANSPORT_OWNER coherent result owner differs from accepted request");
        item='0;item.request=inflight_request;item.response=fabric_response;
        item.release_cycle=cycle+(seed_i+cycle)%5;
        item.ordinal=ordinal_by_id[int'(fabric_response.id)];
        responses.push_back(item);inflight=0;
      end
      if(fabric_valid&&fabric_ready)begin
        if(inflight||requests.size()==0)
          $fatal(1,"CPU15_W3_TRANSPORT_OWNER illegal coherent request population");
        inflight_request=requests.pop_front();inflight=1;
      end
      if(request_valid_i&&request_ready_o)begin
        if(accepted_by_id.exists(int'(request_i.id)))
          $fatal(1,"CPU15_W3_TRANSPORT_OWNER live physical ID reused");
        accepted_by_id[int'(request_i.id)]=request_i;
        ordinal_by_id[int'(request_i.id)]=accepted_o;
        accepted_o++;requests.push_back(request_i);
      end
      if(!response_valid_o||response_ready_i)begin
        int selected;
        selected=-1;
        foreach(responses[n])begin
          bit held_trigger,held_prefetch;
          held_trigger=hold_trigger_i&&!responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&
            responses[n].request.addr==trigger_address_i;
          held_prefetch=hold_prefetch_i&&!responses[n].request.instruction&&responses[n].request.kind==MEM_READ&&
            (responses[n].request.addr==prefetch_address_i||responses[n].request.addr==prefetch_address_i+64'h40);
          if(selected<0&&!held_trigger&&!held_prefetch&&cycle>=responses[n].release_cycle)selected=n;
        end
        if(selected>=0)begin
          normal_response_valid<=1;normal_response<=responses[selected].response;
          if(selected>0||responses[selected].ordinal<returned_ordinal)reordered_o++;
          returned_ordinal=responses[selected].ordinal;responses.delete(selected);
        end
      end
      if(accepted_by_id.num()>CAPACITY||accepted_o-returned_o!=64'(accepted_by_id.num()))
        $fatal(1,"CPU15_W3_TRANSPORT_ACCOUNTING accepted/returned ownership ledger differs");
    end
  end
endmodule
