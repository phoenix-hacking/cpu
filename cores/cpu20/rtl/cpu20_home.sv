`timescale 1ns/1ps
// One home serializes each bank. Its stable metadata cannot authorize a
// new request until the requester consumes the grant and sends a receipt.
module cpu20_home(
  input logic clk_i,rst_ni,input logic [3:0] node_i,
  input cpu20_net_pkg::mask_t rx_i,output cpu20_net_pkg::mask_t take_o,input cpu20_net_pkg::msg_t [3:0] in_i,
  output cpu20_net_pkg::mask_t tx_o,input cpu20_net_pkg::mask_t ready_i,output cpu20_net_pkg::msg_t [3:0] out_o,
  input logic valid_i,output logic ready_o,input cpu17_pkg::request_t request_i,
  output logic valid_o,input logic ready_rsp_i,output cpu17_pkg::response_t response_o,
  output logic [8:0] word_o,input logic [63:0] rom_i,
  output logic snoop_o,output logic [63:0] snoop_addr_o,output logic fault_o,idle_o,
  input logic adaptive_i,restart_i,output cpu20_pkg::pmu_t pmu_o
);
  import cpu20_net_pkg::*;
  typedef logic [127:0] line_t;
  typedef enum logic [2:0] {FREE,PROBING,ISSUE,RECEIPT} state_t;
  state_t state;
  msg_t request,job,reply,confirm;
  logic occupied,queued,confirming,reply_pending,await_grant;
  logic [17:0] serial;
  logic [19:0] ticket;
  line_t private_data[256],latest,merged;
  logic [15:0] copies[16],dirty,targets,waiting;
  logic [255:0] priv_valid,priv_dirty;
  logic [3:0] target;
  logic [63:0] operand;
  wire [3:0] slot=job.data[0][11:8],index0=in_i[0].data[0][11:8];
  wire [7:0] probe_line=in_i[1].data[0][11:4],grant_line=in_i[3].data[0][11:4];
  wire [3:0] responder=in_i[2].hdr.src;
  wire [15:0] requester=16'd1<<job.hdr.src;
  wire code=request_i.payload.instruction && request_i.payload.addr[63:12]==52'h80000 &&
            request_i.payload.kind==cpu05_pkg::MEM_READ;
  wire add=request_i.payload.kind==cpu05_pkg::MEM_AMO && request_i.payload.amo==0 &&
           request_i.payload.size==3 && (&request_i.payload.wstrb);
  wire writing=request_i.payload.kind==cpu05_pkg::MEM_WRITE || add;
  wire memory=!request_i.payload.instruction && request_i.payload.addr[63:12]==52'h80001 &&
              (writing || request_i.payload.kind==cpu05_pkg::MEM_READ);
  // The home lock covers this update through the final grant receipt.
  // Private dirty data still has to be recovered and checked before a
  // successor can be granted. The LLC also holds a write-back mirror,
  // so its eviction never revokes any directory permission.
  cpu20_pkg::req_t [2:0] bank_req;
  cpu20_pkg::config_t policy;
  cpu20_pkg::event_t lookup;
  logic [1:0] hints;
  logic [2:0] grant;
  wire accept=rx_i[0] && take_o[0];
  always_comb begin
    policy='0;
    policy.readable='1;
    policy.normal='1;
    policy.engines=adaptive_i ? 4'b1111 : 0;
    policy.partitioned=adaptive_i;
    policy.quota0=2;
    policy.ship=adaptive_i;
    bank_req='0;
    bank_req[0].tag=index0;
    bank_req[0].domain=in_i[0].hdr.hart;
    bank_req[0].signature=in_i[0].hdr.src;
    bank_req[0].upper=in_i[0].data[0][3];
    bank_req[0].add=in_i[0].data[0][21];
    if(in_i[0].data[0][20]) begin
      bank_req[0].mask[8*in_i[0].data[0][3]+:8]=in_i[0].data[0][19:12];
      bank_req[0].data={2{in_i[0].data[1]}};
    end
  end
  /* verilator lint_off PINCONNECTEMPTY */
  cpu20_pkg::hint_t pointer_hint;
  cpu20_pointer pointer(.clk_i,.rst_ni,.flush_i(restart_i),.enabled_i(adaptive_i),
    .read_i(state==ISSUE && ready_i[3] && job.hdr.kind==READ),.domain_i(job.hdr.hart),
    .home_i(node_i),.source_i(slot),.value_i(latest[64*job.data[0][3]+:64]),
    .version_i(policy.version),.allowed_i(policy.normal[job.hdr.hart] & policy.readable[job.hdr.hart]),
    .hint_o(pointer_hint),.continuation_o(),.cycle_o(),.exhausted_o());
  cpu20_core bank(.clk_i,.rst_ni,.home_i(node_i),.cfg_i(policy),
    .flush_i(restart_i),.service_i(1'b1),.valid_i({2'b0,accept}),.grant_o(grant),
    .req_i(bank_req),.hint_i(pointer_hint),.event_o(lookup),.pmu_o,.ages_o(),.meta_o(),
    .table_o(),.pending_o(hints));
  /* verilator lint_on PINCONNECTEMPTY */
  assign word_o=request_i.payload.addr[11:3];
  assign ready_o=!occupied && !confirming;
  assign idle_o=hints==0 && !occupied && !confirming && !reply_pending && state==FREE;
  function automatic header_t redirect(header_t orig,logic [3:0] src,dst,kind,logic [2:0] len);
    header_t h;
    h=orig;h.src=src;h.dst={1'b0,dst};h.kind=kind;h.words=len;
    return h;
  endfunction
  always_comb begin
    target=0;
    for(int i=15;i>=0;i--) if(targets[i]) target=4'(i);
    merged=latest;
    operand=job.data[1];
    if(job.data[0][21]) operand=operand+latest[64*job.data[0][3]+:64];
    for(int b=0;b<8;b++) if(job.data[0][20] && job.data[0][12+b])
      merged[64*job.data[0][3]+8*b+:8]=operand[8*b+:8];
    take_o={await_grant,1'b1,!reply_pending && !confirming,state==FREE && !(&serial)};
    tx_o={state==ISSUE,reply_pending,state==PROBING && targets!=0,queued};
    out_o='0;
    out_o[0]=request;
    out_o[1].hdr=redirect(job.hdr,node_i,target,PROBE,1);
    out_o[1].data[0]=job.data[0];
    out_o[1].data[0][23]=dirty[slot];
    out_o[2]=reply;
    out_o[3].hdr=redirect(job.hdr,node_i,job.hdr.src,GRANT,4);
    out_o[3].data[0]=job.data[0];
    out_o[3].data[2:1]=merged;
    out_o[3].data[3]=latest[64*job.data[0][3]+:64];
    snoop_o=rx_i[1] && take_o[1] && in_i[1].data[0][20];
    snoop_addr_o={52'h80001,probe_line,4'b0};
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      state<=FREE;targets<=0;waiting<=0;dirty<=0;serial<=0;ticket<=0;
      fault_o<=0;job<='0;request<='0;response_o<='0;reply<='0;confirm<='0;
      occupied<=0;queued<=0;confirming<=0;reply_pending<=0;await_grant<=0;
      valid_o<=0;priv_valid<=0;priv_dirty<=0;latest<=0;
      for(int i=0;i<16;i++) copies[i]<=0;
    end else begin
      // The local bridge retains the CPU's complete inner ID. A fresh
      // wire generation disambiguates repeated low IDs at this source.
      if(valid_i && ready_o) begin
        occupied<=1;
        response_o.owner<=request_i.owner;
        response_o.payload<='{rom_i,!(code || memory),1'b0,request_i.owner.local_id};
        valid_o<=!memory;
        if(memory) begin
          if(&ticket) fault_o<=1;
          ticket<=ticket+1;queued<=1;
          request.hdr<='{node_i,{1'b0,request_i.payload.addr[7:4]},writing ? WRITE : READ,
                         2'd0,request_i.owner.hart,request_i.owner.epoch[15:0],
                         ticket[19:4],ticket[3:0],16'd0,2'd0,writing ? 3'd2 : 3'd1};
          request.data[0]<={42'b0,add,writing,request_i.payload.wstrb,request_i.payload.addr[11:0]};
          request.data[1]<=writing ? request_i.payload.wdata : 0;
        end
      end
      if(queued && ready_i[0]) begin queued<=0;await_grant<=1;end
      if(rx_i[3] && take_o[3]) begin
        if(in_i[3].hdr.kind!=GRANT || in_i[3].hdr.src!=request.hdr.dst[3:0] ||
           in_i[3].hdr.words!=4 || in_i[3].hdr.epoch!=request.hdr.epoch ||
           {in_i[3].hdr.generation,in_i[3].hdr.tid,in_i[3].hdr.domain,in_i[3].hdr.hart}!=
           {request.hdr.generation,request.hdr.tid,request.hdr.domain,request.hdr.hart} ||
           in_i[3].data[0]!=request.data[0]) fault_o<=1;
        private_data[grant_line]<=in_i[3].data[2:1];
        priv_valid[grant_line]<=1;priv_dirty[grant_line]<=in_i[3].data[0][20];
        response_o.payload.rdata<=in_i[3].data[3];
        valid_o<=1;await_grant<=0;
        confirm.hdr<=redirect(in_i[3].hdr,node_i,in_i[3].hdr.src,ACK,1);
        confirm.data[0]<=in_i[3].data[0] | 64'h400000;
      end
      if(valid_o && ready_rsp_i) begin
        occupied<=0;valid_o<=0;
        if(confirm.data[0][22]) confirming<=1;
      end
      // The probe and receipt share the return class through one held
      // register. Neither depends on room in the request class.
      if(reply_pending && ready_i[2]) reply_pending<=0;
      if(confirming && !reply_pending) begin
        reply<=confirm;reply_pending<=1;confirming<=0;confirm<='0;
      end
      if(rx_i[1] && take_o[1]) begin
        if(!priv_valid[probe_line] || priv_dirty[probe_line]!=in_i[1].data[0][23] ||
           in_i[1].hdr.src!=probe_line[3:0]) fault_o<=1;
        reply_pending<=1;
        reply.hdr<=redirect(in_i[1].hdr,node_i,in_i[1].hdr.src,priv_dirty[probe_line] ? DIRTY : ACK,
                            priv_dirty[probe_line] ? 3'd3 : 3'd1);
        reply.data[0]<=in_i[1].data[0];
        reply.data[2:1]<=priv_dirty[probe_line] ? private_data[probe_line] : 0;
        priv_dirty[probe_line]<=0;
        if(in_i[1].data[0][20]) priv_valid[probe_line]<=0;
      end
      if(rx_i[0] && take_o[0]) begin
        if(in_i[0].data[0][7:4]!=node_i || in_i[0].data[0][20]!=(in_i[0].hdr.kind==WRITE)) fault_o<=1;
        job<=in_i[0];job.hdr.coh_gen<=serial[17:2];job.hdr.coh_id<=serial[1:0];
        serial<=serial+1;
        if(!grant[0]) fault_o<=1;
        latest<=lookup.old_data;state<=PROBING;
        targets<=(in_i[0].data[0][20] || dirty[index0]) ? copies[index0] : 0;
        waiting<=0;
      end
      if(tx_o[1] && ready_i[1]) begin targets[target]<=0;waiting[target]<=1;end
      if(state==PROBING && !(|targets || |waiting)) state<=ISSUE;
      if(tx_o[3] && ready_i[3]) begin
        state<=RECEIPT;
        copies[slot]<=job.data[0][20] ? requester : copies[slot]|requester;
        dirty[slot]<=job.data[0][20];
      end
      if(rx_i[2]) begin
        if({in_i[2].hdr.epoch,in_i[2].hdr.coh_gen,in_i[2].hdr.coh_id,in_i[2].hdr.generation,
            in_i[2].hdr.tid,in_i[2].hdr.hart,in_i[2].hdr.domain,in_i[2].data[0][21:0]}!=
           {job.hdr.epoch,job.hdr.coh_gen,job.hdr.coh_id,job.hdr.generation,
            job.hdr.tid,job.hdr.hart,job.hdr.domain,job.data[0][21:0]}) fault_o<=1;
        if(in_i[2].data[0][22]) begin
          if(state!=RECEIPT || responder!=job.hdr.src || in_i[2].hdr.kind!=ACK) fault_o<=1;
          state<=FREE;
        end else begin
          if(state!=PROBING || !waiting[responder] ||
             in_i[2].hdr.kind!=(dirty[slot] ? DIRTY : ACK)) fault_o<=1;
          waiting[responder]<=0;
          if(in_i[2].hdr.kind==DIRTY) begin
            if(latest!=in_i[2].data[2:1]) fault_o<=1;
            latest<=in_i[2].data[2:1];
          end
        end
      end
      if(&serial && rx_i[0]) fault_o<=1;
    end
  end
endmodule
