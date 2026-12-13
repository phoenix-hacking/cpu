// The harness uses one symbolic step for any subset of the two edges.
// Compare every successful read with a separate shift-register queue.
module fifo_check(input clk,we,re,push,pop,input [1:0] word_in,output witness);
  reg started=0;
  reg [2:0] count=0;
  reg [7:0] model=0;
  reg [4:0] returned=0;
  wire wready,rvalid;
  wire [1:0] word_out;
  wire put=started && we && push && wready;
  wire get=started && re && pop && rvalid;
  cpu25_async_fifo #(.W(2)) fifo(.clk(clk),.we(we || !started),.re(re || !started),
    .wrst_n(started),.rrst_n(started),.wvalid(push),.rready(pop),
    .wready(wready),.rvalid(rvalid),.wdata(word_in),.rdata(word_out));
  assign witness=returned>=5;
  always @(posedge clk) begin
    started<=1;
    if(started) begin
      assert(count<=4);
      if(wready) assert(count<4);
      if(rvalid) begin
        assert(count!=0);
        assert(model[1:0]==word_out);
      end
      if(get) returned<=returned+1;
      count<=count+put-get;
      if(get) model<=model>>2;
      if(put) model[2*(count-get)+:2]<=word_in;
    end
  end
endmodule
