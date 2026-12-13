// The runner substitutes only the live RTL cone, field-name aliases, and the
// unchanged operation-enum values. Inputs range over every two-state value.
module cpu02_forwarding_proof (
  input ex_valid, ex_trap, ex_illegal, ex_immediate,
  input [3:0] ex_kind,
  input [4:0] ex_source1, ex_source2,
  input [31:0] retained1, retained2,
  input mem_valid, mem_trap, mem_we, mem_load, mem_store, mem_done,
  input [4:0] mem_rd,
  input [31:0] mem_value,
  input wb_valid, wb_trap, wb_we,
  input [4:0] wb_rd,
  input [31:0] wb_value,
  output bad,
  output [15:0] witnesses
);
  localparam [3:0] OP_ALU = 4'd0;
  localparam [3:0] OP_LUI = 4'd1;
  localparam [3:0] OP_AUIPC = 4'd2;
  localparam [3:0] OP_JAL = 4'd3;
  localparam [3:0] OP_JALR = 4'd4;
  localparam [3:0] OP_BRANCH = 4'd5;
  localparam [3:0] OP_LOAD = 4'd6;
  localparam [3:0] OP_STORE = 4'd7;
  localparam [3:0] OP_FENCE = 4'd8;
  localparam [3:0] OP_ECALL = 4'd9;
  localparam [3:0] OP_EBREAK = 4'd10;
  logic ex_uses_rs1, ex_uses_rs2, rs1_blocked, rs2_blocked;
  logic [31:0] ex_rs1, ex_rs2;
  logic [1:0] forward_rs1, forward_rs2;
  logic mem_complete, mem_forwardable, wb_forwardable, load_use_stall;

    assign wb_forwardable = wb_valid && !wb_trap && wb_we;
  assign mem_complete = !(mem_load || mem_store) || mem_done;
  assign mem_forwardable = mem_valid && mem_complete &&
                           !mem_trap && mem_we;
  always_comb begin
    ex_uses_rs1 = 1'b0;
    ex_uses_rs2 = 1'b0;
    if (!ex_trap && !ex_illegal) begin
      case (ex_kind)
        OP_ALU: begin ex_uses_rs1 = 1'b1; ex_uses_rs2 = !ex_immediate; end
        OP_LOAD, OP_JALR: ex_uses_rs1 = 1'b1;
        OP_STORE, OP_BRANCH: begin ex_uses_rs1 = 1'b1; ex_uses_rs2 = 1'b1; end
        default: ;
      endcase
    end
    ex_rs1 = retained1;
    ex_rs2 = retained2;
    forward_rs1 = 2'd0;
    forward_rs2 = 2'd0;
    rs1_blocked = 1'b0;
    rs2_blocked = 1'b0;
    if (ex_valid && ex_uses_rs1 && ex_source1 != 0) begin
      if (wb_forwardable && wb_rd == ex_source1) begin
        ex_rs1 = wb_value; forward_rs1 = 2'd1;
      end
      // MUTATION ANCHOR: younger MEM must override an older matching WB.
      if (mem_valid && mem_we && mem_rd == ex_source1) begin
        if (mem_forwardable) begin
          ex_rs1 = mem_value; forward_rs1 = 2'd2;
        end else begin
          ex_rs1 = retained1; forward_rs1 = 2'd0; rs1_blocked = 1'b1;
        end
      end
    end
    if (ex_valid && ex_uses_rs2 && ex_source2 != 0) begin
      if (wb_forwardable && wb_rd == ex_source2) begin
        ex_rs2 = wb_value; forward_rs2 = 2'd1;
      end
      if (mem_valid && mem_we && mem_rd == ex_source2 && !(wb_forwardable && wb_rd == ex_source2)) begin
        if (mem_forwardable) begin
          ex_rs2 = mem_value; forward_rs2 = 2'd2;
        end else begin
          ex_rs2 = retained2; forward_rs2 = 2'd0; rs2_blocked = 1'b1;
        end
      end
    end
  end
  assign load_use_stall = ex_valid && (rs1_blocked || rs2_blocked);

  // Independent contract: classify each source by the youngest older owner,
  // then require its value or a wait. Retained values are arbitrary, including
  // values different from both producer results. No value-equality assumptions
  // can make a wrong priority vacuous.
  wire legal = !ex_trap && !ex_illegal;
  wire uses1 = legal && (ex_kind == OP_ALU || ex_kind == OP_LOAD ||
                ex_kind == OP_JALR || ex_kind == OP_STORE || ex_kind == OP_BRANCH);
  wire uses2 = legal && ((ex_kind == OP_ALU && !ex_immediate) ||
                ex_kind == OP_STORE || ex_kind == OP_BRANCH);
  wire active1 = ex_valid && uses1 && ex_source1 != 0;
  wire active2 = ex_valid && uses2 && ex_source2 != 0;
  wire m1 = active1 && mem_valid && mem_we && mem_rd == ex_source1;
  wire m2 = active2 && mem_valid && mem_we && mem_rd == ex_source2;
  wire w1 = active1 && wb_valid && !wb_trap && wb_we && wb_rd == ex_source1;
  wire w2 = active2 && wb_valid && !wb_trap && wb_we && wb_rd == ex_source2;
  wire ready_m = !mem_trap && (mem_done || (!mem_load && !mem_store));
  wire correct1 = m1 ?
    (ready_m ? (ex_rs1 == mem_value && forward_rs1 == 2 && !rs1_blocked) :
               (ex_rs1 == retained1 && forward_rs1 == 0 && rs1_blocked)) :
    (w1 ? (ex_rs1 == wb_value && forward_rs1 == 1 && !rs1_blocked) :
          (ex_rs1 == retained1 && forward_rs1 == 0 && !rs1_blocked));
  wire correct2 = m2 ?
    (ready_m ? (ex_rs2 == mem_value && forward_rs2 == 2 && !rs2_blocked) :
               (ex_rs2 == retained2 && forward_rs2 == 0 && rs2_blocked)) :
    (w2 ? (ex_rs2 == wb_value && forward_rs2 == 1 && !rs2_blocked) :
          (ex_rs2 == retained2 && forward_rs2 == 0 && !rs2_blocked));
  assign bad = !correct1 || !correct2 || ex_uses_rs1 != uses1 ||
               ex_uses_rs2 != uses2 || load_use_stall != ((m1 || m2) && !ready_m);

  // Each cover is solved separately. These demonstrate actual non-vacuity of
  // ready/blocked double matches, single matches, source suppression and x0.
  assign witnesses[0] = m1 && w1 && ready_m && mem_value != wb_value && mem_value != retained1;
  assign witnesses[1] = m2 && w2 && ready_m && mem_value != wb_value && mem_value != retained2;
  assign witnesses[2] = m1 && w1 && !ready_m && !mem_trap && mem_load && !mem_done;
  assign witnesses[3] = m2 && w2 && !ready_m && !mem_trap && mem_load && !mem_done;
  assign witnesses[4] = !m1 && w1 && wb_value != retained1;
  assign witnesses[5] = !m2 && w2 && wb_value != retained2;
  assign witnesses[6] = m1 && !w1 && ready_m && mem_value != retained1;
  assign witnesses[7] = m2 && !w2 && ready_m && mem_value != retained2;
  assign witnesses[8] = active1 && !m1 && !w1;
  assign witnesses[9] = active2 && !m2 && !w2;
  assign witnesses[10] = ex_valid && uses1 && ex_source1 == 0 && mem_valid && wb_valid && mem_we && wb_we && mem_rd == 0 && wb_rd == 0;
  assign witnesses[11] = ex_valid && uses2 && ex_source2 == 0 && mem_valid && wb_valid && mem_we && wb_we && mem_rd == 0 && wb_rd == 0;
  assign witnesses[12] = ex_valid && ex_illegal && mem_valid && mem_we && mem_rd == ex_source1;
  assign witnesses[13] = ex_valid && ex_trap && wb_valid && wb_we && wb_rd == ex_source2;
  assign witnesses[14] = ex_valid && ex_kind == OP_ALU && ex_immediate && ex_source2 != 0 && mem_valid && mem_we && mem_rd == ex_source2;
  assign witnesses[15] = !ex_valid && mem_valid && wb_valid && mem_we && wb_we;
endmodule
