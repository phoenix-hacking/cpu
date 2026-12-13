// Single-clock safety under the endpoint's launch/terminal contract.
// Start from cold reset. Requests, completions and sink stalls are symbolic.
module endpoint_formal(
  input logic clk,valid,ready,start,finish,retry,
  input cpu18_pkg::req_t request,input cpu18_pkg::rsp_t result,
  output logic witness
);
  logic running=0;
  logic take,available,pending,active,reply;
  logic [2:0] debt;
  cpu18_pkg::req_t head;
  cpu18_pkg::rsp_t receipt;
  cpu18_endpoint endpoint(.clk_i(clk),.rst_ni(running),.valid_i(valid),.ready_o(take),
    .req_i(request),.valid_o(reply),.ready_i(ready),.rsp_o(receipt),.pending_o(pending),
    .available_o(available),.active_o(active),.head_o(head),.start_i(start),
    .retry_i(retry),.finish_i(finish),.result_i(result));
  assign witness=running && pending && reply && !ready && debt==2;
  always @(posedge clk) begin
    running<=1;
    if(!running) debt<=0;
    else begin
      assume(!(start && retry));
      assume(!(start || retry) || available);
      assume(!finish || active);
      debt<=debt+(valid && take)-(reply && ready);
      assert(debt<=2);
      assert(debt=={2'b0,pending}+{2'b0,active}+{2'b0,reply});
      assert(!(active && reply));
      assert(available==(pending && !active && !reply));
      assert(take==!pending);
      if($past(running)) begin
        if($past(valid && take)) assert(pending && head==$past(request));
        if($past(pending && !start && !retry)) assert(pending && head==$past(head));
        if($past(start)) assert(active);
        if($past(finish || retry)) assert(reply && receipt==$past(result));
        if($past(reply && !ready)) assert(reply && receipt==$past(receipt));
      end
    end
  end
endmodule
