`timescale 1ns/1ps
// Single-copy shared data or unified system RAM. A request linearizes on acceptance.
// Each accepted operation snapshots its own result even if later writes
// pass that response. Atomic read/modify/write occupies one bank turn.
module cpu17_home #(
  parameter bit SYSTEM_RAM=0,
  localparam int OFFSET=SYSTEM_RAM ? 24 : 10
)(
  input logic clk_i,rst_ni,input logic [1:0] clear_i,
  input logic valid_i,output logic ready_o,input cpu17_pkg::request_t req_i,
  input logic [11:0] delay_i,
  output logic valid_o,input logic ready_i,output cpu17_pkg::response_t rsp_o,
  input logic peer_valid_i,output logic peer_ready_o,
  input logic [OFFSET-4:0] peer_word_i,input logic [63:0] peer_data_i,input logic [7:0] peer_mask_i,
  output logic probe_o,output logic [63:0] probe_addr_o,
  output logic [3:0] occupancy_o
);
  import cpu05_pkg::*;
  import cpu17_pkg::*;
  localparam int N=8;
  localparam logic [63:0] BASE=SYSTEM_RAM ? 64'h8000_0000 : SHARED_BASE;
  logic [63:0] ram[1<<(OFFSET-3)];
  logic [1:0] reserved;
  logic [OFFSET-1:0] location[2];
  logic [2:0] width_q[2];
  logic [N-1:0] busy;
  logic [11:0] delay_q[N];
  response_t reply[N];
  logic [2:0] turn_q;
  logic [1:0] grant;
  int free_slot,pick;
  wire h=req_i.owner.hart;
  mem_req_t op;
  assign op=req_i.payload;
  wire [OFFSET-4:0] index=grant[1] ? peer_word_i : op.addr[OFFSET-1:3];
  wire [63:0] old_data=ram[index];
  wire sc_ok=reserved[h] && location[h]==op.addr[OFFSET-1:0] && width_q[h]==op.size;
  wire [7:0] mask=grant[1] ? peer_mask_i : op.wstrb;
  wire [63:0] new_data=grant[1] ? peer_data_i :
    op.kind==MEM_AMO ? atomic(old_data,op.wdata,op.size==2,op.addr[2],op.amo) : op.wdata;

  function automatic logic [63:0] atomic(logic [63:0] a,b,logic narrow,high,logic [4:0] fn);
    logic [63:0] x,y,z;
    x=narrow ? sext32(high ? a[63:32] : a[31:0]) : a;
    y=narrow ? sext32(high ? b[63:32] : b[31:0]) : b;
    case(fn)
      0:z=x+y;
      1:z=y;
      4:z=x^y;
      8:z=x|y;
      12:z=x&y;
      16:z=$signed(x)<$signed(y) ? x : y;
      20:z=$signed(x)>$signed(y) ? x : y;
      24:z=x<y ? x : y;
      28:z=x>y ? x : y;
      default:z=x;
    endcase
    return narrow && high ? z<<32 : z;
  endfunction

  always_comb begin
    free_slot=-1;
    pick=-1;
    occupancy_o=0;
    for(int j=0;j<N;j++) begin
      int p;
      p=(int'(turn_q)+j)%N;
      occupancy_o+=4'(busy[j]);
      if(!busy[j] && free_slot<0) free_slot=j;
      if(busy[p] && delay_q[p]==0 && pick<0) pick=p;
    end
  end
  // External coherent writes never need core response space.
  cpu17_rr writer(.clk_i,.rst_ni,.available_i(1'b1),
    .eligible_i({peer_valid_i,valid_i && free_slot>=0}),.grant_o(grant));
  assign ready_o=grant[0];
  assign peer_ready_o=grant[1];
  assign probe_o=(|mask) && (grant[1] || (grant[0] &&
    (op.kind inside {MEM_WRITE,MEM_AMO} || (op.kind==MEM_SC && sc_ok))));
  assign probe_addr_o=BASE+(64'(index)<<3);

  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      busy<=0;
      reserved<=0;
      valid_o<=0;
      rsp_o<='0;
      turn_q<=0;
      for(int j=0;j<N;j++) begin reply[j]<='0;delay_q[j]<=0;end
      for(int j=0;j<2;j++) begin location[j]<=0;width_q[j]<=0;end
    end else begin
      for(int j=0;j<N;j++) if(busy[j] && delay_q[j]!=0) delay_q[j]<=delay_q[j]-1;
      if(!valid_o || ready_i) begin
        valid_o<=pick>=0;
        if(pick>=0) begin
          rsp_o<=reply[pick];
          busy[pick]<=0;
          turn_q<=3'(pick+1);
        end
      end
      if(grant[0]) begin
        busy[free_slot]<=1;
        delay_q[free_slot]<=delay_i;
        reply[free_slot]<='{req_i.owner,'{old_data,1'b0,op.kind==MEM_SC && sc_ok,op.id}};
        if(op.kind==MEM_LR) begin
          reserved[h]<=1;
          location[h]<=op.addr[OFFSET-1:0];
          width_q[h]<=op.size;
        end
        if(op.kind==MEM_SC) reserved[h]<=0;
      end
      if(probe_o) ram[index]<=byte_merge(old_data,new_data,mask);
      for(int j=0;j<2;j++) if(clear_i[j] || (probe_o && location[j][OFFSET-1:4]==index[OFFSET-4:1]))
        reserved[j]<=0;
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    valid_o && !ready_i |=> valid_o && $stable(rsp_o));
  always @(posedge clk_i) if(rst_ni && grant[0]) begin
    assert(op.addr[63:OFFSET]==BASE[63:OFFSET] && (SYSTEM_RAM || !op.instruction) && op.id==req_i.owner.local_id)
      else $fatal(1,"CPU17_HOME_ADDRESS");
    if(op.kind inside {MEM_AMO,MEM_LR,MEM_SC})
      assert((op.size==2 && op.addr[1:0]==0) || (op.size==3 && op.addr[2:0]==0))
        else $fatal(1,"CPU17_HOME_ALIGNMENT");
  end
`endif
endmodule
