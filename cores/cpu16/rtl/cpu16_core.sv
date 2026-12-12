`timescale 1ns/1ps
// One irrevocable instruction, one outstanding element. The memory provider
// returns right-justified data and makes stores visible only on success.
module cpu16_core #(
  parameter int VLEN = 256,
  parameter int LANES = 2
) (
  input logic clk_i, rst_ni,
  input logic cmd_valid_i, output logic cmd_ready_o,
  input cpu16_pkg::command_t cmd_i,
  output logic done_valid_o, input logic done_ready_i,
  output cpu16_pkg::completion_t done_o,
  output logic req_valid_o, input logic req_ready_i,
  output cpu16_pkg::request_t req_o,
  input logic rsp_valid_i, output logic rsp_ready_o,
  input cpu16_pkg::response_t rsp_i,
  output logic stale_o,
  output logic [63:0] vtype_o,
  output logic [15:0] vl_o, vstart_o
);
  import cpu16_pkg::*;
  localparam int WORDS = 32 * VLEN / 64;
  localparam int WORD_BITS = $clog2(WORDS);
  localparam int INDEX_BITS = $clog2(VLEN);
  typedef enum logic [2:0] {IDLE, COMPUTE, REQUEST, RESPONSE, FINISH} state_t;
  state_t state_q;
  decoded_t incoming, op_q;
  logic [63:0] rs1_q, rs2_q;
  completion_t done_q;
  logic [63:0] type_q, next_type, accumulator_q, sum;
  logic [15:0] vl_q, start_q, next_vl, capacity, max_q, index_q;
  logic [1:0] size;
  logic [63:0] vrf [WORDS];
  logic [63:0] left [LANES], right [LANES], result [LANES];
  logic [63:0] write_data [LANES];
  logic [15:0] write_index [LANES];
  logic [LANES-1:0] lane_enable, write_enable;
  logic memory_enabled, matching, last, reducing;

  cpu16_decode #(.VLEN(VLEN)) dispatch (
    .insn_i(cmd_i.insn), .rs1_i(cmd_i.rs1), .rs2_i(cmd_i.rs2), .vtype_i(type_q), .vl_i(vl_q), .vstart_i(start_q),
    .dec_o(incoming), .next_type_o(next_type), .next_vl_o(next_vl), .vlmax_o(capacity)
  );
  assign cmd_ready_o = rst_ni && state_q == IDLE;
  assign done_valid_o = rst_ni && state_q == FINISH;
  assign done_o = done_q;
  assign vtype_o = type_q;
  assign vl_o = vl_q;
  assign vstart_o = start_q;
  assign size = type_q[4:3];
  assign reducing = op_q.op == RED_SUM;
  assign last = index_q + 16'd1 >= vl_q;

  // Each element lies within one 64-bit word. Aligned LMUL groups span
  // adjacent registers. The only cross-element write is the final reduction.
  function automatic logic [WORD_BITS+2:0] address(
    input logic [4:0] regno, input logic [15:0] idx, input logic [1:0] sew
  );
    return (WORD_BITS+3)'(int'(regno) * (VLEN/8) + (int'(idx) << sew));
  endfunction

  function automatic logic [63:0] read_element(
    input logic [4:0] regno, input logic [15:0] idx
  );
    logic [WORD_BITS+2:0] pos;
    pos = address(regno,idx,size);
    return (vrf[pos[WORD_BITS+2:3]] >> {pos[2:0],3'b000}) & width_mask(size);
  endfunction

  function automatic logic mask_bit(input logic [INDEX_BITS-1:0] idx);
    return vrf[WORD_BITS'(idx[INDEX_BITS-1:6])][idx[5:0]];
  endfunction

  for (genvar p=0; p<LANES; p++) begin : lanes
    always_comb begin : select_operands
      logic [15:0] idx;
      logic [63:0] offset, src;
      idx = index_q + 16'(p);
      lane_enable[p] = idx < vl_q && (op_q.unmasked || mask_bit(INDEX_BITS'(idx)));
      offset = op_q.immediate_src ? 64'(op_q.vs1) : rs1_q;
      right[p] = read_element(op_q.vs1,idx);
      if (op_q.scalar_src) right[p] = rs1_q & width_mask(size);
      if (op_q.immediate_src) right[p] = {{59{op_q.vs1[4]}},op_q.vs1} & width_mask(size);
      src = 64'(idx);
      case (op_q.op)
        GATHER: src = op_q.scalar_src || op_q.immediate_src ? offset : right[p];
        SLIDE_UP: begin
          if (64'(idx) < offset) lane_enable[p] = 0;
          src = 64'(idx) - offset;
        end
        SLIDE_DOWN: src = offset >= 64'(max_q) ? '1 : 64'(idx) + offset;
        default: ;
      endcase
      left[p] = src < 64'(max_q) ? read_element(op_q.vs2,src[15:0]) : '0;
    end
    cpu16_lane arithmetic (
      .op_i(op_q.op), .left_i(left[p]), .right_i(right[p]), .result_o(result[p])
    );
  end
  assign sum = accumulator_q + (lane_enable[0] ? left[0] : 64'd0);

  // Masked or prestart elements never enter the memory interface. A stale
  // response is drained without consuming the current element's ownership.
  assign memory_enabled = op_q.unmasked || mask_bit(INDEX_BITS'(index_q));
  assign req_valid_o = rst_ni && state_q == REQUEST && memory_enabled;
  always_comb begin
    req_o.id = {done_q.epoch,done_q.tag,index_q};
    req_o.write = op_q.op == STORE;
    req_o.size = size;
    req_o.data = req_o.write ? read_element(op_q.vd,index_q) : '0;
    if (op_q.indexed) req_o.addr = rs1_q + read_element(op_q.vs2,index_q);
    else if (op_q.strided) req_o.addr = rs1_q + rs2_q * 64'(index_q);
    else req_o.addr = rs1_q + (64'(index_q) << size);
  end
  assign rsp_ready_o = rst_ni;
  assign matching = state_q == RESPONSE && rsp_i.id == req_o.id;
  assign stale_o = rst_ni && rsp_valid_i && !matching;

  always_comb begin
    for (int p=0; p<LANES; p++) begin
      write_enable[p] = state_q == COMPUTE && !reducing && lane_enable[p];
      write_data[p] = result[p];
      write_index[p] = index_q + 16'(p);
    end
    if (state_q == COMPUTE && reducing && last) begin
      write_enable[0] = 1;
      write_index[0] = 0;
      write_data[0] = sum;
    end
    if (matching && rsp_valid_i && !rsp_i.fault && op_q.op == LOAD) begin
      write_enable[0] = 1;
      write_data[0] = rsp_i.data;
    end
  end

  // Disjoint byte enables allow adjacent lanes to update a common word.
  // Inactive, tail and masked bytes keep their old values for both policies.
  always_ff @(posedge clk_i) begin : register_file
    if (!rst_ni) begin
      for (int w=0; w<WORDS; w++) vrf[w] <= '0;
    end else begin
      for (int p=0; p<LANES; p++) begin
        logic [WORD_BITS+2:0] pos;
        pos = address(op_q.vd,write_index[p],size);
        for (int b=0; b<8; b++) begin
          if (write_enable[p] && b < (1 << size))
            vrf[pos[WORD_BITS+2:3]][(int'(pos[2:0])+b)*8 +: 8] <= write_data[p][b*8 +: 8];
        end
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      state_q <= IDLE;
      vl_q <= 0;
      type_q <= 64'h8000_0000_0000_0000;
      start_q <= 0;
      rs1_q <= 0;
      rs2_q <= 0;
      op_q <= '0;
      done_q <= '0;
      max_q <= 0;
      index_q <= 0;
      accumulator_q <= 0;
    end else begin
      case (state_q)
        IDLE: if (cmd_valid_i) begin
          rs1_q <= cmd_i.rs1;
          rs2_q <= cmd_i.rs2;
          op_q <= incoming;
          max_q <= capacity;
          index_q <= start_q;
          done_q <= '{epoch:cmd_i.epoch, tag:cmd_i.tag, pc:cmd_i.pc, default:'0};
          state_q <= FINISH;
          case (incoming.op)
            INVALID: begin
              done_q.trap <= 1;
              done_q.cause <= 2;
              done_q.tval <= 64'(cmd_i.insn);
            end
            CONFIGURE: begin
              vl_q <= next_vl;
              type_q <= next_type;
              start_q <= 0;
              done_q.rd <= incoming.vd;
              done_q.scalar <= 64'(next_vl);
            end
            default: begin
              if (start_q >= vl_q) start_q <= 0;
              else if (incoming.op == LOAD || incoming.op == STORE) state_q <= REQUEST;
              else begin
                accumulator_q <= read_element(incoming.vs1,0);
                state_q <= COMPUTE;
              end
            end
          endcase
        end
        COMPUTE: begin
          if (reducing) accumulator_q <= sum;
          if (reducing ? last : (int'(index_q) + LANES >= int'(vl_q))) begin
            state_q <= FINISH;
            start_q <= 0;
          end else index_q <= index_q + (reducing ? 16'd1 : 16'(LANES));
        end
        REQUEST: begin
          if (!memory_enabled) begin
            if (last) begin
              state_q <= FINISH;
              start_q <= 0;
            end else index_q <= index_q + 1'b1;
          end else if (req_ready_i) state_q <= RESPONSE;
        end
        RESPONSE: if (rsp_valid_i && matching) begin
          if (rsp_i.fault) begin
            done_q.trap <= 1;
            done_q.cause <= rsp_i.cause;
            done_q.tval <= req_o.addr;
            start_q <= index_q;
            state_q <= FINISH;
          end else if (last) begin
            state_q <= FINISH;
            start_q <= 0;
          end else begin
            index_q <= index_q + 1'b1;
            state_q <= REQUEST;
          end
        end
        FINISH: if (done_ready_i) state_q <= IDLE;
        default: state_q <= IDLE;
      endcase
    end
  end

`ifndef SYNTHESIS
  initial begin
    assert (VLEN == 128 || VLEN == 256) else $fatal(1,"CPU16_VLEN");
    assert (LANES == 1 || LANES == 2 || LANES == 4) else $fatal(1,"CPU16_LANES");
  end
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    req_valid_o && !req_ready_i |=> req_valid_o && $stable(req_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    done_valid_o && !done_ready_i |=> done_valid_o && $stable(done_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    req_valid_o |-> index_q < vl_q && index_q >= start_q);
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    state_q == RESPONSE && stale_o |=> state_q == RESPONSE && $stable(index_q));
`endif
endmodule
