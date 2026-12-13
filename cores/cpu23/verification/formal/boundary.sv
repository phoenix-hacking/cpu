// All inputs unconstrained. Independent one-hot routing model and command
// classification invariants, including invalid encodings.
module boundary(
  input [63:0] a,b, input [11:0] lines, input [3:0] files, input [1:0] select_file,
  input wired
);
  wire [11:0] result;
  wire [63:0] address;
  wire [31:0] payload;
  wire illegal,drop_entries,barrier,store,interrupt;
  cpu23_core route(lines, files, select_file, wired, result);
  cpu23_invq decoder(a,b,illegal,drop_entries,barrier,store,interrupt,address,payload);
  wire [3:0] chosen=4'd1<<select_file;
  always @* begin
    assert(result[10]==(lines[10] || |(files & chosen & 4'he)));
    assert(result[9]==(lines[9] || wired || files[0]));
    assert((result & 12'h9ff)==(lines & 12'h9ff));
    assert(illegal || drop_entries || barrier);
    assert(!(illegal && (drop_entries || barrier || store || interrupt)));
    assert(!(drop_entries && barrier));
    if (drop_entries) assert(a[9:0]==1 || a[9:0]==129 || a[9:0]==3 || a[9:0]==131);
    if (barrier) begin
      assert(a[9:0]==2 && a[31:14]==0 && b[63:62]==0);
      assert({interrupt,store}==a[11:10]);
    end
    if (store) assert(barrier && payload==a[63:32] && address[1:0]==0 && address[63:2]==b[61:0]);
    if (interrupt) assert(barrier);
    if (a[9:0]==2 && a[31:14]==0 && b[63:62]==0) assert(barrier);
    if (a==1 && b==0) assert(drop_entries);
  end
endmodule
