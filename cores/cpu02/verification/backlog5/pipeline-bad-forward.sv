`timescale 1ns/1ps
// Five elastic in-order stages. IF is a returned-instruction buffer; a separate
// one-credit fetch engine overlaps it with ID/EX/MEM/WB. Retirement uses exactly
// CPU1's architectural trace and terminal teaching execution environment.
module cpu02_core #(
  parameter logic [31:0] RESET_PC = 32'h00000000
) (
  input  logic clk_i,
  input  logic rst_ni,
  output logic imem_req_valid_o,
  input  logic imem_req_ready_i,
  output logic [31:0] imem_req_addr_o,
  input  logic imem_rsp_valid_i,
  output logic imem_rsp_ready_o,
  input  logic [31:0] imem_rsp_rdata_i,
  input  logic imem_rsp_error_i,
  output logic dmem_req_valid_o,
  input  logic dmem_req_ready_i,
  output logic [31:0] dmem_req_addr_o,
  output logic dmem_req_write_o,
  output logic [31:0] dmem_req_wdata_o,
  output logic [3:0] dmem_req_wstrb_o,
  input  logic dmem_rsp_valid_i,
  output logic dmem_rsp_ready_o,
  input  logic [31:0] dmem_rsp_rdata_i,
  input  logic dmem_rsp_error_i,
  output logic halted_o,
  output logic [31:0] trap_pc_o,
  output logic [31:0] trap_cause_o,
  output logic [31:0] trap_value_o,
  output logic [63:0] cycle_o,
  output logic [63:0] instret_o,
  output cpu01_pkg::cpu01_retire_t retire_o,
  output cpu02_pkg::cpu02_debug_t debug_o,
  output logic [31:0] proof_bad,
  output logic [31:0] proof_witness
);
  import cpu01_pkg::*;

  typedef struct packed {
    logic valid;
    logic [31:0] pc, insn;
    logic [63:0] seq;
    logic trap;
    logic [31:0] cause, tval;
  } fetch_stage_t;
  typedef struct packed {
    logic valid;
    logic [31:0] pc, insn;
    logic [63:0] seq;
    decode_t dec;
    logic [31:0] rs1_value, rs2_value;
    logic trap;
    logic [31:0] cause, tval;
  } execute_stage_t;
  typedef struct packed {
    logic valid;
    logic [63:0] seq;
    cpu01_retire_t trace;
    logic is_load, is_store;
    logic [2:0] funct3;
    logic sent, done;
  } memory_stage_t;
  typedef struct packed {
    logic valid;
    logic [63:0] seq;
    cpu01_retire_t trace;
  } writeback_stage_t;

  fetch_stage_t if_q, id_q;
  execute_stage_t ex_q;
  memory_stage_t mem_q;
  writeback_stage_t wb_q;
  logic [31:0] gpr_q [0:31];
  decode_t id_dec;
  logic [31:0] id_rs1, id_rs2, ex_rs1, ex_rs2;
  logic ex_uses_rs1, ex_uses_rs2, rs1_blocked, rs2_blocked;
  logic [1:0] forward_rs1, forward_rs2;
  logic mem_forwardable, wb_forwardable;
  logic [31:0] alu_lhs, alu_rhs, alu_result, ex_target;
  alu_op_e alu_op;
  logic branch_taken, access_misaligned;
  logic [3:0] access_mask;
  cpu01_retire_t ex_trace, mem_fault_trace, wb_retirement;
  logic ex_is_load, ex_is_store, ex_redirect;
  logic [31:0] shifted_load, load_result;

  logic if_fire, id_fire, ex_fire, mem_fire, wb_fire;
  logic id_ready, ex_ready, mem_ready, mem_complete;
  logic load_use_stall, mem_fault_now, wb_fault_now, ex_fault_now;
  logic redirect_now, flush_front, trap_pending;
  logic stop_q, terminal_retired_q, halted_q;

  // The next offered request and the accepted response have separate owners.
  // Once valid has stalled, its address cannot change even on a redirect.
  logic [31:0] fetch_req_pc_q, fetch_resume_pc_q;
  logic fetch_req_held_q, fetch_req_killed_q;
  logic fetch_pending_q, fetch_pending_killed_q;
  logic [31:0] fetch_pending_pc_q;
  logic [63:0] fetch_pending_seq_q, fetch_sequence_q;
  logic i_req_fire, i_rsp_fire, d_req_fire, d_rsp_fire, discard_fetch;
  logic [63:0] load_stalls_q, mem_forwards_q, wb_forwards_q;
  logic [63:0] redirects_q, fetch_discards_q;

  function automatic cpu01_retire_t fault_trace(
    input logic [31:0] pc, insn, cause, tval
  );
    cpu01_retire_t result;
    result = '0;
    result.valid = 1'b1;
    result.pc = pc;
    result.next_pc = pc;
    result.insn = insn;
    result.trap = 1'b1;
    result.cause = cause;
    result.tval = tval;
    return result;
  endfunction

  rv32i_decode decoder (.insn_i(id_q.insn), .dec_o(id_dec));

  assign wb_forwardable = wb_q.valid && !wb_q.trace.trap && wb_q.trace.rd_we;
  assign mem_complete = !(mem_q.is_load || mem_q.is_store) || mem_q.done;
  assign mem_forwardable = mem_q.valid && mem_complete &&
                           !mem_q.trace.trap && mem_q.trace.rd_we;

  // An ID read and an older WB write can occur on the same edge. Explicitly
  // bypass WB so the sampled operand does not depend on register-array timing.
  always_comb begin
    id_rs1 = id_dec.rs1 == 0 ? 32'b0 : gpr_q[id_dec.rs1];
    id_rs2 = id_dec.rs2 == 0 ? 32'b0 : gpr_q[id_dec.rs2];
    if (wb_forwardable && wb_q.trace.rd_addr == id_dec.rs1 && id_dec.rs1 != 0)
      id_rs1 = wb_q.trace.rd_wdata;
    if (wb_forwardable && wb_q.trace.rd_addr == id_dec.rs2 && id_dec.rs2 != 0)
      id_rs2 = wb_q.trace.rd_wdata;
  end

  // MEM is the youngest older producer. A matching unavailable MEM load must
  // block the consumer even when an older WB instruction names the same rd.
  always_comb begin
    ex_uses_rs1 = 1'b0;
    ex_uses_rs2 = 1'b0;
    if (!ex_q.trap && !ex_q.dec.illegal) begin
      case (ex_q.dec.kind)
        OP_ALU: begin ex_uses_rs1 = 1'b1; ex_uses_rs2 = !ex_q.dec.use_imm; end
        OP_LOAD, OP_JALR: ex_uses_rs1 = 1'b1;
        OP_STORE, OP_BRANCH: begin ex_uses_rs1 = 1'b1; ex_uses_rs2 = 1'b1; end
        default: ;
      endcase
    end
    ex_rs1 = ex_q.rs1_value;
    ex_rs2 = ex_q.rs2_value;
    forward_rs1 = 2'd0;
    forward_rs2 = 2'd0;
    rs1_blocked = 1'b0;
    rs2_blocked = 1'b0;
    if (ex_q.valid && ex_uses_rs1 && ex_q.dec.rs1 != 0) begin
      if (wb_forwardable && wb_q.trace.rd_addr == ex_q.dec.rs1) begin
        ex_rs1 = wb_q.trace.rd_wdata; forward_rs1 = 2'd1;
      end
      // MUTATION ANCHOR: younger MEM must override an older matching WB.
      if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs1) begin
        if (mem_forwardable && !wb_forwardable) begin
          ex_rs1 = mem_q.trace.rd_wdata; forward_rs1 = 2'd2;
        end else begin
          ex_rs1 = ex_q.rs1_value; forward_rs1 = 2'd0; rs1_blocked = 1'b1;
        end
      end
    end
    if (ex_q.valid && ex_uses_rs2 && ex_q.dec.rs2 != 0) begin
      if (wb_forwardable && wb_q.trace.rd_addr == ex_q.dec.rs2) begin
        ex_rs2 = wb_q.trace.rd_wdata; forward_rs2 = 2'd1;
      end
      if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs2) begin
        if (mem_forwardable && !wb_forwardable) begin
          ex_rs2 = mem_q.trace.rd_wdata; forward_rs2 = 2'd2;
        end else begin
          ex_rs2 = ex_q.rs2_value; forward_rs2 = 2'd0; rs2_blocked = 1'b1;
        end
      end
    end
  end
  assign load_use_stall = ex_q.valid && (rs1_blocked || rs2_blocked);

  always_comb begin
    alu_lhs = ex_rs1;
    alu_rhs = ex_q.dec.use_imm ? ex_q.dec.imm : ex_rs2;
    alu_op = ex_q.dec.alu_op;
    case (ex_q.dec.kind)
      OP_LUI: begin alu_op = ALU_COPY_B; alu_rhs = ex_q.dec.imm; end
      OP_AUIPC, OP_JAL, OP_BRANCH: begin
        alu_op = ALU_ADD; alu_lhs = ex_q.pc; alu_rhs = ex_q.dec.imm;
      end
      OP_JALR, OP_LOAD, OP_STORE: begin alu_op = ALU_ADD; alu_rhs = ex_q.dec.imm; end
      default: ;
    endcase
  end
  rv32i_alu alu (.op_i(alu_op), .lhs_i(alu_lhs),
                .rhs_i(alu_rhs), .result_o(alu_result));
  assign ex_target = ex_q.dec.kind == OP_JALR ? {alu_result[31:1],1'b0} : alu_result;

  always_comb begin
    case (ex_q.dec.funct3)
      3'b000: branch_taken = ex_rs1 == ex_rs2;
      3'b001: branch_taken = ex_rs1 != ex_rs2;
      3'b100: branch_taken = $signed(ex_rs1) < $signed(ex_rs2);
      3'b101: branch_taken = $signed(ex_rs1) >= $signed(ex_rs2);
      3'b110: branch_taken = ex_rs1 < ex_rs2;
      3'b111: branch_taken = ex_rs1 >= ex_rs2;
      default: branch_taken = 1'b0;
    endcase
    access_misaligned = 1'b0;
    case (ex_q.dec.funct3[1:0])
      2'b00: access_mask = 4'b0001 << alu_result[1:0];
      2'b01: begin
        access_mask = 4'b0011 << alu_result[1:0];
        access_misaligned = alu_result[0];
      end
      default: begin access_mask = 4'b1111; access_misaligned = |alu_result[1:0]; end
    endcase
    ex_trace = '0;
    ex_trace.valid = 1'b1;
    ex_trace.pc = ex_q.pc;
    ex_trace.next_pc = ex_q.pc + 32'd4;
    ex_trace.insn = ex_q.insn;
    ex_is_load = 1'b0;
    ex_is_store = 1'b0;
    ex_redirect = 1'b0;
    if (ex_q.trap) ex_trace = fault_trace(ex_q.pc, ex_q.insn, ex_q.cause, ex_q.tval);
    else if (ex_q.dec.illegal) ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_ILLEGAL, ex_q.insn);
    else begin
      case (ex_q.dec.kind)
        OP_ALU, OP_LUI, OP_AUIPC: begin
          ex_trace.rd_we = ex_q.dec.rd != 0;
          ex_trace.rd_addr = ex_trace.rd_we ? ex_q.dec.rd : 5'b0;
          ex_trace.rd_wdata = ex_trace.rd_we ? alu_result : 32'b0;
        end
        OP_JAL, OP_JALR: begin
          if (ex_target[1:0] != 0)
            ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_INSN_MISALIGNED, ex_target);
          else begin
            ex_redirect = 1'b1; ex_trace.next_pc = ex_target;
            ex_trace.rd_we = ex_q.dec.rd != 0;
            ex_trace.rd_addr = ex_trace.rd_we ? ex_q.dec.rd : 5'b0;
            ex_trace.rd_wdata = ex_trace.rd_we ? ex_q.pc + 32'd4 : 32'b0;
          end
        end
        OP_BRANCH: if (branch_taken) begin
          if (ex_target[1:0] != 0)
            ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_INSN_MISALIGNED, ex_target);
          else begin ex_redirect = 1'b1; ex_trace.next_pc = ex_target; end
        end
        OP_LOAD, OP_STORE: begin
          if (access_misaligned)
            ex_trace = fault_trace(ex_q.pc, ex_q.insn,
              ex_q.dec.kind == OP_STORE ? CAUSE_STORE_MISALIGNED : CAUSE_LOAD_MISALIGNED,
              alu_result);
          else begin
            ex_is_load = ex_q.dec.kind == OP_LOAD;
            ex_is_store = ex_q.dec.kind == OP_STORE;
            ex_trace.rd_we = ex_is_load && ex_q.dec.rd != 0;
            ex_trace.rd_addr = ex_trace.rd_we ? ex_q.dec.rd : 5'b0;
            ex_trace.mem_addr = alu_result;
            ex_trace.mem_rmask = ex_is_load ? access_mask : 4'b0;
            ex_trace.mem_wmask = ex_is_store ? access_mask : 4'b0;
            ex_trace.mem_wdata = ex_is_store ? ex_rs2 << {alu_result[1:0],3'b0} : 32'b0;
          end
        end
        OP_FENCE: ;
        OP_ECALL: ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_ECALL, 32'b0);
        OP_EBREAK: ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_BREAKPOINT, ex_q.pc);
        default: ex_trace = fault_trace(ex_q.pc, ex_q.insn, CAUSE_ILLEGAL, ex_q.insn);
      endcase
    end
  end

  always_comb begin
    shifted_load = dmem_rsp_rdata_i >> {mem_q.trace.mem_addr[1:0],3'b0};
    case (mem_q.funct3)
      3'b000: load_result = {{24{shifted_load[7]}},shifted_load[7:0]};
      3'b001: load_result = {{16{shifted_load[15]}},shifted_load[15:0]};
      3'b100: load_result = {24'b0,shifted_load[7:0]};
      3'b101: load_result = {16'b0,shifted_load[15:0]};
      default: load_result = shifted_load;
    endcase
    mem_fault_trace = fault_trace(mem_q.trace.pc, mem_q.trace.insn,
      mem_q.is_store ? CAUSE_STORE_ACCESS : CAUSE_LOAD_ACCESS, mem_q.trace.mem_addr);
    wb_retirement = wb_q.trace;
    wb_retirement.valid = wb_q.valid;
    wb_retirement.order = instret_o;
  end

  assign wb_fault_now = wb_q.valid && wb_q.trace.trap;
  assign mem_fault_now = mem_q.valid && (mem_q.trace.trap ||
                         (d_rsp_fire && dmem_rsp_error_i));
  assign wb_fire = wb_q.valid && !halted_q;
  assign mem_fire = mem_q.valid && mem_complete && !wb_fault_now && !halted_q;
  assign mem_ready = !mem_q.valid || mem_fire;
  assign ex_fire = ex_q.valid && mem_ready && !load_use_stall &&
                   !mem_fault_now && !wb_fault_now && !stop_q && !halted_q;
  assign ex_fault_now = ex_fire && ex_trace.trap;
  assign redirect_now = ex_fire && ex_redirect && !ex_trace.trap;
  assign trap_pending = stop_q || ex_fault_now || mem_fault_now || wb_fault_now;
  assign flush_front = redirect_now || trap_pending;
  assign ex_ready = !ex_q.valid || ex_fire;
  assign id_fire = id_q.valid && ex_ready && !flush_front && !halted_q;
  assign id_ready = !id_q.valid || id_fire;
  assign if_fire = if_q.valid && id_ready && !flush_front && !halted_q;

  assign dmem_req_valid_o = rst_ni && !halted_q && mem_q.valid &&
                            (mem_q.is_load || mem_q.is_store) && !mem_q.sent &&
                            !mem_q.trace.trap && !wb_fault_now;
  assign dmem_req_addr_o = {mem_q.trace.mem_addr[31:2],2'b0};
  assign dmem_req_write_o = mem_q.is_store;
  assign dmem_req_wdata_o = mem_q.is_store ? mem_q.trace.mem_wdata : 32'b0;
  assign dmem_req_wstrb_o = mem_q.is_store ? mem_q.trace.mem_wmask : 4'b0;
  assign dmem_rsp_ready_o = rst_ni && !halted_q && mem_q.valid &&
                            (mem_q.is_load || mem_q.is_store) && mem_q.sent && !mem_q.done;
  assign d_req_fire = dmem_req_valid_o && dmem_req_ready_i;
  assign d_rsp_fire = dmem_rsp_valid_i && dmem_rsp_ready_o;

  // A response consumes the OLD credit. A request may acquire the replacement
  // credit on that same edge, enabling one fetched word per cycle with fast RAM.
  assign imem_rsp_ready_o = rst_ni && fetch_pending_q &&
    (fetch_pending_killed_q || flush_front || !if_q.valid || if_fire);
  assign i_rsp_fire = imem_rsp_valid_i && imem_rsp_ready_o;
  assign imem_req_valid_o = rst_ni && !halted_q &&
    (fetch_req_held_q || (!flush_front && fetch_req_pc_q[1:0] == 0 &&
                         (!fetch_pending_q || i_rsp_fire)));
  assign imem_req_addr_o = fetch_req_pc_q;
  assign i_req_fire = imem_req_valid_o && imem_req_ready_i;
  assign discard_fetch = i_rsp_fire && (fetch_pending_killed_q || flush_front);
  assign halted_o = halted_q;

  always_comb begin
    debug_o = '0;
    debug_o.stage_valid = {wb_q.valid,mem_q.valid,ex_q.valid,id_q.valid,if_q.valid};
    debug_o.if_pc = if_q.pc; debug_o.id_pc = id_q.pc; debug_o.ex_pc = ex_q.pc;
    debug_o.mem_pc = mem_q.trace.pc; debug_o.wb_pc = wb_q.trace.pc;
    debug_o.if_insn = if_q.insn; debug_o.id_insn = id_q.insn; debug_o.ex_insn = ex_q.insn;
    debug_o.mem_insn = mem_q.trace.insn; debug_o.wb_insn = wb_q.trace.insn;
    debug_o.if_seq = if_q.seq; debug_o.id_seq = id_q.seq; debug_o.ex_seq = ex_q.seq;
    debug_o.mem_seq = mem_q.seq; debug_o.wb_seq = wb_q.seq;
    debug_o.if_fire = if_fire; debug_o.id_fire = id_fire; debug_o.ex_fire = ex_fire;
    debug_o.mem_fire = mem_fire; debug_o.wb_fire = wb_fire;
    debug_o.id_stall = id_q.valid && !id_fire && !flush_front;
    debug_o.ex_stall = ex_q.valid && !ex_fire && !mem_fault_now && !wb_fault_now && !stop_q;
    debug_o.mem_stall = mem_q.valid && !mem_fire && !wb_fault_now;
    debug_o.load_use_stall = load_use_stall && !mem_fault_now && !wb_fault_now && !stop_q;
    debug_o.forward_rs1 = forward_rs1; debug_o.forward_rs2 = forward_rs2;
    debug_o.redirect = redirect_now; debug_o.redirect_pc = ex_trace.next_pc;
    debug_o.redirect_seq = ex_q.seq;
    debug_o.fetch_discard = discard_fetch; debug_o.discard_seq = fetch_pending_seq_q;
    debug_o.if_request_held = fetch_req_held_q;
    debug_o.if_response_pending = fetch_pending_q;
    debug_o.trap_pending = trap_pending;
    debug_o.store_authorized = dmem_req_valid_o && dmem_req_write_o;
    debug_o.load_stall_cycles = load_stalls_q;
    debug_o.mem_forward_cycles = mem_forwards_q; debug_o.wb_forward_cycles = wb_forwards_q;
    debug_o.redirects = redirects_q; debug_o.fetch_discards = fetch_discards_q;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      if_q <= '0; id_q <= '0; ex_q <= '0; mem_q <= '0; wb_q <= '0;
      // A misaligned reset address faults without issuing an instruction read.
      if (RESET_PC[1:0] != 0) begin
        if_q.valid <= 1'b1; if_q.pc <= RESET_PC; if_q.trap <= 1'b1;
        if_q.cause <= CAUSE_INSN_MISALIGNED; if_q.tval <= RESET_PC;
      end
      for (int r = 0; r < 32; r++) gpr_q[r] <= 32'b0;
      fetch_req_pc_q <= RESET_PC; fetch_resume_pc_q <= RESET_PC;
      fetch_req_held_q <= 1'b0; fetch_req_killed_q <= 1'b0;
      fetch_pending_q <= 1'b0; fetch_pending_killed_q <= 1'b0;
      fetch_pending_pc_q <= 32'b0; fetch_pending_seq_q <= 64'b0;
      fetch_sequence_q <= RESET_PC[1:0] != 0 ? 64'd1 : 64'd0;
      stop_q <= 1'b0; terminal_retired_q <= 1'b0; halted_q <= 1'b0;
      retire_o <= '0; cycle_o <= 64'b0; instret_o <= 64'b0;
      trap_pc_o <= 32'b0; trap_cause_o <= 32'b0; trap_value_o <= 32'b0;
      load_stalls_q <= 64'b0; mem_forwards_q <= 64'b0; wb_forwards_q <= 64'b0;
      redirects_q <= 64'b0; fetch_discards_q <= 64'b0;
    end else begin
      retire_o <= '0;
      if (!halted_q) cycle_o <= cycle_o + 64'd1;
      if (debug_o.load_use_stall) load_stalls_q <= load_stalls_q + 64'd1;
      if (ex_fire && (forward_rs1 == 2'd2 || forward_rs2 == 2'd2))
        mem_forwards_q <= mem_forwards_q + 64'd1;
      if (ex_fire && (forward_rs1 == 2'd1 || forward_rs2 == 2'd1))
        wb_forwards_q <= wb_forwards_q + 64'd1;
      if (redirect_now) redirects_q <= redirects_q + 64'd1;
      if (discard_fetch) fetch_discards_q <= fetch_discards_q + 64'd1;

      // WB always accepts at most one oldest instruction. A normal WB cannot
      // later fault, so a younger MEM store may be authorized on the same edge.
      wb_q.valid <= 1'b0;
      if (wb_fire) begin
        retire_o <= wb_retirement;
        if (wb_q.trace.trap) begin
          terminal_retired_q <= 1'b1;
          trap_pc_o <= wb_q.trace.pc; trap_cause_o <= wb_q.trace.cause;
          trap_value_o <= wb_q.trace.tval;
        end else begin
          instret_o <= instret_o + 64'd1;
          if (wb_q.trace.rd_we && wb_q.trace.rd_addr != 0)
            gpr_q[wb_q.trace.rd_addr] <= wb_q.trace.rd_wdata;
        end
      end
      if (mem_fire) begin
        wb_q.valid <= 1'b1; wb_q.seq <= mem_q.seq; wb_q.trace <= mem_q.trace;
        mem_q.valid <= 1'b0;
      end
      if (d_req_fire) mem_q.sent <= 1'b1;
      if (d_rsp_fire) begin
        mem_q.done <= 1'b1;
        if (dmem_rsp_error_i) mem_q.trace <= mem_fault_trace;
        else if (mem_q.is_load) begin
          mem_q.trace.mem_rdata <= dmem_rsp_rdata_i;
          mem_q.trace.rd_wdata <= mem_q.trace.rd_we ? load_result : 32'b0;
        end
      end
      if (ex_fire) begin
        mem_q.valid <= 1'b1; mem_q.seq <= ex_q.seq; mem_q.trace <= ex_trace;
        mem_q.is_load <= ex_is_load; mem_q.is_store <= ex_is_store;
        mem_q.funct3 <= ex_q.dec.funct3; mem_q.sent <= 1'b0; mem_q.done <= 1'b0;
        ex_q.valid <= 1'b0;
      end else if (ex_q.valid) begin
        // Preserve forwarded values while EX waits: the WB producer may drain
        // before MEM becomes ready. Holding the old ID snapshot would be wrong.
        ex_q.rs1_value <= ex_rs1; ex_q.rs2_value <= ex_rs2;
      end
      if (id_fire) begin
        ex_q.valid <= 1'b1; ex_q.pc <= id_q.pc; ex_q.insn <= id_q.insn;
        ex_q.seq <= id_q.seq; ex_q.dec <= id_dec;
        ex_q.rs1_value <= id_rs1; ex_q.rs2_value <= id_rs2;
        ex_q.trap <= id_q.trap; ex_q.cause <= id_q.cause; ex_q.tval <= id_q.tval;
        id_q.valid <= 1'b0;
      end
      if (if_fire) begin id_q <= if_q; if_q.valid <= 1'b0; end

      // Consume the old response before assigning a new request's ownership.
      if (i_rsp_fire) begin
        fetch_pending_q <= 1'b0;
        if (!discard_fetch) begin
          if_q.valid <= 1'b1; if_q.pc <= fetch_pending_pc_q;
          if_q.seq <= fetch_pending_seq_q;
          if_q.insn <= imem_rsp_error_i ? 32'b0 : imem_rsp_rdata_i;
          if_q.trap <= imem_rsp_error_i;
          if_q.cause <= imem_rsp_error_i ? CAUSE_INSN_ACCESS : 32'b0;
          if_q.tval <= imem_rsp_error_i ? fetch_pending_pc_q : 32'b0;
        end
      end
      fetch_req_held_q <= imem_req_valid_o && !imem_req_ready_i;
      if (i_req_fire) begin
        fetch_pending_q <= 1'b1;
        fetch_pending_pc_q <= fetch_req_pc_q; fetch_pending_seq_q <= fetch_sequence_q;
        fetch_pending_killed_q <= fetch_req_killed_q || flush_front;
        fetch_sequence_q <= fetch_sequence_q + 64'd1;
        fetch_req_pc_q <= fetch_req_killed_q ? fetch_resume_pc_q : fetch_req_pc_q + 32'd4;
        fetch_req_killed_q <= 1'b0;
      end

      // MUTATION ANCHOR: kill has priority over every IF/ID stall or transfer.
      if (flush_front) begin
        if_q.valid <= 1'b0; id_q.valid <= 1'b0;
        if (fetch_pending_q && !i_rsp_fire) fetch_pending_killed_q <= 1'b1;
        if (imem_req_valid_o && !imem_req_ready_i) fetch_req_killed_q <= 1'b1;
      end
      if (redirect_now) begin
        fetch_resume_pc_q <= ex_trace.next_pc;
        if (!(imem_req_valid_o && !imem_req_ready_i)) begin
          fetch_req_pc_q <= ex_trace.next_pc; fetch_req_killed_q <= 1'b0;
        end
      end
      if (mem_fault_now || wb_fault_now) ex_q.valid <= 1'b0;
      if (wb_fault_now) begin mem_q.valid <= 1'b0; wb_q.valid <= 1'b0; end
      if (ex_fault_now || mem_fault_now || wb_fault_now) stop_q <= 1'b1;
      // An already-presented wrong-path read still needs its handshake and
      // response. Halt is reported only when the instruction fabric is quiet.
      if (terminal_retired_q && !fetch_pending_q && !fetch_req_held_q)
        halted_q <= 1'b1;
    end
  end
  // Read-only observer of the production five-stage pipeline. Endpoint inputs
  // remain arbitrary. Progress-only fairness is below; safety has no fairness.
  logic f_past;
  logic f_iheld, f_dheld, f_ifhold, f_idhold, f_exhold, f_memhold;
  logic [31:0] f_iaddr;
  logic [68:0] f_dpayload;
  fetch_stage_t f_if, f_id;
  execute_stage_t f_ex;
  memory_stage_t f_mem;
  logic [31:0] f_ex_rs1, f_ex_rs2;
  logic f_retire_valid, f_flush, f_kill_ex, f_kill_mem;
  cpu01_retire_t f_retire;
  logic f_terminal_seen;
  logic [3:0] f_owned;
  logic [2:0] f_live;
  logic [2:0] f_iwait, f_irwait, f_dwait, f_drwait;
  logic [6:0] f_progress_age;
  logic [3:0] f_dage;
  logic f_mem_match1, f_mem_match2, f_wb_match1, f_wb_match2;
  logic f_forward_bad;
  logic [4:0] f_rank,f_previous_rank;
  logic f_previous_waiting;
  assign f_mem_match1=ex_q.valid&&ex_uses_rs1&&ex_q.dec.rs1!=0&&mem_q.valid&&mem_q.trace.rd_we&&mem_q.trace.rd_addr==ex_q.dec.rs1;
  assign f_mem_match2=ex_q.valid&&ex_uses_rs2&&ex_q.dec.rs2!=0&&mem_q.valid&&mem_q.trace.rd_we&&mem_q.trace.rd_addr==ex_q.dec.rs2;
  assign f_wb_match1=ex_q.valid&&ex_uses_rs1&&ex_q.dec.rs1!=0&&wb_forwardable&&wb_q.trace.rd_addr==ex_q.dec.rs1;
  assign f_wb_match2=ex_q.valid&&ex_uses_rs2&&ex_q.dec.rs2!=0&&wb_forwardable&&wb_q.trace.rd_addr==ex_q.dec.rs2;
  always_comb begin
    f_forward_bad=0;
    if(f_mem_match1) begin
      if(mem_forwardable) f_forward_bad|=ex_rs1!=mem_q.trace.rd_wdata||forward_rs1!=2||rs1_blocked;
      else f_forward_bad|=!rs1_blocked||forward_rs1!=0;
    end else if(f_wb_match1) f_forward_bad|=ex_rs1!=wb_q.trace.rd_wdata||forward_rs1!=1||rs1_blocked;
    if(f_mem_match2) begin
      if(mem_forwardable) f_forward_bad|=ex_rs2!=mem_q.trace.rd_wdata||forward_rs2!=2||rs2_blocked;
      else f_forward_bad|=!rs2_blocked||forward_rs2!=0;
    end else if(f_wb_match2) f_forward_bad|=ex_rs2!=wb_q.trace.rd_wdata||forward_rs2!=1||rs2_blocked;
    f_live={2'b0,fetch_pending_q}+{2'b0,if_q.valid}+{2'b0,id_q.valid}+{2'b0,ex_q.valid}+{2'b0,mem_q.valid}+{2'b0,wb_q.valid};
    // Rank the oldest live instruction. Four request/response opportunities
    // give ten MEM cycles at worst; downstream stage movement lowers the rank.
    // A retirement or discarded response ends the current progress interval.
    f_rank=0;
    if(wb_q.valid) f_rank=1;
    else if(mem_q.valid)begin
      if(!(mem_q.is_load||mem_q.is_store)||mem_q.done)f_rank=2;
      else if(mem_q.sent)f_rank=6-{2'b0,f_drwait};
      else f_rank=10-{2'b0,f_dwait};
    end else if(ex_q.valid)f_rank=11;
    else if(id_q.valid)f_rank=12;
    else if(if_q.valid)f_rank=13;
    else if(fetch_pending_q)f_rank=17-{2'b0,f_irwait};
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      f_past<=0;f_iheld<=0;f_dheld<=0;f_ifhold<=0;f_idhold<=0;f_exhold<=0;f_memhold<=0;
      f_iaddr<=0;f_dpayload<=0;f_if<='0;f_id<='0;f_ex<='0;f_mem<='0;f_ex_rs1<=0;f_ex_rs2<=0;
      f_retire_valid<=0;f_retire<='0;f_terminal_seen<=0;f_flush<=0;f_kill_ex<=0;f_kill_mem<=0;
      f_owned<=0;f_iwait<=0;f_irwait<=0;f_dwait<=0;f_drwait<=0;f_progress_age<=0;f_dage<=0;
      f_previous_rank<=0;f_previous_waiting<=0;
    end else begin
      f_past<=1;
      f_iheld<=imem_req_valid_o&&!imem_req_ready_i;f_iaddr<=imem_req_addr_o;
      f_dheld<=dmem_req_valid_o&&!dmem_req_ready_i;
      f_dpayload<={dmem_req_addr_o,dmem_req_write_o,dmem_req_wdata_o,dmem_req_wstrb_o};
      f_ifhold<=if_q.valid&&!if_fire&&!flush_front;
      f_idhold<=id_q.valid&&!id_fire&&!flush_front;
      f_exhold<=ex_q.valid&&!ex_fire&&!id_fire&&!mem_fault_now&&!wb_fault_now;
      f_memhold<=mem_q.valid&&!mem_fire&&!d_rsp_fire&&!wb_fault_now;
      f_if<=if_q;f_id<=id_q;f_ex<=ex_q;f_mem<=mem_q;
      f_ex_rs1<=ex_rs1;f_ex_rs2<=ex_rs2;
      f_retire_valid<=wb_fire;f_retire<=wb_retirement;
      f_flush<=flush_front;f_kill_ex<=mem_fault_now||wb_fault_now;f_kill_mem<=wb_fault_now;
      if(retire_o.valid&&retire_o.trap) f_terminal_seen<=1;
      // Independent conservation: each accepted fetch is either live, retired,
      // returned-and-discarded, or killed in a named pipeline slot. No request
      // or state bit is silently credited as a second instruction.
      f_owned<=f_owned+4'(i_req_fire)-4'(wb_fire)-4'(discard_fetch)
        -4'(flush_front&&if_q.valid)-4'(flush_front&&id_q.valid)
        -4'((mem_fault_now||wb_fault_now)&&ex_q.valid)-4'(wb_fault_now&&mem_q.valid);
      f_iwait<=imem_req_valid_o&&!imem_req_ready_i ? f_iwait+1'b1:0;
      f_irwait<=imem_rsp_ready_o&&!imem_rsp_valid_i ? f_irwait+1'b1:0;
      f_dwait<=dmem_req_valid_o&&!dmem_req_ready_i ? f_dwait+1'b1:0;
      f_drwait<=dmem_rsp_ready_o&&!dmem_rsp_valid_i ? f_drwait+1'b1:0;
      f_progress_age<=f_live==0||wb_fire||discard_fetch ? 0:f_progress_age+1'b1;
      f_dage<=!mem_q.valid||!(mem_q.is_load||mem_q.is_store)||mem_q.done ? 0:f_dage+1'b1;
      f_previous_rank<=f_rank;f_previous_waiting<=f_live!=0&&!wb_fire&&!discard_fetch;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&f_forward_bad;
    proof_bad[1]=rst_ni&&f_past&&((f_ifhold&&if_q!=f_if)||(f_idhold&&id_q!=f_id)||
      (f_exhold&&(!ex_q.valid||{ex_q.pc,ex_q.insn,ex_q.seq,ex_q.dec,ex_q.trap,ex_q.cause,ex_q.tval}!=
       {f_ex.pc,f_ex.insn,f_ex.seq,f_ex.dec,f_ex.trap,f_ex.cause,f_ex.tval}||ex_q.rs1_value!=f_ex_rs1||ex_q.rs2_value!=f_ex_rs2))||
      (f_memhold&&(!mem_q.valid||mem_q.trace!=f_mem.trace||mem_q.seq!=f_mem.seq)));
    proof_bad[2]=rst_ni&&((f_iheld&&(!imem_req_valid_o||imem_req_addr_o!=f_iaddr))||
      (f_dheld&&(!dmem_req_valid_o||{dmem_req_addr_o,dmem_req_write_o,dmem_req_wdata_o,dmem_req_wstrb_o}!=f_dpayload)));
    proof_bad[3]=rst_ni&&((f_flush&&(if_q.valid||id_q.valid))||(f_kill_ex&&ex_q.valid)||(f_kill_mem&&mem_q.valid)||
      (terminal_retired_q&&!stop_q)||(halted_q&&!terminal_retired_q)||(wb_fault_now&&!stop_q)||
      (terminal_retired_q&&(wb_fire||dmem_req_valid_o))||
      (terminal_retired_q&&(if_q.valid||id_q.valid||ex_q.valid||mem_q.valid||wb_q.valid))||
      (stop_q&&(if_q.valid||id_q.valid||ex_q.valid||(mem_q.valid&&!mem_q.trace.trap)))||
      ((mem_fault_now||wb_fault_now)&&(ex_fire||id_fire||if_fire))||
      (wb_fault_now&&(dmem_req_valid_o||mem_fire)));
    proof_bad[4]=rst_ni&&(retire_o.valid!=f_retire_valid||(f_retire_valid&&retire_o!=f_retire)||
      (retire_o.valid&&retire_o.trap&&!terminal_retired_q)||(f_terminal_seen&&!terminal_retired_q)||
      (terminal_retired_q&&retire_o.valid&&!retire_o.trap)||
      (f_terminal_seen&&retire_o.valid)||f_owned!={1'b0,f_live});
    proof_bad[5]=rst_ni&&(gpr_q[0]!=0||(d_req_fire&&mem_q.sent)||(d_rsp_fire&&(!mem_q.sent||mem_q.done))||
      (i_rsp_fire&&!fetch_pending_q)||(i_req_fire&&fetch_pending_q&&!i_rsp_fire)||
      (fetch_req_held_q&&fetch_pending_q)||
      (mem_q.valid&&(mem_q.is_load||mem_q.is_store)&&mem_q.done&&!mem_q.sent));
    proof_bad[6]=rst_ni&&(f_iwait>3||f_irwait>3||f_dwait>3||f_drwait>3||
      (f_live!=0&&(f_rank==0||f_rank>17))||
      (f_previous_waiting&&!(f_rank<f_previous_rank)));
    proof_witness=0;
    proof_witness[0]=rst_ni&&f_past&&!halted_o;
    proof_witness[1]=rst_ni&&f_iheld&&imem_req_valid_o;
    proof_witness[2]=rst_ni&&f_dheld&&dmem_req_valid_o;
    proof_witness[3]=rst_ni&&f_mem_match1&&f_wb_match1&&mem_forwardable&&mem_q.trace.rd_wdata!=wb_q.trace.rd_wdata;
    proof_witness[4]=rst_ni&&f_mem_match1&&!mem_forwardable&&f_wb_match1;
    proof_witness[5]=rst_ni&&f_wb_match2&&!f_mem_match2;
    proof_witness[6]=rst_ni&&flush_front&&if_q.valid&&!if_fire;
    proof_witness[7]=rst_ni&&mem_fault_now&&ex_q.valid;
    proof_witness[8]=rst_ni&&redirect_now;
    proof_witness[9]=rst_ni&&retire_o.valid&&retire_o.trap;
    proof_witness[10]=rst_ni&&f_ifhold&&f_idhold&&f_exhold;
    proof_witness[11]=rst_ni&&f_dwait==3&&dmem_req_valid_o;
    proof_witness[12]=rst_ni&&f_drwait==3&&dmem_rsp_ready_o;
    proof_witness[13]=rst_ni&&retire_o.valid&&!retire_o.trap;
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni) begin
    assume(f_iwait<3||imem_req_ready_i);
    assume(f_irwait<3||imem_rsp_valid_i);
    assume(f_dwait<3||dmem_req_ready_i);
    assume(f_drwait<3||dmem_rsp_valid_i);
  end
`endif

endmodule
