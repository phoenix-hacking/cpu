`timescale 1ns/1ps
// CPU1: one architectural instruction at a time, with decoupled memory.
// Every successful instruction commits once. A fault emits one terminal trace
// event, suppresses register writes, and halts until reset (the CPU1 EEI).
module cpu01_core #(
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
  output cpu01_pkg::cpu01_retire_t retire_o,
  output logic [3:0] proof_bad, output logic [31:0] proof_witness
);

  typedef enum logic [2:0] {
    FETCH_REQ, FETCH_RSP, EXECUTE, DATA_REQ, DATA_RSP, HALTED
  } state_e;
  state_e state_q;
  logic [31:0] pc_q, insn_q;
  logic [31:0] gpr_q [0:31];
  cpu01_pkg::decode_t dec;
  logic [31:0] rs1, rs2, alu_result, alu_lhs, alu_rhs;
  cpu01_pkg::alu_op_e alu_op;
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
      cpu01_pkg::OP_LUI: begin alu_op = cpu01_pkg::ALU_COPY_B; alu_rhs = dec.imm; end
      cpu01_pkg::OP_AUIPC, cpu01_pkg::OP_JAL, cpu01_pkg::OP_BRANCH: begin
        alu_op = cpu01_pkg::ALU_ADD; alu_lhs = pc_q; alu_rhs = dec.imm;
      end
      cpu01_pkg::OP_JALR, cpu01_pkg::OP_LOAD, cpu01_pkg::OP_STORE: begin
        alu_op = cpu01_pkg::ALU_ADD; alu_rhs = dec.imm;
      end
      default: ;
    endcase
  end
  rv32i_alu alu (.op_i(alu_op), .lhs_i(alu_lhs),
                .rhs_i(alu_rhs), .result_o(alu_result));
  assign effective_addr = alu_result;
  assign target = (dec.kind == cpu01_pkg::OP_JALR) ? {alu_result[31:1], 1'b0} : alu_result;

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
    cpu01_pkg::cpu01_retire_t event_data;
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
    state_q <= FETCH_REQ;
  endtask

  task automatic take_trap (
    input logic [31:0] cause,
    input logic [31:0] value,
    input logic instruction_known
  );
    cpu01_pkg::cpu01_retire_t event_data;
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
          if (pc_q[1:0] != 0) take_trap(cpu01_pkg::CAUSE_INSN_MISALIGNED, pc_q, 1'b0);
          else if (mem_req_ready_i) state_q <= FETCH_RSP;
        end
        FETCH_RSP: if (mem_rsp_valid_i) begin
          if (mem_rsp_error_i) take_trap(cpu01_pkg::CAUSE_INSN_ACCESS, pc_q, 1'b0);
          else begin insn_q <= mem_rsp_rdata_i; state_q <= EXECUTE; end
        end
        EXECUTE: begin
          if (dec.illegal) take_trap(cpu01_pkg::CAUSE_ILLEGAL, insn_q, 1'b1);
          else case (dec.kind)
            cpu01_pkg::OP_ALU, cpu01_pkg::OP_LUI, cpu01_pkg::OP_AUIPC:
              finish_instruction(pc_q + 32'd4, 1'b1, dec.rd, alu_result, 1'b0);
            cpu01_pkg::OP_JAL, cpu01_pkg::OP_JALR: begin
              if (target[1:0] != 0) take_trap(cpu01_pkg::CAUSE_INSN_MISALIGNED, target, 1'b1);
              else finish_instruction(target, 1'b1, dec.rd, pc_q + 32'd4, 1'b0);
            end
            cpu01_pkg::OP_BRANCH: begin
              if (branch_taken && target[1:0] != 0)
                take_trap(cpu01_pkg::CAUSE_INSN_MISALIGNED, target, 1'b1);
              else finish_instruction(branch_taken ? target : pc_q + 32'd4,
                                      1'b0, 5'b0, 32'b0, 1'b0);
            end
            cpu01_pkg::OP_LOAD, cpu01_pkg::OP_STORE: begin
              if (access_misaligned)
                take_trap(dec.kind == cpu01_pkg::OP_LOAD ? cpu01_pkg::CAUSE_LOAD_MISALIGNED :
                          cpu01_pkg::CAUSE_STORE_MISALIGNED, effective_addr, 1'b1);
              else begin
                mem_write_q <= dec.kind == cpu01_pkg::OP_STORE;
                mem_addr_q <= effective_addr;
                mem_wdata_q <= rs2 << {effective_addr[1:0], 3'b000};
                mem_mask_q <= access_mask;
                mem_funct3_q <= dec.funct3;
                mem_rd_q <= dec.rd;
                state_q <= DATA_REQ;
              end
            end
            cpu01_pkg::OP_FENCE: finish_instruction(pc_q + 32'd4, 1'b0, 5'b0, 32'b0, 1'b0);
            cpu01_pkg::OP_ECALL: take_trap(cpu01_pkg::CAUSE_ECALL, 32'b0, 1'b1);
            cpu01_pkg::OP_EBREAK: take_trap(cpu01_pkg::CAUSE_BREAKPOINT, pc_q, 1'b1);
            default: take_trap(cpu01_pkg::CAUSE_ILLEGAL, insn_q, 1'b1);
          endcase
        end
        DATA_REQ: if (mem_req_ready_i) state_q <= DATA_RSP;
        DATA_RSP: if (mem_rsp_valid_i) begin
          if (mem_rsp_error_i)
            take_trap(mem_write_q ? cpu01_pkg::CAUSE_STORE_ACCESS : cpu01_pkg::CAUSE_LOAD_ACCESS,
                      mem_addr_q, 1'b1);
          else finish_instruction(pc_q + 32'd4, !mem_write_q, mem_rd_q,
                                  load_result, 1'b1);
        end
        HALTED: ;
        default: take_trap(cpu01_pkg::CAUSE_ILLEGAL, 32'b0, 1'b0);
      endcase
    end
  end
  // Verification-only observer. Raw encoding and bit-vector arithmetic are
  // independent of dec, alu_result and branch_taken. Production logic is intact.
  logic [31:0] ref_a,ref_b,ref_result,ref_delta,ref_target;
  logic ref_alu,ref_branch,ref_condition,ref_trap;
  logic exp_valid,exp_branch,exp_trap;
  logic [31:0] exp_pc,exp_next,exp_value,exp_word;
  logic [4:0] exp_rd;
  wire proof_retired = retire_o.valid;
  logic owner,instruction_owner,data_sent,was_held;
  logic [69:0] held_payload;
  logic [5:0] age;
  state_e previous_state;
  logic previous_valid,legal_edge;
  logic [2:0] request_wait,response_wait;
  always_comb begin
    ref_a=insn_q[19:15]==0 ? 32'b0:gpr_q[insn_q[19:15]];
    ref_b=insn_q[6:0]==7'h13 ? {{20{insn_q[31]}},insn_q[31:20]}:
      (insn_q[24:20]==0 ? 32'b0:gpr_q[insn_q[24:20]]);
    ref_alu=(insn_q[6:0]==7'h33 && (insn_q[31:25]==0 ||
      (insn_q[31:25]==32 && (insn_q[14:12]==0 || insn_q[14:12]==5)))) ||
      (insn_q[6:0]==7'h13 && ((insn_q[14:12]!=1&&insn_q[14:12]!=5) ||
      insn_q[31:25]==0 || (insn_q[14:12]==5&&insn_q[31:25]==32)));
    case(insn_q[14:12])
      0:ref_result=insn_q[6:0]==7'h33&&insn_q[30] ? ref_a-ref_b:ref_a+ref_b;
      1:ref_result=ref_a<<ref_b[4:0];
      2:ref_result={31'b0,ref_a[31]!=ref_b[31] ? ref_a[31]:ref_a<ref_b};
      3:ref_result={31'b0,ref_a<ref_b};
      4:ref_result=ref_a^ref_b;
      5:begin if(insn_q[30])ref_result=$signed(ref_a)>>>ref_b[4:0];else ref_result=ref_a>>ref_b[4:0];end
      6:ref_result=ref_a|ref_b;
      default:ref_result=ref_a&ref_b;
    endcase
    ref_branch=insn_q[6:0]==7'h63&&(insn_q[14:12]<2||insn_q[14]);
    case(insn_q[14:12])
      0:ref_condition=ref_a==ref_b;
      1:ref_condition=ref_a!=ref_b;
      4:ref_condition=ref_a[31]!=ref_b[31] ? ref_a[31]:ref_a<ref_b;
      5:ref_condition=ref_a[31]!=ref_b[31] ? !ref_a[31]:ref_a>=ref_b;
      6:ref_condition=ref_a<ref_b;
      7:ref_condition=ref_a>=ref_b;
      default:ref_condition=0;
    endcase
    ref_delta={{19{insn_q[31]}},insn_q[31],insn_q[7],insn_q[30:25],insn_q[11:8],1'b0};
    ref_target=pc_q+ref_delta;
    ref_trap=ref_condition&&ref_target[1:0]!=0;
  end
  always_comb begin
    legal_edge=0;
    case(previous_state)
      FETCH_REQ:legal_edge=state_q==FETCH_REQ||state_q==FETCH_RSP||state_q==HALTED;
      FETCH_RSP:legal_edge=state_q==FETCH_RSP||state_q==EXECUTE||state_q==HALTED;
      EXECUTE:legal_edge=state_q==FETCH_REQ||state_q==DATA_REQ||state_q==HALTED;
      DATA_REQ:legal_edge=state_q==DATA_REQ||state_q==DATA_RSP;
      DATA_RSP:legal_edge=state_q==DATA_RSP||state_q==FETCH_REQ||state_q==HALTED;
      HALTED:legal_edge=state_q==HALTED;
      default:legal_edge=0;
    endcase
  end
  always @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni)begin
      exp_valid<=0;exp_branch<=0;exp_trap<=0;exp_pc<=0;exp_next<=0;exp_value<=0;exp_word<=0;exp_rd<=0;
      previous_state<=FETCH_REQ;previous_valid<=0;
      owner<=0;instruction_owner<=0;data_sent<=0;was_held<=0;held_payload<=0;age<=0;request_wait<=0;response_wait<=0;
    end else begin
      previous_state<=state_q;previous_valid<=1;
      exp_valid<=state_q==EXECUTE&&(ref_alu||ref_branch);
      exp_branch<=ref_branch;exp_trap<=ref_branch&&ref_trap;
      exp_pc<=pc_q;exp_next<=ref_branch ? (ref_trap ? pc_q:ref_condition ? ref_target:pc_q+4):pc_q+4;
      exp_value<=ref_result;exp_word<=insn_q;exp_rd<=insn_q[11:7];
      if(mem_rsp_ready_o&&mem_rsp_valid_i)owner<=0;
      if(mem_req_valid_o&&mem_req_ready_i)owner<=1;
      if(retire_o.valid)instruction_owner<=0;
      if(mem_req_valid_o&&mem_req_ready_i&&mem_req_instr_o)begin instruction_owner<=1;data_sent<=0;end
      if(mem_req_valid_o&&mem_req_ready_i&&!mem_req_instr_o)data_sent<=1;
      was_held<=mem_req_valid_o&&!mem_req_ready_i;
      held_payload<={mem_req_instr_o,mem_req_write_o,mem_req_wstrb_o,mem_req_addr_o,mem_req_wdata_o};
      if(!instruction_owner||retire_o.valid)age<=0;else age<=age+1;
      if(mem_req_valid_o&&!mem_req_ready_i)request_wait<=request_wait+1;else request_wait<=0;
      if(mem_rsp_ready_o&&!mem_rsp_valid_i)response_wait<=response_wait+1;else response_wait<=0;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&(gpr_q[0]!=0 || state_q>HALTED || pc_q[1:0]!=0);
    proof_bad[1]=rst_ni&&exp_valid&&(!retire_o.valid || retire_o.insn!=exp_word || retire_o.pc!=exp_pc || retire_o.next_pc!=exp_next ||
      retire_o.trap!=exp_trap || retire_o.rd_we!=(!exp_branch&&exp_rd!=0) ||
      (!exp_branch&&exp_rd!=0&&(retire_o.rd_addr!=exp_rd || retire_o.rd_wdata!=exp_value || gpr_q[exp_rd]!=exp_value)) ||
      (exp_branch&&(retire_o.rd_addr!=0 || retire_o.rd_wdata!=0)));
    proof_bad[2]=rst_ni&&((previous_valid&&!legal_edge) || (pc_q[1:0]!=0) || (instruction_owner!=((state_q>=FETCH_RSP&&state_q<=DATA_RSP)||retire_o.valid)) ||
      ((state_q==DATA_REQ||state_q==FETCH_RSP||state_q==EXECUTE)&&data_sent) || (state_q>HALTED) || (owner!=(state_q==FETCH_RSP||state_q==DATA_RSP)) ||
      (mem_req_valid_o&&mem_req_ready_i&&owner) || (retire_o.valid&&!instruction_owner) ||
      (mem_req_valid_o&&mem_req_ready_i&&!mem_req_instr_o&&data_sent) ||
      (was_held&&(!mem_req_valid_o||held_payload!={mem_req_instr_o,mem_req_write_o,mem_req_wstrb_o,mem_req_addr_o,mem_req_wdata_o})));
    proof_bad[3]=rst_ni&&((request_wait>3)||(response_wait>3)||
      (instruction_owner&&!retire_o.valid&&(age>20 ||
      (state_q==FETCH_RSP&&age>response_wait+1) ||
      (state_q==EXECUTE&&age>5) ||
      (state_q==DATA_REQ&&age>request_wait+6) ||
      (state_q==DATA_RSP&&age>response_wait+10))));
    proof_witness=0;
    for(integer p=0;p<6;p=p+1)proof_witness[p]=rst_ni&&state_q==p;
    proof_witness[6]=rst_ni&&exp_valid&&!exp_branch&&exp_rd!=0;
    proof_witness[7]=rst_ni&&exp_valid&&!exp_branch&&exp_rd==0;
    proof_witness[8]=rst_ni&&exp_valid&&exp_branch&&exp_next!=exp_pc+4&&!exp_trap;
    proof_witness[9]=rst_ni&&exp_valid&&exp_branch&&exp_next==exp_pc+4;
    proof_witness[10]=rst_ni&&exp_valid&&exp_branch&&exp_trap;
    proof_witness[11]=rst_ni&&mem_req_valid_o&&mem_req_write_o;
    proof_witness[12]=rst_ni&&mem_req_valid_o&&!mem_req_instr_o&&!mem_req_write_o;
    proof_witness[13]=rst_ni&&was_held&&mem_req_valid_o;
    proof_witness[14]=rst_ni&&owner&&!mem_rsp_valid_i;
    proof_witness[15]=rst_ni&&retire_o.valid&&instruction_owner;
    proof_witness[16]=rst_ni&&previous_valid&&previous_state==0&&state_q==0;
    proof_witness[17]=rst_ni&&previous_valid&&previous_state==0&&state_q==1;
    proof_witness[18]=rst_ni&&previous_valid&&previous_state==1&&state_q==1;
    proof_witness[19]=rst_ni&&previous_valid&&previous_state==1&&state_q==2;
    proof_witness[20]=rst_ni&&previous_valid&&previous_state==1&&state_q==5;
    proof_witness[21]=rst_ni&&previous_valid&&previous_state==2&&state_q==0;
    proof_witness[22]=rst_ni&&previous_valid&&previous_state==2&&state_q==3;
    proof_witness[23]=rst_ni&&previous_valid&&previous_state==2&&state_q==5;
    proof_witness[24]=rst_ni&&previous_valid&&previous_state==3&&state_q==3;
    proof_witness[25]=rst_ni&&previous_valid&&previous_state==3&&state_q==4;
    proof_witness[26]=rst_ni&&previous_valid&&previous_state==4&&state_q==4;
    proof_witness[27]=rst_ni&&previous_valid&&previous_state==4&&state_q==0;
    proof_witness[28]=rst_ni&&previous_valid&&previous_state==4&&state_q==5;
    proof_witness[29]=rst_ni&&previous_valid&&previous_state==5&&state_q==5;
    proof_witness[30]=rst_ni&&request_wait==3&&mem_req_valid_o;
    proof_witness[31]=rst_ni&&response_wait==3&&owner;
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni)begin
    assume(request_wait<3 || mem_req_ready_i);
    assume(response_wait<3 || mem_rsp_valid_i);
  end
`endif

endmodule
