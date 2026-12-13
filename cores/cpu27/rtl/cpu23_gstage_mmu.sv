`timescale 1ns/1ps
// Sv39 over Sv39x4. Each VS PTE fetch suspends the VS walk while G
// translates its address. The PTE port has one ordered outstanding read.
// Fences invalidate immediately, drain any granted read and retry its owner.
module cpu23_gstage_mmu #(parameter int ENTRIES=8)(
  input logic clk,rst_n,flush,
  input logic valid,output logic ready,input cpu23_pkg::translation_t request,
  output logic done,input logic take,output cpu23_pkg::outcome_t result,
  output logic issue,input logic accepted,denied,output logic [63:0] address,
  output logic receive_pte,input logic returned,error,input logic [63:0] pte,
  output logic [31:0] reads,hits,retries
);
  import cpu23_pkg::*;
  typedef enum logic [3:0] {IDLE,START,VS_ADDRESS,G_START,OFFER,WAIT_DATA,FINISH} phase_t;
  phase_t phase;
  translation_t q;
  logic [1:0] vs_level,g_level;
  logic [43:0] vs_root;
  logic [63:0] gpa,cached;
  logic g_walk,implicit_read,stale,hit;
  wire [1:0] level=g_walk ? g_level : vs_level;
  wire [63:0] source=g_walk ? gpa : q.va;
  wire [7:0] f=pte[7:0];
  wire leaf=f[1] || f[3];
  wire bad=!f[0] || (f[2] && !f[1]) || |pte[63:54] ||
    (!leaf && (level==0 || f[7] || f[6] || f[4])) ||
    (leaf && ((level==2 && |pte[27:10]) || (level==1 && |pte[18:10])));
  wire writing=q.store && !(g_walk && implicit_read);
  wire executing=q.execute && !(g_walk && implicit_read);
  wire readable=f[1] || (f[3] && (q.host_mxr || (!g_walk && q.mxr)));
  wire allowed=f[6] && (writing ? f[2] && f[7] : executing ? f[3] : readable) &&
    (g_walk ? f[4] : q.supervisor ? !f[4] || (q.sum && !executing) : f[4]);
  wire [63:0] translated=level==2 ? {8'b0,pte[53:28],source[29:0]} :
                         level==1 ? {8'b0,pte[53:19],source[20:0]} :
                                    {8'b0,pte[53:10],source[11:0]};
  assign ready=rst_n && phase==IDLE && !flush;
  assign done=phase==FINISH && !flush;
  assign issue=phase==OFFER;
  assign receive_pte=phase==WAIT_DATA;
  cpu23_nested_tlb #(.N(ENTRIES)) tlb(.clk,.rst_n,.flush,.request(q),
    .fill(done && take && result.cause==0 && !result.hit),.pa(result.pa),.hit,.resolved(cached));

  function automatic logic [63:0] slot(logic [43:0] ppn,logic [63:0] a,logic [1:0] l);
    return {8'b0,ppn,l==2 ? a[38:30] : l==1 ? a[29:21] : a[20:12],3'b0};
  endfunction
  task automatic fault(input logic guest_fault,physical);
    result.cause<=physical ? (q.execute ? 1 : q.store ? 7 : 5) :
      guest_fault ? (q.execute ? 20 : q.store ? 23 : 21) : (q.execute ? 12 : q.store ? 15 : 13);
    result.level<=guest_fault ? g_level : vs_level;
    result.htval<=guest_fault ? gpa>>2 : 0;
    result.htinst<=guest_fault && implicit_read ? 64'h3000 : 0;
    phase<=FINISH;
  endtask
  task automatic g_complete(input logic [63:0] pa);
    if(implicit_read) begin address<=pa;g_walk<=0;phase<=OFFER;end
    else begin result.pa<=pa;phase<=FINISH;end
  endtask
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      phase<=IDLE;q<='0;result<='0;vs_root<=0;vs_level<=2;g_level<=2;
      gpa<=0;address<=0;g_walk<=0;implicit_read<=0;stale<=0;reads<=0;hits<=0;retries<=0;
    end else begin
      if(flush && phase!=IDLE) stale<=1;
      case(phase)
        IDLE: if(valid && ready) begin q<=request;phase<=START;end
        START: begin
          stale<=0;result<='0;vs_level<=2;g_level<=2;vs_root<=q.vsatp[43:0];
          if(hit) begin result.hit<=1;result.pa<=cached;phase<=FINISH;hits<=hits+1;end
          else if(q.vsatp[63:60]==0) begin gpa<=q.va;implicit_read<=0;phase<=G_START;end
          else if(q.vsatp[63:60]!=8 || q.va[63:39]!={25{q.va[38]}}) begin
            fault(0,0);result.level<=2;
          end else phase<=VS_ADDRESS;
        end
        VS_ADDRESS: begin
          gpa<=slot(vs_root,q.va,vs_level);implicit_read<=1;g_level<=2;phase<=G_START;
        end
        G_START: begin
          if(q.hgatp[63:60]==0) g_complete(gpa);
          else if(q.hgatp[63:60]!=8 || |gpa[63:41] || |q.hgatp[1:0]) fault(1,0);
          else begin
            g_walk<=1;g_level<=2;address<={8'b0,q.hgatp[43:2],gpa[40:30],3'b0};phase<=OFFER;
          end
        end
        OFFER: if(denied) begin
          if(stale || flush) begin phase<=START;retries<=retries+1;end
          else fault(0,1);
        end else if(accepted) begin phase<=WAIT_DATA;reads<=reads+1;end
        WAIT_DATA: if(returned) begin
          if(stale || flush) begin phase<=START;retries<=retries+1;end
          else if(error) fault(0,1);
          else if(bad || (leaf && !allowed)) fault(g_walk,0);
          else if(g_walk) begin
            if(leaf) g_complete(translated);
            else begin
              address<=slot(pte[53:10],gpa,g_level-1'b1);
              g_level<=g_level-1'b1;phase<=OFFER;
            end
          end else if(leaf) begin
            gpa<=translated;implicit_read<=0;g_level<=2;phase<=G_START;
          end else begin vs_root<=pte[53:10];vs_level<=vs_level-1'b1;phase<=VS_ADDRESS;end
        end
        FINISH: if(flush) begin phase<=START;retries<=retries+1;end
                else if(take) phase<=IDLE;
        default: phase<=IDLE;
      endcase
      if(flush && phase inside {START,VS_ADDRESS,G_START}) phase<=START;
    end
  end
endmodule
