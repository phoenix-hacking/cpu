`timescale 1ns/1ps
/* verilator lint_off PINCONNECTEMPTY */
// Live vector unit, coherent local home, and fourteen independent scalar
// requesters. Pace admission to the same arbiter or let all ports compete.
module cpu21_mix_tb import cpu21_pkg::*; ;
  bit clk,rst_n;
  always #1 clk=~clk;
  int mode,cycles,full,blocked,cooldown,overlap;
  cfg_t cfg;
  logic [31:0] pending,offered,ready,reply;
  req_t ports[32],request;
  rsp_t response;
  status_t status;
  cmd_t cmd[2];
  logic [63:0] data[2];
  logic issue,complete,idle,failed;
  assign offered=cooldown==0 ? pending : 0;
  cpu21_mesh_arb arb(.clk_i(clk),.rst_ni(rst_n),.cfg_i(cfg),.valid_i(offered),.ready_o(ready),
    .requests_i(ports),.reply_o(reply),.completed_o(response),.accepted_o(request),.issue_o(issue),
    .complete_o(complete),.cmd_o(cmd),.rd_data_i(data),.status_o(status),.idle_o(idle),.fault_o(failed));
  cpu21_monitor ledger(.clk,.rst_n,.cfg,.accept(issue),.retire(complete),.req(request),.rsp(response),
    .cmd,.rd_data(data),.restart_fire(1'b0),.restarted(1'b0),.epoch(16'b0),.status);

  // A registered single-node loop on each virtual channel returns the
  // home's own probes. Rewriting a dirty line requires real owner data.
  cpu21_mesh_net_pkg::mask_t rx,tx,take;
  cpu21_mesh_net_pkg::msg_t [3:0] in_msg,out_msg;
  cpu17_pkg::request_t store;
  cpu17_pkg::response_t receipt;
  cpu21_mesh_pkg::pmu_t pmu;
  logic hvalid,hready,hresp,hfault,hidle;
  int sent,returned,recalls;
  assign hvalid=sent<128;
  always_comb begin
    store='0;
    store.payload.kind=cpu05_pkg::MEM_WRITE;
    store.payload.addr=64'h80001000+64'(sent%16)*256;
    store.payload.size=3;store.payload.wstrb='1;
    store.payload.wdata=64'(sent+1);store.owner.local_id=16'(sent);
  end
  cpu21_mesh_home home(.clk_i(clk),.rst_ni(rst_n),.node_i(0),.rx_i(rx),.take_o(take),
    .in_i(in_msg),.tx_o(tx),.ready_i(~rx),.out_o(out_msg),.valid_i(hvalid),.ready_o(hready),
    .request_i(store),.valid_o(hresp),.ready_rsp_i(1'b1),.response_o(receipt),.word_o(),.rom_i(0),
    .snoop_o(),.snoop_addr_o(),.fault_o(hfault),.idle_o(hidle),.mem_valid_o(pending[0]),
    .mem_ready_i(ready[0]),.mem_req_o(ports[0]),.mem_reply_i(reply[0]),.mem_rsp_i(response),
    .adaptive_i(1'b0),.pmu_o(pmu));
  always_ff @(posedge clk) if(rst_n) begin
    for(int i=0;i<4;i++) begin
      if(rx[i] && take[i]) rx[i]<=0;
      if(tx[i] && !rx[i]) begin
        rx[i]<=1;in_msg[i]<=out_msg[i];
        if(out_msg[i].hdr.kind==cpu21_mesh_net_pkg::DIRTY) recalls<=recalls+1;
      end
    end
    if(hvalid && hready) sent<=sent+1;
    if(hresp) begin
      if(receipt.payload.error || receipt.owner.local_id!=16'(returned) ||
         receipt.payload.rdata!=(returned<16 ? 64'd0 : 64'(returned-15))) $fatal(1,"L21_OLD");
      returned<=returned+1;
    end
  end else begin rx<=0;sent<=0;returned<=0;recalls<=0;end

  cpu16_pkg::command_t vc;
  cpu16_pkg::completion_t finish;
  cpu16_pkg::request_t elem;
  cpu16_pkg::response_t value;
  logic vr,vd,vrr,stale;
  logic [15:0] vl;
  int prepared,finished,elements;
  always_comb begin
    vc='0;vc.tag=64'(prepared);
    vc.insn=prepared==0 ? 32'h0180f0d7 : 32'h0200f407; // vsetvli e64,m1 then vle64.v
    vc.rs1=prepared==0 ? 64'd4 : 64'h80020000+64'(prepared-1)*32;
    ports[1]='0;ports[1].addr=elem.addr[31:0];ports[1].len=8;
    ports[1].key.hart=1;ports[1].key.domain=1;ports[1].key.tid=8'(elements);
    value='0; value.id=elem.id;value.data=response.data[63:0];value.fault=response.error;
  end
  cpu17_vector vector(.clk_i(clk),.rst_ni(rst_n),.beat_o(),.beat_i('0),.beat_grant_i(1'b1),
    .cmd_valid_i(prepared<33),.cmd_ready_o(vr),.cmd_i(vc),.done_valid_o(vd),.done_ready_i(1'b1),
    .done_o(finish),.req_valid_o(pending[1]),.req_ready_i(ready[1]),.req_o(elem),
    .rsp_valid_i(reply[1]),.rsp_ready_o(vrr),.rsp_i(value),.stale_o(stale),.vtype_o(),.vl_o(vl),.vstart_o());
  always_ff @(posedge clk) if(rst_n) begin
    if(prepared<33 && vr) prepared<=prepared+1;
    if(vd) begin
      if(finish.trap || finish.tag!=64'(finished) || vl!=4) $fatal(1,"L21_VECTOR");
      finished<=finished+1;
    end
    if(ready[1]) begin
      if(elem.write || elem.size!=3 || elem.addr!=64'h80020000+64'(elements)*8 ||
         elem.id.element!=16'(elements%4)) $fatal(1,"L21_ELEMENT");
      elements<=elements+1;
    end
    if(reply[1] && (!vrr || value.data!=0)) $fatal(1,"L21_RETURN");
  end else begin prepared<=0;finished<=0;elements<=0;end

  // Scalar generators have one reserved response slot apiece. The LCG
  // stream depends only on the source index and its accepted request count.
  for(genvar s=2;s<16;s++) begin: scalar
    logic [31:0] random_word;
    logic [7:0] seqno;
    logic live;
    assign pending[s]=!live && seqno<140;
    always_comb begin
      ports[s]='0;ports[s].addr={11'h401,random_word[20:3],3'b0};
      ports[s].len=8;ports[s].key.hart=6'(s);ports[s].key.domain=3;ports[s].key.tid=seqno;
    end
    always_ff @(posedge clk) begin
      if(!rst_n) begin live<=0;seqno<=0;random_word<=32'd21+s;end
      else begin
        if(ready[s]) begin
          live<=1;seqno<=seqno+1;random_word<=random_word*1664525+1013904223;
        end
        if(reply[s]) live<=0;
      end
    end
  end
  assign pending[31:16]='0;
  for(genvar u=16;u<32;u++) assign ports[u]='0;
  always_ff @(posedge clk) if(rst_n) begin
    cycles<=cycles+1;
    if(issue && mode[2]) cooldown<=95;
    else if(cooldown!=0) cooldown<=cooldown-1;
    if(status.occupied==8) full<=full+1;
    if(|offered && !issue) begin
      if(status.occupied!=8) $fatal(1,"L21_BACKPRESSURE");
      blocked<=blocked+1;
    end
    if(pending[0] && pending[1] && |pending[15:2]) overlap<=overlap+1;
    if(failed || hfault || stale || cycles>300000) $fatal(1,"L21_SYSTEM");
  end else begin cycles<=0;cooldown<=0;full<=0;blocked<=0;overlap<=0;end
  initial begin
    if(!$value$plusargs("MODE=%d",mode)) $fatal(1,"L21_MODE");
    cfg='{two_channels:mode[0],hashed:0,closed_page:mode[1],bounded:1,half_queue:0,trcd:4,interval:128,banks:8};
    repeat(4) @(negedge clk);
    rst_n=1;
    do @(negedge clk); while(!idle || !hidle || |rx || pending!=0 || returned<128 ||
                                finished<33 || ledger.class_count[3]<1960);
    if(pmu.writebacks!=124 || pmu.hits!=0 || recalls!=112 || elements!=128 ||
       ledger.class_count[0]!=128 || ledger.class_count[1]!=128 || ledger.class_count[2]!=124 ||
       ledger.errors!=0 || ledger.accepted!=2340 || ledger.completed!=2340 || ledger.beats!=2592 ||
       ledger.bytes_done!=20736 || overlap==0) $fatal(1,"L21_COUNTS");
    if(mode[2] ? (ledger.max_live!=1 || blocked!=0) : (blocked<cycles/2 || blocked>full))
      $fatal(1,"L21_LOAD peak=%0d full=%0d blocked=%0d cycles=%0d",ledger.max_live,full,blocked,cycles);
    $display("L21_PASS mode=%0d cycles=%0d bytes=%0d beats=%0d full=%0d blocked=%0d peak=%0d simultaneous=%0d scalar=%0d vector=%0d fills=%0d wb=%0d recalls=%0d p99=%0d",
      mode,cycles,ledger.bytes_done,ledger.beats,full,blocked,ledger.max_live,overlap,ledger.class_count[3],elements,
      ledger.class_count[0],pmu.writebacks,recalls,ledger.percentile(99));
    for(int i=0;i<4;i++) $display("L21_CLASS kind=%0d count=%0d bytes=%0d latency=%0d",i,
      ledger.class_count[i],ledger.class_bytes[i],ledger.class_latency[i]);
    $finish;
  end
endmodule
/* verilator lint_on PINCONNECTEMPTY */
