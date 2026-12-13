`timescale 1ns/1ps
// Saturate the actual arithmetic and memory arbiters. The fetch scheduler
// sees two constantly ready services. Counts below come only from grants.
module cpu17_service_tb;
  import cpu08_pkg::*;
  import cpu17_pkg::*;
  bit clk,rst_n,drive,bus_ready,rv,valid,rr,stale;
  always #5 clk=~clk;
  logic [1:0] fetched,admit,returned,occupied,take;
  logic [FU_COUNT-1:0] ready[2],reserved[2];
  logic [PORTS-1:0] grant[2];
  issue_t issue[2][FU_COUNT];
  result_t response[2][FU_COUNT],serial[2];
  cpu05_pkg::mem_req_t local_req[2];
  cpu05_pkg::mem_rsp_t local_rsp[2];
  request_t req;
  response_t rsp;
  int unsigned seed,epoch;
  int tick,grants[7][2],age[7][2],longest[7][2],returns[5][2],dual;
  beat_t vector_req[2];
  logic [1:0] vgrant;
  logic lane_conflict,bank_conflict;
  cpu17_lanes lanes(.clk_i(clk),.rst_ni(rst_n),.beat_i(vector_req),.grant_o(vgrant),
    .lane_conflict_o(lane_conflict),.bank_conflict_o(bank_conflict));
  cpu17_fetch frontend(.round_robin_i(1'b0),.clk_i(clk),.rst_ni(rst_n),.occupancy_i('{4'd2,4'd6}),
    .eligible_i({2{drive}}),.grant_o(fetched));
  cpu17_execution cluster(.clk_i(clk),.rst_ni(rst_n),.epoch_i(epoch),.issue_i(issue),
    .grant_o(grant),.serial_fire_i('0),.serial_i(serial),.serial_ready_o(),
    .result_o(response),.ready_i(ready),.reserved_o(reserved),.owner_o());
  cpu17_memory memory(.clk_i(clk),.rst_ni(rst_n),.epoch_i(epoch),
    .valid_i({2{drive}}),.grant_o(admit),.req_i(local_req),.returned_o(returned),
    .take_i(take),.rsp_o(local_rsp),.valid_o(valid),.ready_i(bus_ready),.req_o(req),
    .rsp_valid_i(rv),.rsp_ready_o(rr),.rsp_i(rsp),.stale_o(stale),.occupied_o(occupied));

  function automatic issue_t operand(int p,h,n);
    issue_t x;
    x='0;
    x.valid=1;
    x.token=64'(n)*8+64'(p)+64'(seed);
    x.uop.length=4;
    x.uop.pc=64'h80000000+64'(n)*4;
    x.operand[0]=64'(h+2);
    x.operand[1]=64'd3;
    case(p)
      FU_MDU:begin x.uop.kind=OP_MDU;x.uop.insn=32'h022081b3;end // mul
      FU_FP:begin
        x.uop.kind=OP_FP;x.uop.insn=32'h002081d3;x.uop.destination_fp=1;
        x.operand[0]=h==0 ? 64'hffffffff3f800000 : 64'hffffffff40000000;
        x.operand[1]=x.operand[0];
      end
      default:x.uop.insn=32'h00508193;
    endcase
    return x;
  endfunction
  function automatic logic [63:0] answer(int p,h);
    case(p)
      FU_MDU:return 64'(h+2)*3;
      FU_FP:return h==0 ? 64'hffffffff40000000 : 64'hffffffff40800000;
      default:return 64'(h+2)+5;
    endcase
  endfunction
  // Service bound in clocks for this stimulus, derived from the two-turn
  // bound plus credit release, not a wall-clock watchdog.
  function automatic int bound(int p);
    case(p)
      FU_MDU:return 2*68+5;
      4:return 2*(4+9+4);
      5,6:return 2;
      default:return 2*3+5;
    endcase
  endfunction
  task automatic service(int p,h,bit won);
    if (drive) begin
      age[p][h]++;
      if(age[p][h]>longest[p][h]) longest[p][h]=age[p][h];
      if(age[p][h]>bound(p)) $fatal(1,"CPU17_SERVICE_GAP port=%d h=%d",p,h);
      if(won) begin grants[p][h]++;age[p][h]=0;end
    end
  endtask

  bit pending[2];
  int due[2];
  response_t replies[2];
  logic [63:0] next_ticket;
  initial begin
    if (!$value$plusargs("SEED=%d",seed)) seed=17;
    epoch=seed+3;
    repeat(4) @(negedge clk);
    rst_n=1;
    for(tick=0;tick<1800;tick++) begin
      drive=tick<1600;
      bus_ready=tick%4==3;
      rv=0;
      for(int h=0;h<2;h++) begin
        vector_req[h]='0;
        vector_req[h].math=drive && tick<800;
        vector_req[h].load_banks=drive && tick>=800 ? 1 : 0;
        take[h]=(tick+h)%4==0;
        local_req[h]='{kind:cpu05_pkg::MEM_READ,id:16'(grants[4][h]),addr:64'h80000000+64'(h*8),default:'0};
        if(!rv && pending[h] && due[h]<=tick) begin
          rv=1;
          rsp=replies[h];
        end
        for(int p=0;p<PORTS;p++) begin
          issue[h][p]=drive ? operand(p,h,grants[p][h]) : '0;
          ready[h][p]=(tick+p+h)%4==0;
        end
      end
      @(posedge clk);
      if(rv) begin
        if(!rr || stale) $fatal(1,"CPU17_SERVICE_REPLY");
        pending[rsp.owner.hart]=0;
      end
      if(valid && bus_ready) begin
        int h;
        h=int'(req.owner.hart);
        if(pending[h] || req.owner.ticket!=next_ticket || req.owner.epoch!=epoch ||
           req.owner.local_id!=16'(returns[4][h]) || req.payload.id!=req.owner.local_id ||
           req.payload.addr!=64'h80000000+64'(h*8)) $fatal(1,"CPU17_SERVICE_MEMORY_ID");
        replies[h]='{owner:req.owner,payload:'{id:req.payload.id,rdata:64'(h+1),default:'0}};
        due[h]=tick+(h==0 ? 8 : 3);
        pending[h]=1;
        next_ticket++;
      end
      if ((|grant[0]) && (|grant[1])) dual++;
      for(int h=0;h<2;h++) begin
        if(drive && (lane_conflict!=(tick<800) || bank_conflict!=(tick>=800) ||
           !$onehot(vgrant))) $fatal(1,"CPU17_VECTOR_SERVICE");
        service(6,h,vgrant[h]);
        service(5,h,fetched[h]);
        service(4,h,admit[h]);
        if (returned[h] && take[h]) begin
          if(local_rsp[h].rdata!=64'(h+1) || local_rsp[h].id!=16'(returns[4][h]))
            $fatal(1,"CPU17_SERVICE_MEMORY_DATA");
          returns[4][h]++;
        end
        for(int p=0;p<PORTS;p++) begin
          service(p,h,grant[h][p]);
          if (response[h][p].valid && ready[h][p]) begin
            issue_t x;
            x=operand(p,h,returns[p][h]);
            if (response[h][p].token!=x.token || response[h][p].fault ||
                response[h][p].value!==answer(p,h)) $fatal(1,"CPU17_SERVICE_DATA");
            returns[p][h]++;
          end
        end
      end
      @(negedge clk);
    end
    if ((|occupied) || (|reserved[0]) || (|reserved[1]) || dual==0)
      $fatal(1,"CPU17_SERVICE_DRAIN");
    for(int p=0;p<7;p++) for(int h=0;h<2;h++) begin
      if(grants[p][h]<10 || (p<5 && returns[p][h]!=grants[p][h]))
        $fatal(1,"CPU17_SERVICE_BALANCE");
      $display("CPU17_CELL V005.port%0d.continuous.finite.hart%0d %0d",p,h,grants[p][h]);
      $display("CPU17_GAP port=%0d hart=%0d longest=%0d bound=%0d",p,h,longest[p][h],bound(p));
    end
    $display("CPU17_SERVICE_PASS seed=%0d contended=1600 dual=%0d",seed,dual);
    $finish;
  end
endmodule
