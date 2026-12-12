`timescale 1ns/1ps
// Optional CPU16 issue boundary. One private chain, one architectural file.
// Internal unit transfers use cpu16_core's existing element protocol. They
// never reach the memory provider and cannot absorb its stale responses.
module cpu16_window #(
  parameter int VLEN = 256,
  parameter int LANES = 2,
  parameter int BANKS = 2
) (
  input logic clk_i, rst_ni,
  input logic cmd_valid_i, output logic cmd_ready_o,
  input cpu16_pkg::command_t cmd_i,
  input logic chain_i,
  input cpu16_pkg::command_t child_i,
  // A scalar chain includes vmv.x.s followed by a dependent RV64 ADDI.
  input cpu16_pkg::command_t leaf_i,
  // Recovery belongs to the producer. 0 approves, 1 branch, 2 value,
  // 3 memory. Approval waits for all results. Kills preempt execution.
  input logic resolve_valid_i, output logic resolve_ready_o,
  input logic [31:0] resolve_epoch_i,
  input logic [63:0] resolve_tag_i,
  input logic [1:0] resolve_kind_i,
  output logic canceled_o,
  input logic [BANKS-1:0] read_ready_i, write_ready_i,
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
  localparam int EW = $clog2(VLEN/8);
  localparam int PORTS = 2*LANES;
  typedef enum logic [3:0] {
    IDLE, ORDINARY, START_COPY, COPY, COLLECT, EXECUTE, FORWARD, SAVE,
    RESOLVE, PUBLISH, RETURN_CHILD, ISSUE, SCALAR_EXEC, RETURN_LEAF
  } state_t;
  state_t state_q;
  command_t parent_q, child_q, core_cmd;
  completion_t p_result_q, c_result_q, leaf_result_q, core_done;
  logic [11:0] imm_q;
  logic [4:0] leaf_rd_q;
  logic [63:0] leaf_value;
  logic [63:0] unused_next, unused_target;
  logic unused_legal, unused_simple, unused_rd, unused_branch, unused_taken;
  request_t core_req;
  response_t core_rsp, reply_q;
  logic core_ready, core_valid, core_finished, core_ack, core_req_valid, core_req_ready;
  logic core_stale, core_rsp_ready, core_rsp_valid;
  logic [1:0] copy_q;
  logic [15:0] index_q;
  logic paired_q, scalar_q, killed_q, reply_valid_q, high_q;
  logic [31:0] low_q, bypass_q;
  logic [PORTS-1:0] pending_q, active, reads, writes, grant;
  logic [1:0] slot [PORTS];
  logic [4:0] base [PORTS];
  logic [EW-1:0] element [PORTS];
  logic [31:0] input_data [PORTS], output_data [PORTS], operand_q [PORTS];
  logic [63:0] wide [LANES];
  logic [63:0] fp_bits;
  logic [4:0] fp_flags;
  logic [31:0] dependent_q;
  logic widening, legal_pair, scalar_child, legal_wide, eligible;
  logic internal_copy, collecting, saving, live, advancing;
  logic [1:0] sew, copy_size;
  logic [4:0] copy_reg;
  logic [2:0] width_code;
  logic [15:0] stride;
  logic execute_parent, execute_child;
  logic unused;
  assign unused = ^{child_q.epoch,child_q.tag,child_q.pc,child_q.rs2,leaf_i.rs1,leaf_i.rs2,leaf_i.frm,fp_bits[63:32],execute_parent};

  assign sew = vtype_o[4:3];
  assign eligible = !vtype_o[63] && vtype_o[2:0] == 0 && vstart_o == 0;
  assign widening = cmd_i.insn[6:0] == 7'h57 && cmd_i.insn[14:12] == 2 &&
                    cmd_i.insn[31:28] == 4'hc;
  // A narrow source may name only the upper half of an overlapping group.
  assign legal_wide = eligible && sew != 3 && cmd_i.insn[25] && !cmd_i.insn[7] &&
                      cmd_i.insn[11:7] != cmd_i.insn[19:15] &&
                      cmd_i.insn[11:7] != cmd_i.insn[24:20];
  assign scalar_child = child_i.insn[31:25] == 7'b0100001 &&
                        child_i.insn[19:12] == 8'h02 && child_i.insn[11:7] != 0 &&
      leaf_i.insn[6:0] == 7'h13 && leaf_i.insn[14:12] == 0 &&
      leaf_i.insn[19:15] == child_i.insn[11:7] && leaf_i.insn[11:7] != 0 &&
      leaf_i.epoch == cmd_i.epoch && leaf_i.tag != child_i.tag && leaf_i.tag != cmd_i.tag;
  assign legal_pair = eligible && vl_o != 0 && sew == 2 &&
      cmd_i.insn[6:0] == 7'h57 && cmd_i.insn[31:25] == 1 &&
      cmd_i.insn[14:12] == 1 && cmd_i.frm <= 4 && // vfadd.vv
      child_i.epoch == cmd_i.epoch && child_i.tag != cmd_i.tag &&
      child_i.insn[6:0] == 7'h57 && child_i.insn[24:20] == cmd_i.insn[11:7] &&
      (scalar_child || (child_i.insn[31:25] == 1 && child_i.insn[14:12] == 5 &&
                        child_i.frm <= 4)); // vfadd.vf
  assign cmd_ready_o = rst_ni && state_q == IDLE && core_ready;
  assign live = paired_q && !killed_q && (state_q inside {ISSUE, COLLECT, EXECUTE, FORWARD, SCALAR_EXEC, SAVE, RESOLVE}
                || ((state_q inside {START_COPY, COPY}) && !copy_q[1]));
  assign resolve_ready_o = rst_ni && live && resolve_epoch_i == parent_q.epoch &&
      resolve_tag_i == parent_q.tag && (resolve_kind_i != 0 || state_q == RESOLVE);
  assign canceled_o = resolve_ready_o && resolve_valid_i && resolve_kind_i != 0;

  // Source snapshots (slots 0 and 1) and validated installation (2 and 3)
  // are mutually exclusive with ordinary issue. Only an already accepted
  // source transfer needs draining on an early cancellation.
  assign internal_copy = state_q inside {START_COPY,COPY};
  assign copy_size = sew + 2'(copy_q[1] && !paired_q);
  assign width_code = copy_size == 0 ? 0 : {1'b1,copy_size};
  always_comb begin
    case (copy_q)
      0: copy_reg = parent_q.insn[24:20];
      1: copy_reg = parent_q.insn[19:15];
      2: copy_reg = parent_q.insn[11:7];
      default: copy_reg = child_q.insn[11:7];
    endcase
    core_cmd = cmd_i;
    if (internal_copy) begin
      core_cmd = parent_q;
      core_cmd.rs1 = 0;
      core_cmd.insn = {7'd1,5'd0,5'd1,width_code,copy_reg,copy_q[1] ? 7'h07 : 7'h27};
    end
  end
  assign core_valid = state_q == START_COPY ? !canceled_o :
                      state_q == IDLE && cmd_valid_i && !chain_i && !widening;
  assign core_ack = state_q == COPY || (state_q == ORDINARY && done_ready_i);
  assign done_valid_o = rst_ni && (state_q inside {PUBLISH,RETURN_CHILD,RETURN_LEAF} ||
                                  (state_q == ORDINARY && core_finished));
  assign done_o = !done_valid_o ? '0 : state_q == ORDINARY ? core_done :
                  state_q == RETURN_CHILD ? c_result_q :
                  state_q == RETURN_LEAF ? leaf_result_q : p_result_q;
  assign req_valid_o = !internal_copy && core_req_valid;
  assign req_o = internal_copy ? '0 : core_req;
  assign core_req_ready = internal_copy ?
      ((grant[0] && (paired_q || !copy_q[1] || high_q)) || killed_q || canceled_o) : req_ready_i;
  assign core_rsp_valid = internal_copy ? reply_valid_q : rsp_valid_i;
  assign core_rsp = internal_copy ? reply_q : rsp_i;
  assign rsp_ready_o = core_rsp_ready;
  assign stale_o = internal_copy ? rst_ni && rsp_valid_i : core_stale;
  cpu16_core #(.VLEN(VLEN), .LANES(LANES), .WRITE_BANKS(BANKS)) committed (
    .clk_i, .rst_ni, .cmd_valid_i(core_valid), .cmd_ready_o(core_ready), .cmd_i(core_cmd),
    .done_valid_o(core_finished), .done_ready_i(core_ack), .done_o(core_done),
    .req_valid_o(core_req_valid), .req_ready_i(core_req_ready), .req_o(core_req),
    .rsp_valid_i(core_rsp_valid), .rsp_ready_o(core_rsp_ready), .rsp_i(core_rsp),
    .stale_o(core_stale), .vtype_o, .vl_o, .vstart_o
  );

  cpu16_versions #(.VLEN(VLEN), .LANES(LANES), .BANKS(BANKS)) versions (
    .clk_i, .rst_ni, .read_ready_i, .write_ready_i, .read_i(reads), .write_i(writes),
    .slot_i(slot), .base_i(base), .element_i(element), .data_i(input_data),
    .grant_o(grant), .data_o(output_data)
  );
  assign collecting = state_q == COLLECT;
  assign saving = state_q == SAVE;
  assign advancing = (pending_q & ~grant) == 0;
  assign stride = paired_q ? 16'd1 : 16'(LANES);
  always_comb begin : steer
    reads = '0;
    writes = '0;
    active = '0;
    for (int p=0; p<PORTS; p++) begin
      element[p] = EW'(index_q + 16'(p/2));
      slot[p] = {saving,1'(p%2)};
      base[p] = saving ? parent_q.insn[11:7] :
                p%2 == 0 ? parent_q.insn[24:20] : parent_q.insn[19:15];
      input_data[p] = 32'((wide[p/2] >> ((p%2)*(8 << sew))) & width_mask(sew));
      active[p] = index_q + 16'(p/2) < vl_o && (!paired_q || p<2);
      if (paired_q && saving) begin
        if (p%2 == 1) base[p] = child_q.insn[11:7];
        input_data[p] = p%2 == 0 ? bypass_q : dependent_q;
      end
      if (!canceled_o && collecting) reads[p] = pending_q[p];
      if (!canceled_o && saving) writes[p] = pending_q[p];
    end
    if (state_q == COPY && core_req_valid && !killed_q && !canceled_o) begin
      slot[0] = high_q ? 3 : copy_q;
      element[0] = EW'(core_req.id.element);
      base[0] = copy_reg;
      input_data[0] = core_req.data[31:0];
      reads[0] = copy_q[1];
      writes[0] = !copy_q[1];
    end
  end

  function automatic logic [63:0] extend(input logic [31:0] x);
    if (!parent_q.insn[26]) return 64'(x) & width_mask(sew);
    case (sew)
      0: return {{56{x[7]}},x[7:0]};
      1: return {{48{x[15]}},x[15:0]};
      default: return {{32{x[31]}},x};
    endcase
  endfunction
  for (genvar l=0; l<LANES; l++) begin : widening_lanes
    assign wide[l] = parent_q.insn[27] ?
        extend(operand_q[2*l]) - extend(operand_q[2*l+1]) :
        extend(operand_q[2*l]) + extend(operand_q[2*l+1]);
  end
  assign execute_parent = state_q == EXECUTE && paired_q && !canceled_o;
  assign execute_child = state_q == FORWARD && !canceled_o;
  cpu16_fp_lane arithmetic (
    .fn_i(6'd0), .double_i(1'b0), .scalar_i(execute_child),
    .frm_i(execute_child ? child_q.frm : parent_q.frm),
    .vs2_i(64'(execute_child ? bypass_q : operand_q[0])),
    .vs1_i(execute_child ? child_q.rs1 : 64'(operand_q[1])),
    .vd_i(64'd0), .data_o(fp_bits), .flags_o(fp_flags)
  );

  // Reuse the host integer datapath. A fixed opcode lets synthesis prune
  // unrelated operators. The only legal source is the live extract.
  rv64_execute scalar_alu (
    .insn_i({imm_q,child_q.insn[11:7],3'd0,leaf_rd_q,7'h13}),
    .a_i(c_result_q.scalar), .b_i(64'd0), .pc_i(leaf_result_q.pc), .length_i(3'd4),
    .legal_o(unused_legal), .simple_o(unused_simple), .rd_write_o(unused_rd),
    .control_o(unused_branch), .taken_o(unused_taken), .result_o(leaf_value),
    .next_pc_o(unused_next), .target_o(unused_target)
  );

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      state_q <= IDLE;
      parent_q <= '0;
      child_q <= '0;
      p_result_q <= '0;
      c_result_q <= '0;
      leaf_result_q <= '0;
      imm_q <= '0;
      leaf_rd_q <= '0;
      index_q <= 0;
      paired_q <= 0;
      scalar_q <= 0;
      killed_q <= 0;
      copy_q <= 0;
      high_q <= 0;
      low_q <= 0;
      pending_q <= 0;
      reply_valid_q <= 0;
      reply_q <= '0;
      bypass_q <= 0;
      dependent_q <= 0;
      for (int p=0; p<PORTS; p++) operand_q[p] <= 0;
    end else begin
      reply_valid_q <= 0;
      if (state_q == COPY && core_req_valid) begin
        if (core_req_ready) begin
          high_q <= 0;
          reply_valid_q <= 1;
          reply_q.id <= core_req.id;
          reply_q.data <= high_q ? (64'(output_data[0]) << (8 << sew)) | 64'(low_q)
                                 : 64'(output_data[0]);
        end else if (grant[0]) begin
          low_q <= output_data[0];
          high_q <= 1;
        end
      end
      if (canceled_o) begin
        // Revoke ownership before any grant. If core is still exporting
        // operands, finish its side-effect-free store with discarded data.
        state_q <= state_q == COPY && !core_finished ? COPY : IDLE;
        killed_q <= 1;
        leaf_result_q <= '0;
        pending_q <= 0;
        p_result_q <= '0;
        c_result_q <= '0;
        bypass_q <= 0;
        dependent_q <= 0;
      end else case (state_q)
        IDLE: if (cmd_valid_i && core_ready) begin
          parent_q <= cmd_i;
          child_q <= child_i;
          p_result_q <= '{epoch:cmd_i.epoch, tag:cmd_i.tag, pc:cmd_i.pc, default:'0};
          c_result_q <= '{epoch:child_i.epoch, tag:child_i.tag, pc:child_i.pc, default:'0};
          leaf_result_q <= '{epoch:leaf_i.epoch, tag:leaf_i.tag, pc:leaf_i.pc, default:'0};
          imm_q <= leaf_i.insn[31:20];
          leaf_rd_q <= leaf_i.insn[11:7];
          paired_q <= chain_i;
          scalar_q <= chain_i && scalar_child;
          killed_q <= 0;
          copy_q <= 0;
          index_q <= 0;
          if (!chain_i && !widening) state_q <= ORDINARY;
          else if (!(chain_i ? legal_pair : legal_wide)) begin
            p_result_q.trap <= 1;
            p_result_q.cause <= 2;
            p_result_q.tval <= 64'(cmd_i.insn);
            paired_q <= 0;
            state_q <= PUBLISH;
          end else state_q <= vl_o == 0 ? PUBLISH : START_COPY;
        end
        ORDINARY: if (core_finished && done_ready_i) state_q <= IDLE;
        START_COPY: if (core_ready) state_q <= COPY;
        COPY: if (core_finished) begin
          if (killed_q) state_q <= IDLE;
          else if (copy_q == 1) state_q <= ISSUE;
          else if (copy_q == 0 || (copy_q == 2 && paired_q && !scalar_q)) begin
            copy_q <= copy_q + 1'b1;
            state_q <= START_COPY;
          end else state_q <= PUBLISH;
        end
        ISSUE: begin
          pending_q <= active;
          state_q <= COLLECT;
        end
        COLLECT: begin
          for (int p=0; p<PORTS; p++) if (grant[p]) operand_q[p] <= output_data[p];
          pending_q <= pending_q & ~grant;
          if (advancing) state_q <= EXECUTE;
        end
        EXECUTE: begin
          pending_q <= active & (scalar_q ? PORTS'(1) : '1);
          state_q <= SAVE;
          if (paired_q) begin
            bypass_q <= fp_bits[31:0];
            p_result_q.fflags <= p_result_q.fflags | fp_flags;
            if (!scalar_q || index_q == 0) state_q <= FORWARD;
          end
        end
        FORWARD: begin
          // Consume the bypass before either version reaches the file.
          if (scalar_q) begin
            c_result_q.scalar <= {{32{bypass_q[31]}},bypass_q};
            c_result_q.rd <= child_q.insn[11:7];
          end else begin
            dependent_q <= fp_bits[31:0];
            c_result_q.fflags <= c_result_q.fflags | fp_flags;
          end
          state_q <= scalar_q ? SCALAR_EXEC : SAVE;
        end
        SCALAR_EXEC: begin
          leaf_result_q.scalar <= leaf_value;
          leaf_result_q.rd <= leaf_rd_q;
          state_q <= SAVE;
        end
        SAVE: begin
          pending_q <= pending_q & ~grant;
          if (advancing) begin
            if (index_q + stride < vl_o) begin
              index_q <= index_q + stride;
              state_q <= ISSUE;
            end else begin
              copy_q <= 2;
              state_q <= paired_q ? RESOLVE : START_COPY;
            end
          end
        end
        RESOLVE: if (resolve_valid_i && resolve_ready_o) state_q <= START_COPY;
        PUBLISH: if (done_ready_i) state_q <= paired_q ? RETURN_CHILD : IDLE;
        RETURN_CHILD: if (done_ready_i) state_q <= scalar_q ? RETURN_LEAF : IDLE;
        RETURN_LEAF: if (done_ready_i) state_q <= IDLE;
        default: state_q <= IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  initial assert (BANKS inside {1,2,4} && LANES inside {1,2,4});
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    done_valid_o && !done_ready_i |=> done_valid_o && $stable(done_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    live |-> !done_valid_o && !req_valid_o && !(internal_copy && copy_q[1]));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    canceled_o |-> grant == 0 && !done_valid_o);
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    internal_copy && core_finished |-> !core_done.trap);
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    execute_parent || execute_child |-> live);
`endif
endmodule
