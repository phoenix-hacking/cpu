`timescale 1ns/1ps
// Architectural operands are described here; each backend assigns versions.
module cpu08_decode(
  input logic [31:0] raw_i,
  input logic [63:0] pc_i,
  input cpu05_pkg::csr_state_t csr_i,
  output cpu08_pkg::uop_t uop_o
);
  import cpu08_pkg::*;
  logic [31:0] expanded,insn;
  logic compressed_illegal;
  logic [6:0] op,funct7;
  rv64c_decode compressed(.insn_i(raw_i[15:0]),.insn_o(expanded),.illegal_o(compressed_illegal));
  always_comb begin
    insn=raw_i[1:0]==3?raw_i:expanded;
    op=insn[6:0];funct7=insn[31:25];
    uop_o='0;uop_o.pc=pc_i;uop_o.raw=raw_i[1:0]==3?raw_i:{16'b0,raw_i[15:0]};
    uop_o.insn=insn;uop_o.length=raw_i[1:0]==3?3'd4:3'd2;
    uop_o.predicted_pc=pc_i+64'(uop_o.length);uop_o.privilege=csr_i.privilege;
    uop_o.frm=csr_i.fcsr[7:5];uop_o.kind=OP_SERIAL;
    uop_o.source_reg[0]=insn[19:15];uop_o.source_reg[1]=insn[24:20];uop_o.source_reg[2]=insn[31:27];
    uop_o.destination=insn[11:7];
    // Dispatch only the scalar operands of a vector command. A context
    // boundary holds younger work until the head has completed or trapped.
    if (cpu16_pkg::vector_instruction(insn)) begin
      uop_o.serializing=1;
      case (op)
        7'h07,7'h27: uop_o.source_used=insn[27:26]==2 ? 3'b011 : 3'b001;
        7'h73: begin
          uop_o.destination_valid=1;
          uop_o.source_used=insn[14] ? 3'b000 : 3'b001;
        end
        default: begin
          if (insn[14:12]==7) begin
            uop_o.destination_valid=1;
            if (insn[31:30]!=3) uop_o.source_used=insn[31] ? 3'b011 : 3'b001;
          end else if (insn[14:12] inside {3'd1,3'd5}) begin
            uop_o.fp_dirty=1;
            if (insn[14]) begin
              uop_o.source_used=3'b001;
              uop_o.source_fp=3'b001;
            end
          end else if (insn[14:12]==4 ||
                       (insn[14:12]==6 && insn[31:26] inside {6'h0e,6'h0f}))
            uop_o.source_used=3'b001;
        end
      endcase
      if (csr_i.mstatus[10:9]==0) begin
        uop_o.fault=1;uop_o.cause=2;uop_o.tval={32'b0,raw_i};
      end
    end else case(op)
      7'h37,7'h17:begin uop_o.kind=OP_ALU;uop_o.destination_valid=1;end
      7'h13,7'h1b:begin uop_o.kind=OP_ALU;uop_o.source_used=3'b001;uop_o.destination_valid=1;end
      7'h33,7'h3b:begin uop_o.kind=funct7==1?OP_MDU:OP_ALU;uop_o.source_used=3'b011;uop_o.destination_valid=1;end
      7'h6f:begin uop_o.kind=OP_CONTROL;uop_o.destination_valid=1;end
      7'h67:begin uop_o.kind=OP_CONTROL;uop_o.source_used=3'b001;uop_o.destination_valid=1;end
      7'h63:begin uop_o.kind=OP_CONTROL;uop_o.source_used=3'b011;end
      7'h03:begin uop_o.source_used=3'b001;uop_o.destination_valid=1;end
      7'h23:begin uop_o.source_used=3'b011;end
      7'h07:begin uop_o.source_used=3'b001;uop_o.destination_valid=1;uop_o.destination_fp=1;uop_o.fp_dirty=1;end
      7'h27:begin uop_o.source_used=3'b011;uop_o.source_fp=3'b010;uop_o.fp_dirty=1;end
      7'h2f:begin
        uop_o.source_used=insn[31:27]==2?3'b001:3'b011;uop_o.destination_valid=1;
      end
      7'h43,7'h47,7'h4b,7'h4f:begin
        uop_o.kind=OP_FP;uop_o.source_used=3'b111;uop_o.source_fp=3'b111;
        uop_o.destination_valid=1;uop_o.destination_fp=1;uop_o.fp_dirty=1;
      end
      7'h53:begin
        uop_o.kind=OP_FP;uop_o.source_used=3'b011;uop_o.source_fp=3'b011;
        uop_o.destination_valid=1;uop_o.destination_fp=1;uop_o.fp_dirty=1;
        case(funct7 & 7'h7e)
          7'h20,7'h2c:begin uop_o.source_used=3'b001;end
          7'h50:begin uop_o.destination_fp=0;end
          7'h60,7'h70:begin uop_o.source_used=3'b001;uop_o.destination_fp=0;end
          7'h68,7'h78:begin uop_o.source_used=3'b001;uop_o.source_fp=0;end
          default:;
        endcase
      end
      7'h0f:begin uop_o.serializing=1;end
      7'h73:begin
        uop_o.serializing=1;
        if(insn[14:12]!=0)begin
          uop_o.destination_valid=1;
          uop_o.source_used=insn[14]?3'b000:3'b001;
        end
      end
      default:begin uop_o.fault=1;uop_o.cause=2;uop_o.tval={32'b0,uop_o.raw};end
    endcase
    if((raw_i[1:0]!=3&&compressed_illegal)||(uop_o.fp_dirty&&csr_i.mstatus[14:13]==0))begin
      uop_o.fault=1;uop_o.cause=2;uop_o.tval={32'b0,uop_o.raw};
    end
    if(uop_o.fault)begin uop_o.destination_valid=0;uop_o.source_used=0;uop_o.serializing=1;end
    if(!uop_o.destination_fp&&uop_o.destination==0)uop_o.destination_valid=0;
  end
  logic unused_context;
  assign unused_context=^csr_i;
endmodule
