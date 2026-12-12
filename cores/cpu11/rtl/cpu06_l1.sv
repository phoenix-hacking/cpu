`timescale 1ns/1ps
module cpu06_l1 #(
  parameter int LINES=16
) (
  input logic clk_i, rst_ni,
  input logic cmd_valid_i,
  output logic cmd_ready_o,
  input cpu06_pkg::l1_cmd_t cmd_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu06_pkg::l1_rsp_t rsp_o,
  output cpu06_pkg::cache_entry_t entries_o[LINES]
);
  import cpu06_pkg::*;
  localparam int IW=$clog2(LINES);
  cache_entry_t entries_q[LINES];
  l1_cmd_t cmd_q;
  l1_rsp_t rsp_q;
  logic busy_q;
  logic [IW-1:0] index;
  assign index=cmd_q.addr[4+:IW];
  assign cmd_ready_o=!busy_q;
  assign rsp_valid_o=busy_q;
  assign rsp_o=rsp_q;
  for(genvar g=0;g<LINES;g++) begin: expose_entries
    assign entries_o[g]=entries_q[g];
  end
`ifndef SYNTHESIS
  initial assert(LINES>=2 && (LINES&(LINES-1))==0)
    else $fatal(1,"CPU06 L1 requires a power-of-two number of lines");
`endif
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      busy_q<=0; cmd_q<='0; rsp_q<='0;
      for(int n=0;n<LINES;n++) entries_q[n]<='0;
    end else begin
      if(cmd_valid_i&&cmd_ready_o) begin
        cmd_q<=cmd_i;
        rsp_q.entry<=entries_q[cmd_i.addr[4+:IW]];
        rsp_q.hit<=entries_q[cmd_i.addr[4+:IW]].state!=MSI_I &&
          entries_q[cmd_i.addr[4+:IW]].base=={cmd_i.addr[63:4],4'b0};
        busy_q<=1;
      end
      if(rsp_valid_o&&rsp_ready_i) begin
        busy_q<=0;
        case(cmd_q.op)
          L1_SHARE: if(rsp_q.hit) entries_q[index].state<=MSI_S;
          L1_INVALIDATE: if(rsp_q.hit) entries_q[index].state<=MSI_I;
          L1_INSTALL_S,L1_INSTALL_M: begin
            entries_q[index].state<=cmd_q.op==L1_INSTALL_M?MSI_M:MSI_S;
            entries_q[index].base<={cmd_q.addr[63:4],4'b0};
            entries_q[index].data<=cmd_q.data;
          end
          default: ;
        endcase
      end
    end
  end
`ifndef SYNTHESIS
  property held_response;
    @(posedge clk_i) disable iff(!rst_ni)
      rsp_valid_o&&!rsp_ready_i |=> rsp_valid_o&&$stable(rsp_o);
  endproperty
  assert property(held_response) else $fatal(1,"CPU06_L1_HELD_RESPONSE");
`endif
endmodule
