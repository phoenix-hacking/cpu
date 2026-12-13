`timescale 1ns/1ps
module cpu16_decode #(parameter int VLEN = 256) (
  input logic [31:0] insn_i,
  input logic [63:0] rs1_i, rs2_i,
  input logic [63:0] vtype_i,
  input logic [15:0] vl_i, vstart_i,
  output cpu16_pkg::decoded_t dec_o,
  output logic [63:0] next_type_o,
  output logic [15:0] next_vl_o, vlmax_o
);
  import cpu16_pkg::*;
  logic [31:0] inst;
  logic [2:0] form;
  logic [4:0] align_mask, index_mask;
  int index_exp;
  logic [63:0] avl, requested;
  logic [15:0] capacity;
  logic keep_vl, legal, memory, single, reduction;
  memory_t mem;
  logic mem_legal;

  cpu16_memory_decode #(.VLEN(VLEN)) geometry(
    .inst_i(insn_i), .vtype_i(vtype_i), .vl_i(vl_i), .mem_o(mem), .legal_o(mem_legal)
  );

  function automatic logic [15:0] capacity_for(input logic [63:0] typ);
    integer exp;
    exp = int'($signed(typ[2:0]));
    // ELEN=64. Fractional types support SEW through LMUL*ELEN.
    if ((typ & ~64'hdf) != 0 || exp < -3 || int'(typ[4:3]) > exp+3) return 0;
    return 16'(VLEN >> (3 + int'(typ[4:3]) - exp));
  endfunction

  always_comb begin
    inst = insn_i;
    form = inst[14:12];
    dec_o = '0;
    dec_o.op = INVALID;
    dec_o.vd = inst[11:7];
    dec_o.vs1 = inst[19:15];
    dec_o.vs2 = inst[24:20];
    dec_o.unmasked = inst[25];
    dec_o.scalar_src = form == 3'b100;
    dec_o.immediate_src = form == 3'b011;
    vlmax_o = capacity_for(vtype_i);
    align_mask = vtype_i[2] ? 0 : (5'd1 << vtype_i[1:0]) - 1'b1;
    // vrgatherei16.v uses a separate EMUL for the 16-bit index group.
    index_exp = int'($signed(vtype_i[2:0])) + 1 - int'(vtype_i[4:3]);
    index_mask = index_exp > 0 ? (5'd1 << index_exp)-1'b1 : 0;
    requested = '1;
    avl = rs1_i;
    keep_vl = 0;
    dec_o.mem = mem;
    memory = inst[6:0] == 7'h07 || inst[6:0] == 7'h27;
    if (inst[6:0] == 7'h57 && form == 7) begin
      if (inst[31:30] == 2'b11) begin
        dec_o.op = CONFIGURE; // vsetivli
        avl = 64'(dec_o.vs1);
        requested = 64'(inst[29:20]);
      end else if (!inst[31] || inst[31:25] == 7'b1000000) begin
        dec_o.op = CONFIGURE; // vsetvli or vsetvl
        requested = inst[31] ? rs2_i : 64'(inst[30:20]);
        if (dec_o.vs1 == 0) begin
          keep_vl = dec_o.vd == 0;
          avl = keep_vl ? 64'(vl_i) : '1;
        end
      end
    end else if (inst[6:0] == 7'h57) begin
      if (form == 0 || form == 4 || form == 3) begin
        case (inst[31:26])
          6'h00: dec_o.op = ADD;
          6'h02: if (form != 3) dec_o.op = SUB;
          6'h04: if (form != 3) dec_o.op = MINU;
          6'h06: if (form != 3) dec_o.op = MAXU;
          6'h09: dec_o.op = AND_OP;
          6'h0a: dec_o.op = OR_OP;
          6'h0b: dec_o.op = XOR_OP;
          6'h0c: dec_o.op = GATHER;
          6'h0e: dec_o.op = form == 0 ? GATHER16 : SLIDE_UP;
          6'h0f: if (form != 0) dec_o.op = SLIDE_DOWN;
          default: dec_o.op = INVALID;
        endcase
      end else if ((form == 6 || (form == 5 && vtype_i[4])) &&
                   inst[31:26] inside {6'h0e,6'h0f}) begin
        dec_o.op = inst[26] ? SLIDE1_DOWN : SLIDE1_UP;
        dec_o.scalar_src = 1;
        dec_o.fp_insert = form == 5;
      end else if (form == 1 && vtype_i[4] && inst[31:26] inside {1,3,5,7}) begin
        dec_o.op = FP_REDUCE;
        dec_o.fp_fn = inst[31:26];
      end else if ((form == 1 || form == 5) && vtype_i[4]) begin
        dec_o.scalar_src = form == 5;
        dec_o.fp_fn = inst[31:26];
        if (inst[31:26] inside {6'h00,6'h02,6'h24,[6'h28:6'h2f]} ||
            (form == 5 && inst[31:26] == 6'h27)) dec_o.op = FLOAT_OP;
      end else if (form == 2 && inst[31:29] == 0) begin
        dec_o.op = REDUCE;
        dec_o.reduction_fn = inst[28:26];
      end else if (form == 2 && inst[31:26] == 6'h17) dec_o.op = COMPRESS;
    end else if (memory && mem_legal) begin
      dec_o.op = inst[5] ? STORE : LOAD;
    end else if (inst[6:0] == 7'h73 && form[1:0] != 0 && vector_csr(inst[31:20])) begin
      if (inst[31:30] != 3 || (form[1:0] != 1 && dec_o.vs1 == 0)) dec_o.op = VECTOR_CSR;
    end

    capacity = capacity_for(requested);
    next_type_o = capacity == 0 ? 64'h8000_0000_0000_0000 : requested;
    next_vl_o = avl < 64'(capacity) ? avl[15:0] : capacity;
    single = dec_o.scalar_src || dec_o.immediate_src;
    reduction = dec_o.op inside {REDUCE, FP_REDUCE};
    legal = vlmax_o != 0;
    if (dec_o.op == CONFIGURE) begin
      // Changing VLMAX while requesting the preserve-vl form is reserved.
      legal = !keep_vl || (vlmax_o != 0 && vlmax_o == capacity);
    end else if (memory) legal = mem_legal;
    else if (dec_o.op == VECTOR_CSR) legal = 1;
    else begin
      if (!reduction && (dec_o.vd & align_mask) != 0) legal = 0;
      if (!dec_o.unmasked && dec_o.vd == 0 && dec_o.op != STORE && !reduction) legal = 0;
      if ((dec_o.vs2 & align_mask) != 0) legal = 0;
      if (dec_o.op == COMPRESS) begin
        if (!dec_o.unmasked || vstart_i != 0 || dec_o.vd == dec_o.vs2 ||
            (dec_o.vs1 & ~align_mask) == dec_o.vd ||
            (dec_o.vs1 & ~align_mask) == dec_o.vs2) legal = 0;
      end else if (dec_o.op == GATHER16) begin
        if (index_exp < -3 || index_exp > 3 || (dec_o.vs1 & index_mask) != 0) legal = 0;
        // Both groups are power-of-two aligned. Compare the larger region.
        if (dec_o.vd == dec_o.vs2 ||
            ((dec_o.vd ^ dec_o.vs1) & ~(align_mask | index_mask)) == 0) legal = 0;
        if (vtype_i[4:3] != 1 &&
            ((dec_o.vs2 ^ dec_o.vs1) & ~(align_mask | index_mask)) == 0) legal = 0;
      end else if (!single && !reduction && (dec_o.vs1 & align_mask) != 0) legal = 0;
      if (!(dec_o.op inside {FLOAT_OP,FP_REDUCE}) && !dec_o.unmasked && (dec_o.vs2 == 0 || (!single && dec_o.vs1 == 0))) legal = 0;
      if (dec_o.op == GATHER &&
          (dec_o.vd == dec_o.vs2 || (!single && dec_o.vd == dec_o.vs1))) legal = 0;
      if (dec_o.op inside {SLIDE_UP,SLIDE1_UP} && dec_o.vd == dec_o.vs2) legal = 0;
      if (reduction && vstart_i != 0) legal = 0;
    end
    if (!legal) dec_o.op = INVALID;
  end
endmodule
