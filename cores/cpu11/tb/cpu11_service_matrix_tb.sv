`timescale 1ns/1ps
// Public-port service contract checker. CSR changes execute and retire through
// the serial instruction channel; page-table responses come from this separate
// address model. No DUT walker or remembered permission state is consulted.
module cpu11_service_matrix_tb #(parameter int CPU_ID=11);
  /* verilator lint_off BLKSEQ */
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu11_pkg::*;
  localparam logic[63:0] VA=64'h80000000,ROOT0=64'h80001000,ROOT1=64'h80005000,PA0=64'h80010000,PA1=64'h80012000;
  logic clk;initial clk=0;always #5 clk=~clk;
  logic rst_n,fetch_valid,fetch_ready,fetch_rsp_valid,serial_ready,req_valid,req_ready,rsp_valid,rsp_ready;
  fetch_req_t fetch_request;fetch_rsp_t fetch_response;
  issue_t serial_issue;result_t serial_result;uop_t decoded_serial;
  logic[31:0] serial_raw;
  retire_t retire_input[2],observed_retirement[2];logic[63:0] retirement_token[2],observed_token[2];
  csr_state_t state_value;
  mem_req_t request,pending;mem_rsp_t response;
  logic irq_pending,wake,sleeping,redirect,invalidate,cache_invalidate,reservation_clear;
  logic[63:0] irq_cause,redirect_pc,service_requests,translations,prefetch_drops;
  logic[63:0] serial_token,fetch_token;
  int delay_count,cycle,checks,fetch_checks,bus_checks,cells,satp_cases,condition_value,latency,context_value;
  bit busy,hold_responses,code_changed,map_changed;int instruction_reads,walk_reads;
  logic[63:0] last_instruction_address;
  cpu08_decode decode_serial(.raw_i(serial_raw),.pc_i(VA),.csr_i(state_value),.uop_o(decoded_serial));
  cpu11_service #(.WIDTH(2)) dut(.clk_i(clk),.rst_ni(rst_n),.irq_i(12'b0),.time_i(64'b0),
    .fetch_valid_i(fetch_valid),.fetch_ready_o(fetch_ready),.fetch_req_i(fetch_request),
    .fetch_rsp_valid_o(fetch_rsp_valid),.fetch_rsp_ready_i(1'b1),.fetch_rsp_o(fetch_response),
    .translate_valid_i(1'b0),.translate_ready_o(),.translate_req_i(translate_req_t'('0)),
    .translate_rsp_valid_o(),.translate_rsp_ready_i(1'b1),.translate_rsp_o(),
    .data_valid_i(1'b0),.data_ready_o(),.data_req_i(data_req_t'('0)),.data_rsp_valid_o(),.data_rsp_ready_i(1'b1),.data_rsp_o(),
    .serial_issue_i(serial_issue),.serial_ready_o(serial_ready),.serial_result_o(serial_result),.serial_result_ready_i(1'b1),
    .retire_i(retire_input),.retire_token_i(retirement_token),.retire_o(observed_retirement),.retire_token_o(observed_token),
    .csr_state_o(state_value),.irq_pending_o(irq_pending),.wake_o(wake),.sleep_o(sleeping),.irq_cause_o(irq_cause),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.invalidate_o(invalidate),.cache_invalidate_o(cache_invalidate),.reservation_clear_o(reservation_clear),
    .req_valid_o(req_valid),.req_ready_i(req_ready),.req_o(request),.rsp_valid_i(rsp_valid),.rsp_ready_o(rsp_ready),.rsp_i(response),
    .service_requests_o(service_requests),.translations_o(translations),.prefetch_drops_o(prefetch_drops));
  function automatic logic[63:0] independent_word(input mem_req_t r);
    logic[63:0] root_address,target_address,flags;
    root_address=r.addr>=ROOT1&&r.addr<ROOT1+64'h3000 ? ROOT1 : ROOT0;
    target_address=(root_address==ROOT1||map_changed) ? PA1:PA0;
    if(r.instruction)return 64'h0001000100010085^(r.addr<<16)^(code_changed ? 64'h0084008400840084:64'b0);
    if(r.addr==root_address+16)return (((root_address+64'h1000)>>12)<<10)|1;
    if(r.addr==root_address+64'h1000)return (((root_address+64'h2000)>>12)<<10)|1;
    flags=condition_value==1 ? 64'hc7:64'hcf;
    if(condition_value==2)flags=0;
    if(r.addr>=root_address+64'h2000&&r.addr<root_address+64'h3000)return ((target_address>>12)<<10)|flags;
    return 0;
  endfunction
  assign req_ready=!busy;
  assign rsp_valid=busy&&delay_count==0&&!hold_responses;
  always @(posedge clk)begin
    if(!rst_n)begin busy<=0;delay_count<=0;response<='0;pending<='0;cycle=0;end
    else begin
      cycle++;
      if(req_valid&&req_ready)begin
        assert(!busy&&request.kind==MEM_READ)else $fatal(1,"CPU12_SERVICE_REQUEST_OWNER");
        busy<=1;pending<=request;delay_count<=latency;response<='0;response.id<=request.id;
        response.rdata<=independent_word(request);response.error<=request.instruction&&(condition_value==3||condition_value==2&&state_value.satp[63:60]==0);
        if(request.instruction)begin instruction_reads++;last_instruction_address=request.addr;end else walk_reads++;
        bus_checks++;
      end else if(rsp_valid&&rsp_ready)begin busy<=0;checks++;end
      else if(busy&&delay_count>0)delay_count<=delay_count-1;
    end
  end
  task automatic step;@(posedge clk);#1;@(negedge clk);endtask
  task automatic reset_case;
    rst_n=0;fetch_valid=0;fetch_request='0;serial_issue='0;serial_raw=0;hold_responses=0;
    for(int l=0;l<2;l++)begin retire_input[l]='0;retirement_token[l]=0;end
    serial_token=1;fetch_token=1;instruction_reads=0;walk_reads=0;last_instruction_address=0;latency=1;context_value=0;condition_value=0;code_changed=0;map_changed=0;
    repeat(3)step();rst_n=1;step();
  endtask
  task automatic serial_begin(input logic[31:0] raw_value,input logic[63:0] operand);
    int budget;
    serial_raw=raw_value;#1;serial_issue='0;serial_issue.valid=1;serial_issue.token=serial_token++;serial_issue.uop=decoded_serial;serial_issue.operand[0]=operand;
    budget=0;while(!serial_ready&&budget<100)begin step();budget++;end
    assert(serial_ready)else $fatal(1,"CPU12_SERVICE_SERIAL_READY");step();serial_issue.valid=0;
    budget=0;while(!serial_result.valid&&budget<100)begin step();budget++;end
    assert(serial_result.valid&&!serial_result.fault&&serial_result.token==serial_issue.token)else $fatal(1,"CPU12_SERVICE_SERIAL_RESULT raw=%h fault=%b",raw_value,serial_result.fault);
    checks++;
  endtask
  task automatic serial_retire;
    retire_input[0]='0;retire_input[0].valid=1;retire_input[0].pc=VA;retire_input[0].insn=serial_raw;retire_input[0].length=4;retire_input[0].next_pc=VA;
    retirement_token[0]=serial_issue.token;step();retire_input[0]='0;retirement_token[0]=0;step();checks++;
  endtask
  task automatic csr_write(input logic[11:0] address,input logic[63:0] value);
    serial_begin({address,5'd1,3'b001,5'd0,7'h73},value);serial_retire();
  endtask
  task automatic configure(input int translated,input int page_condition);
    // TOR allows table reads and execution over the whole tested physical map.
    // The execute-denied bare case is represented by a genuine PMP decision.
    // TOR boundaries have four-byte granularity. Start the narrow case at
    // VA+2, allow through VA+4, then demand VA+4 to fault on its next halfword.
    csr_write(12'h3b0,page_condition==5 ? ((translated!=0 ? PA0:VA)+4)>>2 : 64'h3fffffffffffff);
    if(page_condition==5)csr_write(12'h3b1,64'h3fffffffffffff);
    csr_write(12'h3a0,page_condition==5 ? 64'h0b0f : ((page_condition==1&&translated==0)||page_condition==4) ? 64'h0b:64'h0f);
    if(translated!=0)csr_write(12'h180,64'h8000000000000000|(ROOT0>>12));
    csr_write(12'h300,64'h800);csr_write(12'h341,VA);
    serial_begin(32'h30200073,0);serial_retire();
    assert(state_value.privilege==PRIV_S&&state_value.satp[63:60]==(translated!=0 ? 4'd8:4'd0))else $fatal(1,"CPU12_SERVICE_CONTEXT_SETUP");
    condition_value=page_condition;
  endtask
  task automatic fetch_begin(input bit is_prefetch,input logic[63:0] address);
    int budget;
    fetch_request='0;fetch_request.token=fetch_token++;fetch_request.epoch=64'(context_value);fetch_request.address=address;fetch_request.size=3;fetch_request.prefetch=is_prefetch;
    fetch_valid=1;#1;budget=0;
    while(!fetch_ready&&budget<100)begin step();budget++;end
    assert(fetch_ready)else $fatal(1,"CPU12_SERVICE_FETCH_READY");step();fetch_valid=0;
  endtask
  task automatic fetch_finish(input bit expected_drop,input bit expected_fault,input logic[63:0] expected_cause,input bit expected_instruction);
    int budget;
    budget=0;while(!fetch_rsp_valid&&budget<300)begin step();budget++;end
    assert(fetch_rsp_valid&&fetch_response.token==fetch_request.token&&fetch_response.epoch==fetch_request.epoch&&fetch_response.address==fetch_request.address)
      else $fatal(1,"CPU12_SERVICE_FETCH_OWNER");
    assert(fetch_response.dropped==expected_drop&&fetch_response.fault==expected_fault)
      else $fatal(1,"CPU12_SERVICE_FETCH_PERMISSION condition=%0d satp=%h prefetch=%b got=%b/%b expected=%b/%b",condition_value,state_value.satp,fetch_request.prefetch,fetch_response.dropped,fetch_response.fault,expected_drop,expected_fault);
    if(expected_fault)assert(fetch_response.cause==expected_cause&&fetch_response.tval==fetch_request.address)else $fatal(1,"CPU12_SERVICE_FETCH_PRECISE_FAULT");
    if(!expected_drop&&!expected_fault)begin
      assert(fetch_response.size==(condition_value==5 ? 3'd1:3'd3))else $fatal(1,"CPU12_SERVICE_AUTHORIZED_BYTES");
      assert(expected_instruction&&fetch_response.word==(64'h0001000100010085^(last_instruction_address<<16)^(code_changed ? 64'h0084008400840084:64'b0)))else $fatal(1,"CPU12_SERVICE_FETCH_BYTES");
    end
    fetch_checks++;checks++;step();
  endtask
  task automatic permission_matrix;
    int before_checks,before_walk,before_instruction;bit expected_drop,expected_fault;logic[63:0] cause_value;
    for(int page_condition=0;page_condition<6;page_condition++)for(int is_prefetch=0;is_prefetch<2;is_prefetch++)
      for(int translated=0;translated<2;translated++)for(int eventual=0;eventual<2;eventual++)begin
        reset_case();configure(translated,page_condition);before_checks=checks;before_walk=walk_reads;before_instruction=instruction_reads;
        fetch_begin(1'(is_prefetch),page_condition==5 ? VA+2:VA);
        expected_drop=is_prefetch!=0&&(translated!=0||page_condition!=0);
        expected_fault=is_prefetch==0&&page_condition!=0&&page_condition!=5;
        cause_value=translated!=0&&(page_condition==1||page_condition==2) ? 64'd12:64'd1;
        fetch_finish(expected_drop,expected_fault,cause_value,!expected_drop&&!expected_fault);
        if(is_prefetch!=0)assert(walk_reads==before_walk)else $fatal(1,"CPU12_SERVICE_PREFETCH_STARTED_WALK");
        if(expected_drop&&!(translated==0&&(page_condition==2||page_condition==3)))assert(instruction_reads==before_instruction)else $fatal(1,"CPU12_SERVICE_NONBINDING_ACCESS");
        // No speculative response, including a failed demand, may directly
        // modify architectural trap CSRs. Only a retire_input can do that.
        assert(state_value.scause==0&&state_value.mcause==0)else $fatal(1,"CPU12_SERVICE_SPECULATIVE_TRAP");
        if(eventual!=0)begin
          fetch_begin(0,page_condition==5 ? VA+4 : VA);fetch_finish(0,page_condition!=0,page_condition==5 ? 64'd1:cause_value,page_condition==0);
        end else begin
          serial_begin(32'h0000100f,0);serial_retire();
          repeat(4)step();assert(!fetch_rsp_valid&&!busy&&state_value.scause==0&&state_value.mcause==0)else $fatal(1,"CPU12_SERVICE_DISCARDED_PATH");
        end
        $display("CPU%0d_MATRIX id=CPU%0d-%s group=permission cell=page=%0d,request=%0d,translation=%0d,eventual=%0d checks=%0d",CPU_ID,CPU_ID,CPU_ID==12?"V010":"V005",page_condition,is_prefetch,translated,eventual,checks-before_checks);cells++;
      end
  endtask
  task automatic satp_response_matrix;
    int before_checks,budget,before_walk;logic[63:0] expected_root,expected_pa;
    // The old accepted PTE response is held across the retiring SATP write.
    // In the simultaneous case it is valid exactly when invalidation is high.
    // The independent address model requires a fresh root and final PA1 bytes.
    for(int fence_kind=0;fence_kind<3;fence_kind++)for(int changed=0;changed<2;changed++)for(int phase=0;phase<3;phase++)for(int response_delay=0;response_delay<3;response_delay++)begin
      reset_case();configure(1,0);before_checks=checks;latency=response_delay;
      expected_root=fence_kind==2&&changed!=0 ? ROOT1:ROOT0;expected_pa=fence_kind!=0&&changed!=0 ? PA1:PA0;
      case(fence_kind)
        0:serial_begin(32'h0000100f,0);
        1:serial_begin(32'h12000073,0);
        default:serial_begin({12'h180,5'd1,3'b001,5'd0,7'h73},64'h8000000000000000|(expected_root>>12));
      endcase
      hold_responses=1;fetch_begin(0,VA);budget=0;
      while(!busy&&budget<100)begin step();budget++;end
      assert(busy&&!pending.instruction&&pending.addr==ROOT0+16)else $fatal(1,"CPU12_SERVICE_SATP_OLD_OWNER");
      while(delay_count>0)step();before_walk=walk_reads;
      if(phase==0)begin hold_responses=0;step();hold_responses=1;end
      retire_input[0]='0;retire_input[0].valid=1;retire_input[0].pc=VA;retire_input[0].insn=serial_raw;retire_input[0].length=4;retire_input[0].next_pc=VA;
      retirement_token[0]=serial_issue.token;
      code_changed=fence_kind==0&&changed!=0;map_changed=fence_kind==1&&changed!=0;
      if(phase==1)hold_responses=0;#1;
      if(phase==1)assert(rsp_valid&&invalidate&&!rsp_ready)else $fatal(1,"CPU12_SERVICE_SATP_SAME_EDGE_GUARD");
      step();retire_input[0]='0;retirement_token[0]=0;hold_responses=0;context_value++;
      fetch_finish(0,0,0,1);
      assert(state_value.satp==(64'h8000000000000000|(expected_root>>12))&&last_instruction_address==expected_pa&&walk_reads>=before_walk+3)
        else $fatal(1,"CPU12_SERVICE_SATP_STALE_ROOT");
      fetch_begin(1,VA+8);fetch_finish(1,0,0,0);
      // Old-context demand must not grant the new-context prefetch authority.
      fetch_begin(0,VA);fetch_finish(0,0,0,1);
      fetch_begin(1,VA+8);fetch_finish(0,0,0,1);
      assert(last_instruction_address==expected_pa+8)else $fatal(1,"CPU12_SERVICE_SATP_PREFETCH_AUTHORITY");
      $display("CPU%0d_MATRIX id=CPU%0d-%s group=service_context cell=fence=%0d,representation=walker,phase=%0d,contextchange=%0d,latency=%0d checks=%0d",CPU_ID,CPU_ID,CPU_ID==12?"V011":"V014",fence_kind,phase,changed,response_delay,checks-before_checks);cells++;if(fence_kind==2)satp_cases++;
    end
  endtask
  initial begin
    checks=0;bus_checks=0;fetch_checks=0;cells=0;satp_cases=0;
    permission_matrix();satp_response_matrix();
    assert(cells==102&&satp_cases==18)else $fatal(1,"CPU12_SERVICE_MATRIX_INVENTORY");
    $display("CPU%0d_SERVICE_MATRIX_PASS cells=%0d checks=%0d bus_checks=%0d fetch_checks=%0d satp_cases=%0d",CPU_ID,cells,checks,bus_checks,fetch_checks,satp_cases);$finish;
  end
endmodule
