`timescale 1ns/1ps
// CPU1: one architectural instruction at a time, with decoupled memory.
// Every successful instruction commits once. A fault emits one terminal trace
// event, suppresses register writes, and halts until reset (the CPU1 EEI).
module cpu01_resource_baseline #(
  parameter logic [31:0] RESET_PC = 32'h00000000
) (
  input logic clk_i,
  input logic rst_ni,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output logic [31:0] mem_req_addr_o,
  output logic mem_req_write_o,
  output logic [31:0] mem_req_wdata_o,
  output logic [3:0] mem_req_wstrb_o,
  output logic mem_req_instr_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input logic [31:0] mem_rsp_rdata_i,
  input logic mem_rsp_error_i,
  output logic halted_o,
  output logic [31:0] trap_pc_o,
  output logic [31:0] trap_cause_o,
  output logic [31:0] trap_value_o,
  output logic [63:0] cycle_o,
  output logic [63:0] instret_o,
  output cpu01_pkg::cpu01_retire_t retire_o
);
  import cpu01_pkg::*;
  typedef enum logic [2:0] {
    FETCH_REQ, FETCH_RSP, EXECUTE, DATA_REQ, DATA_RSP, HALTED, COMPLETE_WAIT
  } state_e;
  state_e state_q;
  logic [31:0] pc_q, insn_q;
  logic [31:0] gpr_q [0:31];
  decode_t dec;
  logic [31:0] rs1, rs2, alu_result, alu_lhs, alu_rhs;
  alu_op_e alu_op;
  logic branch_taken;
  logic [31:0] target, effective_addr, shifted_load, load_result;
  logic mem_write_q;
  logic [31:0] mem_addr_q, mem_wdata_q;
  logic [3:0] mem_mask_q;
  logic [2:0] mem_funct3_q;
  logic [4:0] mem_rd_q;
  logic [3:0] access_mask;
  logic access_misaligned;

  rv32i_decode decoder (.insn_i(insn_q), .dec_o(dec));
  assign rs1 = (dec.rs1 == 0) ? 32'b0 : gpr_q[dec.rs1];
  assign rs2 = (dec.rs2 == 0) ? 32'b0 : gpr_q[dec.rs2];

  // The same ALU forms arithmetic results, PC-relative targets and addresses.
  always_comb begin
    alu_lhs = rs1;
    alu_rhs = dec.use_imm ? dec.imm : rs2;
    alu_op = dec.alu_op;
    case (dec.kind)
      OP_LUI: begin alu_op = ALU_COPY_B; alu_rhs = dec.imm; end
      OP_AUIPC, OP_JAL, OP_BRANCH: begin
        alu_op = ALU_ADD; alu_lhs = pc_q; alu_rhs = dec.imm;
      end
      OP_JALR, OP_LOAD, OP_STORE: begin
        alu_op = ALU_ADD; alu_rhs = dec.imm;
      end
      default: ;
    endcase
  end
  rv32i_alu alu (.op_i(alu_op), .lhs_i(alu_lhs),
                .rhs_i(alu_rhs), .result_o(alu_result));
  assign effective_addr = alu_result;
  assign target = (dec.kind == OP_JALR) ? {alu_result[31:1], 1'b0} : alu_result;

  always_comb begin
    case (dec.funct3)
      3'b000: branch_taken = rs1 == rs2;
      3'b001: branch_taken = rs1 != rs2;
      3'b100: branch_taken = $signed(rs1) < $signed(rs2);
      3'b101: branch_taken = $signed(rs1) >= $signed(rs2);
      3'b110: branch_taken = rs1 < rs2;
      3'b111: branch_taken = rs1 >= rs2;
      default: branch_taken = 1'b0;
    endcase
    access_misaligned = 1'b0;
    case (dec.funct3[1:0])
      2'b00: access_mask = 4'b0001 << effective_addr[1:0];
      2'b01: begin
        access_mask = 4'b0011 << effective_addr[1:0];
        access_misaligned = effective_addr[0];
      end
      default: begin
        access_mask = 4'b1111;
        access_misaligned = |effective_addr[1:0];
      end
    endcase
    shifted_load = mem_rsp_rdata_i >> {mem_addr_q[1:0], 3'b000};
    case (mem_funct3_q)
      3'b000: load_result = {{24{shifted_load[7]}}, shifted_load[7:0]};
      3'b001: load_result = {{16{shifted_load[15]}}, shifted_load[15:0]};
      3'b100: load_result = {24'b0, shifted_load[7:0]};
      3'b101: load_result = {16'b0, shifted_load[15:0]};
      default: load_result = shifted_load;
    endcase
  end

  // Request payload is state-owned, so it stays stable while ready is low.
  // Responses are accepted only AFTER the request handshake. A responder
  // offering a zero-latency response must hold valid/data until ready.
  always_comb begin
    mem_req_valid_o = rst_ni && ((state_q == FETCH_REQ && pc_q[1:0] == 0) ||
                               state_q == DATA_REQ);
    mem_req_instr_o = state_q == FETCH_REQ;
    mem_req_addr_o = (state_q == FETCH_REQ) ? pc_q : {mem_addr_q[31:2], 2'b0};
    mem_req_write_o = state_q == DATA_REQ && mem_write_q;
    mem_req_wdata_o = mem_req_write_o ? mem_wdata_q : 32'b0;
    mem_req_wstrb_o = mem_req_write_o ? mem_mask_q : 4'b0;
    mem_rsp_ready_o = rst_ni && (state_q == FETCH_RSP || state_q == DATA_RSP);
    halted_o = state_q == HALTED;
  end

  // Tasks below describe sequential commit actions, not extra clock domains.
  task automatic finish_instruction (
    input logic [31:0] next_pc,
    input logic write_rd,
    input logic [4:0] rd,
    input logic [31:0] value,
    input logic memory_access
  );
    cpu01_retire_t event_data;
    event_data = '0;
    event_data.valid = 1'b1;
    event_data.order = instret_o;
    event_data.pc = pc_q;
    event_data.next_pc = next_pc;
    event_data.insn = insn_q;
    event_data.rd_we = write_rd && rd != 0;
    event_data.rd_addr = (write_rd && rd != 0) ? rd : 5'b0;
    event_data.rd_wdata = (write_rd && rd != 0) ? value : 32'b0;
    if (memory_access) begin
      event_data.mem_addr = mem_addr_q;
      event_data.mem_rmask = mem_write_q ? 4'b0 : mem_mask_q;
      event_data.mem_wmask = mem_write_q ? mem_mask_q : 4'b0;
      event_data.mem_rdata = mem_write_q ? 32'b0 : mem_rsp_rdata_i;
      event_data.mem_wdata = mem_write_q ? mem_wdata_q : 32'b0;
    end
    retire_o <= event_data;
    if (write_rd && rd != 0) gpr_q[rd] <= value;
    pc_q <= next_pc;
    instret_o <= instret_o + 64'd1;
    state_q <= COMPLETE_WAIT;
  endtask

  task automatic take_trap (
    input logic [31:0] cause,
    input logic [31:0] value,
    input logic instruction_known
  );
    cpu01_retire_t event_data;
    event_data = '0;
    event_data.valid = 1'b1;
    event_data.order = instret_o;
    event_data.pc = pc_q;
    event_data.next_pc = pc_q;
    event_data.insn = instruction_known ? insn_q : 32'b0;
    event_data.trap = 1'b1;
    event_data.cause = cause;
    event_data.tval = value;
    retire_o <= event_data;
    trap_pc_o <= pc_q;
    trap_cause_o <= cause;
    trap_value_o <= value;
    state_q <= HALTED;
  endtask

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q <= FETCH_REQ;
      pc_q <= RESET_PC;
      insn_q <= 32'b0;
      mem_write_q <= 1'b0;
      mem_addr_q <= 32'b0;
      mem_wdata_q <= 32'b0;
      mem_mask_q <= 4'b0;
      mem_funct3_q <= 3'b0;
      mem_rd_q <= 5'b0;
      retire_o <= '0;
      trap_pc_o <= 32'b0;
      trap_cause_o <= 32'b0;
      trap_value_o <= 32'b0;
      cycle_o <= 64'b0;
      instret_o <= 64'b0;
      for (int r = 0; r < 32; r++) gpr_q[r] <= 32'b0;
    end else begin
      retire_o.valid <= 1'b0;
      if (state_q != HALTED) cycle_o <= cycle_o + 64'd1;
      case (state_q)
        FETCH_REQ: begin
          if (pc_q[1:0] != 0) take_trap(CAUSE_INSN_MISALIGNED, pc_q, 1'b0);
          else if (mem_req_ready_i) state_q <= FETCH_RSP;
        end
        FETCH_RSP: if (mem_rsp_valid_i) begin
          if (mem_rsp_error_i) take_trap(CAUSE_INSN_ACCESS, pc_q, 1'b0);
          else begin insn_q <= mem_rsp_rdata_i; state_q <= EXECUTE; end
        end
        EXECUTE: begin
          if (dec.illegal) take_trap(CAUSE_ILLEGAL, insn_q, 1'b1);
          else case (dec.kind)
            OP_ALU, OP_LUI, OP_AUIPC:
              finish_instruction(pc_q + 32'd4, 1'b1, dec.rd, alu_result, 1'b0);
            OP_JAL, OP_JALR: begin
              if (target[1:0] != 0) take_trap(CAUSE_INSN_MISALIGNED, target, 1'b1);
              else finish_instruction(target, 1'b1, dec.rd, pc_q + 32'd4, 1'b0);
            end
            OP_BRANCH: begin
              if (branch_taken && target[1:0] != 0)
                take_trap(CAUSE_INSN_MISALIGNED, target, 1'b1);
              else finish_instruction(branch_taken ? target : pc_q + 32'd4,
                                      1'b0, 5'b0, 32'b0, 1'b0);
            end
            OP_LOAD, OP_STORE: begin
              if (access_misaligned)
                take_trap(dec.kind == OP_LOAD ? CAUSE_LOAD_MISALIGNED :
                          CAUSE_STORE_MISALIGNED, effective_addr, 1'b1);
              else begin
                mem_write_q <= dec.kind == OP_STORE;
                mem_addr_q <= effective_addr;
                mem_wdata_q <= rs2 << {effective_addr[1:0], 3'b000};
                mem_mask_q <= access_mask;
                mem_funct3_q <= dec.funct3;
                mem_rd_q <= dec.rd;
                state_q <= DATA_REQ;
              end
            end
            OP_FENCE: finish_instruction(pc_q + 32'd4, 1'b0, 5'b0, 32'b0, 1'b0);
            OP_ECALL: take_trap(CAUSE_ECALL, 32'b0, 1'b1);
            OP_EBREAK: take_trap(CAUSE_BREAKPOINT, pc_q, 1'b1);
            default: take_trap(CAUSE_ILLEGAL, insn_q, 1'b1);
          endcase
        end
        DATA_REQ: if (mem_req_ready_i) state_q <= DATA_RSP;
        DATA_RSP: if (mem_rsp_valid_i) begin
          if (mem_rsp_error_i)
            take_trap(mem_write_q ? CAUSE_STORE_ACCESS : CAUSE_LOAD_ACCESS,
                      mem_addr_q, 1'b1);
          else finish_instruction(pc_q + 32'd4, !mem_write_q, mem_rd_q,
                                  load_result, 1'b1);
        end
        COMPLETE_WAIT: state_q <= FETCH_REQ;
        HALTED: ;
        default: take_trap(CAUSE_ILLEGAL, 32'b0, 1'b0);
      endcase
    end
  end
endmodule
