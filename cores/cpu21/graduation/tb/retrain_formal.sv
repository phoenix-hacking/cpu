// No fairness assumption. The endpoints may remain blocked forever.
module retrain_formal(input logic clk,request,quiet,input logic [15:0] trained,output logic witness);
  logic running=0;
  logic ready,freeze,rotate,done,owed,training,delayed;
  logic [15:0] epoch;
  cpu21_smp_retrain dut(.clk_i(clk),.rst_ni(running),.request_i(request),.quiet_i(quiet),.trained_i(trained),
    .ready_o(ready),.freeze_o(freeze),.rotate_o(rotate),.done_o(done),.epoch_o(epoch));
  assign witness=running && delayed && done && epoch==20;
  always @(posedge clk) begin
    running<=1;
    if(!running) begin owed<=0;training<=0;delayed<=0;end
    else begin
      if(ready && request) owed<=1;
      if(rotate) training<=1;
      if(training && !(&trained)) delayed<=1;
      if(training && &trained) begin training<=0;owed<=0;end
      assert(owed==freeze);
      assert(!(freeze && ready));
      assert(!rotate || (quiet && owed && !training));
      assert(!(done && freeze));
      assert(ready==(!owed && epoch!=16'hffff));
      assert(rotate==(owed && quiet && !training));
      if($past(running)) begin
        assert(epoch==$past(epoch)+$past(rotate));
        assert(done==$past(training && &trained));
        if($past(ready && request)) assert(freeze);
        if($past(training && !(&trained))) assert(freeze && !rotate);
      end
    end
  end
endmodule
