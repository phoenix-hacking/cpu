`timescale 1ns/1ps
module cpu26_sync_compute import cpu24_pkg::*; #(parameter int T=64,BIG=T/2,parameter bit HASH=0)(
  input logic [T-1:0] step_i,sleep_i,output logic [T-1:0] isolated_o,off_o,
  input logic [6:0] src_i,dst_i,output capability_t src_o,dst_o,
  output logic source_present_o,target_present_o,
  input logic migrate_i,allowed_i,restored_i,input profile_t required_i,
  input image_t saved_i,input logic [11:0] task_irq_i,
  output logic migrate_ready_o,migrate_reject_o,restore_o,transferred_o,
  output image_t image_o,output logic [6:0] target_o,output logic [11:0] pending_o,
  input logic submit_i,input command_t command_i,output logic ready_o,
  input logic map_valid_i,input mapping_t map_i,output logic map_ready_o,
  output logic [15:0] map_generation_o,
  input logic pause_i,abort_i,reset_i,irq_enable_i,consume_i,
  output logic paused_o,busy_o,reset_done_o,irq_o,complete_o,
  output completion_t completion_o,output logic [31:0] reads_o,writes_o,macs_o,
  output logic matrix_reject,
  input logic io_clk,input cpu25_pkg::control_t ctl_i[6],
  output cpu25_pkg::health_t health_o[6],output cpu25_pkg::tiers_t tiers_o,
  input logic [71:0] code_xor_i,input logic [2:0] parity_xor_i,input logic [1:0] test_home_i,
  input logic [6:0] test_hart_i,input logic [3:0] check_xor_i,
  output logic [3:0] corrected_o,poison_o,output cpu22_pkg::line_id_t error_line_o[4],
  output logic [T-1:0] core_stop_o,
  input logic [71:0] scratch_xor_i,output logic scratch_ce_o,scratch_ue_o,
  // Trusted register ports are downstream of platform privilege decode.
  input logic cfg_write,input logic [11:0] offset,input logic [63:0] wdata,
  output logic [63:0] rdata,output logic cfg_ready,io_irq,
  input logic dma_valid,output logic dma_ready,input cpu23_pkg::dma_t dma,
  output logic dma_done,input logic dma_take,output cpu23_pkg::completion_t response,
  output logic [31:0] commands,fences,cache_hits,io_hits,walk_reads,
  input logic [4:1] pins,input logic aw,input logic [13:0] addr,
  input logic [31:0] av,output logic [31:0] ar,
  input logic [3:0] file_id,input logic [7:0] sel,input logic wr,claim,
  input logic [63:0] value,output logic [63:0] readback,output logic [31:0] topei,
  input logic rebind,input logic [23:0] owner,output logic [31:0] epoch,
  input logic msi,input logic [3:0] dest,input logic [23:0] did,
  input logic [31:0] version,identity,output logic rejected,output logic [15:0] irq,
  input logic [1:0] guest_file[4],
  input logic clk,rst_n,input logic [63:0] time_i,input logic [2*T-1:0] commit_i,
  input logic [23:0] irq_i[T],
  output logic [20:0] index_o[T],input logic [63:0] rom_i[T],
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  output logic [2*T-1:0] halted_o,output cpu05_pkg::retire_t [7:0] trace_o[T],
  output logic [1:0][63:0] satp_o[T],scratch_o[T],
  input logic manage_i,restart_i,remove_i,readonly_i,
  input logic [11:0] page_i,input logic [1:0] dest_i,
  output logic manage_ready_o,done_o,reject_o,
  output logic [15:0] generation_o,output logic [31:0] moves_o,
  output logic idle_o,fault_o,output cpu22_pkg::event_t event_o[4],output cpu22_pkg::counters_t pmu_o[4]
);
  logic [T-1:0] v,a,rv,ra,snoop,shoot,ack,quiet,bad,rom_valid;
  logic [2*T-1:0] cancel;
  logic stop,error,drained,io_idle;
  logic [23:0] routed[T];
  logic [T-1:0] offered,accepted,returned,taken;
  cpu17_pkg::request_t fabric_req[T];
  logic [T-1:0] freeze,retained;
  logic posted;
  wire [23:0] matrix_did={22'd8,completion_o.ctx};
  always_ff @(posedge clk)
    posted<=rst_n && complete_o && (posted || irq_o);
  cpu23_aia aia(.matrix_post(irq_o && !posted),.matrix_dest(completion_o.guest_file),
      .matrix_did,.matrix_version(completion_o.guest_epoch),.matrix_reject,.clk,.rst_n,.pins,.aw,.addr,.av,.ar,.file_id,.sel,.wr,.claim,
      .value,.readback,.topei,.rebind,.owner,.epoch,.msi,.dest,.did,.version,.identity,.rejected,.irq);
  for(genvar i=0;i<T;i++) begin: interrupts
    if(i<2) begin: aia_harts
      for(genvar j=0;j<2;j++) begin: hart
        cpu23_core route(.sources(irq_i[i][12*j+:12]),.files(irq[8*i+4*j+:4]),
          .guest(guest_file[2*i+j]),.iommu(i==0 && j==0 && io_irq),.routed(routed[i][12*j+:12]));
      end
    end else begin: external_only
      assign routed[i]=irq_i[i];
    end
  end
  // Keep normal requests enabled while previously dispatched operations
  // drain. Only after all tiles are quiet may the fabric stop accepting
  // traffic. Otherwise a frozen page walk could span the shootdown.
  typedef enum logic [1:0] {RUN,QUIESCE,SUBMIT,MANAGE} phase_t;
  phase_t phase;
  logic restart,remove,protect,issue,can_issue;
  logic [11:0] page;
  logic [1:0] move_dest;
  assign manage_ready_o=rst_n && phase==RUN;
  assign issue=phase==SUBMIT;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      phase<=RUN;restart<=0;remove<=0;protect<=0;page<=0;move_dest<=0;
    end else case(phase)
      RUN: if(manage_i) begin
        restart<=restart_i;remove<=remove_i;protect<=readonly_i;
        page<=page_i;move_dest<=dest_i;phase<=QUIESCE;
      end
      QUIESCE: if((&quiet) && rom_valid==0 && drained && io_idle) phase<=SUBMIT;
      SUBMIT: if(can_issue) phase<=MANAGE;
      MANAGE: if(done_o || reject_o) phase<=RUN;
      default: phase<=RUN;
    endcase
  end
  // A committed write changes the observed version even if a preceding
  // eviction removed the directory entry for a speculative reader.
  logic [3:0][20:0] changes;
  for(genvar d=0;d<4;d++) begin: write_ports
    assign changes[d]={event_o[d].valid && event_o[d].write,
                       event_o[d].pkt.req.payload.addr[23:4]};
  end
  // The IOMMU shares tile zero's ingress. Its writes must invalidate
  // private data even on tile zero and after a directory eviction.
  // Only one I/O beat can be outstanding at a time.
  logic [63:0] snoop_address,io_address;
  logic [3:0] io_store;
  always_comb begin
    io_address=0;
    for(int k=0;k<4;k++) begin
      io_store[k]=changes[k][20] && event_o[k].pkt.req.owner.epoch==32'hffff0023;
      if(io_store[k]) io_address=event_o[k].pkt.req.payload.addr;
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n) $onehot0(io_store));
`endif
  cpu17_pkg::request_t q[T];
  cpu17_pkg::response_t r[T],rom_rsp[T];
  // Context N is device 0x20+N. A 16 KiB aperture selects a region
  // within its 24-bit IOVA space. Translation and permission checks
  // precede every memory access, including both halves of a result.
  localparam int W=$clog2(T);
  logic valid,ready,reply,turn,matrix_owner,io_done,io_ready;
  cpu17_pkg::request_t request;
  cpu17_pkg::response_t matrix_rsp;
  cpu17_pkg::memory_id_t ticket;
  cpu23_pkg::dma_t selected,accepted_dma;
  cpu23_pkg::completion_t io_response;
  wire choose_matrix=valid && (!dma_valid || turn);
  wire selected_valid=valid || dma_valid;
  always_comb begin
    selected=dma;
    if(choose_matrix) begin
      selected='0;
      selected.did=matrix_did;
      selected.write=request.payload.kind==cpu05_pkg::MEM_WRITE;
      selected.tag=request.owner.local_id;
      selected.iova={40'd0,request.payload.addr[23:3],3'd0};
      selected.data=request.payload.wdata;
      selected.strobe=request.payload.wstrb;
    end
    matrix_rsp='0;
    matrix_rsp.owner=ticket;
    matrix_rsp.payload.id=ticket.local_id;
    matrix_rsp.payload.rdata=io_response.data;
    matrix_rsp.payload.error=io_response.cause!=0 || io_response.owner!=accepted_dma;
  end
  assign ready=io_ready && choose_matrix;
  assign dma_ready=io_ready && !choose_matrix;
  assign reply=io_done && matrix_owner;
  assign dma_done=io_done && !matrix_owner;
  assign response=matrix_owner ? '0 : io_response;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      turn<=1;matrix_owner<=0;ticket<='0;accepted_dma<='0;
    end else if(selected_valid && io_ready) begin
      turn<=!choose_matrix;matrix_owner<=choose_matrix;
      ticket<=request.owner;accepted_dma<=selected;
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n) io_done |-> io_response.owner==accepted_dma);
`endif
  cpu23_io_tile bridge(.clk,.rst_n,.quiesce(phase!=RUN),.idle(io_idle),
    .cfg_write,.offset,.wdata,.rdata,.cfg_ready,.irq(io_irq),.valid(selected_valid),.ready(io_ready),
    .dma(selected),.done(io_done),.take(matrix_owner || dma_take),.response(io_response),
    .cpu_valid(v[0]),.cpu_ready(a[0]),.cpu_req(q[0]),.cpu_done(rv[0]),.cpu_take(ra[0]),
    .fabric_valid(offered[0]),.fabric_ready(accepted[0]),.fabric_req(fabric_req[0]),
    .fabric_done(returned[0]),.fabric_take(taken[0]),.fabric_rsp(r[0]),
    .commands,.fences,.cache_hits,.io_hits,.walk_reads);
  for(genvar i=1;i<T;i++) begin: direct
    assign offered[i]=v[i];assign a[i]=accepted[i];assign fabric_req[i]=q[i];
    assign rv[i]=returned[i];assign taken[i]=ra[i];
  end
  assign core_stop_o=bad;
  assign fault_o=|bad || error;
  assign idle_o=!busy_o && !restore_o && io_idle && drained && rom_valid==0 && !stop && phase==RUN;
  cpu25_numa #(.T(T),.HASH(HASH)) fabric(.code_xor_i,.parity_xor_i,.test_home_i,.corrected_o,.poison_o,.error_line_o,.io_clk,.ctl_i,.health_o,.tiers_o,.clk,.rst_n,.valid_i(offered),.ready_o(accepted),.request_i(fabric_req),
    .valid_o(returned),.ready_i(taken),.response_o(r),.clear_i(cancel),.snoop_o(snoop),.address_o(snoop_address),
    .progress_i('1),.return_i('1),.manage_i(issue),.restart_i(restart),.remove_i(remove),
    .readonly_i(protect),.page_i(page),.dest_i(move_dest),.manage_ready_o(can_issue),.done_o,.reject_o,.stop_o(stop),.shoot_o(shoot),.ack_i(ack),.ack_gen_i(generation_o),
    .generation_o,.moves_o,.cmd_o,.rd_i,.idle_o(drained),.fault_o(error),.event_o,.pmu_o);
  for(genvar t=0;t<T;t++) begin: tile
    logic req,ready,take;
    wire fetch=q[t].payload.instruction;
    assign index_o[t]=q[t].payload.addr[23:3];
    logic [23:0] pending_irq;
    wire [23:0] interrupts=pending_irq | routed[t];
    assign v[t]=!rom_valid[t] && req && !fetch && !isolated_o[t];
    assign ready=!rom_valid[t] && a[t] && !isolated_o[t];
    always_ff @(posedge clk)
      pending_irq<=rst_n && freeze[t] ? interrupts : '0;
    cpu24_power power(.clk,.rst_n,.sleep_i(sleep_i[t]),.wake_i(|interrupts),
      .busy_i({!quiet[t],rom_valid[t],!drained || phase!=RUN,busy_o || !io_idle}),
      .freeze_o(freeze[t]),.isolate_o(isolated_o[t]),.off_o(off_o[t]),.retained_o(retained[t]));
    assign ra[t]=take && !rom_valid[t];
    always_ff @(posedge clk) begin
      ack[t]<=rst_n && shoot[t];
      rom_valid[t]<=rst_n && ((req && ready && fetch) || (rom_valid[t] && !take));
      if(req && ready && fetch) begin
        rom_rsp[t].owner<=q[t].owner;
        rom_rsp[t].payload<='{rom_i[t],q[t].payload.addr[63:24]!=40'h80,1'b0,q[t].owner.local_id};
      end
      for(int h=0;h<2;h++) cancel[2*t+h]<=rst_n && trace_o[t][4*h].valid &&
        (trace_o[t][4*h].trap || trace_o[t][4*h].insn inside {32'h30200073,32'h10200073});
    end
    cpu21_smp_processor #(.COMPACT(t>=BIG)) cpu(
      .fetch_enable_i(step_i[t] || freeze[t] || phase!=RUN),.clk_i(clk),.check_xor_i(test_hart_i[6:1]==6'(t) ? ({4'b0,check_xor_i} << (4*test_hart_i[0])) : 8'b0),
      .rst_ni(rst_n),.tile_i(6'(t)),.epoch_i(32'd26),
      .time_i,.irq_i(freeze[t] ? '0 : interrupts),.commit_ready_i(commit_i[2*t+:2]),.writes_i(changes),.snoop_i(|io_store),.snoop_addr_i(io_address),
      .valid_o(req),.ready_i(ready),.request_o(q[t]),.valid_i(rv[t] || rom_valid[t]),.ready_o(take),
      .response_i(rom_valid[t] ? rom_rsp[t] : r[t]),.halted_o(halted_o[2*t+:2]),.trace_o(trace_o[t]),
      .flush_i(shoot[t] && !ack[t]),.freeze_i(freeze[t] || phase!=RUN),.quiet_o(quiet[t]),
      .satp_o(satp_o[t]),.scratch_o(scratch_o[t]),.fault_o(bad[t]));
  end
  cpu24_offload offload(.clk,.scratch_xor_i,.scratch_ce_o,.scratch_ue_o,.rst_n,.submit_i,.command_i,.ready_o,.map_valid_i,.map_i,
    .map_ready_o,.generation_o(map_generation_o),.pause_i,.abort_i,.reset_i,.irq_enable_i,
    .consume_i,.paused_o,.busy_o,.reset_done_o,.irq_o,.complete_o,.completion_o,
    .reads_o,.writes_o,.macs_o,.dma_valid_o(valid),.dma_ready_i(ready),.dma_o(request),
    .dma_rsp_valid_i(reply),.dma_rsp_i(matrix_rsp));
  cpu24_cap_rom #(.T(T),.BIG(BIG)) source_rom(.hart_i(src_i),.cap_o(src_o),.present_o(source_present_o));
  cpu24_cap_rom #(.T(T),.BIG(BIG)) target_rom(.hart_i(dst_i),.cap_o(dst_o),.present_o(target_present_o));
  wire absent=!source_present_o || !target_present_o;
  cpu24_migration scheduler(.clk,.rst_n,.request_i(migrate_i),
    .source_quiet_i(absent || off_o[src_i[W:1]]),.target_quiet_i(absent || off_o[dst_i[W:1]]),
    .allowed_i(allowed_i && !absent),.src_i(src_o),.dst_i(dst_o),.required_i,.saved_i,
    .irq_i(task_irq_i),.ready_o(migrate_ready_o),.rejected_o(migrate_reject_o),
    .restore_o,.restored_i,.image_o,.target_o,.pending_o,.transferred_o);
`ifndef SYNTHESIS
  initial assert(BIG>=0 && BIG<=T && T inside {4,8,16,32,64});
`endif
endmodule
