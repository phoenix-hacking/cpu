`timescale 1ns/1ps
// Optional observation outputs are intentionally unconnected.
/* verilator lint_off PINCONNECTEMPTY */
// Privilege, translation and the exactly-owned physical service boundary.
module cpu17_service #(parameter int VLEN=256, LANES=2, WIDTH=2,parameter logic[63:0] HART_ID=0)(
  input logic [5:0] tile_id_i,
  output cpu21_smp_vm_pkg::port_in_t vm_o,input cpu21_smp_vm_pkg::port_out_t vm_i,
  input logic clk_i,rst_ni,input logic[11:0] irq_i,input logic[63:0] time_i,
  output cpu17_pkg::beat_t beat_o,input cpu17_pkg::beat_result_t beat_i,
  input logic beat_grant_i,output logic vector_busy_o,output logic [15:0] vstart_o,vl_o,
  input logic [31:0] boot_epoch_i,output logic fetch_offer_o,input logic fetch_grant_i,
  input logic fetch_valid_i,output logic fetch_ready_o,input cpu11_pkg::fetch_req_t fetch_req_i,
  output logic fetch_rsp_valid_o,input logic fetch_rsp_ready_i,output cpu11_pkg::fetch_rsp_t fetch_rsp_o,
  input logic translate_valid_i,output logic translate_ready_o,input cpu11_pkg::translate_req_t translate_req_i,
  output logic translate_rsp_valid_o,input logic translate_rsp_ready_i,output cpu11_pkg::translate_rsp_t translate_rsp_o,
  input logic data_valid_i,output logic data_ready_o,input cpu11_pkg::data_req_t data_req_i,
  output logic data_rsp_valid_o,input logic data_rsp_ready_i,output cpu11_pkg::data_rsp_t data_rsp_o,
  input cpu08_pkg::issue_t serial_issue_i,output logic serial_ready_o,
  output cpu08_pkg::result_t serial_result_o,input logic serial_result_ready_i,
  input cpu05_pkg::retire_t retire_i[WIDTH],input logic[63:0] retire_token_i[WIDTH],
  output cpu05_pkg::retire_t retire_o[WIDTH],output logic[63:0] retire_token_o[WIDTH],
  output cpu05_pkg::csr_state_t csr_state_o,
  output cpu15_policy_pkg::policy_debug_t policy_debug_o,
  output logic irq_pending_o,wake_o,sleep_o,output logic[63:0] irq_cause_o,
  output logic redirect_valid_o,output logic[63:0] redirect_pc_o,
  output logic invalidate_o,cache_invalidate_o,reservation_clear_o,
  output logic req_valid_o,input logic req_ready_i,output cpu05_pkg::mem_req_t req_o,
  input logic rsp_valid_i,output logic rsp_ready_o,input cpu05_pkg::mem_rsp_t rsp_i,
  output logic[63:0] service_requests_o,translations_o,prefetch_drops_o
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  typedef enum logic[2:0] {BUS_IDLE,BUS_XREQ,BUS_XWAIT,BUS_SEND,BUS_WAIT,BUS_VECTOR} bus_state_t;
  typedef enum logic[2:0] {M_FETCH,M_TRANSLATE,M_DATA,M_SERIAL,M_VECTOR} master_t;
  bus_state_t bus_state_q;master_t master_q;
  fetch_req_t fetch_q;fetch_rsp_t fetch_response_q;logic fetch_response_valid_q;
  translate_req_t translate_q;translate_rsp_t translate_response_q;logic translate_response_valid_q;
  data_req_t data_q;data_rsp_t data_response_q;logic data_response_valid_q;
  logic[63:0] va_q,bypass_pa_q,last_fetch_va_q,last_fetch_pa_q;
  logic last_fetch_valid_q,bypass_translation_q,store_q;logic[2:0] size_q;int turn_q,chosen;
  logic[63:0] context_q,fetch_context_q;
  issue_t serial_owner_q;result_t serial_result_q;
  logic serial_active_q,serial_csr_q,serial_csr_read_q,serial_csr_write_q,serial_mret_q,serial_sret_q,serial_sleep_q;
  logic[63:0] serial_csr_data_q,serial_pa_q;logic[2:0] serial_size_q,serial_f3_q;logic serial_fp_q;
  mem_req_t data_request_q,request_q;
  logic[15:0] next_id_q,active_id_q;logic outstanding_q;
  logic mmu_valid,mmu_ready,mmu_result,mmu_result_ready,mmu_fault,mmu_flush;
  logic[63:0] mmu_pa,translated_pa,mmu_cause,tlb_hits,walks,restarts;
  logic mmu_memory_valid,mmu_memory_ready,mmu_response_ready;
  mem_req_t mmu_request;logic[1:0] effective_privilege;
  logic access_execute,pmp_allow,word_allow;logic[4:0] access_bytes;
  logic csr_read,csr_write,csr_commit,csr_illegal,csr_fp_dirty;
  logic[11:0] csr_address;logic[63:0] csr_input,csr_value,csr_source,csr_write_value;
  logic[2:0] retire_count;logic[4:0] committed_flags;
  logic serial_retirement,mret,sret;logic[63:0] trap_target,return_target;logic[31:0] serial_instruction;
  // The scalar transport enforces generation and tag ownership across warm
  // resets. This local link has one owner, and resets with the entire core.
  cpu16_pkg::command_t vcmd;
  cpu16_pkg::request_t vreq;
  cpu16_pkg::response_t vrsp_q;
  cpu16_pkg::completion_t vdone;
  logic vector_issue, vcmd_ready, vdone_valid, vreq_valid, vrsp_valid_q;
  logic vector_dirty,vrsp_ready;
  assign vector_busy_o=serial_active_q && cpu16_pkg::vector_instruction(serial_owner_q.uop.insn);
  assign vector_issue = cpu16_pkg::vector_instruction(serial_issue_i.uop.insn);
  assign vcmd = '{epoch:boot_epoch_i, tag:serial_issue_i.token, pc:serial_issue_i.uop.pc,
                  insn:serial_issue_i.uop.insn, rs1:serial_issue_i.operand[0],
                  rs2:serial_issue_i.operand[1], frm:csr_state_o.fcsr[7:5]};
  // Conservative VS dirtiness includes partial progress on a memory trap.
  assign vector_dirty = vdone_valid && (!vdone.trap || vdone.cause != 2) &&
                        (serial_owner_q.uop.insn[6:0]!=7'h73 ||
                         serial_owner_q.uop.insn[13:12]==1 || serial_owner_q.uop.insn[19:15]!=0);
  cpu17_vector #(.VLEN(VLEN),.LANES(LANES)) vector_unit (
    .clk_i,.rst_ni,.cmd_valid_i(serial_issue_i.valid && serial_ready_o && vector_issue),
    .cmd_ready_o(vcmd_ready),.cmd_i(vcmd),
    .done_valid_o(vdone_valid),.done_ready_i(bus_state_q==BUS_VECTOR),.done_o(vdone),
    .req_valid_o(vreq_valid),.req_ready_i(bus_state_q==BUS_VECTOR),.req_o(vreq),
    .rsp_valid_i(vrsp_valid_q),.rsp_ready_o(vrsp_ready),.rsp_i(vrsp_q),
    .stale_o(),.vtype_o(),.vl_o,.vstart_o,.beat_o,.beat_i,.beat_grant_i
  );

  retire_t accepted[WIDTH];uop_t retired_decode[WIDTH];
  for(genvar l=0;l<WIDTH;l++)begin: retirement_decode
    logic unused_decoded;
    cpu08_decode decoder(.raw_i(retire_i[l].insn),.pc_i(retire_i[l].pc),.csr_i(csr_state_o),.uop_o(retired_decode[l]));
    assign unused_decoded=^retired_decode[l];
  end
  function automatic logic[7:0] memory_mask(input logic[2:0] size,offset);
    case(size)
      0:return 8'h01<<offset;1:return 8'h03<<offset;2:return 8'h0f<<offset;default:return 8'hff;
    endcase
  endfunction
  function automatic logic[63:0] load_value(input logic[63:0] word,input logic[2:0] offset,kind);
    logic[63:0] value;
    value=word>>(int'(offset)*8);
    case(kind)
      0:return {{56{value[7]}},value[7:0]};1:return {{48{value[15]}},value[15:0]};
      2:return sext32(value[31:0]);3:return value;4:return {56'b0,value[7:0]};
      5:return {48'b0,value[15:0]};6:return {32'b0,value[31:0]};default:return 0;
    endcase
  endfunction
  function automatic logic[63:0] amo_value(input logic[63:0] old_word,operand,input logic[2:0] size,offset,input logic[4:0] op);
    logic[63:0] a,b,v;
    logic[31:0] aw,bw,vw;
    a=old_word>>(int'(offset)*8);b=operand>>(int'(offset)*8);aw=a[31:0];bw=b[31:0];v=0;vw=0;
    if(size==2)begin
      case(op)
        0:vw=aw+bw;1:vw=bw;4:vw=aw^bw;8:vw=aw|bw;12:vw=aw&bw;
        16:vw=$signed(aw)<$signed(bw)?aw:bw;20:vw=$signed(aw)>$signed(bw)?aw:bw;
        24:vw=aw<bw?aw:bw;28:vw=aw>bw?aw:bw;default:;
      endcase
      v={32'b0,vw};
    end else case(op)
      0:v=a+b;1:v=b;4:v=a^b;8:v=a|b;12:v=a&b;
      16:v=$signed(a)<$signed(b)?a:b;20:v=$signed(a)>$signed(b)?a:b;
      24:v=a<b?a:b;28:v=a>b?a:b;default:;
    endcase
    return v<<(int'(offset)*8);
  endfunction
  always_comb begin
    for(int l=0;l<WIDTH;l++)accepted[l]=retire_i[l];
    if(retire_i[0].valid&&retire_i[0].trap)accepted[0].next_pc=trap_target;
    serial_retirement=retire_i[0].valid&&!retire_i[0].trap&&serial_active_q&&retire_token_i[0]==serial_owner_q.token;
    mret=serial_retirement&&serial_mret_q;sret=serial_retirement&&serial_sret_q;
    retire_count=0;committed_flags=0;csr_fp_dirty=0;
    for(int l=0;l<WIDTH;l++)if(retire_i[l].valid&&!retire_i[l].trap)begin
      retire_count++;committed_flags|=retire_i[l].fflags;csr_fp_dirty|=retired_decode[l].fp_dirty;
    end
    csr_commit=serial_retirement&&serial_csr_q;
    serial_instruction=serial_active_q?serial_owner_q.uop.insn:serial_issue_i.uop.insn;
    csr_address=serial_instruction[31:20];csr_read=0;csr_write=0;
    if(serial_active_q&&serial_csr_q)begin csr_read=serial_csr_read_q;csr_write=serial_csr_write_q;end
    else if(serial_issue_i.valid&&serial_issue_i.uop.insn[6:0]==7'h73&&serial_issue_i.uop.insn[14:12]!=0&&serial_issue_i.uop.insn[14:12]!=4)begin
      csr_read=(serial_instruction[13:12]!=1)||(serial_instruction[11:7]!=0);
      csr_write=(serial_instruction[13:12]==1)||(serial_instruction[19:15]!=0);
    end
    csr_source=serial_instruction[14]?{59'b0,serial_instruction[19:15]}:serial_issue_i.operand[0];
    case(serial_instruction[13:12])
      1:csr_write_value=csr_source;2:csr_write_value=csr_value|csr_source;3:csr_write_value=csr_value&~csr_source;default:csr_write_value=0;
    endcase
    csr_input=serial_active_q?serial_csr_data_q:csr_write_value;
    mmu_flush=(retire_i[0].valid&&retire_i[0].trap)||(serial_retirement&&serial_owner_q.uop.serializing);
    invalidate_o=mmu_flush;
    reservation_clear_o=!rst_ni||mmu_flush;
    redirect_valid_o=(retire_i[0].valid&&retire_i[0].trap)||(serial_retirement&&serial_result_q.serial_flush);
    redirect_pc_o=retire_i[0].trap?trap_target:retire_i[0].next_pc;
    serial_result_o=serial_result_q;
  end
  cpu15_policy_csr #(.HART_ID(HART_ID)) csr(.tile_id_i,.clk_i,.rst_ni,.irq_i,.time_i,.addr_i(csr_address),
    .read_i(csr_read),.write_i(csr_write),.commit_i(csr_commit),.wdata_i(csr_input),.rdata_o(csr_value),.illegal_o(csr_illegal),
    .retire_count_i(retire_count),.fp_dirty_i(csr_fp_dirty),.vector_dirty_i(vector_dirty),.fp_flags_i(committed_flags),
    .trap_i(retire_i[0].valid&&retire_i[0].trap),.trap_interrupt_i(retire_i[0].interrupt_taken),
    .trap_pc_i(retire_i[0].pc),.trap_cause_i({1'b0,retire_i[0].cause[62:0]}),.trap_value_i(retire_i[0].tval),
    .mret_i(mret),.sret_i(sret),.trap_target_o(trap_target),.return_target_o(return_target),
    .interrupt_pending_o(irq_pending_o),.wake_o,.interrupt_cause_o(irq_cause_o),.state_o(csr_state_o),.policy_debug_o);
  // Only present a contender if this service could actually accept it.
  assign fetch_offer_o=chosen==0;
  assign fetch_ready_o=fetch_offer_o && fetch_grant_i;
  always_comb begin
    serial_ready_o=bus_state_q==BUS_IDLE&&!serial_active_q&&vcmd_ready;
    translate_ready_o=0;data_ready_o=0;chosen=-1;
    if(bus_state_q==BUS_IDLE&&!(serial_issue_i.valid&&serial_ready_o))begin
      for(int n=0;n<3;n++)begin
        case((turn_q+n)%3)
          0:if(chosen<0&&fetch_valid_i&&!fetch_response_valid_q)chosen=0;
          1:if(chosen<0&&translate_valid_i&&!translate_response_valid_q)chosen=1;
          2:if(chosen<0&&data_valid_i&&!data_response_valid_q)chosen=2;
          default:;
        endcase
      end
      translate_ready_o=chosen==1;data_ready_o=chosen==2;
    end
    fetch_rsp_valid_o=fetch_response_valid_q;fetch_rsp_o=fetch_response_q;
    translate_rsp_valid_o=translate_response_valid_q;translate_rsp_o=translate_response_q;
    data_rsp_valid_o=data_response_valid_q;data_rsp_o=data_response_q;
    mmu_valid=bus_state_q==BUS_XREQ;mmu_result_ready=bus_state_q==BUS_XWAIT&&!bypass_translation_q;
    access_execute=master_q==M_FETCH;effective_privilege=csr_state_o.privilege;
    if(!access_execute&&csr_state_o.privilege==PRIV_M&&csr_state_o.mstatus[17])effective_privilege=csr_state_o.mstatus[12:11];
    access_bytes=access_execute?5'd2:(5'd1<<size_q);
    translated_pa=bypass_translation_q?bypass_pa_q:mmu_pa;
    req_valid_o=mmu_memory_valid||bus_state_q==BUS_SEND;req_o=mmu_memory_valid?mmu_request:request_q;req_o.id=next_id_q;
    mmu_memory_ready=req_ready_i&&mmu_memory_valid;rsp_ready_o=(mmu_response_ready&&!mmu_flush)||bus_state_q==BUS_WAIT;
    translations_o=tlb_hits+walks;
  end
  // Shared translation owns only lookup and PTE traversal. The
  // existing physical request owner, final PMP check and fault path stay
  // local to this thread. No PTE access may leave the RAM aperture.
  logic pt_allowed,guest_active,g_ready,g_done,g_issue,g_receive;
  cpu23_pkg::translation_t g_req;
  cpu23_pkg::outcome_t g_result;
  logic [63:0] g_addr;
  // An in-flight owner retains its route across a trap or return.
  wire guest_path=bus_state_q==BUS_XREQ ? csr_state_o.virt : guest_active;
  wire [63:0] walk_address=guest_path ? g_addr : vm_i.address;
  always_ff @(posedge clk_i) begin
    if(!rst_ni) guest_active<=0;
    else if(mmu_valid && mmu_ready) guest_active<=csr_state_o.virt;
    else if(mmu_result && mmu_result_ready) guest_active<=0;
  end
  always_comb begin
    g_req='0;g_req.va=va_q;g_req.vsatp=csr_state_o.vsatp;g_req.hgatp=csr_state_o.hgatp;
    g_req.supervisor=effective_privilege==PRIV_S;
    g_req.store=store_q;g_req.execute=access_execute;
    g_req.sum=csr_state_o.vsstatus[18];g_req.mxr=csr_state_o.vsstatus[19];
    g_req.host_mxr=csr_state_o.host_mxr;
  end
  cpu23_gstage_mmu nested(
    .clk(clk_i),.rst_n(rst_ni),.flush(mmu_flush),.valid(mmu_valid && guest_path),
    .ready(g_ready),.request(g_req),.take(mmu_result_ready),.done(g_done),.result(g_result),
    .issue(g_issue),.accepted(mmu_memory_ready),.denied(vm_o.denied),.address(g_addr),
    .receive_pte(g_receive),.returned(rsp_valid_i && !mmu_flush),.error(rsp_i.error),
    .pte(rsp_i.rdata),.reads(),.hits(),.retries());

  cpu05_pmp walk_protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),
    .privilege_i(PRIV_S),.address_i(walk_address),.bytes_i(5'd8),
    .write_i(1'b0),.execute_i(1'b0),.allow_o(pt_allowed));
  assign vm_o.q='{va_q,csr_state_o.satp,17'd0,next_id_q,effective_privilege,
                  store_q,access_execute,csr_state_o.mstatus[18],csr_state_o.mstatus[19],1'b0};
  assign vm_o.valid=mmu_valid && !guest_path;
  assign vm_o.take=mmu_result_ready;
  assign vm_o.fence=mmu_flush;
  assign vm_o.accepted=mmu_memory_ready;
  assign vm_o.returned=rsp_valid_i && !mmu_flush;
  assign vm_o.error=rsp_i.error;
  assign vm_o.denied=!pt_allowed || walk_address[63:24]!=40'h80;
  assign vm_o.pte=rsp_i.rdata;
  assign mmu_ready=guest_path ? g_ready : vm_i.ready;
  assign mmu_result=guest_path ? g_done : vm_i.valid;
  assign mmu_pa=guest_path ? g_result.pa : vm_i.result.pa;
  assign mmu_fault=guest_path ? g_result.cause!=0 : vm_i.result.fault;
  assign mmu_cause=guest_path ? 64'(g_result.cause) : 64'(vm_i.result.cause);
  assign mmu_memory_valid=(guest_path ? g_issue : vm_i.issue) && !vm_o.denied;
  assign mmu_response_ready=guest_path ? g_receive : vm_i.receive;
  assign tlb_hits=64'(vm_i.counts.hits);
  assign walks=64'(vm_i.counts.starts)+64'(vm_i.counts.merged);
  assign restarts=64'(vm_i.counts.restarts);
  always_comb begin
    mmu_request='0;mmu_request.kind=MEM_READ;
    mmu_request.addr=walk_address;mmu_request.size=3;
    mmu_request.amo=31; // PTE marker on a non-atomic read for the routed home.
  end
  cpu05_pmp protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),.privilege_i(effective_privilege),
    .address_i(translated_pa),.bytes_i(access_bytes),.write_i(store_q),.execute_i(access_execute),.allow_o(pmp_allow));
  cpu05_pmp word_protection(.cfg_i(csr_state_o.pmpcfg),.addr_i(csr_state_o.pmpaddr),.privilege_i(effective_privilege),
    .address_i({translated_pa[63:3],3'b0}),.bytes_i(5'd8),.write_i(1'b0),.execute_i(1'b1),.allow_o(word_allow));
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      vrsp_valid_q<=0;vrsp_q<='0;
      bus_state_q<=BUS_IDLE;master_q<=M_FETCH;turn_q<=0;fetch_q<='0;fetch_response_q<='0;fetch_response_valid_q<=0;
      translate_q<='0;translate_response_q<='0;translate_response_valid_q<=0;data_q<='0;data_response_q<='0;data_response_valid_q<=0;
      va_q<=0;bypass_pa_q<=0;last_fetch_va_q<=0;last_fetch_pa_q<=0;last_fetch_valid_q<=0;bypass_translation_q<=0;store_q<=0;size_q<=0;context_q<=0;fetch_context_q<=0;
      serial_owner_q<='0;serial_result_q<='0;serial_active_q<=0;serial_csr_q<=0;serial_csr_read_q<=0;serial_csr_write_q<=0;
      serial_mret_q<=0;serial_sret_q<=0;serial_sleep_q<=0;serial_csr_data_q<=0;serial_pa_q<=0;serial_size_q<=0;serial_f3_q<=0;serial_fp_q<=0;
      data_request_q<='0;request_q<='0;next_id_q<=0;active_id_q<=0;outstanding_q<=0;sleep_o<=0;service_requests_o<=0;prefetch_drops_o<=0;cache_invalidate_o<=0;
      for(int l=0;l<WIDTH;l++)begin retire_o[l]<='0;retire_token_o[l]<=0;end
    end else begin
      if (vrsp_ready) vrsp_valid_q<=0;
      cache_invalidate_o<=mmu_flush||(serial_retirement&&serial_owner_q.uop.insn[6:0]==7'h2f);
      for(int l=0;l<WIDTH;l++)begin retire_o[l]<=accepted[l];retire_token_o[l]<=retire_token_i[l];end
      if(req_valid_o&&req_ready_i)begin active_id_q<=next_id_q;next_id_q<=next_id_q+1'b1;outstanding_q<=1;end
      if(rsp_valid_i&&rsp_ready_o)begin
`ifndef SYNTHESIS
        assert(outstanding_q&&rsp_i.id==active_id_q)else $fatal(1,"CPU11_SERVICE_RESPONSE_OWNER");
`endif
        outstanding_q<=0;end
      if(fetch_response_valid_q&&fetch_rsp_ready_i)fetch_response_valid_q<=0;
      if(translate_response_valid_q&&translate_rsp_ready_i)translate_response_valid_q<=0;
      if(data_response_valid_q&&data_rsp_ready_i)data_response_valid_q<=0;
      if(serial_result_q.valid&&serial_result_ready_i)serial_result_q.valid<=0;
      if(serial_retirement||(retire_i[0].valid&&retire_i[0].trap))begin
        serial_active_q<=0;serial_csr_q<=0;
        if(serial_retirement&&serial_sleep_q)sleep_o<=1;
        if(retire_i[0].trap)sleep_o<=0;
      end
      if(sleep_o&&wake_o)sleep_o<=0;
      if(mmu_flush)begin last_fetch_valid_q<=0;context_q<=context_q+1;end
      case(bus_state_q)
        BUS_IDLE:begin
          if(serial_issue_i.valid&&serial_ready_o)begin
            logic[31:0] insn;
            logic[63:0] address,operand;
            logic[2:0] size;
            logic writing,fp_access,atomic_access,legal_access;
            insn=serial_issue_i.uop.insn;
            serial_owner_q<=serial_issue_i;serial_active_q<=1;service_requests_o<=service_requests_o+1;
            serial_csr_q<=0;serial_csr_read_q<=0;serial_csr_write_q<=0;serial_mret_q<=0;serial_sret_q<=0;serial_sleep_q<=0;
            serial_result_q<='0;serial_result_q.token<=serial_issue_i.token;
            serial_result_q.next_pc<=serial_issue_i.uop.pc+64'(serial_issue_i.uop.length);
            if(vector_issue)begin
              bus_state_q<=BUS_VECTOR;
              serial_result_q.serial_flush<=1;
            end else if(insn[6:0] inside {7'h03,7'h23,7'h07,7'h27,7'h2f})begin
              writing=insn[6:0]==7'h23||insn[6:0]==7'h27;
              fp_access=insn[6:0]==7'h07||insn[6:0]==7'h27;atomic_access=insn[6:0]==7'h2f;
              address=serial_issue_i.operand[0]+(writing?{{52{insn[31]}},insn[31:25],insn[11:7]}:{{52{insn[31]}},insn[31:20]});
              if(atomic_access)address=serial_issue_i.operand[0];
              operand=serial_issue_i.operand[1];size={1'b0,insn[13:12]};
              legal_access=writing?insn[14:12]<=3:insn[14:12]<=6;
              if(fp_access)legal_access=(insn[14:12]==2||insn[14:12]==3)&&csr_state_o.mstatus[14:13]!=0;
              if(atomic_access)begin
                size=insn[14:12];legal_access=size==2||size==3;
                case(insn[31:27])
                  0,1,3,4,8,12,16,20,24,28:;
                  2:legal_access=legal_access&&insn[24:20]==0;default:legal_access=0;
                endcase
                writing=insn[31:27]!=2;
              end
              if(!legal_access)begin
                serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=2;serial_result_q.tval<={32'b0,serial_issue_i.uop.raw};
              end else if((address&((64'd1<<size)-1))!=0)begin
                serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=writing?64'd6:64'd4;serial_result_q.tval<=address;
              end else begin
                serial_size_q<=size;serial_f3_q<=insn[14:12];serial_fp_q<=fp_access;
                data_request_q<='0;data_request_q.addr<=address;data_request_q.size<=size;
                data_request_q.wdata<=operand<<(int'(address[2:0])*8);
                data_request_q.wstrb<=writing?memory_mask(size,address[2:0]):8'b0;
                data_request_q.kind<=atomic_access?(insn[31:27]==2?MEM_LR:(insn[31:27]==3?MEM_SC:MEM_AMO)):(writing?MEM_WRITE:MEM_READ);
                data_request_q.amo<=atomic_access?insn[31:27]:5'b0;
                master_q<=M_SERIAL;va_q<=address;store_q<=writing;size_q<=size;bypass_translation_q<=0;bus_state_q<=BUS_XREQ;
              end
            end else begin
              serial_result_q.valid<=1;serial_result_q.serial_flush<=1;
              if(insn[6:0]==7'h0f&&(insn[14:12]==0||insn[14:12]==1))begin end
              else if(insn[6:0]==7'h73&&insn[14:12]!=0&&insn[14:12]!=4)begin
                if(csr_illegal)begin serial_result_q.fault<=1;
                  serial_result_q.cause<=csr_state_o.virt && csr_state_o.privilege==PRIV_S &&
                    (insn[29:28]==2 || (insn[31:20]==12'h180 && csr_state_o.hstatus[20])) ? 22 : 2;serial_result_q.tval<={32'b0,serial_issue_i.uop.raw};end
                else begin
                  serial_csr_q<=1;serial_csr_read_q<=csr_read;serial_csr_write_q<=csr_write;
                  serial_csr_data_q<=csr_write_value;serial_result_q.value<=csr_value;
                end
              end else if(insn==32'h00000073)begin
                serial_result_q.fault<=1;serial_result_q.cause<=csr_state_o.privilege==PRIV_M?64'd11:(csr_state_o.privilege==PRIV_S ? (csr_state_o.virt ? 64'd10 : 64'd9) : 64'd8);
              end else if(insn==32'h00100073)begin
                serial_result_q.fault<=1;serial_result_q.cause<=3;serial_result_q.tval<=serial_issue_i.uop.pc;
              end else if(insn==32'h30200073&&csr_state_o.privilege==PRIV_M)begin
                serial_mret_q<=1;serial_result_q.next_pc<=csr_state_o.mepc;
              end else if(csr_state_o.virt && csr_state_o.privilege==PRIV_S &&
                  ((insn==32'h10200073 && csr_state_o.hstatus[22]) ||
                   (insn==32'h10500073 && csr_state_o.hstatus[21]) ||
                   ((insn&32'hfe007fff)==32'h12000073 && csr_state_o.hstatus[20])))begin
                serial_result_q.fault<=1;serial_result_q.cause<=22;serial_result_q.tval<={32'b0,insn};
              end else if((insn&32'hfe007fff) inside {32'h22000073,32'h62000073} &&
                       csr_state_o.privilege!=PRIV_U)begin
                // The serial retirement barrier conservatively flushes all local translations.
                if(csr_state_o.virt || (insn[30] && csr_state_o.privilege==PRIV_S && csr_state_o.mstatus[20])) begin
                  serial_result_q.fault<=1;serial_result_q.cause<=csr_state_o.virt ? 22 : 2;
                  serial_result_q.tval<={32'b0,insn};
                end
              end else if(insn==32'h10200073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[22]))begin
                serial_sret_q<=1;serial_result_q.next_pc<=csr_state_o.sepc;
              end else if(insn==32'h10500073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[21]))begin
                serial_sleep_q<=1;
              end else if((insn&32'hfe007fff)==32'h12000073&&csr_state_o.privilege!=PRIV_U&&!(csr_state_o.privilege==PRIV_S&&csr_state_o.mstatus[20]))begin end
              else begin serial_result_q.fault<=1;serial_result_q.cause<=2;serial_result_q.tval<={32'b0,serial_issue_i.uop.raw};end
            end
          end else if(fetch_ready_o)begin
            fetch_q<=fetch_req_i;fetch_context_q<=context_q;master_q<=M_FETCH;va_q<=fetch_req_i.address;store_q<=0;size_q<=fetch_req_i.size;
            turn_q<=1;bypass_translation_q<=0;bus_state_q<=BUS_XREQ;
            if(fetch_req_i.prefetch)begin
              if(!csr_state_o.virt && (csr_state_o.privilege==PRIV_M||csr_state_o.satp[63:60]==0))begin
                bypass_translation_q<=1;bypass_pa_q<=fetch_req_i.address;bus_state_q<=BUS_XWAIT;
              end else if(last_fetch_valid_q&&last_fetch_va_q[63:12]==fetch_req_i.address[63:12])begin
                bypass_translation_q<=1;bypass_pa_q<={last_fetch_pa_q[63:12],fetch_req_i.address[11:0]};bus_state_q<=BUS_XWAIT;
              end else begin
                bus_state_q<=BUS_IDLE;fetch_response_valid_q<=1;fetch_response_q<='0;
                fetch_response_q.token<=fetch_req_i.token;fetch_response_q.epoch<=fetch_req_i.epoch;fetch_response_q.address<=fetch_req_i.address;
                fetch_response_q.dropped<=1;prefetch_drops_o<=prefetch_drops_o+1;
              end
            end
          end else if(chosen==1)begin
            translate_q<=translate_req_i;master_q<=M_TRANSLATE;va_q<=translate_req_i.va;store_q<=translate_req_i.store;size_q<=translate_req_i.size;
            turn_q<=2;bypass_translation_q<=0;bus_state_q<=BUS_XREQ;
          end else if(chosen==2)begin
            data_q<=data_req_i;master_q<=M_DATA;request_q<=data_req_i.request;turn_q<=0;bus_state_q<=BUS_SEND;
          end
        end
        BUS_VECTOR: begin
          if (vdone_valid) begin
`ifndef SYNTHESIS
            assert(vdone.epoch==boot_epoch_i && vdone.tag==serial_owner_q.token &&
                   vdone.pc==serial_owner_q.uop.pc) else $fatal(1,"CPU17_VECTOR_OWNER");
`endif
            serial_result_q.valid<=1;
            serial_result_q.value<=vdone.scalar;
            serial_result_q.flags<=vdone.fflags;
            serial_result_q.fault<=vdone.trap;
            serial_result_q.cause<=64'(vdone.cause);
            serial_result_q.tval<=vdone.tval;
            bus_state_q<=BUS_IDLE;
          end else if (vreq_valid) begin
            vrsp_q<='0;
            vrsp_q.id<=vreq.id;
            if ((vreq.addr & ((64'd1<<vreq.size)-1))!=0) begin
              vrsp_q.fault<=1;
              vrsp_q.cause<=vreq.write ? 6'd6 : 6'd4;
              vrsp_valid_q<=1;
            end else begin
              master_q<=M_VECTOR;
              va_q<=vreq.addr;
              store_q<=vreq.write;
              size_q<={1'b0,vreq.size};
              bypass_translation_q<=0;
              data_request_q<='0;
              data_request_q.kind<=vreq.write ? MEM_WRITE : MEM_READ;
              data_request_q.size<={1'b0,vreq.size};
              data_request_q.wdata<=vreq.data << {vreq.addr[2:0],3'b0};
              data_request_q.wstrb<=vreq.write ? memory_mask({1'b0,vreq.size},vreq.addr[2:0]) : 0;
              bus_state_q<=BUS_XREQ;
            end
          end
        end
        BUS_XREQ:if(mmu_ready)bus_state_q<=BUS_XWAIT;
        BUS_XWAIT:if(mmu_result||bypass_translation_q)begin
          if(master_q==M_TRANSLATE)begin
            translate_response_valid_q<=1;translate_response_q.token<=translate_q.token;translate_response_q.pa<=translated_pa;
            translate_response_q.fault<=mmu_fault||!pmp_allow;
            translate_response_q.cause<=mmu_fault?mmu_cause:(store_q?64'd7:64'd5);translate_response_q.tval<=va_q;bus_state_q<=BUS_IDLE;
          end else if(master_q==M_FETCH&&fetch_q.prefetch&&
            (!pmp_allow||!word_allow||(translated_pa&64'hffff_ffff_8000_0000)!=64'h8000_0000||(!bypass_translation_q&&mmu_fault)))begin
            fetch_response_valid_q<=1;fetch_response_q<='0;fetch_response_q.token<=fetch_q.token;fetch_response_q.epoch<=fetch_q.epoch;
            fetch_response_q.address<=fetch_q.address;fetch_response_q.dropped<=1;prefetch_drops_o<=prefetch_drops_o+1;bus_state_q<=BUS_IDLE;
          end else if((!bypass_translation_q&&mmu_fault)||!pmp_allow)begin
            bus_state_q<=BUS_IDLE;
            if(master_q==M_VECTOR)begin
              vrsp_q.fault<=1;
              vrsp_q.cause<=mmu_fault ? mmu_cause[5:0] : (store_q ? 6'd7 : 6'd5);
              vrsp_valid_q<=1;
              bus_state_q<=BUS_VECTOR;
            end else if(master_q==M_SERIAL)begin serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=mmu_fault?mmu_cause:(store_q?64'd7:64'd5);serial_result_q.tval<=va_q;end
            else begin
              fetch_response_valid_q<=1;fetch_response_q<='0;fetch_response_q.token<=fetch_q.token;fetch_response_q.epoch<=fetch_q.epoch;
              fetch_response_q.address<=fetch_q.address;fetch_response_q.fault<=1;fetch_response_q.cause<=mmu_fault?mmu_cause:64'd1;fetch_response_q.tval<=va_q;
            end
          end else begin
            request_q<='0;request_q.kind<=MEM_READ;
            if(master_q inside {M_SERIAL,M_VECTOR})begin request_q<=data_request_q;request_q.addr<=translated_pa;serial_pa_q<=translated_pa;end
            else begin
              request_q.instruction<=1;request_q.addr<=word_allow?{translated_pa[63:3],3'b0}:translated_pa;request_q.size<=word_allow?3'd3:3'd1;
              size_q<=word_allow?3'd3:3'd1;
              if(!fetch_q.prefetch&&fetch_context_q==context_q&&!mmu_flush)begin
                last_fetch_valid_q<=1;last_fetch_va_q<=va_q;last_fetch_pa_q<=translated_pa;
              end
            end
            bus_state_q<=BUS_SEND;
          end
        end
        BUS_SEND:if(req_ready_i)bus_state_q<=BUS_WAIT;
        BUS_WAIT:if(rsp_valid_i)begin
          bus_state_q<=BUS_IDLE;
          if(master_q==M_DATA)begin data_response_valid_q<=1;data_response_q.token<=data_q.token;data_response_q.response<=rsp_i;data_response_q.response.id<=data_q.request.id;end
          else if(master_q==M_FETCH)begin
            fetch_response_valid_q<=1;fetch_response_q<='0;fetch_response_q.token<=fetch_q.token;fetch_response_q.epoch<=fetch_q.epoch;
            fetch_response_q.address<=fetch_q.address;fetch_response_q.word<=rsp_i.rdata;fetch_response_q.size<=size_q;
            fetch_response_q.fault<=rsp_i.error&&!fetch_q.prefetch;fetch_response_q.dropped<=rsp_i.error&&fetch_q.prefetch;
            fetch_response_q.cause<=1;fetch_response_q.tval<=fetch_q.address;
            if(rsp_i.error&&fetch_q.prefetch)prefetch_drops_o<=prefetch_drops_o+1;
          end else if(master_q==M_VECTOR)begin
            vrsp_q.data<=rsp_i.rdata >> {serial_pa_q[2:0],3'b0};
            vrsp_q.fault<=rsp_i.error;
            vrsp_q.cause<=store_q ? 6'd7 : 6'd5;
            vrsp_valid_q<=1;
            bus_state_q<=BUS_VECTOR;
          end else if(rsp_i.error)begin
            serial_result_q.valid<=1;serial_result_q.fault<=1;serial_result_q.cause<=data_request_q.kind==MEM_READ||data_request_q.kind==MEM_LR?64'd5:64'd7;serial_result_q.tval<=va_q;
          end else begin
            serial_result_q.valid<=1;serial_result_q.mem_valid<=1;serial_result_q.mem_addr<=serial_pa_q;serial_result_q.mem_mask<=memory_mask(serial_size_q,serial_pa_q[2:0]);
            serial_result_q.mem_rdata<=(data_request_q.kind==MEM_READ||data_request_q.kind==MEM_LR||data_request_q.kind==MEM_AMO)?rsp_i.rdata:64'b0;
            serial_result_q.mem_wdata<=data_request_q.wdata;
            serial_result_q.mem_write<=data_request_q.kind==MEM_WRITE||data_request_q.kind==MEM_AMO||(data_request_q.kind==MEM_SC&&rsp_i.sc_success);
            if(data_request_q.kind==MEM_SC)begin serial_result_q.value<=rsp_i.sc_success?0:1;if(!rsp_i.sc_success)serial_result_q.mem_mask<=0;end
            else if(data_request_q.kind==MEM_LR||data_request_q.kind==MEM_AMO)begin
              serial_result_q.value<=load_value(rsp_i.rdata,serial_pa_q[2:0],serial_f3_q);
              if(data_request_q.kind==MEM_AMO)serial_result_q.mem_wdata<=amo_value(rsp_i.rdata,data_request_q.wdata,serial_size_q,serial_pa_q[2:0],data_request_q.amo);
            end else if(data_request_q.kind==MEM_READ)begin
              if(serial_fp_q)serial_result_q.value<=serial_f3_q==2?{32'hffff_ffff,32'(rsp_i.rdata>>(int'(serial_pa_q[2:0])*8))}:rsp_i.rdata;
              else serial_result_q.value<=load_value(rsp_i.rdata,serial_pa_q[2:0],serial_f3_q);
            end
          end
        end
        default:bus_state_q<=BUS_IDLE;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i)disable iff(!rst_ni)
    vdone_valid |-> serial_active_q && bus_state_q==BUS_VECTOR &&
    vdone.tag==serial_owner_q.token && vdone.pc==serial_owner_q.uop.pc);
  assert property(@(posedge clk_i)disable iff(!rst_ni)
    vreq_valid |-> bus_state_q==BUS_VECTOR && vreq.id.tag==serial_owner_q.token);
  assert property(@(posedge clk_i)disable iff(!rst_ni)req_valid_o&&!req_ready_i|=>req_valid_o&&$stable(req_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)fetch_rsp_valid_o&&!fetch_rsp_ready_i|=>fetch_rsp_valid_o&&$stable(fetch_rsp_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)translate_rsp_valid_o&&!translate_rsp_ready_i|=>translate_rsp_valid_o&&$stable(translate_rsp_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)data_rsp_valid_o&&!data_rsp_ready_i|=>data_rsp_valid_o&&$stable(data_rsp_o));
  assert property(@(posedge clk_i)disable iff(!rst_ni)serial_result_o.valid&&!serial_result_ready_i|=>serial_result_o.valid&&$stable(serial_result_o));
`endif
  logic unused_service;
  assign unused_service=^{return_target,restarts,serial_instruction,fetch_q,last_fetch_va_q,last_fetch_pa_q,translate_q.va,translate_q.store,translate_q.size,data_q.request,serial_owner_q};
endmodule
/* verilator lint_on PINCONNECTEMPTY */
