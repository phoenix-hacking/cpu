`timescale 1ns/1ps
// Shared blocking Sv39 walker, with separate eight-entry instruction/data TLBs.
// A/D bits are software-managed: missing A or required D causes a page fault.
// Fences conservatively invalidate both TLBs. An accepted old walk read is
// drained, then restarted under the new epoch; it cannot install stale state.
module cpu05_mmu(
  input logic clk_i,rst_ni,
  input logic valid_i, output logic ready_o,
  input logic [63:0] va_i,
  input logic store_i,execute_i,
  input logic [1:0] privilege_i,
  input cpu05_pkg::csr_state_t csr_i,
  input logic sfence_i,
  output logic valid_o,input logic ready_i,
  output logic [63:0] pa_o,
  output logic fault_o,
  output logic [63:0] cause_o,
  output logic mem_valid_o,input logic mem_ready_i,
  output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_valid_i,output logic mem_ready_o,
  input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output logic [63:0] hits_o,walks_o,restarts_o,
  output logic[31:0] proof_bad,proof_witness,
  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5
);
  import cpu05_pkg::*;
  typedef enum logic[2:0] {IDLE,SEND,WAIT_RSP,DONE} state_t;
  typedef struct packed {
    logic valid,global_bit;
    logic[26:0] vpn;
    logic[43:0] ppn;
    logic[15:0] asid;
    logic[1:0] level;
    logic[7:0] flags;
  } tlb_t;
  tlb_t itlb[8],dtlb[8];
  logic[2:0] next_i,next_d;
  state_t state;
  logic[38:0] saved_va;
  logic[63:0] walk_address,pa_q,cause_q;
  logic fault_q,saved_store,saved_execute,saved_sum,saved_mxr,global_seen;
  logic[1:0] saved_privilege,level;
  logic[15:0] saved_asid;
  logic[31:0] epoch,walk_epoch;
  logic pmp_allow,hit;
  tlb_t hit_entry;
  logic[63:0] pte;
  logic permission,misaligned,invalid_pte;
  logic[43:0] result_ppn;
  logic[8:0] next_vpn;
  logic[63:0] page_cause,access_cause;
  function automatic logic permitted(input logic[7:0] flags,input logic[1:0] priv,
    input logic is_store,is_execute,sum,mxr);
    logic access_ok,user_ok;
    logic unused_flags;
    unused_flags=^{flags[5],flags[0]};
    access_ok=is_execute?flags[3]:(is_store?flags[2]:(flags[1]||(mxr&&flags[3])));
    user_ok=(priv==PRIV_U)?flags[4]:(!flags[4]||(!is_execute&&sum));
    return access_ok&&user_ok&&flags[6]&&(!is_store||flags[7]);
  endfunction
  function automatic logic vpn_match(input tlb_t e,input logic[26:0] vpn,input logic[15:0] asid);
    logic same_page;
    logic unused_entry;
    unused_entry=^{e.ppn,e.flags};
    case(e.level)
      2:same_page=e.vpn[26:18]==vpn[26:18];
      1:same_page=e.vpn[26:9]==vpn[26:9];
      default:same_page=e.vpn==vpn;
    endcase
    return e.valid && same_page && (e.global_bit||e.asid==asid);
  endfunction
  function automatic logic[63:0] compose(input logic[43:0] ppn,input logic[1:0] lev,input logic[29:0] va);
    logic[43:0] composed;
    composed=ppn;
    if(lev==2)composed[17:0]=va[29:12];
    else if(lev==1)composed[8:0]=va[20:12];
    return {8'b0,composed,va[11:0]};
  endfunction
  cpu05_pmp walk_protection(.cfg_i(csr_i.pmpcfg),.addr_i(csr_i.pmpaddr),
    .privilege_i(PRIV_S),.address_i(walk_address),.bytes_i(5'd8),
    .write_i(1'b0),.execute_i(1'b0),.allow_o(pmp_allow));
  always_comb begin
    ready_o=(state==IDLE); valid_o=(state==DONE); pa_o=pa_q; fault_o=fault_q; cause_o=cause_q;
    mem_valid_o=(state==SEND)&&pmp_allow;
    mem_req_o='0; mem_req_o.addr=walk_address; mem_req_o.size=3; mem_req_o.kind=MEM_READ;
    mem_ready_o=(state==WAIT_RSP);
    hit=0; hit_entry='0;
    for(int n=0;n<8;n++)begin
      if(!sfence_i && vpn_match(execute_i?itlb[n]:dtlb[n],va_i[38:12],csr_i.satp[59:44]))begin
        hit=1; hit_entry=execute_i?itlb[n]:dtlb[n];
      end
    end
    pte=mem_rsp_i.rdata;
    permission=permitted(pte[7:0],saved_privilege,saved_store,saved_execute,saved_sum,saved_mxr);
    misaligned=(level==2 && pte[27:10]!=0)||(level==1 && pte[18:10]!=0);
    invalid_pte=!pte[0]||(pte[2]&&!pte[1])||(pte[63:54]!=0);
    result_ppn=pte[53:10];
    next_vpn=(level==2)?saved_va[29:21]:saved_va[20:12];
    page_cause=saved_execute?64'd12:(saved_store?64'd15:64'd13);
    access_cause=saved_execute?64'd1:(saved_store?64'd7:64'd5);
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      state<=IDLE; next_i<=0; next_d<=0; epoch<=0; walk_epoch<=0;
      saved_va<=0; walk_address<=0; pa_q<=0; cause_q<=0; fault_q<=0;
      saved_store<=0; saved_execute<=0; saved_sum<=0; saved_mxr<=0; global_seen<=0;
      saved_privilege<=PRIV_M; saved_asid<=0; level<=0;
      hits_o<=0; walks_o<=0; restarts_o<=0;
      for(int n=0;n<8;n++)begin itlb[n]<='0; dtlb[n]<='0; end
    end else begin
      if(sfence_i)begin
        epoch<=epoch+1;
        for(int n=0;n<8;n++)begin itlb[n].valid<=0; dtlb[n].valid<=0; end
      end
      case(state)
        IDLE:if(valid_i)begin
          saved_va<=va_i[38:0]; saved_store<=store_i; saved_execute<=execute_i;
          saved_privilege<=privilege_i; saved_sum<=csr_i.mstatus[18]; saved_mxr<=csr_i.mstatus[19];
          saved_asid<=csr_i.satp[59:44]; fault_q<=0; cause_q<=0;
          if(privilege_i==PRIV_M || csr_i.satp[63:60]==0)begin pa_q<=va_i; state<=DONE; end
          else if(va_i[63:39]!={25{va_i[38]}} || csr_i.satp[63:60]!=8)begin
            fault_q<=1; cause_q<=execute_i?64'd12:(store_i?64'd15:64'd13); state<=DONE;
          end else if(hit)begin
            hits_o<=hits_o+1; pa_q<=compose(hit_entry.ppn,hit_entry.level,va_i[29:0]); state<=DONE;
            if(!permitted(hit_entry.flags,privilege_i,store_i,execute_i,csr_i.mstatus[18],csr_i.mstatus[19]))begin
              fault_q<=1; cause_q<=execute_i?64'd12:(store_i?64'd15:64'd13);
            end
          end else begin
            walks_o<=walks_o+1; level<=2; global_seen<=0;
            walk_address<={8'b0,csr_i.satp[43:0],12'b0}+{52'b0,va_i[38:30],3'b0};
            walk_epoch<=epoch+{31'b0,sfence_i}; state<=SEND;
          end
        end
        SEND:begin
          if(!pmp_allow)begin fault_q<=1; cause_q<=access_cause; state<=DONE; end
          else if(mem_ready_i)state<=WAIT_RSP;
        end
        WAIT_RSP:if(mem_valid_i)begin
          if(sfence_i || walk_epoch!=epoch)begin
            restarts_o<=restarts_o+1; level<=2; global_seen<=0;
            saved_asid<=csr_i.satp[59:44]; saved_sum<=csr_i.mstatus[18]; saved_mxr<=csr_i.mstatus[19];
            walk_address<={8'b0,csr_i.satp[43:0],12'b0}+{52'b0,saved_va[38:30],3'b0};
            walk_epoch<=epoch+{31'b0,sfence_i}; state<=SEND;
          end else if(mem_rsp_i.error)begin fault_q<=1; cause_q<=access_cause; state<=DONE; end
          else if(invalid_pte)begin fault_q<=1; cause_q<=page_cause; state<=DONE; end
          else if(pte[1]||pte[3])begin
            pa_q<=compose(result_ppn,level,saved_va[29:0]); state<=DONE;
            if(!permission||misaligned)begin fault_q<=1; cause_q<=page_cause; end
            else begin
              if(saved_execute)begin
                itlb[next_i]<='{valid:1'b1,global_bit:global_seen|pte[5],vpn:saved_va[38:12],ppn:result_ppn,
                  asid:saved_asid,level:level,flags:pte[7:0]}; next_i<=next_i+1;
              end else begin
                dtlb[next_d]<='{valid:1'b1,global_bit:global_seen|pte[5],vpn:saved_va[38:12],ppn:result_ppn,
                  asid:saved_asid,level:level,flags:pte[7:0]}; next_d<=next_d+1;
              end
            end
          end else if(level==0 || pte[7:6]!=0 || pte[4])begin fault_q<=1; cause_q<=page_cause; state<=DONE; end
          else begin
            level<=level-1; global_seen<=global_seen|pte[5];
            walk_address<={8'b0,pte[53:10],12'b0}+{52'b0,next_vpn,3'b0}; state<=SEND;
          end
        end
        DONE:if(ready_i)state<=IDLE;
        default:state<=IDLE;
      endcase
    end
  end
  logic unused_context;
  assign unused_context=^{csr_i,mem_rsp_i,hit_entry,pte[9:8]};
  logic seen=0;
  logic active;
  logic [7:0] age;
  logic [2:0] req_wait,rsp_wait;
  always_ff @(posedge clk_i)begin
    seen<=1;
    if(!rst_ni)begin proof_bad<=0;proof_witness<=0;active<=0;age<=0;req_wait<=0;rsp_wait<=0;end
    else begin
      proof_bad<=0;
      if(valid_i&&ready_o)begin active<=1;age<=0;end
      else if(valid_o)begin active<=0;age<=0;end
      else if(active&&age<255)age<=age+1;
      if(active!=(state==SEND||state==WAIT_RSP||state==DONE))begin
        if(!(state==DONE&&!active))proof_bad[0]<=1;
      end
      if(mem_valid_o&&!pmp_allow)proof_bad[0]<=1;
      if(seen&&$past(rst_ni))begin
        if($past(sfence_i))for(int k=0;k<8;k++)if(itlb[k].valid||dtlb[k].valid)proof_bad[1]<=1;
        if($past(state==WAIT_RSP&&mem_valid_i&&(sfence_i||walk_epoch!=epoch)))begin
          if(state!=SEND||level!=2||restarts_o!=$past(restarts_o)+1)proof_bad[1]<=1;
        end
        for(int k=0;k<8;k++)begin
          if(itlb[k]!=$past(itlb[k])&&!$past(sfence_i))begin
            if(!$past(state==WAIT_RSP&&mem_valid_i&&!mem_rsp_i.error&&walk_epoch==epoch&&!invalid_pte&&(pte[1]||pte[3])&&permission&&!misaligned&&saved_execute&&next_i==k))proof_bad[2]<=1;
          end
          if(dtlb[k]!=$past(dtlb[k])&&!$past(sfence_i))begin
            if(!$past(state==WAIT_RSP&&mem_valid_i&&!mem_rsp_i.error&&walk_epoch==epoch&&!invalid_pte&&(pte[1]||pte[3])&&permission&&!misaligned&&!saved_execute&&next_d==k))proof_bad[2]<=1;
          end
        end
        if($past(state==WAIT_RSP&&mem_valid_i&&!sfence_i&&walk_epoch==epoch&&(mem_rsp_i.error||invalid_pte||((pte[1]||pte[3])&&(!permission||misaligned)))))begin
          if(!valid_o||!fault_o)proof_bad[3]<=1;
        end
        if($past(state==IDLE&&valid_i&&privilege_i!=PRIV_M&&csr_i.satp[63:60]==8&&hit&&!permitted(hit_entry.flags,privilege_i,store_i,execute_i,csr_i.mstatus[18],csr_i.mstatus[19])))begin
          if(!valid_o||!fault_o)proof_bad[3]<=1;
        end
        if($past(valid_o&&!ready_i)&&(!valid_o||pa_o!=$past(pa_o)||fault_o!=$past(fault_o)||cause_o!=$past(cause_o)))proof_bad[4]<=1;
      end
      req_wait<=mem_valid_o&&!mem_ready_i?req_wait+1:0;
      rsp_wait<=mem_ready_o&&!mem_valid_i?rsp_wait+1:0;
`ifdef BOUNDED_FAIRNESS
      if(state!=IDLE)assume(!sfence_i);
      if(req_wait>2||rsp_wait>2)proof_bad[5]<=1;
      if(req_wait==2)assume(mem_ready_i);
      if(rsp_wait==2)assume(mem_valid_i);
      if(active&&age>25)proof_bad[5]<=1;
`endif
      proof_witness[0]<=proof_witness[0]||valid_i&&ready_o;
      proof_witness[1]<=proof_witness[1]||state==WAIT_RSP&&mem_valid_i&&walk_epoch!=epoch;
      proof_witness[2]<=proof_witness[2]||state==WAIT_RSP&&mem_valid_i&&sfence_i;
      proof_witness[3]<=proof_witness[3]||state==WAIT_RSP&&mem_valid_i&&permission&&!misaligned&&!invalid_pte&&!mem_rsp_i.error&&(pte[1]||pte[3]);
      proof_witness[4]<=proof_witness[4]||state==IDLE&&valid_i&&hit;
      proof_witness[5]<=proof_witness[5]||state==WAIT_RSP&&mem_valid_i&&!permission;
      proof_witness[6]<=proof_witness[6]||state==SEND&&!pmp_allow;
      proof_witness[7]<=proof_witness[7]||valid_o&&!ready_i;
      proof_witness[8]<=proof_witness[8]||state==WAIT_RSP&&level==0;
    end
  end

assign proof_target0=proof_bad[0];
assign proof_target1=proof_bad[1];
assign proof_target2=proof_bad[2];
assign proof_target3=proof_bad[3];
assign proof_target4=proof_bad[4];
assign proof_target5=proof_bad[5];

logic formal_reset_seen=0;
  always_ff @(posedge clk_i) begin
    formal_reset_seen<=1;
    if(!formal_reset_seen) assume(!rst_ni);
  end
  always_comb if(formal_reset_seen) assert(proof_bad[4:0]==0);
always_comb cover(formal_reset_seen&&proof_witness[0]);
always_comb cover(formal_reset_seen&&proof_witness[1]);
always_comb cover(formal_reset_seen&&proof_witness[2]);
always_comb cover(formal_reset_seen&&proof_witness[3]);
always_comb cover(formal_reset_seen&&proof_witness[4]);
always_comb cover(formal_reset_seen&&proof_witness[5]);
always_comb cover(formal_reset_seen&&proof_witness[6]);
always_comb cover(formal_reset_seen&&proof_witness[7]);
always_comb cover(formal_reset_seen&&proof_witness[8]);

endmodule
