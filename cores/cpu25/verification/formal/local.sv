// The slot and the first four reader identities are arbitrary. Requests
// downstream may pause on any edge. The independent ledger counts retired
// private probes and never inspects the DUT's internal counter or debt.
module local_check #(parameter W=16)(
  input clk,step,allow_return,
  input [3:0] slot, input [W-1:0] identity,
  output witness
);
  reg [4:0] time_q=0;
  reg [3:0] selected;
  reg [W-1:0] observed=0;
  reg completed=0;
  wire [W-1:0] holders,snoop;
  wire ack;
  wire install=time_q>=1 && time_q<=4;
  wire launch=time_q==5;
  assign witness=ack && $countones(observed)==4;
  cpu25_local_dir #(.W(W)) dut(.clk(clk),.rst_n(time_q!=0),.slot_i(selected),
    .request_i(launch),.invalidate_i(1'b1),.step_i(step),.return_i(allow_return),
    .install_i(install),.exclusive_i(1'b0),.bit_i(identity),.line_i(128'b0),
    .holders_o(holders),.snoop_o(snoop),.ack_o(ack));
  always @(posedge clk) begin
    time_q<=time_q+1;
    if(time_q==0) selected<=slot;
    if(install) assume($onehot(identity));
    if(time_q>0) begin
      assert($onehot0(snoop));
      assert((snoop & ~holders)==0);
      assert((snoop & observed)==0);
      if(time_q<=5 || completed) assert(!ack && snoop==0);
      if(completed) assert(holders==0);
      if(ack) begin
        assert(allow_return && holders==observed);
        completed<=1;
      end
      observed<=observed | snoop;
    end
  end
endmodule
