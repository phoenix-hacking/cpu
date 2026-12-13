`timescale 1ns/1ps
module cpu24_cluster #(parameter int T=64, BIG=T/2,parameter bit HASH=0)(
  input logic [T-1:0] step_i,sleep_i,
  output logic [T-1:0] isolated_o,off_o,
  input logic dma_busy_i,dma_valid_i,output logic dma_ready_o,
  input cpu17_pkg::request_t dma_i,
  output logic dma_rsp_valid_o,output cpu17_pkg::response_t dma_rsp_o,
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
  logic [T-1:0] freeze,retained;
  logic dma_owner,dma_turn;
  cpu17_pkg::request_t inject[T];
  // The accelerator shares tile zero's single ingress slot. Latch the
  // response owner until the slot returns, including under page barriers.
  assign dma_rsp_valid_o=rv[0] && dma_owner;
  assign dma_rsp_o=r[0];
  always_ff @(posedge clk) begin
    if(!rst_n) begin dma_owner<=0;dma_turn<=1;end
    else if(a[0] && v[0]) begin
      dma_owner<=dma_ready_o && dma_valid_i;
      dma_turn<=!(dma_ready_o && dma_valid_i);
    end else begin
      if(dma_rsp_valid_o) dma_owner<=0;
      if(a[0] && !rom_valid[0]) dma_turn<=1;
    end
  end
  logic stop,error,drained;
  // Keep normal requests enabled while previously dispatched operations
  // drain. Only after all tiles are quiet may the fabric stop accepting
  // traffic. Otherwise a frozen page walk could span the shootdown.
  typedef enum logic [1:0] {RUN,QUIESCE,SUBMIT,MANAGE} phase_t;
  phase_t phase;
  logic restart,remove,protect,issue,can_issue;
  logic [11:0] page;
  logic [1:0] dest;
  assign manage_ready_o=rst_n && phase==RUN;
  assign issue=phase==SUBMIT;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      phase<=RUN;restart<=0;remove<=0;protect<=0;page<=0;dest<=0;
    end else case(phase)
      RUN: if(manage_i) begin
        restart<=restart_i;remove<=remove_i;protect<=readonly_i;
        page<=page_i;dest<=dest_i;phase<=QUIESCE;
      end
      QUIESCE: if((&quiet) && rom_valid==0 && drained) phase<=SUBMIT;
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
  logic [63:0] addr;
  cpu17_pkg::request_t q[T];
  cpu17_pkg::response_t r[T],rom_rsp[T];
  assign fault_o=|bad || error;
  assign idle_o=drained && rom_valid==0 && !stop && phase==RUN;
  cpu22_numa #(.T(T),.HASH(HASH)) fabric(.clk,.rst_n,.valid_i(v),.ready_o(a),.request_i(inject),
    .valid_o(rv),.ready_i(ra),.response_o(r),.clear_i(cancel),.snoop_o(snoop),.address_o(addr),
    .progress_i('1),.return_i('1),.manage_i(issue),.restart_i(restart),.remove_i(remove),
    .readonly_i(protect),.page_i(page),.dest_i(dest),.manage_ready_o(can_issue),.done_o,.reject_o,.stop_o(stop),.shoot_o(shoot),.ack_i(ack),.ack_gen_i(generation_o),
    .generation_o,.moves_o,.cmd_o,.rd_i,.idle_o(drained),.fault_o(error),.event_o,.pmu_o);
  for(genvar t=0;t<T;t++) begin: tile
    logic req,ready,take;
    wire fetch=q[t].payload.instruction;
    assign index_o[t]=q[t].payload.addr[23:3];
    logic [23:0] pending_irq;
    wire [23:0] interrupts=pending_irq | irq_i[t];
    wire select_dma=t==0 && dma_valid_i && dma_turn && phase==RUN;
    wire from_dma=t==0 && dma_owner;
    if(t==0) assign dma_ready_o=a[0] && !rom_valid[0] && phase==RUN && dma_turn;
    assign inject[t]=select_dma ? dma_i : q[t];
    assign v[t]=!rom_valid[t] && (select_dma || (req && !fetch && !isolated_o[t]));
    assign ready=!rom_valid[t] && a[t] && !select_dma && !isolated_o[t];
    assign ra[t]=from_dma || (take && !rom_valid[t]);
    always_ff @(posedge clk)
      pending_irq<=rst_n && freeze[t] ? interrupts : '0;
    cpu24_power power(.clk,.rst_n,.sleep_i(sleep_i[t]),.wake_i(|interrupts),
      .busy_i({!quiet[t],rom_valid[t],!drained || phase!=RUN,dma_busy_i}),
      .freeze_o(freeze[t]),.isolate_o(isolated_o[t]),.off_o(off_o[t]),.retained_o(retained[t]));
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
      .fetch_enable_i(step_i[t] || freeze[t] || phase!=RUN),.clk_i(clk),.rst_ni(rst_n),.tile_i(6'(t)),.epoch_i(32'd24),
      .time_i,.irq_i(freeze[t] ? '0 : interrupts),.commit_ready_i(commit_i[2*t+:2]),.writes_i(changes),.snoop_i(1'b0),.snoop_addr_i(addr),
      .valid_o(req),.ready_i(ready),.request_o(q[t]),.valid_i((rv[t] && !from_dma) || rom_valid[t]),.ready_o(take),
      .response_i(rom_valid[t] ? rom_rsp[t] : r[t]),.halted_o(halted_o[2*t+:2]),.trace_o(trace_o[t]),
      .flush_i(shoot[t] && !ack[t]),.freeze_i(freeze[t] || phase!=RUN),.quiet_o(quiet[t]),
      .satp_o(satp_o[t]),.scratch_o(scratch_o[t]),.fault_o(bad[t]));
  end
endmodule
