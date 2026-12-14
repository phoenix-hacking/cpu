`timescale 1ns/1ps
// Production CPU6 MMU boundary qualification. Ordered PTE writes and a delayed
// IPI/SFENCE service are environmental inputs. Full-core program execution and
// selective SFENCE instruction decoding are checked in the platform campaign.
module cpu06_backlog4_mmu_tb;
  import cpu05_pkg::*;
  /* verilator lint_off BLKSEQ */
  localparam bit [63:0] ROOT=64'h80004000,OLD_L1=64'h80005000,OLD_L0=64'h80006000;
  localparam bit [63:0] NEW_L1=64'h80009000,NEW_L0=64'h8000a000;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  bit rst_n=0;
  logic [1:0] request_valid,request_ready,result_valid,result_ready,sfence;
  logic [1:0] walk_valid,walk_ready,response_valid,response_ready,fault;
  logic [63:0] va[2],pa[2],cause[2],hits[2],walks[2],restarts[2];
  csr_state_t csr[2];mem_req_t request[2];mem_rsp_t response[2];
  logic [2:0] observed_state[2];logic [1:0] observed_level[2];
  bit pending[2];bit [63:0] saved_word[2];int delay_left[2];
  bit updated,release_hold;
  int target,scope_kind,global_kind,asid_kind,page_kind,phase,ipi_kind;
  int unsigned cycles,checks,requests[2],cases_done,all_checks,all_requests,limit=0;
  int unsigned seed=1,max_delay=7;
  bit corrupt_translation;

  for(genvar h=0;h<2;h++)begin: harts
    cpu05_mmu dut(.clk_i(clk),.rst_ni(rst_n),.valid_i(request_valid[h]),.ready_o(request_ready[h]),
      .va_i(va[h]),.store_i(1'b0),.execute_i(1'b0),.privilege_i(PRIV_U),.csr_i(csr[h]),
      .sfence_i(sfence[h]),.valid_o(result_valid[h]),.ready_i(result_ready[h]),
      .pa_o(pa[h]),.fault_o(fault[h]),.cause_o(cause[h]),.mem_valid_o(walk_valid[h]),
      .mem_ready_i(walk_ready[h]),.mem_req_o(request[h]),.mem_valid_i(response_valid[h]),
      .mem_ready_o(response_ready[h]),.mem_rsp_i(response[h]),
      .hits_o(hits[h]),.walks_o(walks[h]),.restarts_o(restarts[h]));
    assign observed_state[h]=3'(dut.state);
    assign observed_level[h]=dut.level;
  end

  task automatic require(input bit ok,input string diagnostic);
    checks++;if(!ok)$fatal(1,"%s",diagnostic);
  endtask
  function automatic int page_number();return page_kind==0?1:7;endfunction
  function automatic int asid_number();return asid_kind==0?0:37;endfunction
  function automatic int ipi_delay();case(ipi_kind)0:return 0;1:return 3;default:return 11;endcase endfunction
  function automatic bit [63:0] old_pa();return 64'h90000000+64'(page_number())*4096+64'h128;endfunction
  function automatic bit [63:0] new_pa();return 64'ha0000000+64'(page_number())*4096+64'h128;endfunction
  function automatic bit [63:0] table_word(input bit [63:0] address);
    if(address==ROOT+8)return (((updated?NEW_L1:OLD_L1)>>12)<<10)|1;
    if(address==OLD_L1)return ((OLD_L0>>12)<<10)|(global_kind==2?64'h21:64'h1);
    if(address==NEW_L1)return ((NEW_L0>>12)<<10)|(global_kind==2?64'h21:64'h1);
    if(address==OLD_L0+64'(page_number())*8)return ((old_pa()>>12)<<10)|(global_kind==1?64'hf7:64'hd7);
    if(address==NEW_L0+64'(page_number())*8)return ((new_pa()>>12)<<10)|(global_kind==1?64'hf7:64'hd7);
    return 0;
  endfunction
  function automatic bit phase_now(input int h);
    case(phase)
      1:return observed_state[h]==1&&observed_level[h]==2;
      2:return observed_state[h]==2&&observed_level[h]==2;
      3:return observed_state[h]==1&&observed_level[h]==1;
      4:return observed_state[h]==2&&observed_level[h]==1;
      5:return observed_state[h]==1&&observed_level[h]==0;
      6:return observed_state[h]==2&&observed_level[h]==0;
      7:return result_valid[h];
      default:return request_ready[h];
    endcase
  endfunction
  always @(negedge clk)begin
    for(int h=0;h<2;h++)
      walk_ready[h]=rst_n&&!pending[h]&&!response_valid[h]&&
        !(h==target&&!release_hold&&phase inside {1,3,5}&&phase_now(h));
  end
  always @(posedge clk)begin
    if(!rst_n)begin
      cycles=0;response_valid<=0;
      for(int h=0;h<2;h++)begin pending[h]=0;response[h]<='0;requests[h]=0;end
    end else begin
      cycles++;
      if(cycles>2000)$fatal(1,"CPU06_B4_MMU_WATCHDOG phase=%0d state=%0d level=%0d",phase,observed_state[target],observed_level[target]);
      for(int h=0;h<2;h++)begin
        if(response_valid[h]&&response_ready[h])response_valid[h]<=0;
        if(walk_valid[h]&&walk_ready[h])begin
          require(h==target&&!pending[h],"CPU06_B4_MMU_REQUEST_OWNER");
          require(request[h].kind==MEM_READ&&request[h].size==3&&!request[h].instruction,"CPU06_B4_MMU_WALK_REQUEST");
          pending[h]=1;saved_word[h]=table_word(request[h].addr);
          delay_left[h]=max_delay==0?0:int'((cycles+seed)% (max_delay+1));requests[h]++;
        end else if(pending[h]&&!response_valid[h]&&
                    !(h==target&&!release_hold&&phase inside {2,4,6}&&phase_now(h)))begin
          if(delay_left[h]!=0)delay_left[h]--;
          else begin response[h]<='0;response[h].rdata<=saved_word[h];response_valid[h]<=1;pending[h]=0;end
        end
      end
    end
  end
  task automatic issue;
    while(!request_ready[target])@(negedge clk);
    request_valid[target]=1;@(negedge clk);request_valid[target]=0;
  endtask
  task automatic take(input bit [63:0] expected,input bit new_mapping);
    bit [63:0] actual;
    wait(result_valid[target]);@(negedge clk);
    actual=pa[target];if(new_mapping&&corrupt_translation)actual^=4096;
    require(!fault[target]&&cause[target]==0,"CPU06_B4_MMU_UNEXPECTED_FAULT");
    require(actual==expected,new_mapping?"CPU06_B4_MMU_NEW_MAPPING":"CPU06_B4_MMU_OLD_MAPPING");
    result_ready[target]=1;@(negedge clk);result_ready[target]=0;
    require(request_ready[target],"CPU06_B4_MMU_OUTPUT_DRAINED");
  endtask
  task automatic one_case;
    bit [63:0] previous_hits,previous_walks;
    int phase_state,phase_level;
    @(negedge clk);rst_n=0;request_valid=0;result_ready=0;sfence=0;checks=0;updated=0;release_hold=0;
    for(int h=0;h<2;h++)begin
      csr[h]='0;csr[h].privilege=PRIV_U;csr[h].pmpcfg[0]=8'h1f;csr[h].pmpaddr[0]='1;
      csr[h].satp=(64'd8<<60)|(64'(asid_number())<<44)|(ROOT>>12);
      va[h]=64'h40000000+64'(page_number())*4096+64'h128;
    end
    repeat(4)@(negedge clk);rst_n=1;@(negedge clk);
    if(phase==0)begin
      release_hold=1;issue();take(old_pa(),0);release_hold=0;
    end else begin issue();wait(phase_now(target));@(negedge clk);end
    phase_state=int'(observed_state[target]);phase_level=int'(observed_level[target]);
    require(phase_now(target),"CPU06_B4_MMU_PHASE_WITNESS");
    // Complete the remote PTE update before its modeled IPI is delivered.
    // Accepted old read responses retain their independent prior snapshot.
    updated=1;
    repeat(ipi_delay())@(negedge clk);
    sfence[target]=1;@(negedge clk);sfence[target]=0;release_hold=1;
    if(phase==0)begin issue();take(new_pa(),1);end
    else if(phase==7)begin
      // A completed pre-fence output belongs to its old request. Drain it
      // before acknowledging the shootdown; all post-ack reuse is new.
      take(old_pa(),0);issue();take(new_pa(),1);
    end else begin
      take(new_pa(),1);require(restarts[target]==1,"CPU06_B4_MMU_OLD_WALK_RESTARTED");
    end
    previous_hits=hits[target];previous_walks=walks[target];
    // Global mappings survive ASID changes; nonglobal mappings must miss.
    csr[target].satp[59:44]^=16'd1;
    issue();take(new_pa(),1);
    if(global_kind==0)require(walks[target]==previous_walks+1&&hits[target]==previous_hits,"CPU06_B4_MMU_ASID_MISS");
    else require(hits[target]==previous_hits+1&&walks[target]==previous_walks,"CPU06_B4_MMU_GLOBAL_HIT");
    require(requests[1-target]==0&&request_ready[1-target],"CPU06_B4_MMU_PEER_UNCHANGED");
    $display("CPU06_B4_MMU_CELL id=%0d target=%0d scope=%0d global=%0d asid=%0d page=%0d phase=%0d ipi=%0d state=%0d level=%0d restarts=%0d requests=%0d checks=%0d",cases_done,target,scope_kind,global_kind,asid_number(),page_number(),phase,ipi_delay(),phase_state,phase_level,restarts[target],requests[target],checks);
    cases_done++;all_requests+=requests[target];all_checks+=checks;
  endtask
  initial begin
    void'($value$plusargs("SEED=%d",seed));void'($value$plusargs("MAX_DELAY=%d",max_delay));
    void'($value$plusargs("LIMIT=%d",limit));corrupt_translation=$test$plusargs("CORRUPT_TRANSLATION");
    cases_done=0;all_checks=0;all_requests=0;
    for(target=0;target<2;target++)for(scope_kind=0;scope_kind<4;scope_kind++)
      for(global_kind=0;global_kind<3;global_kind++)for(asid_kind=0;asid_kind<2;asid_kind++)
        for(page_kind=0;page_kind<2;page_kind++)for(phase=0;phase<8;phase++)for(ipi_kind=0;ipi_kind<3;ipi_kind++)begin
          one_case();
          if(limit!=0&&cases_done>=limit)begin $display("CPU06_B4_MMU_DEBUG cases=%0d",cases_done);$finish;end
        end
    require(cases_done==2304,"CPU06_B4_MMU_INCOMPLETE_DOMAIN");
    $display("CPU06_B4_MMU_PASS cases=%0d requests=%0d checks=%0d seed=%0d delay=%0d",cases_done,all_requests,all_checks,seed,max_delay);$finish;
  end
endmodule
