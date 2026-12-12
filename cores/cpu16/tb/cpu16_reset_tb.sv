`timescale 1ns/1ps
// Target all reachable state/outstanding pairs in the one-owner sequencer.
// State is sampled for coverage only. Data is checked through vector stores.
module cpu16_reset_tb;
  import cpu16_pkg::*;
  localparam logic [31:0] SET={2'b11,10'd16,5'd4,3'd7,5'd1,7'h57};
  localparam logic [31:0] ADD7={6'd0,1'b1,5'd4,5'd7,3'd3,5'd8,7'h57};
  localparam logic [31:0] LOAD={7'd1,5'd0,5'd1,3'd6,5'd8,7'h07};
  localparam logic [31:0] STORE={7'd1,5'd0,5'd1,3'd6,5'd8,7'h27};
  typedef enum int {AT_IDLE, AT_COMPUTE, AT_REQUEST, AT_RESPONSE, AT_FINISH} point_t;
  bit clk, rst_n, offer, ready, done_valid, done_ready, valid, accept, rv, rr, stale;
  always #5 clk=~clk;
  command_t cmd;
  completion_t done;
  request_t req, saved;
  response_t rsp;
  logic [63:0] vtype;
  logic [15:0] vl, vstart;
  logic [31:0] epoch;
  int outstanding, delayed, resets, visible;
  logic [63:0] memory[4];
  logic [23:0] hits;
  cpu16_core dut(
    .clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(offer),.cmd_ready_o(ready),.cmd_i(cmd),
    .done_valid_o(done_valid),.done_ready_i(done_ready),.done_o(done),
    .req_valid_o(valid),.req_ready_i(accept),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),
    .stale_o(stale),.vtype_o(vtype),.vl_o(vl),.vstart_o(vstart)
  );

  task automatic reset_unit();
    rst_n=0;
    @(negedge clk);
    if (valid || ready || done_valid || rr || stale || vl!=0 || vstart!=0 ||
        vtype!=64'h8000000000000000) $fatal(1,"CPU16_RESET_BARRIER");
    epoch++;
    outstanding=0;
    rst_n=1;
    @(negedge clk);
    if (!ready || valid || done_valid) $fatal(1,"CPU16_RESET_GHOST");
  endtask

  task automatic send(input logic [31:0] insn, input logic [63:0] tag);
    if (!ready) $fatal(1,"CPU16_RESET_BUSY");
    cmd='{epoch:epoch,tag:tag,pc:tag*4,insn:insn,default:'0};
    offer=1;
    @(negedge clk);
    offer=0;
  endtask

  task automatic complete();
    while (!done_valid) @(negedge clk);
    repeat (3) @(negedge clk);
    if (!done_valid || done.trap || done.tag!=cmd.tag || done.epoch!=epoch ||
        done.fflags!=0 || outstanding!=0) $fatal(1,"CPU16_RESET_COMPLETION");
    done_ready=1;
    @(negedge clk);
    done_ready=0;
    if (!ready || done_valid) $fatal(1,"CPU16_RESET_RELEASE");
  endtask

  task automatic take(int i, bit store, logic [63:0] value);
    if (!valid || req.write!=store || req.id.epoch!=epoch || req.id.tag!=cmd.tag ||
        req.id.element!=16'(i) || req.id.field!=0 || req.addr!=64'(4*i) ||
        req.size!=2 || outstanding!=0) $fatal(1,"CPU16_RESET_TRANSFER");
    if (store && req.data!==value) $fatal(1,"CPU16_RESET_DATA got=%h expected=%h",req.data,value);
    saved=req;
    accept=1;
    @(negedge clk);
    accept=0;
    outstanding=1;
  endtask

  task automatic respond(input element_id_t id, input logic [63:0] value, input bit late);
    rsp='{id:id,data:value,fault:late,cause:6'd5};
    rv=1;
    @(posedge clk);
    if (!rr || stale!=late) $fatal(1,"CPU16_RESET_OWNER");
    @(negedge clk);
    rv=0;
    if (late) delayed++;
    else begin
      if (outstanding==0 || id!=saved.id) $fatal(1,"CPU16_RESET_PROVIDER");
      outstanding=0;
    end
  endtask

  task automatic trial(int point, bit store, int timing, int cell_no);
    element_id_t old;
    int prefix;
    reset_unit();
    for (int i=0;i<4;i++) memory[i]=64'hcafef00d;
    send(SET,1);
    complete();
    send(ADD7,2);
    old='0;
    prefix=point==AT_FINISH || point<=AT_COMPUTE ? 4 : 2;
    complete();
    // Keep a real old identity even for idle and arithmetic resets.
    send(store ? STORE : LOAD,3);
    for (int i=0;i<prefix;i++) begin
      take(i,store,7);
      old=saved.id;
      respond(saved.id,64'(100+i),0);
      if (store) begin memory[i]=saved.data; visible++; end
    end
    case (point)
      AT_IDLE: complete();
      AT_COMPUTE: begin complete(); send(ADD7,4); @(negedge clk); end
      AT_REQUEST: repeat (4) @(negedge clk);
      AT_RESPONSE: begin take(2,store,7); old=saved.id; repeat (4) @(negedge clk); end
      AT_FINISH: repeat (4) @(negedge clk);
      default: $fatal(1,"CPU16_RESET_STATE");
    endcase
    if (int'(dut.state_q)!=point || outstanding!=int'(point==AT_RESPONSE))
      $fatal(1,"CPU16_RESET_CROSS point=%0d outstanding=%0d",point,outstanding);
    reset_unit();
    resets++;
    // Only acknowledged stores are visible in this provider. Cancel an
    // outstanding write at reset and replay its old identity as a fault.
    for (int i=0;i<4;i++) if (memory[i]!==((i<prefix && store) ? 64'd7 : 64'hcafef00d))
      $fatal(1,"CPU16_RESET_VISIBILITY");
    if (timing==0) respond(old,'1,1);
    send(SET,1);
    complete();
    send(STORE,2);
    for (int i=0;i<4;i++) begin
      take(i,1,0);
      respond(saved.id,0,0);
    end
    complete();
    send(LOAD,3); // same tag, same element and field, newer epoch
    for (int i=0;i<4;i++) begin
      take(i,0,0);
      if (timing==1 && 16'(i)==old.element) begin
        if (saved.id.tag!=old.tag || saved.id.epoch==old.epoch) $fatal(1,"CPU16_RESET_REISSUE");
        respond(old,'1,1);
        if (done_valid || valid) $fatal(1,"CPU16_RESET_EARLY");
      end
      respond(saved.id,store ? memory[i] : 64'(33+i),0);
    end
    if (timing==2) respond(old,'1,1);
    complete();
    send(STORE,4);
    for (int i=0;i<4;i++) begin
      take(i,1,store ? (i<prefix ? 64'd7 : 64'hcafef00d) : 64'(33+i));
      respond(saved.id,0,0);
    end
    complete();
    if (delayed!=resets) $fatal(1,"CPU16_RESET_LATE");
    hits[cell_no]=1;
    $display("CPU16_RESET_CELL state=%0d store=%0d outstanding=%0d timing=%0d",
             point,store,point==AT_RESPONSE,timing);
  endtask

  initial begin
    int n;
    n=0;
    for (int point=0;point<=4;point++) for (int store=0;store<2;store++) begin
      if (point<=1 && store!=0) continue;
      for (int timing=0;timing<3;timing++) begin
        trial(point,bit'(store),timing,n);
        n++;
      end
    end
    if (!(&hits) || resets!=24 || delayed!=24 || visible!=24) $fatal(1,"CPU16_RESET_TOTAL");
    $display("CPU16_RESET_PASS cases=%0d stale=%0d visible=%0d",resets,delayed,visible);
    $finish;
  end
  initial begin
    repeat (12000) @(posedge clk);
    $fatal(1,"CPU16_RESET_TIMEOUT");
  end
endmodule
