`timescale 1ns/1ps
// A local restart withdraws that endpoint's enable. The always-on queue
// retains both slots. A shared cold reset is the only destructive event.
module cpu24_boundary_tb;
  import cpu24_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  bit source,destination,sreset,dreset,request,consume;
  logic full,empty;
  command_t data,head;
  wire push=source && !sreset && request && !full;
  wire pop=destination && !dreset && consume && !empty;
  cpu24_queue q(.clk,.rst_n,.push_i(push),.pop_i(pop),.command_i(data),.head_o(head),
    .full_o(full),.empty_o(empty));
  command_t expected[$];
  int sent,received,trials;
  task automatic step;
    @(posedge clk);
    if(full!=(expected.size()==2) || empty!=(expected.size()==0)) $fatal(1,"FLAGS");
    if(!empty && head!==expected[0]) $fatal(1,"HEAD");
    if(pop) begin void'(expected.pop_front());received++;end
    if(push) begin expected.push_back(data);sent++;end
    @(negedge clk);
    if(push || !request || data.tag==16'(sent)) begin
      data=$bits(command_t)'({$urandom,$urandom,$urandom,$urandom,$urandom,$urandom,$urandom});
      data.tag=16'(sent+1);
    end
  endtask
  initial begin
    repeat(3) @(negedge clk);rst_n=1;
    for(int src=0;src<2;src++) for(int dst=0;dst<2;dst++)
    for(int order=0;order<3;order++) for(int occupancy=1;occupancy<=2;occupancy++) begin
      source=1;destination=1;sreset=0;dreset=0;request=1;consume=0;
      repeat(occupancy) step();
      if(expected.size()!=occupancy) $fatal(1,"SETUP");
      source=1'(src);destination=1'(dst);consume=1;
      sreset=order!=1;dreset=order!=0;step();
      sreset=1;dreset=1;repeat(2) step();
      sreset=order==1;dreset=order==0;step();
      sreset=0;dreset=0;repeat(4) step();
      source=1;destination=1;request=0;repeat(3) step();
      if(!empty || expected.size()!=0 || sent!=received) $fatal(1,"LOSS");
      trials++;
    end
    $display("BOUNDARY_PASS cases=%0d accepted=%0d returned=%0d",trials,sent,received);
    $finish;
  end
endmodule
