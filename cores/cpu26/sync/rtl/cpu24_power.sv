`timescale 1ns/1ps
// Clock-enable islands, synchronous reset. The directory remains powered.
module cpu24_power(
  input logic clk,rst_n,sleep_i,wake_i,
  input logic [3:0] busy_i,
  output logic freeze_o,isolate_o,off_o,retained_o
);
  localparam logic [2:0] RUN=0,DRAIN=1,SAVE=2,CLAMP=3,OFF=4,RESTORE=5,RELEASE=6;
  logic [2:0] state;
  wire abort_sleep=wake_i || !sleep_i;
  assign freeze_o=state!=RUN;
  assign isolate_o=state==CLAMP || state==OFF || state==RESTORE;
  assign retained_o=isolate_o || state==RELEASE;
  assign off_o=state==OFF;
  always_ff @(posedge clk) begin
    if(!rst_n) state<=RUN;
    else case(state)
      RUN: if(!abort_sleep) state<=DRAIN;
      DRAIN: if(abort_sleep) state<=RUN; else if(!(|busy_i)) state<=SAVE;
      SAVE: if(abort_sleep) state<=RUN; else if(|busy_i) state<=DRAIN; else state<=CLAMP;
      CLAMP: state<=(abort_sleep || |busy_i) ? RESTORE : OFF;
      OFF: if(abort_sleep || |busy_i) state<=RESTORE;
      RESTORE: state<=RELEASE;
      RELEASE: state<=RUN;
      default: state<=RUN;
    endcase
  end
endmodule
