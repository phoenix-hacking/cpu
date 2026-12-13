`timescale 1ns/1ps
// Exhaust the complete per-epoch identity space of a real directory bank.
// Keep every other key field fixed so no alias can hide behind a new tag.
module cpu18_wrap_tb;
  import cpu18_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  req_t request;
  rsp_t result;
  review_t published;
  event_t ev;
  logic busy,eligible,exhausted;
  int issued,completed,wraps,tail;
  key_t previous;
  assign request='{GETS,24'h060,64'b0,8'b0,8'hb5,1'b1,1'b0,1'b0,1'b0,5'd0};
  cpu18_directory #(.HOME(6)) bank(.clk_i(clk),.rst_ni(rst_n),.reduced_i(1'b0),.rotate_i(1'b0),.epoch_i(16'd18),
    .launch_i(rst_n && !busy && !exhausted),.grant_i(eligible),.requester_i(3'd5),
    .req_i(request),.flow_i('1),.replay_i('0),.busy_o(busy),.eligible_o(eligible),
    .exhausted_o(exhausted),.result_o(result),.event_o(ev),.review_o(published));
  initial begin
    repeat(4) @(negedge clk);
    rst_n=1;
  end
  always @(posedge clk) if(rst_n) begin
    if(ev.start) begin
      if(completed!=issued || issued>=262143 || ev.work.key.tid!=2'(issued%4) ||
         ev.work.key.generation!=16'(issued/4)) $fatal(1,"C18_COUNTER_ALIAS");
      if(issued!=0 && ev.work.key.tid==0) wraps++;
      previous=ev.work.key;issued++;
    end else if(busy) begin
      if(!eligible || previous!=result.key || completed+1!=issued ||
         result.data!=0 || result.retry) $fatal(1,"C18_WRAP_TERMINAL");
      completed++;
    end else begin
      if(!exhausted || issued!=262143 || completed!=issued || wraps!=65535)
        $fatal(1,"C18_EXHAUSTION");
      tail++;
      if(tail==32) begin
        $display("C18_WRAP_PASS identities=%0d wraps=%0d saturation=%0d",issued,wraps,tail);
        $finish;
      end
    end
  end
endmodule
