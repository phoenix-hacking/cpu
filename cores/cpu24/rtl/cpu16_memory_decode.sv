`timescale 1ns/1ps
// Decode the address and register geometry once per instruction. An indexed
// instruction encodes the width of the offsets, all others encode data EEW.
module cpu16_memory_decode #(parameter int VLEN=256) (
  input logic [31:0] inst_i,
  input logic [63:0] vtype_i,
  input logic [15:0] vl_i,
  output cpu16_pkg::memory_t mem_o,
  output logic legal_o
);
  logic [2:0] nf, width;
  logic [4:0] vd, vs2;
  logic [1:0] sew;
  logic store, vm, unit_stride, overlap;
  integer lmul, emul, data_exp, data_regs, index_regs, fields, first, offset_reg, limit;
  always_comb begin
    nf = inst_i[31:29];
    fields = int'(nf) + 1;
    width = inst_i[14:12];
    vd = inst_i[11:7];
    vs2 = inst_i[24:20];
    first = int'(vd);
    offset_reg = int'(vs2);
    store = inst_i[5];
    vm = inst_i[25];
    unit_stride = inst_i[27:26] == 0;
    sew = vtype_i[4:3];
    lmul = int'($signed(vtype_i[2:0]));
    emul = lmul + int'(width[1:0]) - int'(sew);
    mem_o = '0;
    mem_o.strided = inst_i[27:26] == 2;
    mem_o.indexed = inst_i[26];
    mem_o.fof = unit_stride && vs2 == 16 && !store;
    mem_o.index_size = width[1:0];
    mem_o.data_size = mem_o.indexed ? sew : width[1:0];
    mem_o.nf = nf;
    mem_o.length = vl_i;

    // Fractional fields still start in successive physical registers.
    data_exp = mem_o.indexed ? lmul : emul;
    data_regs = data_exp > 0 ? 1 << data_exp : 1;
    index_regs = emul > 0 ? 1 << emul : 1;
    mem_o.spacing = 4'(data_regs);
    limit = first + fields * data_regs;
    overlap = first < offset_reg + index_regs && offset_reg < limit;
    legal_o = !vtype_i[63] && emul >= -3 && emul <= 3 &&
              (first & (data_regs-1)) == 0 && fields*data_regs <= 8 && limit <= 32 &&
              (vm || vd != 0);
    if (mem_o.indexed) begin
      if ((offset_reg & (index_regs-1)) != 0 || (!vm && vs2 == 0)) legal_o = 0;
      if (overlap) begin
        if (store) begin
          // One register cannot supply source operands at two different EEWs.
          if (width[1:0] != sew) legal_o = 0;
        end else if (nf != 0) legal_o = 0;
        else if (sew < width[1:0] && vd != vs2) legal_o = 0;
        else if (sew > width[1:0] && (emul < 0 || offset_reg + index_regs != limit))
          legal_o = 0;
      end
    end else if (unit_stride) begin
      case (vs2)
        0: ;
        16: if (store) legal_o = 0;
        8: begin
          // Whole registers ignore vill and vl. Transfer a single linear group.
          legal_o = vm && (nf inside {0,1,3,7}) && (first & int'(nf)) == 0 &&
                    (!store || width == 0);
          mem_o.nf = 0;
          mem_o.length = 16'((fields * (VLEN/8)) >> width[1:0]);
        end
        11: begin
          legal_o = !vtype_i[63] && vm && nf == 0 && width == 0;
          mem_o.length = (vl_i + 16'd7) >> 3;
        end
        default: legal_o = 0;
      endcase
    end
    if (inst_i[28] || !(width inside {0,5,6,7})) legal_o = 0;
  end
  logic unused;
  assign unused = ^{inst_i[19:15],inst_i[6],inst_i[4:0],vtype_i[62:5]};
endmodule
