`timescale 1ns/1ps
// 31 level-sensitive sources, four contexts ordered M0, S0, M1, S1.
// The eventual board drives source 10 from the UART. All other pins may be tied low.
module backlog5_boot_plic (
  input logic clk_i, rst_ni,
  input logic [31:1] source_i,
  input logic req_valid_i,
  output logic req_ready_o,
  input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o,
  output logic [1:0] meip_o, seip_o
);
  import cpu05_pkg::*;
  typedef enum logic [2:0] {NONE, PRIORITY, PENDING, ENABLE, THRESHOLD, CLAIM} selector_t;
  selector_t sel;
  logic [2:0] priorities_q [32], threshold_q [4];
  logic [31:0] enable_q [4], pending_q;
  logic [31:1] busy_q;
  logic [1:0] owner_q [32];
  logic [4:0] candidate [4], source_id;
  logic [1:0] ctx;
  logic [31:0] rword, wword;
  logic legal;
  logic take, complete;
  logic [4:0] complete_id;
  assign req_ready_o = !rsp_valid_o || rsp_ready_i;
  assign meip_o={candidate[2]!=0,candidate[0]!=0};
  assign seip_o={candidate[3]!=0,candidate[1]!=0};
  always_comb begin
    for(int c=0;c<4;c++)begin
      candidate[c]=0;
      for(int s=1;s<32;s++)
        if(pending_q[s] && !busy_q[s] && enable_q[c][s] &&
           priorities_q[s]>threshold_q[c] &&
           priorities_q[s]>priorities_q[candidate[c]]) candidate[c]=5'(s);
    end
    sel=NONE;ctx=0;source_id=req_i.addr[6:2];
    if(req_i.addr>=64'h0c00_0000 && req_i.addr<64'h0c00_0080) sel=PRIORITY;
    else if(req_i.addr==64'h0c00_1000)sel=PENDING;
    else if(req_i.addr>=64'h0c00_2000 && req_i.addr<64'h0c00_2200 && req_i.addr[6:0]==0)begin
      sel=ENABLE;ctx=req_i.addr[8:7];
    end else if(req_i.addr>=64'h0c20_0000 && req_i.addr<64'h0c20_4000)begin
      ctx=req_i.addr[13:12];
      if(req_i.addr[11:0]==0)sel=THRESHOLD;
      if(req_i.addr[11:0]==4)sel=CLAIM;
    end
    wword=req_i.addr[2]?req_i.wdata[63:32]:req_i.wdata[31:0];
    legal=sel!=NONE && req_i.size==2 && req_i.addr[1:0]==0 && !req_i.instruction &&
      ((req_i.kind==MEM_READ) || (req_i.kind==MEM_WRITE &&
       req_i.wstrb==(req_i.addr[2]?8'hf0:8'h0f)));
    case(sel)
      PRIORITY:rword=32'(priorities_q[source_id]);
      PENDING:rword=pending_q;
      ENABLE:rword=enable_q[ctx];
      THRESHOLD:rword=32'(threshold_q[ctx]);
      CLAIM:rword=32'(candidate[ctx]);
      default:rword=0;
    endcase
    take=req_valid_i&&req_ready_o&&legal&&sel==CLAIM&&req_i.kind==MEM_READ&&candidate[ctx]!=0;
    complete_id=wword[4:0];
    complete=0;
    if(req_valid_i&&req_ready_o&&legal&&sel==CLAIM&&req_i.kind==MEM_WRITE&&wword>0&&wword<32)
      complete=busy_q[complete_id]&&owner_q[complete_id]==ctx;
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      priorities_q<='{default:0};threshold_q<='{default:0};enable_q<='{default:0};
      pending_q<=0;busy_q<='0;owner_q<='{default:0};rsp_valid_o<=0;rsp_o<='0;
    end else begin
      pending_q[31:1]<=pending_q[31:1]|(source_i&~busy_q);
      if(rsp_valid_o&&rsp_ready_i)rsp_valid_o<=0;
      if(req_valid_i&&req_ready_o)begin
        rsp_valid_o<=1;
        rsp_o<='{id:req_i.id,error:!legal,sc_success:0,
          rdata:(legal&&req_i.kind==MEM_READ)?(req_i.addr[2]?{rword,32'b0}:{32'b0,rword}):64'b0};
        if(legal&&req_i.kind==MEM_WRITE)case(sel)
          PRIORITY:if(source_id!=0)priorities_q[source_id]<=wword[2:0];
          ENABLE:enable_q[ctx]<=wword&32'hffff_fffe;
          THRESHOLD:threshold_q[ctx]<=wword[2:0];
          default:;
        endcase
      end
      if(take)begin
        pending_q[candidate[ctx]]<=0;busy_q[candidate[ctx]]<=1;owner_q[candidate[ctx]]<=ctx;
      end
      if(complete)busy_q[complete_id]<=0;
    end
  end
endmodule
