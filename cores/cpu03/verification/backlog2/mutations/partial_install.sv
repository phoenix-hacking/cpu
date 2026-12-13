`timescale 1ns/1ps
// Reset is intentionally asynchronous; assertions sample its deasserted state.
/* verilator lint_off SYNCASYNCNET */
// One demand owner, four word beats per 16-byte direct-mapped line. A failed
// writeback retains the original valid dirty victim; a failed refill never
// installs its private partial buffer. External error writes have no effect.
module cpu03_cache #(
  parameter int unsigned LINES = 64,
  parameter bit READ_ONLY = 1'b0
) (
  input logic clk_i, rst_ni,
  input logic req_valid_i,
  output logic req_ready_o,
  input logic [31:0] req_addr_i,
  input logic req_write_i,
  input logic [31:0] req_wdata_i,
  input logic [3:0] req_wstrb_i,
  input logic req_cacheable_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output logic [31:0] rsp_rdata_o,
  output logic rsp_error_o,
  input logic maint_valid_i,
  output logic maint_ready_o,
  input logic maint_invalidate_i,
  output logic maint_rsp_valid_o,
  input logic maint_rsp_ready_i,
  output logic maint_rsp_error_o,
  output logic [31:0] maint_error_addr_o,
  output logic bus_req_valid_o,
  input logic bus_req_ready_i,
  output logic [31:0] bus_req_addr_o,
  output logic bus_req_write_o,
  output logic [31:0] bus_req_wdata_o,
  output logic [3:0] bus_req_wstrb_o,
  input logic bus_rsp_valid_i,
  output logic bus_rsp_ready_o,
  input logic [31:0] bus_rsp_rdata_i,
  input logic bus_rsp_error_i,
  output cpu03_pkg::cache_debug_t debug_o
);
  localparam int unsigned INDEX_BITS = $clog2(LINES);
  localparam int unsigned TAG_BITS = 28 - INDEX_BITS;
  typedef enum logic [3:0] {
    IDLE, LOOKUP, WRITE_REQ, WRITE_RSP, REFILL_REQ, REFILL_RSP,
    UNCACHED_REQ, UNCACHED_RSP, RESPONSE, SCAN, MAINT_RESPONSE
  } state_e;
  state_e state_q;
  logic [127:0] data_q [0:LINES-1];
  logic [TAG_BITS-1:0] tags_q [0:LINES-1];
  logic [LINES-1:0] valid_q, dirty_q;
  logic [31:0] owner_addr_q, owner_wdata_q, victim_addr_q;
  logic [3:0] owner_wstrb_q;
  logic owner_write_q, owner_cacheable_q;
  logic [127:0] victim_q, refill_q, completed_line;
  logic [INDEX_BITS-1:0] owner_index, scan_q;
  logic [TAG_BITS-1:0] owner_tag;
  logic [1:0] beat_q;
  logic [31:0] response_data_q, error_addr_q;
  logic response_error_q, maintenance_q, invalidate_q;
  logic hit, bus_request, bus_response;
  logic [63:0] hits_q, misses_q, writebacks_q, refill_words_q, reads_q, writes_q;
  logic [63:0] generation_q, owner_generation_q;
  assign owner_index = owner_addr_q[INDEX_BITS+3:4];
  assign owner_tag = owner_addr_q[31:INDEX_BITS+4];
  assign hit = valid_q[owner_index] && tags_q[owner_index] == owner_tag;
  assign req_ready_o = rst_ni && state_q == IDLE && !maint_valid_i;
  assign maint_ready_o = rst_ni && state_q == IDLE;
  assign rsp_valid_o = state_q == RESPONSE;
  assign rsp_rdata_o = response_data_q;
  assign rsp_error_o = response_error_q;
  assign maint_rsp_valid_o = state_q == MAINT_RESPONSE;
  assign maint_rsp_error_o = response_error_q;
  assign maint_error_addr_o = error_addr_q;
  assign bus_req_valid_o = rst_ni && (state_q == WRITE_REQ || state_q == REFILL_REQ || state_q == UNCACHED_REQ);
  assign bus_rsp_ready_o = rst_ni && (state_q == WRITE_RSP || state_q == REFILL_RSP || state_q == UNCACHED_RSP);
  assign bus_request = bus_req_valid_o && bus_req_ready_i;
  assign bus_response = bus_rsp_valid_i && bus_rsp_ready_o;
  always_comb begin
    bus_req_addr_o = {owner_addr_q[31:2],2'b0};
    bus_req_write_o = 1'b0; bus_req_wdata_o = 0; bus_req_wstrb_o = 0;
    if (state_q == WRITE_REQ || state_q == WRITE_RSP) begin
      bus_req_addr_o = victim_addr_q + {28'b0,beat_q,2'b0};
      bus_req_write_o = 1'b1;
      bus_req_wdata_o = victim_q[32*int'(beat_q)+:32];
      bus_req_wstrb_o = 4'hf;
    end else if (state_q == REFILL_REQ || state_q == REFILL_RSP) begin
      bus_req_addr_o = {owner_addr_q[31:4],beat_q,2'b0};
    end else if (state_q == UNCACHED_REQ || state_q == UNCACHED_RSP) begin
      bus_req_write_o = owner_write_q;
      bus_req_wdata_o = owner_write_q ? owner_wdata_q : 32'b0;
      bus_req_wstrb_o = owner_write_q ? owner_wstrb_q : 4'b0;
    end
    completed_line = refill_q;
    completed_line[32*int'(beat_q)+:32] = bus_rsp_rdata_i;
    if (owner_write_q && !READ_ONLY)
      for (int b=0;b<4;b++)
        if (owner_wstrb_q[b]) completed_line[32*int'(owner_addr_q[3:2])+8*b+:8] = owner_wdata_q[8*b+:8];
    debug_o = '0;
    debug_o.busy = state_q != IDLE;
    debug_o.request = req_valid_i && req_ready_o;
    debug_o.hit = state_q == LOOKUP && owner_cacheable_q && hit;
    debug_o.miss = state_q == LOOKUP && owner_cacheable_q && !hit;
    debug_o.writeback = state_q == WRITE_REQ || state_q == WRITE_RSP;
    debug_o.refill = state_q == REFILL_REQ || state_q == REFILL_RSP;
    debug_o.uncached = state_q == UNCACHED_REQ || state_q == UNCACHED_RSP;
    debug_o.install = state_q == REFILL_RSP && bus_response && !bus_rsp_error_i && beat_q == 2'd3;
    debug_o.invalidate = maint_valid_i && maint_ready_o && maint_invalidate_i;
    debug_o.generation = generation_q; debug_o.owner_generation = owner_generation_q;
    debug_o.owner_addr = owner_addr_q; debug_o.victim_addr = victim_addr_q;
    debug_o.beat = beat_q;
    debug_o.hits = hits_q; debug_o.misses = misses_q;
    debug_o.writebacks = writebacks_q; debug_o.refill_words = refill_words_q;
    debug_o.bus_reads = reads_q; debug_o.bus_writes = writes_q;
  end
`ifndef SYNTHESIS
  initial begin
    assert (LINES >= 2 && (LINES & (LINES-1)) == 0)
      else $fatal(1,"CPU3 cache LINES must be a power of two >= 2");
  end
`endif
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= IDLE; valid_q <= '0; dirty_q <= '0;
      owner_addr_q <= 0; owner_wdata_q <= 0; owner_wstrb_q <= 0;
      owner_write_q <= 0; owner_cacheable_q <= 0;
      victim_addr_q <= 0; victim_q <= 0; refill_q <= 0; beat_q <= 0;
      scan_q <= 0; response_data_q <= 0; response_error_q <= 0;
      error_addr_q <= 0; maintenance_q <= 0; invalidate_q <= 0;
      hits_q <= 0; misses_q <= 0; writebacks_q <= 0;
      refill_words_q <= 0; reads_q <= 0; writes_q <= 0;
      generation_q <= 0; owner_generation_q <= 0;
    end else begin
      if (bus_request) begin
        if (bus_req_write_o) writes_q <= writes_q + 64'd1;
        else reads_q <= reads_q + 64'd1;
      end
      case (state_q)
        IDLE: begin
          response_error_q <= 0; response_data_q <= 0; error_addr_q <= 0;
          if (maint_valid_i) begin
            if (maint_invalidate_i) generation_q <= generation_q + 64'd1;
            maintenance_q <= 1; invalidate_q <= maint_invalidate_i;
            scan_q <= 0; state_q <= SCAN;
          end else if (req_valid_i) begin
            owner_addr_q <= req_addr_i; owner_write_q <= req_write_i && !READ_ONLY;
            owner_wdata_q <= req_wdata_i; owner_wstrb_q <= req_wstrb_i;
            owner_cacheable_q <= req_cacheable_i; maintenance_q <= 0;
            owner_generation_q <= generation_q;
            state_q <= LOOKUP;
          end
        end
        LOOKUP: begin
          if (!owner_cacheable_q) state_q <= UNCACHED_REQ;
          else if (hit) begin
            hits_q <= hits_q + 64'd1;
            response_data_q <= data_q[owner_index][32*int'(owner_addr_q[3:2])+:32];
            if (owner_write_q && !READ_ONLY) begin
              for (int b=0;b<4;b++)
                if (owner_wstrb_q[b]) data_q[owner_index][32*int'(owner_addr_q[3:2])+8*b+:8] <= owner_wdata_q[8*b+:8];
              dirty_q[owner_index] <= 1;
            end
            state_q <= RESPONSE;
          end else begin
            misses_q <= misses_q + 64'd1; beat_q <= 0; refill_q <= 0;
            if (valid_q[owner_index] && dirty_q[owner_index] && !READ_ONLY) begin
              victim_q <= data_q[owner_index];
              victim_addr_q <= {tags_q[owner_index],owner_index,4'b0};
              writebacks_q <= writebacks_q + 64'd1; state_q <= WRITE_REQ;
            end else state_q <= REFILL_REQ;
          end
        end
        WRITE_REQ: if (bus_request) state_q <= WRITE_RSP;
        WRITE_RSP: if (bus_response) begin
          if (bus_rsp_error_i) begin
            response_error_q <= 1; error_addr_q <= victim_addr_q + {28'b0,beat_q,2'b0};
            state_q <= maintenance_q ? MAINT_RESPONSE : RESPONSE;
          end else if (beat_q == 2'd3) begin
            beat_q <= 0;
            if (maintenance_q) begin
              dirty_q[scan_q] <= 0;
              if (invalidate_q) valid_q[scan_q] <= 0;
              if (scan_q == INDEX_BITS'(LINES-1)) state_q <= MAINT_RESPONSE;
              else begin scan_q <= scan_q + 1'b1; state_q <= SCAN; end
            end else begin
              dirty_q[owner_index] <= 0; state_q <= REFILL_REQ;
            end
          end else begin beat_q <= beat_q + 2'd1; state_q <= WRITE_REQ; end
        end
        REFILL_REQ: if (bus_request) state_q <= REFILL_RSP;
        REFILL_RSP: if (bus_response) begin
          if (bus_rsp_error_i) begin response_error_q <= 1; state_q <= RESPONSE; valid_q[owner_index] <= 1; tags_q[owner_index] <= owner_tag; data_q[owner_index] <= refill_q; end // deliberate partial-install defect
          else begin
            refill_words_q <= refill_words_q + 64'd1;
            refill_q[32*int'(beat_q)+:32] <= bus_rsp_rdata_i;
            if (beat_q == 2'd3) begin
              data_q[owner_index] <= completed_line; tags_q[owner_index] <= owner_tag;
              valid_q[owner_index] <= 1; dirty_q[owner_index] <= owner_write_q && !READ_ONLY;
              response_data_q <= completed_line[32*int'(owner_addr_q[3:2])+:32];
              state_q <= RESPONSE;
            end else begin beat_q <= beat_q + 2'd1; state_q <= REFILL_REQ; end
          end
        end
        UNCACHED_REQ: if (bus_request) state_q <= UNCACHED_RSP;
        UNCACHED_RSP: if (bus_response) begin
          response_data_q <= bus_rsp_rdata_i; response_error_q <= bus_rsp_error_i;
          state_q <= RESPONSE;
        end
        RESPONSE: if (rsp_ready_i) state_q <= IDLE;
        SCAN: begin
          if (valid_q[scan_q] && dirty_q[scan_q] && !READ_ONLY) begin
            victim_q <= data_q[scan_q]; victim_addr_q <= {tags_q[scan_q],scan_q,4'b0};
            beat_q <= 0; writebacks_q <= writebacks_q + 64'd1; state_q <= WRITE_REQ;
          end else begin
            if (invalidate_q) valid_q[scan_q] <= 0;
            if (scan_q == INDEX_BITS'(LINES-1)) state_q <= MAINT_RESPONSE;
            else scan_q <= scan_q + 1'b1;
          end
        end
        MAINT_RESPONSE: if (maint_rsp_ready_i) begin maintenance_q <= 0; state_q <= IDLE; end
        default: state_q <= IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property (@(posedge clk_i) disable iff(!rst_ni)
    bus_req_valid_o && !bus_req_ready_i |=>
      bus_req_valid_o && $stable({bus_req_addr_o,bus_req_write_o,bus_req_wdata_o,bus_req_wstrb_o}));
  assert property (@(posedge clk_i) disable iff(!rst_ni)
    rsp_valid_o && !rsp_ready_i |=> rsp_valid_o && $stable({rsp_rdata_o,rsp_error_o}));
  assert property (@(posedge clk_i) disable iff(!rst_ni)
    state_q == WRITE_RSP && bus_response && bus_rsp_error_i |=>
      dirty_q[$past(maintenance_q) ? $past(scan_q) : $past(owner_index)]);
`endif
endmodule
/* verilator lint_on SYNCASYNCNET */
