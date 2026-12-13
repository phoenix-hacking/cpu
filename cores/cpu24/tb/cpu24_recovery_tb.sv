`timescale 1ns/1ps
// Drive recovery through the real device, tile 0 ingress, directories and
// DRAM. Hart 0 polls the final element and independently checks the product.
module cpu24_recovery_tb;
  import cpu24_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  int cycle,mode,beats,committed,denials,terminals;
  bit [1:0] supplied;
  logic [63:0] rom[512],bus[4];
  logic [20:0] index[4];
  logic [23:0] irq[4];
  logic [1:0][63:0] satp[4],scratch[4];
  cpu05_pkg::retire_t [7:0] trace[4];
  cpu22_pkg::event_t events[4];
  cpu22_pkg::counters_t pmu[4];
  logic idle,fault,manage_ready,finished,rejected;
  logic [15:0] generation,lease;
  logic [31:0] moves,reads,writes,macs;
  logic [7:0] halted;
  logic [3:0] isolated,off;
  logic ready,map_ready,paused,busy,reset_done,interrupt,complete;
  bit manage,protect,submit,map_valid,cancel,flush,consume,irq_enable;
  command_t command;
  completion_t result;
  mapping_t mapping;
  `include "tb/dram.svh"
  for(genvar t=0;t<4;t++) begin: ports
    assign bus[t]=rom[index[t][8:0]];
    assign irq[t]='0;
  end
  /* verilator lint_off PINCONNECTEMPTY */
  cpu24_system #(.T(4)) dut(.clk,.rst_n,.time_i(64'(cycle)),.commit_i('1),
    .irq_i(irq),.index_o(index),.rom_i(bus),.cmd_o(cmd),.rd_i(rd),.halted_o(halted),
    .trace_o(trace),.satp_o(satp),.scratch_o(scratch),.manage_i(manage),.restart_i(1'b0),
    .remove_i(1'b0),.readonly_i(protect),.page_i(12'h021),.dest_i(2'd3),
    .manage_ready_o(manage_ready),.done_o(finished),.reject_o(rejected),
    .generation_o(generation),.moves_o(moves),.idle_o(idle),.fault_o(fault),
    .event_o(events),.pmu_o(pmu),.step_i({!cycle[0],!cycle[0],2'b11}),.sleep_i('0),
    .isolated_o(isolated),.off_o(off),.src_i('0),.dst_i('0),.src_o(),.dst_o(),
    .source_present_o(),.target_present_o(),.migrate_i(1'b0),.allowed_i(1'b0),
    .restored_i(1'b0),.required_i('0),.saved_i('0),.task_irq_i('0),.migrate_ready_o(),
    .migrate_reject_o(),.restore_o(),.transferred_o(),.image_o(),.target_o(),.pending_o(),
    .submit_i(submit),.command_i(command),.ready_o(ready),.map_valid_i(map_valid),
    .map_i(mapping),.map_ready_o(map_ready),.map_generation_o(lease),.pause_i(1'b0),
    .abort_i(cancel),.reset_i(flush),.irq_enable_i(irq_enable),.consume_i(consume),
    .paused_o(paused),.busy_o(busy),.reset_done_o(reset_done),.irq_o(interrupt),
    .complete_o(complete),.completion_o(result),.reads_o(reads),.writes_o(writes),.macs_o(macs));
  /* verilator lint_on PINCONNECTEMPTY */
  bit outstanding;
  int accepts;
  always @(posedge clk) if(rst_n) begin
    if(fault || rejected || cycle>50000) $fatal(1,"TIMEOUT mode=%0d cycle=%0d",mode,cycle);
    if(dut.valid && dut.ready) begin
      if(outstanding || dut.request.owner.ticket!=64'(accepts)) $fatal(1,"DMA_TICKET");
      outstanding=1;accepts++;
    end
    if(dut.reply) begin
      if(!outstanding) $fatal(1,"DMA_RETURN");
      outstanding=0;
    end
    if(complete && (outstanding || beats!=accepts)) $fatal(1,"EARLY_RESULT");
    for(int t=0;t<4;t++) begin
      for(int i=0;i<8;i++) if(trace[t][i].valid && (trace[t][i].trap || trace[t][i].interrupt_taken))
        $fatal(1,"CPU_PRODUCT h=%0d pc=%h",2*t+i/4,trace[t][i].pc);
      if(events[t].valid) begin
        cpu22_pkg::packet_t p;
        p=events[t].pkt;
        if(p.req.owner.epoch==32'h80000024) begin
          if(p.req.owner.ticket!=64'(beats) || p.req.payload.addr[63:14]!=50'h20008)
            $fatal(1,"DMA_ROUTE");
          beats++;
          if(events[t].failed) begin
            if(mode!=5 || !p.denied || events[t].write || p.req.payload.addr!=64'h80021004 ||
               p.mc!=3 || p.generation!=1) $fatal(1,"DENIED_WRITE");
            denials++;
          end else if(events[t].write) begin
            logic [31:0] expected;
            case(p.req.payload.addr)
              64'h80021000: expected=19;
              64'h80021004: expected=22;
              64'h80021008: expected=43;
              64'h8002100c: expected=50;
              default: $fatal(1,"STRAY_OUTPUT");
            endcase
            if(events[t].after_data[p.req.payload.addr[3:2]*32+:32]!=expected) $fatal(1,"DATA");
            if(mode>=4 && committed>0 && (p.mc!=3 || p.generation!=(mode==4 ? 1 : 2)))
              $fatal(1,"STALE_PLACEMENT");
            committed++;
          end
        end else if(events[t].write) begin
          if(p.req.payload.addr==64'h80020000) supplied[0]=1;
          if(p.req.payload.addr==64'h80020400) supplied[1]=1;
        end
      end
    end
  end
  always @(negedge clk) if(rst_n) cycle++;
  task automatic tick;
    @(negedge clk);
  endtask
  task automatic install(input int window);
    mapping='{2'd0,18'd0,10'(window),4'h1,4'h2};
    map_valid=1;
    do @(posedge clk);while(!map_ready);
    tick();map_valid=0;
  endtask
  task automatic send(input int tag,input int epoch);
    command='{0,16'(epoch),16'(tag),0,1024,4096,2,2,2,2,2,8,0};
    submit=1;
    do @(posedge clk);while(!ready);
    tick();submit=0;
  endtask
  task automatic collect(input int tag,input int epoch,input status_t status,input int visible,input int fault_va);
    completion_t expected;
    expected='{0,16'(epoch),16'(tag),status,9'(visible),32'(fault_va)};
    while(!complete) tick();
    repeat(5) begin
      if(!complete || result!==expected || interrupt) $fatal(1,"RESULT mode=%d actual=%h expected=%h",mode,result,expected);
      tick();
    end
    irq_enable=1;tick();
    if(!interrupt || result!==expected) $fatal(1,"IRQ");
    consume=1;tick();consume=0;irq_enable=0;terminals++;
    if(complete) $fatal(1,"DUPLICATE");
  endtask
  task automatic place(input bit lock);
    if(!manage_ready) $fatal(1,"MANAGEMENT_BUSY");
    manage=1;protect=lock;tick();manage=0;
    while(!finished) tick();
    if(moves!=1) $fatal(1,"PLACEMENT");
  endtask
  initial begin
    if(!$value$plusargs("MODE=%d",mode) || mode<0 || mode>5) $fatal(1,"MODE");
    $readmemh("tb/migrate.hex",rom);
    repeat(5) tick();rst_n=1;
    install(8);
    while(!(&supplied)) tick();
    send(1,1);
    if(mode<=3) send(2,mode==3 ? 9 : 1);
    while(!outstanding || (mode!=0 && reads<8)) tick();
    if(complete || !busy || map_ready || writes!=0) $fatal(1,"MISSING_OVERLAP");
    case(mode)
      0,1: begin
        install(9);
        collect(1,1,PROTECTION,mode,mode==0 ? 2 : 4100);
        collect(2,1,PROTECTION,0,0);
        install(8);
      end
      2: begin
        flush=1;tick();flush=0;
        collect(1,1,RESET,1,0);collect(2,1,RESET,0,0);
        tick();if(!reset_done) $fatal(1,"RESET");
      end
      3: begin
        cancel=1;tick();cancel=0;
        collect(1,1,ABORTED,1,0);collect(2,9,PROTECTION,0,0);
      end
      4: place(0);
      5: begin
        place(1);collect(1,1,BUS_ERROR,1,4100);place(0);
      end
      default: $fatal(1,"MODE");
    endcase
    if(mode!=4) send(3,int'(lease));
    collect(mode==4 ? 1 : 3,int'(lease),OK,4,0);
    while(!(&halted && idle)) tick();
    for(int h=0;h<8;h++) if(scratch[h/2][h%2]!=64'd256+(64'(h)^4)) $fatal(1,"HANDOFF");
    if(committed!=int'(writes) || committed!=((mode==0 || mode==4) ? 4 : 5) ||
       denials!=(mode==5 ? 1 : 0) || outstanding || accepts!=beats || busy) $fatal(1,"ACCOUNTING");
    $display("RECOVERY_PASS mode=%0d cycles=%0d beats=%0d committed=%0d denials=%0d results=%0d lease=%0d placement=%0d",
      mode,cycle,beats,committed,denials,terminals,lease,generation);
    $finish;
  end
endmodule
