module islands(input clk,rst_n,sleep,wake,input [3:0] busy,
  input src_enable,dst_enable,src_reset,dst_reset,request,consume,
  input [7:0] data,output witness);
  wire freeze,isolated,off,retained;
  cpu24_power p(clk,rst_n,sleep,wake,busy,freeze,isolated,off,retained);
  wire full,empty;
  wire [7:0] out;
  wire push=src_enable && !src_reset && request && !full;
  wire pop=dst_enable && !dst_reset && consume && !empty;
  cpu24_queue q(clk,rst_n,push,pop,data,out,full,empty);
  reg past=0,active=0;
  reg [1:0] count;
  reg [7:0] first,second;
  reg was_full,stopped;
  assign witness=active && was_full && stopped && off && count==1;
  always @(posedge clk) begin
    past<=1;
    if(!past) assume(!rst_n);
    active<=rst_n;
    if(!rst_n) begin
      count<=0;first<=0;second<=0;was_full<=0;stopped<=0;
    end else begin
      if(full) was_full<=1;
      if(full && !src_enable && !dst_enable) stopped<=1;
      if(push && !pop) begin
        count<=count+1;
        if(count==0) first<=data; else second<=data;
      end
      if(pop && !push) begin count<=count-1;first<=second;end
      if(pop && push) first<=data;
    end
    if(past && !active) begin
      assert(!off && !freeze && !isolated);
      assert(empty && !full);
    end
    if(active) begin
      assert(count<=2 && empty==(count==0) && full==(count==2));
      if(count!=0) assert(out==first);
      if(off) assert(freeze && retained && isolated);
      if(isolated) assert(freeze && retained);
      if(isolated && !$past(isolated)) assert(!$past(|busy) && $past(freeze));
      if(off && !$past(off)) assert($past(isolated && !wake && sleep && !busy));
      if($past(wake) && $past(off)) assert(!off && isolated);
      if($past(freeze) && !freeze) assert(!$past(isolated));
    end
  end
endmodule
