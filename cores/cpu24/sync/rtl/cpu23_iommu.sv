`timescale 1ns/1ps
// Single ordered coherent initiator. A memory handshake completes an
// operation at the point of coherence. The bridge holds grants internally
// until the response arrives. No second descriptor can pass an IOFENCE.
module cpu23_iommu(
  input logic clk,rst_n,quiesce,output logic idle,
  input logic cfg_write,input logic [11:0] offset,input logic [63:0] wdata,
  output logic [63:0] rdata,output logic cfg_ready,irq,
  input logic valid,output logic ready,input cpu23_pkg::dma_t dma,
  output logic done,input logic take,output cpu23_pkg::completion_t response,
  output logic mem_valid,output logic [63:0] address,value,output logic [7:0] mask,
  input logic ack,failed,input logic [63:0] data,
  output logic [31:0] commands,fences,cache_hits,io_hits,walk_reads
);
  import cpu23_pkg::*;
  typedef enum logic [4:0] {IDLE,LOOKUP,DC,DC_CHECK,PDT_START,PDT_WAIT,PC,PC_CHECK,
    CACHE,START,WALK,TRANSFER,REPORT,RECORD,CQ0,CQ1,DECODE,COMPLETE} phase_t;
  phase_t state;
  logic [63:0] ddtp,cqb,fqb,lo,hi,tc,g,ta,s,pc_attr,pc_base,fault_gpa;
  logic [1:0] cq,fq,ipsr,beat;
  logic [2:0] ch,ct,fh,ft;
  logic ill,cmf,fmf,overflow,wire_pending,dtf;
  dma_t req;
  logic [19:0] pscid,cached_pscid;
  logic [63:0] cached_g,cached_s;
  logic cached_dtf,cache_hit;
  wire active=cq[0] && !ill && !cmf && ch!=ct;
  assign idle=state==IDLE && !done && !active;
  assign cfg_ready=rst_n && (state==IDLE || offset inside {12'd36,12'd48,12'd84});
  wire writing=cfg_write && cfg_ready;
  assign ready=rst_n && !quiesce && state==IDLE && !active && !done && !writing;
  assign irq=|ipsr;
  logic illegal,invalidate,fence,completion,wsi;
  logic [63:0] completion_addr;
  logic [31:0] completion_data;
  cpu23_invq invq(.lo,.hi,.illegal,.invalidate,.fence,.write_completion(completion),
    .wsi,.addr(completion_addr),.data(completion_data));
  wire flush=(state==DECODE && invalidate) || (writing && offset==16) || (quiesce && idle);
  cpu23_context_cache contexts(.clk,.rst_n,.flush,.fill(state==CACHE),.req,.g,.s,.dtf,.pscid,
      .hit(cache_hit),.cached_g,.cached_s,.cached_dtf,.cached_pscid);
  translation_t query;
  outcome_t result;
  logic [31:0] unused_retries;
  logic issue,receive_pte,translated,can_start;
  logic [63:0] pte_addr;
  wire pdt=state==PDT_START || state==PDT_WAIT;
  always_comb begin
    query='0;query.va=pdt ? {8'd0,s[43:0],req.pv ? req.pid[7:0] : 8'd0,4'b0} : req.iova;
    query.vsatp=pdt ? 0 : s;
    query.hgatp=g;query.store=req.write && !pdt;
    query.did=req.did;query.pid=req.pid;query.pv=req.pv;
    query.pscid=pscid;
  end
  // No physical beat is issued on an IOTLB hit. On a miss, the ordered
  // port returns data one cycle after the internal walk grant.
  logic walker_reply,walker_error;
  logic [63:0] walker_word;
  always_ff @(posedge clk) begin
    walker_reply<=rst_n && ack && issue;
    if(ack && issue) begin walker_word<=data;walker_error<=failed;end
  end
  cpu23_gstage_mmu iotlb(.clk,.rst_n,.flush,.valid(state==START || state==PDT_START),
    .ready(can_start),.request(query),.done(translated),.take(1'b1),.result,
    .issue,.accepted(ack),.denied(1'b0),.address(pte_addr),.receive_pte,
    .returned(walker_reply),.error(walker_error),.pte(walker_word),
    .reads(walk_reads),.hits(io_hits),.retries(unused_retries));
  always_comb begin
    rdata=0;
    case(offset)
      0:rdata=64'h0000006010020210; // PD8, PAS=32, WSI, Sv39x4, Sv39, v1.0
      8:rdata=2;
      16:rdata=ddtp;
      24:rdata=cqb;
      32:rdata=64'(ch);
      36:rdata=64'(ct);
      40:rdata=fqb;
      48:rdata=64'(fh);
      52:rdata=64'(ft);
      72:begin rdata[1:0]=cq;rdata[16]=cq[0];rdata[11:8]={wire_pending,ill,1'b0,cmf};end
      76:begin rdata[1:0]=fq;rdata[16]=fq[0];rdata[9:8]={overflow,fmf};end
      84:rdata=64'(ipsr);
      default:;
    endcase
  end
  always_comb begin
    mem_valid=1;address=0;value=0;mask=0;
    case(state)
      DC:address={8'd0,ddtp[53:10],req.did[6:0],beat,3'b0};
      PC:address=pc_base+8*64'(beat);
      WALK,PDT_WAIT:begin mem_valid=issue;address=pte_addr;end
      TRANSFER:begin
        address=response.pa;mask=req.write ? (|req.strobe ? req.strobe : 8'hff) : 0;value=req.data;
      end
      RECORD:begin
        address={8'd0,fqb[53:10],4'b0,ft,beat,3'b0};mask='1;
        case(beat)
          0:value={req.did,req.write ? 6'd3 : 6'd2,1'b0,req.pv,req.pv ? req.pid : 20'd0,response.cause};
          1:value=0;
          2:value=req.iova;
          3:value=fault_gpa;
        endcase
      end
      CQ0,CQ1:address={8'd0,cqb[53:10],5'b0,ch,state==CQ1,3'b0};
      COMPLETE:begin
        address={completion_addr[63:3],3'b0};
        mask=completion_addr[2] ? 8'hf0 : 8'h0f;value={2{completion_data}};
      end
      default:mem_valid=0;
    endcase
  end
  task automatic fault(input logic [11:0] code);
    response.cause<=code;state<=REPORT;
  endtask
  task automatic advance();
    ch<=ch+1'b1;commands<=commands+1;state<=IDLE;
    if(fence) begin
      fences<=fences+1;
      if(wsi) begin wire_pending<=1;if(cq[1]) ipsr[0]<=1;end
    end
  endtask
  task automatic finish_dma();
    state<=IDLE;done<=1;
  endtask
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      state<=IDLE;ddtp<=0;cqb<=2;fqb<=2;ch<=0;ct<=0;ft<=0;fh<=0;
      cq<=0;fq<=0;ipsr<=0;overflow<=0;ill<=0;cmf<=0;fmf<=0;wire_pending<=0;
      done<=0;response<='0;req<='0;commands<=0;fences<=0;cache_hits<=0;
      tc<=0;ta<=0;g<=0;s<=0;pscid<=0;dtf<=0;fault_gpa<=0;beat<=0;
      lo<=0;hi<=0;pc_attr<=0;pc_base<=0;
    end else begin
      if(done && take) done<=0;
      if(writing) case(offset)
        16:if(wdata[3:0]<=2) ddtp<=wdata&64'h003ffffffffffc0f;
        24:if(!cq[0]) cqb<=(wdata&64'h003ffffffffffc00)|2;
        36:ct<=wdata[2:0];
        40:if(!fq[0]) fqb<=(wdata&64'h003ffffffffffc00)|2;
        48:fh<=wdata[2:0];
        72:begin
          cq<=wdata[1:0];
          if(!cq[0] && wdata[0]) begin ch<=0;ill<=0;cmf<=0;wire_pending<=0;end
          else begin if(wdata[10]) ill<=0;if(wdata[8]) cmf<=0;if(wdata[11]) wire_pending<=0;end
        end
        76:begin
          fq<=wdata[1:0];
          if(!fq[0] && wdata[0]) begin ft<=0;overflow<=0;fmf<=0;end
          else begin if(wdata[9]) overflow<=0;if(wdata[8]) fmf<=0;end
        end
        84:begin
          if(wdata[0]) ipsr[0]<=cq[1] && (ill || cmf || wire_pending);
          if(wdata[1]) ipsr[1]<=fq[1] && (overflow || fmf);
        end
        default:;
      endcase
      case(state)
        IDLE:begin
          if(active && !(writing && offset==72)) state<=CQ0;
          else if(ready && valid) begin
            req<=dma;response<='0;response.owner<=dma;beat<=0;fault_gpa<=0;dtf<=0;
            state<=LOOKUP;
          end
        end
        LOOKUP:begin
          if(ddtp[3:0]==0) fault(256);
          else if(|req.iova[2:0]) fault(260);
          else if(ddtp[3:0]==1) begin response.pa<=req.iova;state<=TRANSFER;end
          else if(|req.did[23:7]) fault(260);
          else if(cache_hit) begin
            g<=cached_g;s<=cached_s;dtf<=cached_dtf;pscid<=cached_pscid;
            cache_hits<=cache_hits+1;state<=START;
          end else state<=DC;
        end
        DC:if(ack) begin
          if(failed) fault(257);
          else begin
            case(beat)
              0:tc<=data;
              1:g<=data;
              2:ta<=data;
              3:begin s<=data;state<=DC_CHECK;end
            endcase
            beat<=beat+1'b1;
          end
        end
        DC_CHECK:begin
          if(!tc[0]) fault(258);
          else if(|(tc&~64'h231) || (!tc[5] && tc[9]) || |(ta&~64'hfffff000) ||
             !(g[63:60] inside {0,8}) || (g[63:60]==8 && |g[1:0]) ||
             |s[59:44] || (tc[5] ? s[63:60]!=1 : !(s[63:60] inside {0,8}))) fault(259);
          else begin
            dtf<=tc[4];pscid<=ta[31:12];
            if(tc[5] && (req.pv || tc[9])) begin
              if(req.pv && |req.pid[19:8]) fault(260);else state<=PDT_START;
            end else if(!tc[5] && req.pv) fault(260);
            else begin if(tc[5]) s<=0;state<=CACHE;end
          end
        end
        PDT_START:if(can_start) state<=PDT_WAIT;
        START:if(can_start) state<=WALK;
        PDT_WAIT,WALK:if(translated) begin
          if(result.cause!=0) begin
            fault(12'(result.cause));
            fault_gpa<=(result.htval<<2)|64'(result.htinst!=0 || pdt);
          end else if(pdt) begin pc_base<=result.pa;beat<=0;state<=PC;end
          else begin response.pa<=result.pa;state<=TRANSFER;end
        end
        PC:if(ack) begin
          if(failed) fault(265);
          else if(beat==0) begin pc_attr<=data;beat<=1;end
          else begin s<=data;state<=PC_CHECK;end
        end
        PC_CHECK:begin
          if(!pc_attr[0]) fault(266);
          else if(|(pc_attr&~64'hfffff007) || |s[59:44] || !(s[63:60] inside {0,8})) fault(267);
          else begin pscid<=pc_attr[31:12];state<=CACHE;end
        end
        CACHE:state<=START;
        TRANSFER:if(ack) begin
          if(failed) fault(req.write ? 7 : 5);
          else begin response.data<=data;finish_dma();end
        end
        REPORT:begin
          if(!fq[0] || dtf || overflow || fmf) finish_dma();
          else if(ft+3'd1==fh) begin
            overflow<=1;if(fq[1]) ipsr[1]<=1;finish_dma();
          end else begin beat<=0;state<=RECORD;end
        end
        RECORD:if(ack) begin
          if(failed || beat==3) begin
            if(failed) fmf<=1;else ft<=ft+1'b1;
            if(fq[1]) ipsr[1]<=1;finish_dma();
          end else beat<=beat+1'b1;
        end
        CQ0,CQ1,COMPLETE:if(ack) begin
          if(failed) begin cmf<=1;if(cq[1]) ipsr[0]<=1;state<=IDLE;end
          else if(state==CQ0) begin lo<=data;state<=CQ1;end
          else if(state==CQ1) begin hi<=data;state<=DECODE;end
          else advance();
        end
        DECODE:begin
          if(illegal) begin ill<=1;if(cq[1]) ipsr[0]<=1;state<=IDLE;end
          else if(completion) state<=COMPLETE;
          else advance();
        end
        default:state<=IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property (@(posedge clk) disable iff(!rst_n) done && !take |=> done && $stable(response));
  assert property (@(posedge clk) disable iff(!rst_n) mem_valid && !ack |=> mem_valid && $stable({address,value,mask}));
  assert property (@(posedge clk) disable iff(!rst_n) walker_reply |-> receive_pte);
`endif
endmodule
