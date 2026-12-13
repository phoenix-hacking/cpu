`timescale 1ns/1ps
// One first-event register per domain. Bit 0 is W1C for the whole
// record. Events win over a coincident clear and the count saturates.
module cpu26_telemetry import cpu26_pkg::*; (
  input logic clk,rst_n,
  input logic valid_i,input report_t report_i,
  input logic [1:0] reader_i,input logic clear_i,
  output logic [63:0] log_o,output logic [3:0] irq_o
);
  logic [63:0] bank[4];
  for(genvar d=0;d<4;d++) begin: records
    wire push_event=valid_i && report_i.domain==2'(d);
    wire clear=clear_i && reader_i==2'(d);
    assign irq_o[d]=bank[d][0];
    always_ff @(posedge clk) begin
      if(!rst_n) bank[d]<=0;
      else if(push_event) begin
        if(!bank[d][0] || clear)
          bank[d]<={2'b0,2'(d),report_i.ticket,report_i.device,report_i.address,
                    8'd1,report_i.status,1'b0,report_i.status!=CORRECTED,3'b001};
        else begin
          bank[d][1]<=1;
          if(report_i.status!=CORRECTED) bank[d][3]<=1;
          if(&bank[d][15:8]) bank[d][2]<=1;
          else bank[d][15:8]<=bank[d][15:8]+1'b1;
        end
      end else if(clear) bank[d]<=0;
    end
  end
  assign log_o=rst_n ? bank[reader_i] : 0;
endmodule
