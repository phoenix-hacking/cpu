`timescale 1ns/1ps
module cpu26_memory_tb;
  import cpu26_pkg::*;
  import cpu26_ecc_pkg::*;
  bit clk,rst_n,access,inject,repair_mode;
  always #5 clk=~clk;
  request_t req;
  status_t status;
  report_t record;
  logic [63:0] result;
  logic busy,done,fail,report_valid,pending;
  bit [3:0] index;
  bit [71:0] mask;
  bit [7:0] period;
  logic [31:0] scans,repairs,drops;
  cpu26_ecc_sram_wrap dut(.clk,.rst_n,.run_i(rst_n),.hold_i(0),.access_i(access),
    .maintenance_i(repair_mode),.req_i(req),.status_o(status),.data_o(result),
    .period_i(period),.inject_i(inject),.stuck_i(0),.index_i(index),.mask_i(mask),
    .mbist_i(0),.busy_o(busy),.done_o(done),.fail_o(fail),.event_o(report_valid),
    .report_o(record),.pending_o(pending),.scans_o(scans),.repairs_o(repairs),.drops_o(drops));
  // Independent bit matrix, built by enumerating each parity row.
  function automatic logic [71:0] golden(input logic [63:0] d);
    logic [71:0] w;
    w='0;w[63:0]=d;
    for(int b=0;b<7;b++) begin
      int m;
      m=0;
      for(int p=1;p<=71;p++) if(!(p inside {1,2,4,8,16,32,64})) begin
        if(p[b]) w[64+b]^=d[m];
        m++;
      end
    end
    w[71]=^w[70:0];
    return w;
  endfunction
  function automatic int label_of(int i);
    int n;
    if(i>=64) return i==71 ? 0 : (1<<(i-64));
    n=0;
    for(int j=1;j<=71;j++) if(!(j inside {1,2,4,8,16,32,64})) begin
      if(n==i) return j;
      n++;
    end
    return -1;
  endfunction
  task automatic tick; @(negedge clk);endtask
  task automatic op(input op_t kind,input bit [1:0] addr,input logic [63:0] d,
                    input logic [7:0] be,input status_t expect_status,input logic [63:0] old);
    access=1;repair_mode=kind==REPAIR;req.op=kind;req.addr=addr;req.data=d;req.mask=be;
    #1;
    if(status!=expect_status || result!==old) $fatal(1,"ECC_LEDGER op=%d expected=%d/%h got=%d/%h",kind,expect_status,old,status,result);
    if(report_valid!=(expect_status!=OK) || (report_valid && record.status!=expect_status)) $fatal(1,"REPORT");
    tick();access=0;repair_mode=0;
  endtask
  task automatic flip(input bit [3:0] a,input code_t bits);
    index=a;mask=bits;inject=1;tick();inject=0;
  endtask
  localparam logic [63:0] BASE=64'h9af7_d0ae_03c5_9e1b;
  task automatic systematic;
    bit [7883:0] hits;
    result_t checked;
    logic [63:0] value,next_value;
    logic [7:0] be;
    int count[3];
    for(int path=0;path<3;path++) begin
      count[path]=0;
      for(int a=0;a<72;a++) for(int b=a;b<72;b++) begin
        code_t bits;
        bits=(72'b1<<a)|(72'b1<<b);
        value=BASE ^ (64'(a)<<32) ^ 64'(b);
        if(encode(value)!=golden(value)) $fatal(1,"ENCODE_MATRIX");
        checked=decode(golden(value)^bits);
        if(checked.ce!=(a==b) || checked.ue!=(a!=b) ||
           (a==b && checked.data!=value) ||
           checked.syndrome!=7'(label_of(a) ^ (a==b ? 0 : label_of(b)))) $fatal(1,"ECC_ORACLE");
        op(REPAIR,0,value,'1,OK,0);flip(0,bits);
        be=path==2 ? 8'h5a : 8'hff;next_value=value;
        if(path!=0) for(int i=0;i<8;i++) if(be[i]) next_value[i*8+:8]=~value[i*8+:8];
        op(path==0 ? LOAD : STORE,0,~value,be,a==b ? CORRECTED : POISON,a==b ? value : 0);
        if(a==b) op(LOAD,0,0,0,OK,next_value);
        else begin
          // Even a second upset restoring the encoded bits cannot
          // remove the poison already recorded for this location.
          flip(0,bits);op(LOAD,0,0,0,POISON,0);
        end
        hits[path*2628+a*(145-a)/2+b-a]=1;
        count[path]++;
      end
      if(count[path]!=2628) $fatal(1,"MATRIX");
    end
    $display("CROSS ecc %h",hits);
    $display("V001_PASS cases=7884 corrected=216 contained=7668 paths=3");
  endtask
  task automatic races;
    bit [15:0] hits;
    int cells_seen;
    cells_seen=0;
    for(int phase=0;phase<2;phase++) for(int kind=0;kind<4;kind++) for(int diff=0;diff<2;diff++) begin
      logic [63:0] latest;
      op_t action;
      rst_n=0;period=0;tick();rst_n=1;
      op(STORE,0,BASE,'1,OK,0);op(STORE,1,BASE,'1,OK,0);
      flip(0,1);
      if(kind==3 && diff!=0) flip(1,2);
      action=kind==0 ? STORE : kind==1 ? PROBE : kind==2 ? EVICT : LOAD;
      period=1;
      if(phase!=0) begin
        #1;if(!report_valid || record.status!=CORRECTED) $fatal(1,"MISSED_SCAN");
        tick();if(!pending) $fatal(1,"NO_SNAPSHOT");
      end
      op(action,2'(diff),~BASE,8'h03,(diff==0 || kind==3) ? CORRECTED : OK,BASE);
      if(phase==0 && diff!=0) tick();
      tick();period=0;
      latest=kind==0 && diff==0 ? BASE^64'hffff : BASE;
      if(dut.ram[0]!==golden(latest)) $fatal(1,"STALE_SCRUB");
      if(phase!=0 && ((diff==0 && drops!=1) || (diff!=0 && repairs!=1))) $fatal(1,"ARBITRATION");
      op(LOAD,0,0,0,OK,latest);
      op(LOAD,1,0,0,OK,kind==0 && diff!=0 ? BASE^64'hffff : BASE);
      hits[8*phase+2*kind+diff]=1;
      cells_seen++;
    end
    rst_n=0;tick();rst_n=1;
    flip(0,1);period=1;tick();flip(0,2);tick();period=0;
    if(drops!=1 || repairs!=0) $fatal(1,"SECOND_UPSET");
    op(LOAD,0,0,0,POISON,0);
    $display("CROSS scrub %h",hits);
    $display("V004_PASS races=%0d second_upset=1",cells_seen);
  endtask
  task automatic sweep;
    for(int i=0;i<4;i++) begin
      int latency;
      rst_n=0;period=0;tick();rst_n=1;flip(15,1);
      period=i==0 ? 0 : i==1 ? 1 : i==2 ? 4 : 16;latency=0;
      for(int j=1;j<=512;j++) begin
        tick();
        if(repairs==1 && latency==0) latency=j;
      end
      if(repairs!=32'(i!=0) || (i!=0 && latency!=15*int'(period)+2)) $fatal(1,"SCRUB_BANDWIDTH");
      $display("SCRUB period=%0d cycles=512 scans=%0d repair_latency=%0d",period,scans,latency);
    end
  endtask
  initial begin
    req='0;tick();rst_n=1;
    systematic();races();sweep();
    $finish;
  end
endmodule
