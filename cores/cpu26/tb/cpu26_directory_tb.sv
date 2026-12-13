`timescale 1ns/1ps
module cpu26_directory_tb;
  import cpu22_pkg::*;
  import cpu05_pkg::*;
  bit clk,rst_n,valid,reply;
  always #5 clk=~clk;
  bit [71:0] damage;
  bit [2:0] parity_damage;
  bit [3:0] returns;
  logic free_home,flushed,mem_valid,probing,corrected,stop;
  line_id_t snoop_id,error_id;
  logic [3:0] snoop,owed,acks,dirty,copies;
  event_t ev;
  packet_t job;
  counters_t pmu;
  transfer_t transfer;
  int grants,fixes;
  localparam logic [63:0] NEWEST=64'ha739b1548f12cdef;
  cpu22_global_dir #(.T(4),.HOME(2)) dut(.clk,.rst_n,.valid_i(valid),.free_o(free_home),
    .packet_i(job),.sc_ok_i(1),.flush_i(0),.flushed_o(flushed),
    .progress_i('1),.return_i(returns),.turn_i(1),.snoop_o(snoop),.snoop_line_o(snoop_id),
    .mem_valid_o(mem_valid),.mem_ready_i(1),.mem_o(transfer),.reply_i(reply),.data_i(128'h25),
    .event_o(ev),.pmu_o(pmu),.pending_o(owed),.acks_o(acks),.dirty_o(dirty),
    .copies_o(copies),.probing_o(probing),.code_xor_i(damage),.parity_xor_i(parity_damage),
    .corrected_o(corrected),.stop_o(stop),.error_line_o(error_id));
  bit [31:0] flips;
  logic [31:0] guarded;
  bit active,we;
  logic bad;
  cpu26_parity_wrap meta(.clk,.rst_n,.valid_i(active),.write_i(we),
    .data_i(32'h12345678),.xor_i(flips),.data_o(guarded),.bad_o(bad));
  always @(posedge clk) begin
    reply<=mem_valid && rst_n;
    if(!rst_n) begin grants<=0;fixes<=0;end
    else begin
      if(ev.valid) grants<=grants+1;
      if(corrected) fixes<=fixes+1;
      if(stop && (ev.valid || mem_valid)) $fatal(1,"POISON_GRANT");
    end
  end
  task automatic step;@(negedge clk);endtask
  task automatic submit(int src,mem_kind_t kind);
    job='0;job.tile=6'(src);job.src=2'(src);job.home=2;job.mc=2;
    job.req.payload.addr=64'h80800000;
    job.req.payload.kind=kind;job.req.payload.wdata=NEWEST;job.req.payload.wstrb='1;
    if(!free_home) $fatal(1,"HOME_BUSY");
    valid=1;step();valid=0;
  endtask
  task automatic populate(int src,bit modified);
    damage=0;parity_damage=0;returns='1;rst_n=0;step();rst_n=1;#1;
    submit(src,modified ? MEM_WRITE : MEM_READ);
    while(!ev.valid) step();
    if(ev.failed || ev.before_data!=128'h25 || ev.after_data[63:0]!=(modified ? NEWEST : 64'h25))
      $fatal(1,"INSTALL");
    step();
  endtask
  task automatic parity;
    bit [1055:0] hits;
    int bins_seen;
    rst_n=0;step();rst_n=1;we=1;step();we=0;bins_seen=0;
    for(int a=0;a<2;a++) for(int i=0;i<32;i++) for(int j=i;j<32;j++) begin
      active=a[0];flips=(32'b1<<i)|(32'b1<<j);#1;
      if(bad!=(active && i==j) || guarded!=((!active || i==j) ? 0 : (32'h12345678^flips)))
        $fatal(1,"PARITY_LIMIT");
      hits[a*528+i*(65-i)/2+j-i]=1;
      bins_seen++;
    end
    $display("CROSS parity %h",hits);
    $display("V002_PASS cases=%0d odd_active=32 even_active=496 inactive=528",bins_seen);
  endtask
  task automatic coherence;
    bit [287:0] hits;
    int cases_seen,stops;
    cases_seen=0;stops=0;
    for(int owner=0;owner<4;owner++) for(int reader=0;reader<4;reader++)
      for(int dirty_line=0;dirty_line<=1;dirty_line++) for(int kind=0;kind<3;kind++)
        for(int weight=0;weight<3;weight++) begin
          populate(owner,dirty_line[0]);
          damage=weight==0 ? 0 : weight==1 ? 1 : 3;
          submit(reader,kind==0 ? MEM_READ : kind==1 ? MEM_WRITE : MEM_AMO);
          while(!ev.valid && !stop) step();
          if(weight==2) begin
            if(!stop || error_id!=20'h80000) $fatal(1,"UE_MISSING");
            step();damage=0;
            repeat(6) begin
              if(!stop || free_home || grants!=1 || (dirty_line!=0 && dirty!=(4'b1<<owner)))
                $fatal(1,"LOST_AUTHORITY");
              step();
            end
            stops++;
          end else begin
            if(stop || ev.failed || ev.before_data[63:0]!=(dirty_line!=0 ? NEWEST : 64'h25) ||
               fixes!=weight || ev.pkt!=job) $fatal(1,"STALE_REFILL");
            if(kind==2 && ev.after_data[63:0]!=(dirty_line!=0 ? NEWEST : 64'h25)+NEWEST) $fatal(1,"AMO");
            step();
          end
          hits[(((owner*4+reader)*2+dirty_line)*3+kind)*3+weight]=1;
          cases_seen++;
        end
    $display("CROSS authority %h",hits);
    $display("V003_PASS cells=%0d contained=%0d dirty_and_clean=1",cases_seen,stops);
  endtask
  task automatic metadata;
    bit [191:0] hits;
    int cells_seen;
    cells_seen=0;
    for(int site=0;site<3;site++) for(int phase=0;phase<4;phase++)
      for(int owner=0;owner<4;owner++) for(int reader=0;reader<4;reader++) begin
        populate(owner,1);
        if(phase!=0) begin
          returns=0;submit(reader,MEM_READ);
          if(phase>=2) begin
            while(!probing) step();
            repeat(3) step();
            if(phase==3) begin returns='1;#1;if(!(|acks)) $fatal(1,"ACK_MISSING");end
          end
        end
        parity_damage=3'b1<<site;#1;
        if(!stop || ev.valid) $fatal(1,"PARITY_MISSED");
        step();parity_damage=0;returns='1;
        repeat(3) begin
          if(!stop || grants!=1 || dirty!=(4'b1<<owner) || copies!=(4'b1<<owner)) $fatal(1,"METADATA_ESCAPE");
          step();
        end
        hits[((site*4+phase)*4+owner)*4+reader]=1;
        cells_seen++;
      end
    $display("CROSS metadata %h",hits);
    $display("V006_PASS cells=%0d sites=3 phases=4 pairs=16",cells_seen);
  endtask
  `include "tb/cpu26_directory_faults.svh"
  initial begin parity();coherence();metadata();actual_storage();stored_data();$finish;end
  initial #1000000 $fatal(1,"WATCHDOG");
endmodule
