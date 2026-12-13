`timescale 1ns/1ps
// A warm turn stops producers, drains the old epoch, and reopens only
// after both ends of every link have acknowledged training.
module cpu21_smp_retrain(
  input logic clk_i,rst_ni,request_i,quiet_i,input logic [15:0] trained_i,
  output logic ready_o,freeze_o,rotate_o,done_o,output logic [15:0] epoch_o
);
  typedef enum logic [1:0] {RUN,DRAIN,TRAIN} phase_t;
  phase_t state;
  assign ready_o=state==RUN && !(&epoch_o) && rst_ni;
  assign freeze_o=state!=RUN;
  assign rotate_o=state==DRAIN && quiet_i;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin state<=RUN;epoch_o<=19;done_o<=0;end
    else begin
      done_o<=0;
      case(state)
        RUN: if(request_i && ready_o) state<=DRAIN;
        DRAIN: if(quiet_i) begin epoch_o<=epoch_o+1;state<=TRAIN;end
        TRAIN: if(&trained_i) begin state<=RUN;done_o<=1;end
        default: state<=DRAIN;
      endcase
    end
  end
endmodule
