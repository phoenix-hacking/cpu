`timescale 1ns/1ps
module cpu17_vector_tb;
  import cpu16_pkg::*;
  import cpu17_pkg::beat_t;
  import cpu17_pkg::beat_result_t;
  localparam int CONFIG=0,MASK=1,FILL=2,FP=3,ADD_INT=4,FAULT=5,RETRY=6,STORE=7;
  bit clk,rst_n;
  always #5 clk=~clk;
  logic [1:0] valid,ready,done,consume,req,rv,rr,stale,grant;
  command_t cmd[2];
  completion_t result[2];
  request_t access_data[2];
  response_t rsp[2],pending_rsp[2];
  beat_t beat[2];
  beat_result_t math;
  logic lane_conflict,bank_conflict;
  logic [15:0] vl[2],start[2];
  logic [63:0] vtype[2],observed[2][2][64];
  cpu17_lanes shared_lanes(.clk_i(clk),.rst_ni(rst_n),.beat_i(beat),.grant_o(grant),
    .result_o(math),.lane_conflict_o(lane_conflict),.bank_conflict_o(bank_conflict));
  for(genvar h=0;h<2;h++) begin: context_bank
    cpu17_vector unit(.clk_i(clk),.rst_ni(rst_n),.beat_o(beat[h]),.beat_i(math),.beat_grant_i(grant[h]),
      .cmd_valid_i(valid[h]),.cmd_ready_o(ready[h]),.cmd_i(cmd[h]),
      .done_valid_o(done[h]),.done_ready_i(consume[h]),.done_o(result[h]),
      .req_valid_o(req[h]),.req_ready_i(1'b1),.req_o(access_data[h]),
      .rsp_valid_i(rv[h]),.rsp_ready_o(rr[h]),.rsp_i(rsp[h]),.stale_o(stale[h]),
      .vtype_o(vtype[h]),.vl_o(vl[h]),.vstart_o(start[h]));
    assign observed[h]=unit.vrf;
  end
  int seed,epoch,trials,victim,fault_at,regnum[2],masked,beats[2],held[2];
  bit lanepair,bankpair,same_reg,saw_lane,saw_bank,saw_fault,saw_retry,sibling_after;
  logic [7:0] mask;
  logic [31:0] model[2][8],fp_model[2][8];
  function automatic logic [31:0] source(int phase,h,i);
    if(phase==MASK) return i==0 ? 32'(mask) : 0;
    if(phase==FILL) begin
      if(i==(h==0 ? 0 : masked)) return 32'h7f800001; // signaling NaN
      return h==0 ? 32'h3f800000 : 32'h40000000;
    end
    // Distinct data on retry exposes an incorrect rewrite of the prefix.
    return 32'(100000*phase+1000*h+17*i+seed);
  endfunction
  function automatic logic [31:0] element(int h,r,i);
    return observed[h][(i/2)%2][2*r+i/4][32*(i%2)+:32];
  endfunction
  function automatic logic [31:0] instruction(int phase,h);
    case(phase)
      CONFIG:return {2'b11,10'd16,5'd8,3'd7,5'd3,7'h57};
      MASK:return {7'd1,5'd0,5'd1,3'd6,5'd0,7'h07};
      FP:return {6'd0,1'b0,5'(regnum[h]),5'(regnum[h]),3'd1,5'd10,7'h57};
      ADD_INT:return {6'd0,1'b0,5'(regnum[h]),5'(3+h),3'd3,5'(regnum[h]),7'h57};
      RETRY:if(h!=victim) return {6'd0,1'b1,5'(regnum[h]),5'd2,3'd3,5'(regnum[h]),7'h57};
            else return {7'd0,5'd0,5'd1,3'd6,5'(regnum[h]),7'h07};
      default:return {6'd0,phase!=FAULT,5'd0,5'd1,3'd6,5'(regnum[h]),phase==STORE ? 7'h27 : 7'h07};
    endcase
  endfunction
  task automatic phase_run(int phase);
    int ticks,next_index[2];
    bit [1:0] launched,pending;
    bit [7:0] seen[2];
    ticks=0;launched=0;pending=0;consume=0;rv=0;
    for(int h=0;h<2;h++) begin
      seen[h]=0;
      next_index[h]=phase==RETRY && h==victim ? fault_at : 0;
      cmd[h]='{epoch:32'(epoch),tag:64'(phase+1),pc:64'h80001000,insn:instruction(phase,h),
               rs1:64'h1000+64'(h)*256,default:'0};
    end
    while(done!=3) begin
      valid=~launched;
      if(!lanepair && (phase==FP || phase==ADD_INT) && !done[0]) valid[1]=0;
      for(int h=0;h<2;h++) if(!rv[h] && pending[h] && (bankpair || !rv[1-h]) &&
        // Give hart 0 the first uncontested mask write on half the runs.
        // Its second word element then collides with hart 1's first.
        !(bankpair && victim==0 && phase==MASK && h==1 &&
          pending_rsp[h].id.element==0 && next_index[0]<2)) begin
        rv[h]=1;
        rsp[h]=pending_rsp[h];
      end
      @(posedge clk);
      launched|=valid & ready;
      if(lane_conflict) saw_lane=1;
      if(bank_conflict) saw_bank=1;
      if((bank_conflict || lane_conflict) && !$onehot(grant)) $fatal(1,"CPU17_BEAT_EXCLUSION");
      for(int h=0;h<2;h++) begin
        if(beat[h].math && grant[h]) beats[h]++;
        if(rv[h] && !rr[h]) held[h]++;
        if(stale[h]) $fatal(1,"CPU17_BEAT_STALE");
        if(rv[h] && rr[h]) begin
          if(!pending[h] || rsp[h]!==pending_rsp[h]) $fatal(1,"CPU17_BEAT_HELD");
          pending[h]=0;
          if(rsp[h].fault) saw_fault=1;
          if(phase==FAULT && h!=victim && saw_fault) sibling_after=1;
        end
        if(req[h]) begin
          request_t x;
          int i;
          bit bad;
          x=access_data[h];i=int'(x.id.element);
          if((phase==FAULT || phase==RETRY) && next_index[h]==masked) next_index[h]++;
          if(i>=8 || pending[h] || i!=next_index[h] || seen[h][i] ||
             x.id.tag!=cmd[h].tag || x.id.epoch!=epoch || x.id.field!=0 ||
             x.write!=(phase==STORE) || x.size!=2 || x.addr!=cmd[h].rs1+64'(i)*4 ||
             !(phase inside {MASK,FILL,FAULT,RETRY,STORE}) || (phase==RETRY && h!=victim))
            $fatal(1,"CPU17_BEAT_IDENTITY phase=%d h=%d e=%d",phase,h,i);
          if(phase==STORE && x.data!=64'(model[h][i])) $fatal(1,"CPU17_BEAT_STORE");
          if(phase==RETRY && i==fault_at) saw_retry=1;
          seen[h][i]=1;next_index[h]++;
          bad=phase==FAULT && h==victim && i==fault_at;
          pending_rsp[h]='{id:x.id,data:64'(source(phase,h,i)),fault:bad,cause:6'd5};
          pending[h]=1;
        end
      end
      @(negedge clk);
      rv&=pending;
      if(++ticks>90) $fatal(1,"CPU17_VECTOR_PROGRESS phase=%d",phase);
    end
    valid=0;
    for(int h=0;h<2;h++) begin
      bit fault;
      logic [7:0] wanted;
      fault=phase==FAULT && h==victim;
      case(phase)
        MASK,FILL,STORE:wanted='1;
        FAULT:wanted=fault ? (mask & (8'hff>>(7-fault_at))) : mask;
        RETRY:wanted=h==victim ? (mask & (8'hff<<fault_at)) : 0;
        default:wanted=0;
      endcase
      if(seen[h]!=wanted || pending[h] || !launched[h] || result[h].tag!=cmd[h].tag ||
         result[h].epoch!=epoch || result[h].pc!=cmd[h].pc || result[h].trap!=fault ||
         result[h].fflags!=(phase==FP && h==0 ? 16 : 0) || start[h]!=(fault ? 16'(fault_at) : 0) ||
         vl[h]!=8 || vtype[h]!=16 || (fault && (result[h].cause!=5 ||
         result[h].tval!=cmd[h].rs1+64'(fault_at)*4)))
        $fatal(1,"CPU17_VECTOR_CONTEXT phase=%d h=%d seen=%x wanted=%x flags=%h start=%d",phase,h,seen[h],wanted,result[h].fflags,start[h]);
      for(int i=0;i<8;i++) begin
        case(phase)
          FILL:model[h][i]=source(FILL,h,i);
          FP:if(mask[i]) fp_model[h][i]=h==0 && i==0 ? 32'h7fc00000 : h==0 ? 32'h40000000 : 32'h40800000;
          ADD_INT:if(mask[i]) model[h][i]+=3+h;
          FAULT:if(mask[i] && (!fault || i<fault_at)) model[h][i]=source(FAULT,h,i);
          RETRY:if(h!=victim) model[h][i]+=2;
                else if(mask[i] && i>=fault_at) model[h][i]=source(RETRY,h,i);
          default:;
        endcase
        if(element(h,regnum[h],i)!==model[h][i] || element(h,10,i)!==fp_model[h][i])
          $fatal(1,"CPU17_VECTOR_ELEMENT phase=%d h=%d i=%d expected=%h seen=%h",phase,h,i,model[h][i],element(h,regnum[h],i));
      end
    end
    consume=3;
    @(negedge clk);
    consume=0;
  endtask
  initial begin
    if(!$value$plusargs("SEED=%d",seed)) seed=17;
    for(int scenario=0;scenario<16;scenario++) for(int index=1;index<=7;index++) begin
      victim=int'(scenario[3]);same_reg=scenario[2];lanepair=scenario[1];bankpair=scenario[0];
      fault_at=index;masked=index==7 ? 6 : 7;mask=8'hff ^ (8'd1<<masked);
      regnum[0]=8;regnum[1]=same_reg ? 8 : 9;
      rst_n=0;epoch=seed+trials;
      saw_lane=0;saw_bank=0;saw_fault=0;saw_retry=0;
      for(int h=0;h<2;h++) for(int i=0;i<8;i++) begin model[h][i]=0;fp_model[h][i]=0;end
      repeat(2) @(negedge clk);
      rst_n=1;
      for(int p=CONFIG;p<=STORE;p++) phase_run(p);
      if(saw_lane!=lanepair || saw_bank!=bankpair || !saw_fault || !saw_retry)
        $fatal(1,"CPU17_VECTOR_CROSS");
      $display("CPU17_CELL V006.h%0d.same%0b.lane%0b.bank%0b.fault%0d.dirty11 1",victim,same_reg,saw_lane,saw_bank,index);
      trials++;
    end
    if(!sibling_after || held[0]==0 || held[1]==0 || beats[0]==0 || beats[1]==0)
      $fatal(1,"CPU17_VECTOR_COVERAGE sibling=%b holds=%d,%d beats=%d,%d",sibling_after,held[0],held[1],beats[0],beats[1]);
    $display("CPU17_VECTOR_PASS seed=%0d trials=%0d math=%0d,%0d holds=%0d,%0d",seed,trials,beats[0],beats[1],held[0],held[1]);
    $finish;
  end
endmodule
