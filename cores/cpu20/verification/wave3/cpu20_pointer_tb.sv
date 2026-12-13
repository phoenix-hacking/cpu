`timescale 1ns/1ps
module cpu20_pointer_tb;
  import cpu20_pkg::*;
  bit clk,rst_n,read,domain,flush,service;
  always #5 clk=~clk;
  config_t cfg;
  hint_t hint;
  logic [3:0] source;
  logic [63:0] value;
  logic continuation,looped,exhausted;
  req_t [2:0] req;
  logic [2:0] valid,grant;
  logic [1:0] pending;
  event_t access;
  pmu_t pmu;
  ages_t ages;
  meta_t [3:0] meta;
  logic [15:0][1:0] counters;
  int checked;
  cpu20_pointer helper(.clk_i(clk),.rst_ni(rst_n),.flush_i(flush),.enabled_i(cfg.engines[3]),
    .read_i(read),.domain_i(domain),.home_i(4'd3),.source_i(source),.value_i(value),
    .version_i(cfg.version),.allowed_i(cfg.normal[domain]&cfg.readable[domain]),
    .hint_o(hint),.continuation_o(continuation),.cycle_o(looped),.exhausted_o(exhausted));
  cpu20_core bank(.clk_i(clk),.rst_ni(rst_n),.home_i(4'd3),.cfg_i(cfg),.flush_i(flush),
    .service_i(service),.valid_i(valid),.grant_o(grant),.req_i(req),.hint_i(hint),
    .event_o(access),.pmu_o(pmu),.ages_o(ages),.meta_o(meta),.table_o(counters),.pending_o(pending));

  task automatic step();
    @(negedge clk);
    if(pmu.issued!=pmu.installed+pmu.late+pmu.canceled+$countones(pending))
      $fatal(1,"W20_HELPER_ACCOUNT");
  endtask
  task automatic cold();
    rst_n=0;read=0;domain=0;service=0;flush=0;valid=0;req='0;
    cfg='0;cfg.normal='1;cfg.readable='1;cfg.engines=8;cfg.ship=1;
    repeat(2) step();rst_n=1;step();
  endtask
  function automatic logic [63:0] addr(int tag);
    return 64'h80001030+64'(256*tag);
  endfunction
  task automatic point(int src,logic [63:0] ptr,bit follow,cyclic,limit,legal,full);
    source=4'(src);value=ptr;read=1;#1;
    if(continuation!=follow || looped!=cyclic || exhausted!=limit || hint.valid!=legal ||
       access.issued!=(legal && !full) || access.blocked!=(legal && full) ||
       (legal && (hint.address!=ptr || hint.domain!=domain || hint.version!=cfg.version ||
        access.producer!=3 || access.candidate!=ptr[11:8]))) $fatal(1,"W20_HELPER src=%d target=%h",src,ptr);
    checked++;step();read=0;
  endtask
  task automatic chains();
    for(int c=0;c<16;c++) begin
      bit follow,cycle,full,revoke;
      {follow,cycle,full,revoke}=4'(c);cold();
      if(follow) begin point(1,addr(2),0,0,0,1,0);service=1;step();service=0;end
      if(full) begin
        domain=1;point(5,addr(6),0,0,0,1,0);point(6,addr(7),1,0,0,1,0);domain=0;
      end
      if(revoke) cfg.readable[0][cycle ? 2 : 9]=0;
      point(2,addr(cycle ? 2 : 9),follow,cycle,0,!cycle && !revoke,full);
      flush=1;service=1;step();
      if(pending!=0 || pmu.installed!=32'(follow)) $fatal(1,"W20_HELPER_FLUSH");
      $display("W20_CELL pointer_%0d",c);
    end
    cold();point(1,addr(2),0,0,0,1,0);point(2,addr(3),1,0,0,1,0);
    point(3,addr(4),1,0,1,0,1);
    cold();point(1,addr(2),0,0,0,1,0);point(2,addr(1),1,1,0,0,0);
    cfg.version++;step();
    point(2,addr(4),0,0,0,1,0);cfg.version++;step();
    point(4,addr(5),0,0,0,1,0);
    point(8,addr(7)+1,0,0,0,0,0);
    point(8,addr(7)+16,0,0,0,0,0);
    point(8,addr(7)+4096,0,0,0,0,0);
    cfg.normal[0][8]=0;point(8,addr(7),0,0,0,0,0);
  endtask
  task automatic demand(int tag,bit write);
    req='0;req[0].tag=4'(tag);valid=1;
    if(write) begin req[0].mask='1;req[0].data=128'habcdef012345;end
    #1;
    if(grant!=1 || !access.valid || access.prefetch ||
       (!write && tag==15 && (!access.hit || access.old_data!=128'habcdef012345)))
      $fatal(1,"W20_RETENTION");
    step();valid=0;
  endtask
  task automatic transitions();
    // An active line with pending training and one speculative owner.
    // Kill it via flush or version. Vary simultaneous service and disable.
    for(int c=0;c<32;c++) begin
      logic [15:0][1:0] snapshot;
      int producer;
      cold();producer=c%4;cfg.engines=4'd1<<producer;
      demand(15,1);
      case(producer)
        0: demand(2,0);
        1: begin demand(1,0);demand(3,0);demand(5,0);end
        2: begin
          demand(1,0);demand(4,0);
          // Remove the old successor while keeping its history.
          valid=4;req[2].tag=4;req[2].invalidate=1;step();valid=0;
          demand(1,0);
        end
        3: point(2,addr(9),0,0,0,1,0);
      endcase
      if(pmu.issued!=1 || $countones(pending)!=1) $fatal(1,"W20_PRODUCER %0d",producer);
      snapshot=counters;
      if(c[2]) flush=1;else cfg.version++;
      if(c[3]) cfg.engines=0;
      service=c[4];step();
      flush=0;service=1;cfg.engines=4'd1<<producer;repeat(4) step();
      if(pending!=0 || pmu.installed!=0 || pmu.canceled!=1 || counters!=snapshot)
        $fatal(1,"W20_LATE_FILL");
      demand(15,0);$display("W20_CELL policy_%0d",c);
    end
    cold();point(3,addr(9),0,0,0,1,0);
    cfg.readable[0][9]=0;service=1;step();
    if(pmu.canceled!=1 || pmu.installed!=0) $fatal(1,"W20_LATE_REVOKE");
  endtask
  initial begin
    chains();transitions();
    $display("W20_HELPER checked=%0d chains=16 transitions=32",checked);
    $finish;
  end
endmodule
