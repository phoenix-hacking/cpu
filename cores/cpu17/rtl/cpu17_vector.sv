`timescale 1ns/1ps
// One irrevocable instruction, one outstanding element. The memory provider
// returns right-justified data and makes stores visible only on success.
module cpu17_vector #(
  parameter int VLEN = 256,
  parameter int LANES = 2,
  parameter int WRITE_BANKS = 2
) (
  input logic clk_i, rst_ni,
  output cpu17_pkg::beat_t beat_o,input cpu17_pkg::beat_result_t beat_i,
  input logic beat_grant_i,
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
  logic [1:0] size, write_size;
  logic [2:0] field_q, vcsr_q;
  logic [4:0] field_reg, write_reg;
  logic [63:0] csr_old;
  logic [INDEX_BITS-1:0] csr_new, csr_operand;
  logic csr_write;
  logic memory_op, floating, fp_reducing;
  logic [2:0] frm_q;
  logic [63:0] fp_data;
  logic [4:0] fp_flags;
  localparam int ROWS = WORDS/WRITE_BANKS;
  localparam int BANK_BITS = WRITE_BANKS > 1 ? $clog2(WRITE_BANKS) : 1;
  localparam int ROW_BITS = $clog2(ROWS);
  logic [63:0] vrf [WRITE_BANKS][ROWS];
  logic [7:0] bank_mask [WRITE_BANKS];
  logic [63:0] bank_data [WRITE_BANKS];
  logic [ROW_BITS-1:0] bank_row [WRITE_BANKS];
  logic [15:0] advance, packed_count_q;
  logic compressing, selected;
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
  assign floating = op_q.op == FLOAT_OP;
  assign fp_reducing = op_q.op == FP_REDUCE;
  assign reducing = op_q.op == REDUCE || fp_reducing;
  assign compressing = op_q.op == COMPRESS;
  assign memory_op = op_q.op == LOAD || op_q.op == STORE;
  assign last = index_q + 16'd1 >= (memory_op ? op_q.mem.length : vl_q);
  assign field_reg = op_q.vd + 5'(field_q) * 5'(op_q.mem.spacing);
  assign write_reg = memory_op ? field_reg : op_q.vd;
  assign write_size = memory_op ? op_q.mem.data_size : size;

  // Scalar CSR instructions can inspect and restore state even while vill is set.
  always_comb begin
    case (cmd_i.insn[31:20])
      12'h008: csr_old = 64'(start_q);
      12'h009: csr_old = 64'(vcsr_q[0]);
      12'h00a: csr_old = 64'(vcsr_q[2:1]);
      12'h00f: csr_old = 64'(vcsr_q);
      12'hc20: csr_old = 64'(vl_q);
      12'hc21: csr_old = type_q;
      default: csr_old = 64'(VLEN/8);
    endcase
    csr_operand = cmd_i.insn[14] ? INDEX_BITS'(cmd_i.insn[19:15]) : cmd_i.rs1[INDEX_BITS-1:0];
    csr_write = cmd_i.insn[13:12] == 1 || cmd_i.insn[19:15] != 0;
    case (cmd_i.insn[13:12])
      2: csr_new = csr_old[INDEX_BITS-1:0] | csr_operand;
      3: csr_new = csr_old[INDEX_BITS-1:0] & ~csr_operand;
      default: csr_new = csr_operand;
    endcase
  end

  // Each element lies within one 64-bit word. Aligned LMUL groups span
  // adjacent registers. The only cross-element write is the final reduction.
  function automatic logic [WORD_BITS+2:0] address(
    input logic [4:0] regno, input logic [15:0] idx, input logic [1:0] sew
  );
    return (WORD_BITS+3)'(int'(regno) * (VLEN/8) + (int'(idx) << sew));
  endfunction

  function automatic logic [63:0] read_word(input logic [WORD_BITS-1:0] word_no);
    return vrf[int'(word_no)%WRITE_BANKS][int'(word_no)/WRITE_BANKS];
  endfunction

  function automatic logic [63:0] read_element(
    input logic [4:0] regno, input logic [15:0] idx, input logic [1:0] eew
  );
    logic [WORD_BITS+2:0] pos;
    pos = address(regno,idx,eew);
    return (read_word(pos[WORD_BITS+2:3]) >> {pos[2:0],3'b000}) & width_mask(eew);
  endfunction

  function automatic logic mask_bit(input logic [INDEX_BITS-1:0] idx);
    logic [63:0] word_data;
    word_data = read_word(WORD_BITS'(idx[INDEX_BITS-1:6]));
    return word_data[idx[5:0]];
  endfunction

  for (genvar p=0; p<LANES; p++) begin : lanes
    always_comb begin : select_operands
      logic [15:0] idx;
      logic [63:0] offset, src;
      logic insert;
      idx = index_q + 16'(p);
      lane_enable[p] = idx < vl_q && (op_q.unmasked || mask_bit(INDEX_BITS'(idx)));
      offset = op_q.immediate_src ? 64'(op_q.vs1) : rs1_q;
      right[p] = read_element(op_q.vs1,idx,size);
      if (op_q.scalar_src) right[p] = rs1_q & width_mask(size);
      if (op_q.immediate_src) right[p] = {{59{op_q.vs1[4]}},op_q.vs1} & width_mask(size);
      src = 64'(idx);
      insert = 0;
      case (op_q.op)
        GATHER16: src = read_element(op_q.vs1,idx,1);
        SLIDE1_UP: begin
          insert = idx == 0;
          src = 64'(idx) - 1;
        end
        SLIDE1_DOWN: begin
          insert = idx + 1'b1 == vl_q;
          src = 64'(idx) + 1;
        end
        GATHER: src = op_q.scalar_src || op_q.immediate_src ? offset : right[p];
        SLIDE_UP: begin
          if (64'(idx) < offset) lane_enable[p] = 0;
          src = 64'(idx) - offset;
        end
        SLIDE_DOWN: src = offset >= 64'(max_q) ? '1 : 64'(idx) + offset;
        default: ;
      endcase
      left[p] = src < 64'(max_q) ? read_element(op_q.vs2,src[15:0],size) : '0;
      if (insert) begin
        left[p] = rs1_q & width_mask(size);
        if (op_q.fp_insert && size == 2 && !(&rs1_q[63:32])) left[p] = 64'h7fc00000;
      end
    end
    assign result[p]=beat_i.value[p];
  end

  // All operands are read from this context, including the old accumulator.
  // An unsuccessful arbitration must not advance index, flags or the VRF.
  always_comb begin
    beat_o='0;
    beat_o.math=state_q==COMPUTE;
    if (matching && rsp_valid_i && !rsp_i.fault && op_q.op==LOAD)
      beat_o.load_banks[1'((int'(field_reg)*(VLEN/8)+(int'(index_q)<<write_size))>>3)]=1;
    beat_o.op=op_q.op;
    for (int p=0;p<LANES;p++) begin
      beat_o.lhs[p]=left[p];
      beat_o.rhs[p]=right[p];
    end
    beat_o.fp_fn=op_q.fp_fn;
    beat_o.dbl=size[0];
    beat_o.scalar=op_q.scalar_src;
    beat_o.frm=frm_q;
    beat_o.fs1=fp_reducing ? accumulator_q : op_q.scalar_src ? rs1_q : right[0];
    beat_o.old_vd=read_element(op_q.vd,index_q,size);
  end
  assign fp_data=beat_i.fp_value;
  assign fp_flags=beat_i.flags;
  always_comb begin : reduction_step
    logic [63:0] bias;
    // Flipping the SEW sign bit maps signed order to unsigned order.
    bias = op_q.reduction_fn[0] ? (64'd1 << ((8 << size)-1)) : 0;
    sum = accumulator_q;
    // Both FP sum encodings use a deterministic left fold. Only active
    // elements enter the fold. The seed stays bit-exact for an empty mask.
    if (lane_enable[0] && fp_reducing) sum = fp_data;
    else if (lane_enable[0]) begin
      case (op_q.reduction_fn)
        0: sum = accumulator_q + left[0];
        1: sum = accumulator_q & left[0];
        2: sum = accumulator_q | left[0];
        3: sum = accumulator_q ^ left[0];
        4,5: if ((left[0]^bias) < (accumulator_q^bias)) sum = left[0];
        6,7: if ((left[0]^bias) > (accumulator_q^bias)) sum = left[0];
      endcase
    end
  end
  always_comb begin : compress_mask
    logic [63:0] word_data;
    word_data = read_element(op_q.vs1,index_q >> 6,3);
    selected = word_data[index_q[5:0]];
  end

  // Masked or prestart elements never enter the memory interface. A stale
  // response is drained without consuming the current element's ownership.
  assign memory_enabled = op_q.unmasked || mask_bit(INDEX_BITS'(index_q));
  assign req_valid_o = rst_ni && state_q == REQUEST && memory_enabled;
  always_comb begin
    logic [63:0] offset;
    req_o.id = {done_q.epoch,done_q.tag,index_q,field_q};
    req_o.write = op_q.op == STORE;
    req_o.size = op_q.mem.data_size;
    req_o.data = req_o.write ? read_element(field_reg,index_q,op_q.mem.data_size) : '0;
    if (op_q.mem.indexed) offset = read_element(op_q.vs2,index_q,op_q.mem.index_size);
    else if (op_q.mem.strided) offset = rs2_q * 64'(index_q);
    else offset = (64'(index_q) * (64'(op_q.mem.nf)+1)) << op_q.mem.data_size;
    req_o.addr = rs1_q + offset + (64'(field_q) << op_q.mem.data_size);
  end
  assign rsp_ready_o = rst_ni && (!(|beat_o.load_banks) || beat_grant_i);
  assign matching = state_q == RESPONSE && rsp_i.id == req_o.id;
  assign stale_o = rst_ni && rsp_valid_i && !matching;

  always_comb begin
    for (int p=0; p<LANES; p++) begin
      write_enable[p] = state_q == COMPUTE && !reducing && !compressing && lane_enable[p];
      write_data[p] = result[p];
      write_index[p] = index_q + 16'(p);
    end
    if (state_q == COMPUTE && floating) begin
      write_enable = '0;
      write_enable[0] = lane_enable[0];
      write_data[0] = fp_data;
    end
    if (state_q == COMPUTE && compressing && selected) begin
      write_enable[0] = 1;
      write_index[0] = packed_count_q;
      write_data[0] = left[0];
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

  // Each bank writes one row per beat. Coalesce disjoint bytes in the
  // same word. On a conflicting row stop before that lane, then retry the
  // entire suffix from the new index (including any intervening mask bits).
  always_comb begin : schedule_writes
    logic blocked;
    blocked = 0;
    advance = reducing || compressing || floating ? 16'd1 : 16'(LANES);
    for (int k=0; k<WRITE_BANKS; k++) begin
      bank_mask[k] = 0;
      bank_row[k] = 0;
      bank_data[k] = 0;
    end
    for (int p=0; p<LANES; p++) begin
      logic [WORD_BITS+2:0] pos;
      logic [ROW_BITS-1:0] row;
      logic [BANK_BITS-1:0] bank;
      pos = address(write_reg,write_index[p],write_size);
      bank = BANK_BITS'(int'(pos[WORD_BITS+2:3])%WRITE_BANKS);
      row = ROW_BITS'(int'(pos[WORD_BITS+2:3])/WRITE_BANKS);
      if (!blocked && write_enable[p]) begin
        if (bank_mask[bank] != 0 && bank_row[bank] != row) begin
          blocked = 1;
          advance = 16'(p);
        end else begin
          bank_row[bank] = row;
          for (int b=0; b<8; b++) begin
            if (b < (1 << write_size)) begin
              bank_mask[bank][int'(pos[2:0])+b] = 1;
              bank_data[bank][(int'(pos[2:0])+b)*8 +: 8] = write_data[p][b*8 +: 8];
            end
          end
        end
      end
    end
  end
  for (genvar k=0; k<WRITE_BANKS; k++) begin : register_banks
    always_ff @(posedge clk_i) begin
      if (!rst_ni) begin
        for (int r=0; r<ROWS; r++) vrf[k][r] <= '0;
      end else begin
        for (int b=0; b<8; b++) begin
          if (bank_mask[k][b] && beat_grant_i) vrf[k][bank_row[k]][b*8+:8] <= bank_data[k][b*8+:8];
        end
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      state_q <= IDLE;
      field_q <= 0;
      vcsr_q <= 0;
      vl_q <= 0;
      type_q <= 64'h8000_0000_0000_0000;
      start_q <= 0;
      frm_q <= 0;
      rs1_q <= 0;
      rs2_q <= 0;
      op_q <= '0;
      done_q <= '0;
      max_q <= 0;
      index_q <= 0;
      accumulator_q <= 0;
      packed_count_q <= 0;
    end else begin
      case (state_q)
        IDLE: if (cmd_valid_i) begin
          frm_q <= cmd_i.frm;
          rs1_q <= cmd_i.rs1;
          rs2_q <= cmd_i.rs2;
          op_q <= incoming;
          packed_count_q <= 0;
          max_q <= capacity;
          index_q <= start_q;
          field_q <= 0;
          done_q <= '{epoch:cmd_i.epoch, tag:cmd_i.tag, pc:cmd_i.pc, default:'0};
          state_q <= FINISH;
          case (((incoming.op inside {FLOAT_OP,FP_REDUCE}) || incoming.fp_insert)
                && cmd_i.frm > 4 ? INVALID : incoming.op)
            INVALID: begin
              done_q.trap <= 1;
              done_q.cause <= 2;
              done_q.tval <= 64'(cmd_i.insn);
            end
            VECTOR_CSR: begin
              done_q.rd <= incoming.vd;
              done_q.scalar <= csr_old;
              if (csr_write) begin
                case (cmd_i.insn[31:20])
                  12'h008: start_q <= 16'(csr_new[INDEX_BITS-1:0]);
                  12'h009: vcsr_q[0] <= csr_new[0];
                  12'h00a: vcsr_q[2:1] <= csr_new[1:0];
                  12'h00f: vcsr_q <= csr_new[2:0];
                  default: ;
                endcase
              end
            end
            LOAD, STORE: begin
              if (start_q >= incoming.mem.length) start_q <= 0;
              else state_q <= REQUEST;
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
              else begin
                accumulator_q <= read_element(incoming.vs1,0,size);
                state_q <= COMPUTE;
              end
            end
          endcase
        end
        COMPUTE: if (beat_grant_i) begin
          if (floating && lane_enable[0]) done_q.fflags <= done_q.fflags | fp_flags;
          if (fp_reducing && lane_enable[0]) done_q.fflags <= done_q.fflags | fp_flags;
          if (reducing) accumulator_q <= sum;
          if (compressing && selected) packed_count_q <= packed_count_q + 1'b1;
          if (index_q + advance >= vl_q) begin
            state_q <= FINISH;
            start_q <= 0;
          end else index_q <= index_q + advance;
        end
        REQUEST: begin
          if (!memory_enabled) begin
            if (last) begin
              state_q <= FINISH;
              start_q <= 0;
            end else index_q <= index_q + 1'b1;
          end else if (req_ready_i) state_q <= RESPONSE;
        end
        RESPONSE: if (rsp_valid_i && matching && rsp_ready_o) begin
          if (rsp_i.fault) begin
            // A synchronous fault after segment zero trims vl for FF loads.
            // Earlier successful fields may be visible. Retry starts at field 0.
            if (op_q.mem.fof && index_q != 0) begin
              vl_q <= index_q;
              start_q <= 0;
            end else begin
              done_q.trap <= 1;
              done_q.cause <= rsp_i.cause;
              done_q.tval <= req_o.addr;
              start_q <= index_q;
            end
            state_q <= FINISH;
          end else if (field_q != op_q.mem.nf) begin
            field_q <= field_q + 1'b1;
            state_q <= REQUEST;
          end else if (last) begin
            state_q <= FINISH;
            start_q <= 0;
          end else begin
            index_q <= index_q + 1'b1;
            field_q <= 0;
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
    assert (WRITE_BANKS == 2) else $fatal(1,"CPU16_WRITE_BANKS");
    assert (LANES == 1 || LANES == 2 || LANES == 4) else $fatal(1,"CPU16_LANES");
  end
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    state_q == COMPUTE |-> advance > 0 && advance <= 16'(LANES));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    req_valid_o && !req_ready_i |=> req_valid_o && $stable(req_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    done_valid_o && !done_ready_i |=> done_valid_o && $stable(done_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    req_valid_o |-> index_q < op_q.mem.length && index_q >= start_q && field_q <= op_q.mem.nf);
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    state_q == RESPONSE && stale_o |=> state_q == RESPONSE && $stable(index_q) && $stable(field_q));
`endif
endmodule
