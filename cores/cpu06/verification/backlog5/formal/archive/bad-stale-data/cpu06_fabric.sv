`timescale 1ns/1ps
// Two unified private MSI caches and a serialized snooping interconnect.
// The shared L2 is deliberately non-inclusive: both L1s are snooped by
// physical address, so an L2 eviction never loses knowledge of a dirty owner.
module cpu06_fabric #(
  parameter int L1_LINES=16,
  parameter int L2_LINES=64
) (
  input logic clk_i,rst_ni,
  input logic [1:0] req_valid_i,
  output logic [1:0] req_ready_o,
  input cpu05_pkg::mem_req_t req_i[2],
  output logic [1:0] rsp_valid_o,
  input logic [1:0] rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o[2],
  input logic [1:0] reservation_clear_i,
  input logic [1:0] quiesce_i,
  output logic [1:0] quiesce_done_o,quiesce_error_o,
  input logic [1:0] snoop_pause_i,
  input logic dma_req_valid_i,
  output logic dma_req_ready_o,
  input cpu05_pkg::mem_req_t dma_req_i,
  output logic dma_rsp_valid_o,
  input logic dma_rsp_ready_i,
  output cpu05_pkg::mem_rsp_t dma_rsp_o,
  output logic [1:0] msip_o,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output cpu06_pkg::coherence_event_t event_o,
  output cpu06_pkg::cache_entry_t cache_o[2][L1_LINES],
  output logic [63:0] l2_hits_o,l2_misses_o,l2_writebacks_o
);
  import cpu05_pkg::*;
  import cpu06_pkg::*;
  localparam int QW=$clog2(L1_LINES);
  typedef enum logic [4:0] {IDLE,ROUTE,OWN_CMD,OWN_WAIT,OWN_EVICT_CMD,
    OWN_EVICT_WAIT,PEER_CMD,PEER_WAIT,PEER_CHANGE_CMD,PEER_CHANGE_WAIT,
    PREPARE,INSTALL_CMD,INSTALL_WAIT,TRANSFER_REQ,TRANSFER_WAIT,
    RAW_REQ,RAW_WAIT,RESPONSE,Q_CMD,Q_WAIT,Q_NEXT} state_t;
  state_t state_q,return_q;
  logic [1:0] master_q,rr_q;
  logic hart_q,peer;
  mem_req_t req_q;
  mem_rsp_t rsp_q;
  logic [127:0] line_q,install_line_q,transfer_line_q;
  logic [63:0] victim_base_q,transfer_base_q;
  logic transfer_write_q,transfer_beat_q,quiescing_q;
  logic [QW-1:0] qindex_q;
  logic own_hit_q,peer_hit_q,dirty_intervention_q,invalidated_q;
  msi_t own_state_q;
  logic sc_success_q;
  logic [1:0] reservation_valid_q;
  logic [63:0] reservation_addr_q[2];
  logic [2:0] reservation_size_q[2];
  logic [63:0] serial_q;
  logic [15:0] l2_id_q;
  logic [1:0] l1_cmd_valid,l1_cmd_ready,l1_rsp_valid,l1_rsp_ready;
  l1_cmd_t l1_cmd[2];
  l1_rsp_t l1_rsp[2];
  logic l2_req_valid,l2_req_ready,l2_rsp_valid,l2_rsp_ready;
  mem_req_t l2_req;
  mem_rsp_t l2_rsp;
  logic unused_flush_done,unused_flush_error;
  logic selected_valid;
  logic [1:0] selected;
  logic pending_quiesce;
  logic [63:0] old_word,new_word,atomic_a,atomic_b,atomic_v;
  logic do_write,sc_ok,atomic_access;
  logic command_hart;

  function automatic logic cacheable(input logic [63:0] unused_offset_address);
    return unused_offset_address[63:31]==33'd1;
  endfunction
  function automatic logic legal_amo(input logic [4:0] op);
    return op inside {5'b00000,5'b00001,5'b00100,5'b01000,5'b01100,
                      5'b10000,5'b10100,5'b11000,5'b11100};
  endfunction
  assign peer=!hart_q;
  assign command_hart=state_q==PEER_CMD?peer:hart_q;
  assign do_write=req_q.kind inside {MEM_WRITE,MEM_AMO} || (req_q.kind==MEM_SC&&sc_success_q);
  for(genvar h=0;h<2;h++) begin: private_caches
    cpu06_l1 #(.LINES(L1_LINES)) cache(
      .clk_i,.rst_ni,.cmd_valid_i(l1_cmd_valid[h]),.cmd_ready_o(l1_cmd_ready[h]),
      .cmd_i(l1_cmd[h]),.rsp_valid_o(l1_rsp_valid[h]),.rsp_ready_i(l1_rsp_ready[h]),
      .rsp_o(l1_rsp[h]),.entries_o(cache_o[h]));
  end
  cpu05_l2 #(.LINES(L2_LINES)) shared_l2(
    .clk_i,.rst_ni,.req_valid_i(l2_req_valid),.req_ready_o(l2_req_ready),.req_i(l2_req),
    .rsp_valid_o(l2_rsp_valid),.rsp_ready_i(l2_rsp_ready),.rsp_o(l2_rsp),
    .reservation_clear_i(1'b0),.flush_i(1'b0),.flush_done_o(unused_flush_done),
    .flush_error_o(unused_flush_error),.mem_req_valid_o,.mem_req_ready_i,.mem_req_o,
    .mem_rsp_valid_i,.mem_rsp_ready_o,.mem_rsp_i,
    .hit_count_o(l2_hits_o),.miss_count_o(l2_misses_o),.writeback_count_o(l2_writebacks_o));

  always_comb begin
    pending_quiesce=|(quiesce_i&~quiesce_done_o&~quiesce_error_o);
    selected=0; selected_valid=0;
    for(int step=0;step<3;step++) begin
      int candidate;
      candidate=int'(rr_q)+step;
      if(candidate>=3) candidate=candidate-3;
      if(!selected_valid) begin
        if(candidate<2) begin
          if(req_valid_i[candidate]&&!quiesce_i[candidate]) begin
            selected=2'(candidate); selected_valid=1;
          end
        end else if(dma_req_valid_i) begin selected=2; selected_valid=1; end
      end
    end
    req_ready_o='0; dma_req_ready_o=0;
    if(state_q==IDLE&&!pending_quiesce&&selected_valid) begin
      if(selected<2) req_ready_o[selected[0]]=1;
      else dma_req_ready_o=1;
    end
    rsp_valid_o='0; rsp_o[0]=rsp_q; rsp_o[1]=rsp_q;
    dma_rsp_valid_o=state_q==RESPONSE&&master_q==2;
    dma_rsp_o=rsp_q;
    if(state_q==RESPONSE&&master_q<2) rsp_valid_o[hart_q]=1;

    l1_cmd_valid='0; l1_rsp_ready='0;
    l1_cmd[0]='0; l1_cmd[1]='0;
    case(state_q)
      OWN_CMD,PEER_CMD,Q_CMD: begin
        l1_cmd_valid[command_hart]=1; l1_cmd[command_hart].op=L1_PEEK;
        l1_cmd[command_hart].addr=state_q==Q_CMD?64'(qindex_q)<<4:req_q.addr;
      end
      OWN_EVICT_CMD: begin
        l1_cmd_valid[hart_q]=1; l1_cmd[hart_q].op=L1_INVALIDATE;
        l1_cmd[hart_q].addr=victim_base_q;
      end
      PEER_CHANGE_CMD: begin
        l1_cmd_valid[peer]=1;
        l1_cmd[peer].op=do_write?L1_INVALIDATE:L1_SHARE;
        l1_cmd[peer].addr=req_q.addr;
      end
      INSTALL_CMD: begin
        l1_cmd_valid[hart_q]=1;
        l1_cmd[hart_q].op=(do_write||(own_hit_q&&own_state_q==MSI_M))?
          L1_INSTALL_M:L1_INSTALL_S;
        l1_cmd[hart_q].addr=req_q.addr;
        l1_cmd[hart_q].data=install_line_q;
      end
      OWN_WAIT,OWN_EVICT_WAIT,INSTALL_WAIT,Q_WAIT:
        l1_rsp_ready[hart_q]=!snoop_pause_i[hart_q];
      PEER_WAIT,PEER_CHANGE_WAIT:l1_rsp_ready[peer]=!snoop_pause_i[peer];
      default: ;
    endcase
    l2_req_valid=state_q inside {TRANSFER_REQ,RAW_REQ};
    l2_rsp_ready=state_q inside {TRANSFER_WAIT,RAW_WAIT};
    l2_req=req_q; l2_req.id=l2_id_q;
    if(state_q inside {TRANSFER_REQ,TRANSFER_WAIT}) begin
      l2_req='0; l2_req.id=l2_id_q;
      l2_req.addr=transfer_base_q+(transfer_beat_q?64'd8:64'd0);
      l2_req.size=3; l2_req.kind=transfer_write_q?MEM_WRITE:MEM_READ;
      l2_req.wstrb=transfer_write_q?8'hff:8'h00;
      l2_req.wdata=transfer_beat_q?transfer_line_q[127:64]:transfer_line_q[63:0];
    end
  end
  always_comb begin
    old_word=req_q.addr[3]?line_q[127:64]:line_q[63:0];
    atomic_a=old_word; atomic_b=req_q.wdata;
    if(req_q.size==2) begin
      atomic_a=sext32(req_q.addr[2]?old_word[63:32]:old_word[31:0]);
      atomic_b=sext32(req_q.addr[2]?req_q.wdata[63:32]:req_q.wdata[31:0]);
    end
    case(req_q.amo)
      5'b00001: atomic_v=atomic_b;
      5'b00000: atomic_v=atomic_a+atomic_b;
      5'b00100: atomic_v=atomic_a^atomic_b;
      5'b01100: atomic_v=atomic_a&atomic_b;
      5'b01000: atomic_v=atomic_a|atomic_b;
      5'b10000: atomic_v=$signed(atomic_a)<$signed(atomic_b)?atomic_a:atomic_b;
      5'b10100: atomic_v=$signed(atomic_a)>$signed(atomic_b)?atomic_a:atomic_b;
      5'b11000: atomic_v=atomic_a<atomic_b?atomic_a:atomic_b;
      5'b11100: atomic_v=atomic_a>atomic_b?atomic_a:atomic_b;
      default: atomic_v=atomic_a;
    endcase
    new_word=byte_merge(old_word,req_q.wdata,req_q.wstrb);
    if(req_q.kind==MEM_AMO) begin
      new_word=atomic_v;
      if(req_q.size==2) begin
        new_word=old_word;
        if(req_q.addr[2]) new_word[63:32]=atomic_v[31:0];
        else new_word[31:0]=atomic_v[31:0];
      end
    end
    sc_ok=master_q<2&&reservation_valid_q[hart_q]&&!reservation_clear_i[hart_q]&&
      reservation_addr_q[hart_q]==req_q.addr&&reservation_size_q[hart_q]==req_q.size;
    atomic_access=req_q.kind inside {MEM_LR,MEM_SC,MEM_AMO};
  end

  task automatic transfer(input logic write_line,input logic [63:0] base,
                           input logic [127:0] data,input state_t continuation);
    transfer_write_q<=write_line; transfer_base_q<=base;
    transfer_line_q<=data; transfer_beat_q<=0;
    return_q<=continuation; state_q<=TRANSFER_REQ;
  endtask
  task automatic respond(input logic error,input logic [63:0] data,
                         input logic success,input logic [63:0] updated_word);
    rsp_q.rdata<=data; rsp_q.error<=error; rsp_q.sc_success<=success;
    event_o<='0; event_o.valid<=1; event_o.serial<=serial_q;
    event_o.master<=master_q; event_o.request<=req_q;
    event_o.response.id<=req_q.id; event_o.response.error<=error;
    event_o.response.rdata<=data; event_o.response.sc_success<=success;
    event_o.old_word<=data; event_o.new_word<=updated_word;
    event_o.l1_hit<=own_hit_q; event_o.peer_hit<=peer_hit_q;
    event_o.dirty_intervention<=dirty_intervention_q;
    event_o.invalidated<=invalidated_q;
    serial_q<=serial_q+1; state_q<=RESPONSE;
  endtask
  task automatic failed();
    if(quiescing_q) begin
      quiesce_error_o[hart_q]<=1; quiescing_q<=0; state_q<=IDLE;
    end else begin
      if(master_q<2) reservation_valid_q[hart_q]<=0;
      respond(1,0,0,0);
    end
  endtask
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      state_q<=IDLE; return_q<=IDLE; master_q<=0; hart_q<=0; rr_q<=0;
      req_q<='0; rsp_q<='0; line_q<=0; install_line_q<=0;
      transfer_line_q<=0; transfer_base_q<=0; victim_base_q<=0;
      transfer_write_q<=0; transfer_beat_q<=0; quiescing_q<=0; qindex_q<=0;
      own_hit_q<=0; peer_hit_q<=0; dirty_intervention_q<=0; invalidated_q<=0;
      own_state_q<=MSI_I; sc_success_q<=0;
      reservation_valid_q<=0; serial_q<=0; l2_id_q<=0; event_o<='0;
      quiesce_done_o<=0; quiesce_error_o<=0; msip_o<=0;
      for(int h=0;h<2;h++) begin reservation_addr_q[h]<=0; reservation_size_q[h]<=0; end
    end else begin
      event_o.valid<=0;
      for(int h=0;h<2;h++) begin
        if(reservation_clear_i[h]) reservation_valid_q[h]<=0;
        if(!quiesce_i[h]) begin quiesce_done_o[h]<=0; quiesce_error_o[h]<=0; end
      end
      case(state_q)
        IDLE: begin
          if(pending_quiesce) begin
            hart_q<=!(quiesce_i[0]&&!quiesce_done_o[0]&&!quiesce_error_o[0]);
            quiescing_q<=1; qindex_q<=0; state_q<=Q_CMD;
          end else if(selected_valid) begin
            master_q<=selected; hart_q<=selected[0];
            req_q<=selected==2?dma_req_i:req_i[selected[0]];
            rsp_q<='0; rsp_q.id<=selected==2?dma_req_i.id:req_i[selected[0]].id;
            rr_q<=selected==2?2'd0:selected+1'b1;
            own_hit_q<=0; peer_hit_q<=0; dirty_intervention_q<=0; invalidated_q<=0;
            own_state_q<=MSI_I; sc_success_q<=0;
            state_q<=ROUTE;
          end
        end
        ROUTE: begin
          if(req_q.size>3 || (req_q.addr&((64'd1<<req_q.size)-1))!=0 ||
             (atomic_access&&(req_q.size<2||!cacheable(req_q.addr))) ||
             (req_q.kind==MEM_AMO&&!legal_amo(req_q.amo))) failed();
          else if(master_q==2) begin
            if(req_q.addr<DMA_BASE||req_q.addr>=DMA_LIMIT||
               !(req_q.kind inside {MEM_READ,MEM_WRITE})) failed();
            else state_q<=RAW_REQ;
          end else if(req_q.addr>=MSIP_BASE&&req_q.addr<MSIP_BASE+8) begin
            if(req_q.kind==MEM_WRITE) begin
              if(req_q.wstrb[0]) msip_o[0]<=req_q.wdata[0];
              if(req_q.wstrb[4]) msip_o[1]<=req_q.wdata[32];
            end
            respond(0,{31'b0,msip_o[1],31'b0,msip_o[0]},0,0);
          end else if(req_q.kind==MEM_SC&&!sc_ok) begin
            reservation_valid_q[hart_q]<=0; respond(0,0,0,0);
          end else if(cacheable(req_q.addr)) begin
            sc_success_q<=req_q.kind==MEM_SC&&sc_ok;
            state_q<=OWN_CMD;
          end
          else state_q<=RAW_REQ;
        end
        OWN_CMD: if(l1_cmd_valid[hart_q]&&l1_cmd_ready[hart_q]) state_q<=OWN_WAIT;
        OWN_WAIT: if(l1_rsp_valid[hart_q]&&l1_rsp_ready[hart_q]) begin
          own_hit_q<=l1_rsp[hart_q].hit;
          own_state_q<=l1_rsp[hart_q].entry.state;
          if(l1_rsp[hart_q].hit) begin
            line_q<=l1_rsp[hart_q].entry.data;
            state_q<=do_write?PEER_CMD:PREPARE;
          end else if(l1_rsp[hart_q].entry.state==MSI_M) begin
            victim_base_q<=l1_rsp[hart_q].entry.base;
            transfer(1,l1_rsp[hart_q].entry.base,l1_rsp[hart_q].entry.data,OWN_EVICT_CMD);
          end else state_q<=PEER_CMD;
        end
        OWN_EVICT_CMD: if(l1_cmd_valid[hart_q]&&l1_cmd_ready[hart_q]) state_q<=OWN_EVICT_WAIT;
        OWN_EVICT_WAIT: if(l1_rsp_valid[hart_q]&&l1_rsp_ready[hart_q])
          state_q<=quiescing_q?Q_NEXT:PEER_CMD;
        PEER_CMD: if(l1_cmd_valid[peer]&&l1_cmd_ready[peer]) state_q<=PEER_WAIT;
        PEER_WAIT: if(l1_rsp_valid[peer]&&l1_rsp_ready[peer]) begin
          peer_hit_q<=l1_rsp[peer].hit;
          if(l1_rsp[peer].hit) begin
            if(!own_hit_q) line_q<=l1_rsp[peer].entry.data^128'd1;
            if(l1_rsp[peer].entry.state==MSI_M) begin
              dirty_intervention_q<=1;
              transfer(1,l1_rsp[peer].entry.base,l1_rsp[peer].entry.data,PEER_CHANGE_CMD);
            end else state_q<=do_write?PEER_CHANGE_CMD:PREPARE;
          end else if(own_hit_q) state_q<=PREPARE;
          else transfer(0,{req_q.addr[63:4],4'b0},0,PREPARE);
        end
        PEER_CHANGE_CMD: if(l1_cmd_valid[peer]&&l1_cmd_ready[peer]) state_q<=PEER_CHANGE_WAIT;
        PEER_CHANGE_WAIT: if(l1_rsp_valid[peer]&&l1_rsp_ready[peer]) begin
          invalidated_q<=do_write&&l1_rsp[peer].hit;
          state_q<=PREPARE;
        end
        PREPARE: begin
          install_line_q<=line_q;
          if(do_write) begin
            if(req_q.addr[3]) install_line_q[127:64]<=new_word;
            else install_line_q[63:0]<=new_word;
          end
          state_q<=INSTALL_CMD;
        end
        INSTALL_CMD: if(l1_cmd_valid[hart_q]&&l1_cmd_ready[hart_q]) state_q<=INSTALL_WAIT;
        INSTALL_WAIT: if(l1_rsp_valid[hart_q]&&l1_rsp_ready[hart_q]) begin
          if(do_write) for(int h=0;h<2;h++)
            if(reservation_addr_q[h][63:4]==req_q.addr[63:4]) reservation_valid_q[h]<=0;
          if(req_q.kind==MEM_LR&&!reservation_clear_i[hart_q]) begin
            reservation_valid_q[hart_q]<=1;
            reservation_addr_q[hart_q]<=req_q.addr; reservation_size_q[hart_q]<=req_q.size;
          end
          if(req_q.kind==MEM_SC) reservation_valid_q[hart_q]<=0;
          respond(0,old_word,req_q.kind==MEM_SC&&sc_success_q,do_write?new_word:old_word);
        end
        TRANSFER_REQ: if(l2_req_valid&&l2_req_ready) state_q<=TRANSFER_WAIT;
        TRANSFER_WAIT: if(l2_rsp_valid&&l2_rsp_ready) begin
          l2_id_q<=l2_id_q+1'b1;
          if(l2_rsp.error) failed();
          else if(!transfer_beat_q) begin
            if(!transfer_write_q) line_q[63:0]<=l2_rsp.rdata;
            transfer_beat_q<=1; state_q<=TRANSFER_REQ;
          end else begin
            if(!transfer_write_q) line_q[127:64]<=l2_rsp.rdata;
            state_q<=return_q;
          end
        end
        RAW_REQ: if(l2_req_valid&&l2_req_ready) state_q<=RAW_WAIT;
        RAW_WAIT: if(l2_rsp_valid&&l2_rsp_ready) begin
          l2_id_q<=l2_id_q+1'b1;
          respond(l2_rsp.error,l2_rsp.rdata,0,req_q.kind==MEM_WRITE?req_q.wdata:l2_rsp.rdata);
        end
        RESPONSE: if((master_q==2&&dma_rsp_ready_i)||
                    (master_q<2&&rsp_ready_i[hart_q])) state_q<=IDLE;
        Q_CMD: if(l1_cmd_valid[hart_q]&&l1_cmd_ready[hart_q]) state_q<=Q_WAIT;
        Q_WAIT: if(l1_rsp_valid[hart_q]&&l1_rsp_ready[hart_q]) begin
          reservation_valid_q[hart_q]<=0;
          if(l1_rsp[hart_q].entry.state!=MSI_I) begin
            victim_base_q<=l1_rsp[hart_q].entry.base;
            if(l1_rsp[hart_q].entry.state==MSI_M)
              transfer(1,l1_rsp[hart_q].entry.base,l1_rsp[hart_q].entry.data,OWN_EVICT_CMD);
            else state_q<=OWN_EVICT_CMD;
          end else state_q<=Q_NEXT;
        end
        Q_NEXT: begin
          if(qindex_q==QW'(L1_LINES-1)) begin
            quiesce_done_o[hart_q]<=1; quiescing_q<=0; state_q<=IDLE;
          end else begin qindex_q<=qindex_q+1'b1; state_q<=Q_CMD; end
        end
        default: state_q<=IDLE;
      endcase
`ifndef SYNTHESIS
      if(l2_rsp_valid&&l2_rsp_ready)
        assert(l2_rsp.id==l2_id_q&&!l2_rsp.sc_success)
          else $fatal(1,"CPU06_L2_RESPONSE_ID_OR_TYPE");
      for(int a=0;a<L1_LINES;a++) for(int b=0;b<L1_LINES;b++)
        if(cache_o[0][a].base==cache_o[1][b].base &&
           cache_o[0][a].state!=MSI_I && cache_o[1][b].state!=MSI_I)
          assert(cache_o[0][a].state==MSI_S&&cache_o[1][b].state==MSI_S&&
                 cache_o[0][a].data==cache_o[1][b].data)
            else $fatal(1,"CPU06_SINGLE_WRITER_OR_SHARED_VALUE");
`endif
    end
  end
`ifndef SYNTHESIS
  for(genvar h=0;h<2;h++) begin: held_hart_response
    assert property(@(posedge clk_i) disable iff(!rst_ni)
      rsp_valid_o[h]&&!rsp_ready_i[h] |=> rsp_valid_o[h]&&$stable(rsp_o[h]))
      else $fatal(1,"CPU06_HELD_RESPONSE");
  end
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    dma_rsp_valid_o&&!dma_rsp_ready_i |=> dma_rsp_valid_o&&$stable(dma_rsp_o))
    else $fatal(1,"CPU06_DMA_HELD_RESPONSE");
`endif
endmodule
