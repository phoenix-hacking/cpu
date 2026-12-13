`timescale 1ns/1ps
// One home serializes each bank. Its stable metadata cannot authorize a
// new request until the requester consumes the grant and sends a receipt.
module cpu21_smp_full_home #(parameter bit LARGE=0)(
  output logic mem_valid_o,input logic mem_ready_i,output cpu21_pkg::req_t mem_req_o,
  input logic mem_reply_i,input cpu21_pkg::rsp_t mem_rsp_i,
  input logic adaptive_i,output cpu21_mesh_pkg::pmu_t pmu_o,
  input logic [15:0] epoch_i,input logic rotate_i,input logic [1:0] clear_i,
  input logic irq_valid_i,output logic irq_ready_o,input logic [3:0] irq_dest_i,
  input logic [23:0] irq_mask_i,output logic [23:0] irq_o,
  input logic clk_i,rst_ni,input logic [3:0] node_i,
  input cpu21_smp_net_pkg::mask_t rx_i,output cpu21_smp_net_pkg::mask_t take_o,input cpu21_smp_net_pkg::msg_t [3:0] in_i,
  output cpu21_smp_net_pkg::mask_t tx_o,input cpu21_smp_net_pkg::mask_t ready_i,output cpu21_smp_net_pkg::msg_t [3:0] out_o,
  input logic valid_i,output logic ready_o,input cpu17_pkg::request_t request_i,
  output logic valid_o,input logic ready_rsp_i,output cpu17_pkg::response_t response_o,
  output logic [20:0] word_o,input logic [63:0] rom_i,
  output logic snoop_o,output logic [63:0] snoop_addr_o,output logic fault_o,idle_o
);
  import cpu21_smp_net_pkg::*;
  typedef logic [127:0] line_t;
  typedef enum logic [2:0] {FREE,BANK,PROBING,ISSUE,RECEIPT} state_t;
  state_t state;
  msg_t request,job,reply,confirm;
  logic occupied,queued,confirming,reply_pending,await_grant;
  logic [17:0] serial;
  logic [19:0] ticket;
  logic [11:0] tag[16],private_tag[256];
  logic [31:0] reserved[16];
  logic [1:0] lr_valid;
  logic [26:0] lr_key[2];
  logic victim,failed_sc,pending_irq;
  msg_t irq;
  logic [19:0] irq_seq;
  logic [63:0] probe_key;
  line_t owner_data[16],private_data[256],latest,merged;
  logic [15:0] copies[16],dirty,targets,waiting;
  logic [255:0] priv_valid,priv_dirty;
  logic [3:0] target;
  logic [63:0] operand;
  wire [3:0] slot=job.data[0][11:8],index0=in_i[0].data[0][11:8];
  wire [7:0] probe_line=in_i[1].data[0][11:4],grant_line=in_i[3].data[0][11:4];
  wire [3:0] responder=in_i[2].hdr.src;
  wire [15:0] requester=16'd1<<job.hdr.src;
  // Word zero keeps the full 24-bit physical offset. Bit 22 marks
  // a receipt. Bit 23 is probe ownership or a failed SC in a grant.
  wire [11:0] high0=in_i[0].data[0][35:24];
  wire [4:0] agent0={in_i[0].hdr.src,in_i[0].hdr.hart};
  wire collision=|copies[index0] && tag[index0]!=high0;
  wire sc_miss=in_i[0].data[0][42] && (!in_i[0].data[0][43] ||
               !reserved[index0][agent0] || collision);
  wire [4:0] agent={job.hdr.src,job.hdr.hart};
  wire in_ram=request_i.payload.addr[63:24]==40'h80;
  wire code=request_i.payload.instruction && (LARGE ? in_ram : request_i.payload.addr[63:12]==52'h80000) &&
            request_i.payload.kind==cpu05_pkg::MEM_READ;
  wire rmw_op=request_i.payload.kind==cpu05_pkg::MEM_AMO;
  wire lr=request_i.payload.kind==cpu05_pkg::MEM_LR;
  wire sc=request_i.payload.kind==cpu05_pkg::MEM_SC;
  wire hart=request_i.owner.hart;
  wire [26:0] key={request_i.payload.addr[23:0],request_i.payload.size};
  wire walking=request_i.payload.kind==cpu05_pkg::MEM_READ && request_i.payload.amo==31;
  wire writing=request_i.payload.kind==cpu05_pkg::MEM_WRITE || sc || rmw_op;
  wire memory=!request_i.payload.instruction && (LARGE ? in_ram : request_i.payload.addr[63:12]==52'h80001) &&
              (writing || lr || request_i.payload.kind==cpu05_pkg::MEM_READ);
  assign word_o=request_i.payload.addr[23:3];
  assign ready_o=!occupied && !confirming && !(&ticket);
  assign irq_ready_o=!pending_irq && state==FREE && !(&irq_seq);
  logic bank_idle;
  logic available,bank_done,bank_fault;
  line_t bank_data;
  wire commit=state==ISSUE && !pending_irq && ready_i[3] && !failed_sc;
  cpu21_smp_full_bank bank(.clk_i,.rst_ni,.rotate_i,.adaptive_i,.home_i(node_i),
    .free_i(state==FREE && !(rx_i[0] && take_o[0] && sc_miss)),.accept_i(rx_i[0] && take_o[0] && !sc_miss),.commit_i(commit),
    .incoming_i(in_i[0]),.job_i(job),.merged_i(merged),.available_o(available),.done_o(bank_done),.fault_o(bank_fault),
    .mem_valid_o,.mem_ready_i,.mem_req_o,.mem_reply_i,.mem_rsp_i,.old_o(bank_data),.idle_o(bank_idle),.pmu_o);
  assign idle_o=bank_idle && !occupied && !confirming && !reply_pending && !pending_irq && state==FREE;
  function automatic header_t redirect(header_t orig,logic [3:0] src,dst,kind,logic [2:0] len);
    header_t h;
    h=orig;h.src=src;h.dst={1'b0,dst};h.kind=kind;h.words=len;
    return h;
  endfunction
  function automatic logic [63:0] rmw(logic [63:0] old,msg_t r);
    logic [63:0] a,b,x;
    logic [31:0] left,right;
    left=r.data[0][2] ? old[63:32] : old[31:0];
    right=r.data[0][2] ? r.data[1][63:32] : r.data[1][31:0];
    a=&r.data[0][19:12] ? old : {{32{left[31]}},left};
    b=&r.data[0][19:12] ? r.data[1] : {{32{right[31]}},right};
    case(r.data[0][40:36])
      0:x=a+b;
      1:x=b;
      4:x=a^b;
      8:x=a|b;
      12:x=a&b;
      16:x=$signed(a)<$signed(b) ? a : b;
      20:x=$signed(a)>$signed(b) ? a : b;
      24:x=a<b ? a : b;
      28:x=a>b ? a : b;
      default:x=old;
    endcase
    return r.data[0][2] ? x<<32 : x;
  endfunction
  always_comb begin
    target=0;
    for(int i=15;i>=0;i--) if(targets[i]) target=4'(i);
    merged=latest;
    operand=job.data[1];
    if(job.data[0][21]) operand=rmw(latest[64*job.data[0][3]+:64],job);
    for(int b=0;b<8;b++) if(job.data[0][20] && job.data[0][12+b])
      merged[64*job.data[0][3]+8*b+:8]=operand[8*b+:8];
    take_o={await_grant || in_i[3].hdr.kind==IRQ,1'b1,!reply_pending && !confirming,state==FREE && available && !(&serial)};
    tx_o={state==ISSUE || pending_irq,reply_pending,state==PROBING && targets!=0,queued};
    out_o='0;
    out_o[0]=request;
    out_o[1].hdr=redirect(job.hdr,node_i,target,PROBE,1);
    probe_key=job.data[0];
    probe_key[23]=dirty[slot];
    if(victim) begin
      probe_key[35:24]=tag[slot];
      probe_key[20]=1;
    end
    out_o[1].data[0]=probe_key;
    out_o[2]=reply;
    out_o[3].hdr=redirect(job.hdr,node_i,job.hdr.src,GRANT,4);
    out_o[3].data[0]=job.data[0];
    out_o[3].data[2:1]=merged;
    out_o[3].data[3]=latest[64*job.data[0][3]+:64];
    out_o[3].data[0][23]=failed_sc;
    if(failed_sc) out_o[3].data[3:1]='0;
    if(pending_irq) out_o[3]=irq;
    snoop_o=rx_i[1] && take_o[1] && in_i[1].data[0][20];
    snoop_addr_o={40'h80,in_i[1].data[0][35:24],probe_line,4'b0};
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      state<=FREE;targets<=0;waiting<=0;dirty<=0;serial<=0;ticket<=0;
      fault_o<=0;job<='0;request<='0;response_o<='0;reply<='0;confirm<='0;
      occupied<=0;queued<=0;confirming<=0;reply_pending<=0;await_grant<=0;
      valid_o<=0;priv_valid<=0;priv_dirty<=0;latest<=0;
      pending_irq<=0;irq<='0;irq_seq<=0;irq_o<=0;
      victim<=0;failed_sc<=0;lr_valid<=0;
      for(int i=0;i<16;i++) begin
        copies[i]<=0;reserved[i]<=0;tag[i]<=0;
      end
    end else if(rotate_i) begin
      // The controller only rotates after all home and link debts drain.
      if(!idle_o) fault_o<=1;
      ticket<=0;serial<=0;irq_seq<=0;lr_valid<=0;
      for(int i=0;i<16;i++) reserved[i]<=0;
    end else begin
      for(int h=0;h<2;h++) if(clear_i[h]) lr_valid[h]<=0;
      if(irq_valid_i && irq_ready_o) begin
        irq.hdr<='{node_i,{1'b0,irq_dest_i},IRQ,2'd0,1'b0,epoch_i,irq_seq[19:4],irq_seq[3:0],16'd0,2'd0,3'd1};
        irq.data[0]<={40'b0,irq_mask_i};irq_seq<=irq_seq+1;pending_irq<=1;
      end
      if(pending_irq && ready_i[3]) pending_irq<=0;
      for(int c=0;c<4;c++) if(rx_i[c] && in_i[c].hdr.epoch!=epoch_i) fault_o<=1;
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
          request.hdr<='{node_i,{1'b0,request_i.payload.addr[7:4]},writing ? WRITE : (walking ? WALK : READ),
                         2'd0,request_i.owner.hart,epoch_i,
                         ticket[19:4],ticket[3:0],16'd0,2'd0,writing ? 3'd2 : 3'd1};
          request.data[0]<={20'b0,sc && lr_valid[hart] && lr_key[hart]==key && !clear_i[hart],sc,lr,
                            request_i.payload.amo,request_i.payload.addr[23:12],2'b0,rmw_op,
                            writing,request_i.payload.wstrb,request_i.payload.addr[11:0]};
          if(lr || sc) begin lr_key[hart]<=key;lr_valid[hart]<=lr;end
          request.data[1]<=writing ? request_i.payload.wdata : 0;
        end
      end
      if(queued && ready_i[0]) begin queued<=0;await_grant<=1;end
      if(rx_i[3] && in_i[3].hdr.kind==IRQ) begin
        irq_o<=in_i[3].data[0][23:0];
      end else if(rx_i[3] && take_o[3]) begin
        if(in_i[3].hdr.kind!=GRANT || in_i[3].hdr.src!=request.hdr.dst[3:0] ||
           in_i[3].hdr.words!=4 || in_i[3].hdr.epoch!=request.hdr.epoch ||
           {in_i[3].hdr.generation,in_i[3].hdr.tid,in_i[3].hdr.domain,in_i[3].hdr.hart}!=
           {request.hdr.generation,request.hdr.tid,request.hdr.domain,request.hdr.hart} ||
           (in_i[3].data[0] & ~64'h800000)!=request.data[0] ||
           (in_i[3].data[0][23] && !request.data[0][42])) fault_o<=1;
        response_o.payload.sc_success<=request.data[0][42] && !in_i[3].data[0][23];
        if(!in_i[3].data[0][23]) begin
          private_tag[grant_line]<=in_i[3].data[0][35:24];
          private_data[grant_line]<=in_i[3].data[2:1];
          priv_valid[grant_line]<=1;priv_dirty[grant_line]<=in_i[3].data[0][20];
        end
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
        if(!priv_valid[probe_line] || private_tag[probe_line]!=in_i[1].data[0][35:24] ||
            priv_dirty[probe_line]!=in_i[1].data[0][23] ||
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
        state<=sc_miss ? ISSUE : BANK;
        victim<=collision && !sc_miss;failed_sc<=sc_miss;
        targets<=!sc_miss && (collision || in_i[0].data[0][20] || dirty[index0]) ? copies[index0] : 0;
        waiting<=0;
      end
      if(bank_fault) fault_o<=1;
      if(state==BANK && bank_done) begin latest<=bank_data;state<=PROBING;end
      if(tx_o[1] && ready_i[1]) begin targets[target]<=0;waiting[target]<=1;end
      if(state==PROBING && !(|targets || |waiting)) begin
        // Victim replies validate the departing owner, never the new line.
        if(victim) begin
          victim<=0;copies[slot]<=0;dirty[slot]<=0;reserved[slot]<=0;
        end
        state<=ISSUE;
      end
      if(state==ISSUE && !pending_irq && ready_i[3]) begin
        state<=RECEIPT;
        if(!failed_sc) begin
          // Retain a check copy only while the private owner is dirty.
          // All fills come from the bank or the external controller.
          if(job.data[0][20]) owner_data[slot]<=merged;
          tag[slot]<=job.data[0][35:24];
          copies[slot]<=job.data[0][20] ? requester : copies[slot]|requester;
          dirty[slot]<=job.data[0][20];
          if(job.data[0][20]) reserved[slot]<=0;
          else if(job.data[0][41]) reserved[slot][agent]<=1;
        end
      end
      if(rx_i[2]) begin
        if(in_i[2].hdr!=redirect(job.hdr,responder,node_i,
             in_i[2].data[0][22] || !dirty[slot] ? ACK : DIRTY,
             in_i[2].data[0][22] || !dirty[slot] ? 3'd1 : 3'd3)) fault_o<=1;
        if(in_i[2].data[0][22]) begin
          if(state!=RECEIPT || responder!=job.hdr.src ||
             in_i[2].data[0]!=(job.data[0] | (failed_sc ? 64'hc00000 : 64'h400000))) fault_o<=1;
          state<=FREE;
        end else begin
          if(state!=PROBING || !waiting[responder] || in_i[2].data[0]!=probe_key ||
             in_i[2].hdr.kind!=(dirty[slot] ? DIRTY : ACK)) fault_o<=1;
          waiting[responder]<=0;
          if(in_i[2].hdr.kind==DIRTY) begin
            if(!victim && latest!=in_i[2].data[2:1]) fault_o<=1;
            if(owner_data[slot]!=in_i[2].data[2:1]) fault_o<=1;
          end
        end
      end
      if(&serial && rx_i[0]) fault_o<=1;
    end
  end
endmodule
