`timescale 1ns/1ps
module cpu26_ras_ctrl import cpu26_pkg::*; (
  input logic clk,rst_n,warm_i,
  input debug_req_t debug_i,input injection_t injection_i,
  output logic boot_o,halt_o,allowed_o,locked_o,busy_o,done_o,fail_o,test_o,
  output logic [63:0] debug_data_o,
  input logic valid_i,output logic ready_o,input request_t req_i,
  input logic [1:0] principal_i,input logic [7:0] assigned_device_i,
  input logic [7:0] link_xor_i,input logic [1:0] retry_limit_i,
  output logic valid_o,input logic ready_i,output response_t rsp_o,
  input logic [1:0] reader_i,input logic clear_i,
  output logic [63:0] log_o,output logic [3:0] irq_o,
  input logic [7:0] period_i,output logic pending_o,
  output logic [31:0] scans_o,repairs_o,drops_o,injection_cycle_o
);
  typedef enum logic [1:0] {EMPTY,CHECK,APPLY,HOLD} state_t;
  state_t state;
  logic [7:0] crc;
  logic [1:0] limit,retries;
  request_t saved,port;
  logic fire,stuck,debug_mem,transaction,mbist,service,mem_event;
  logic [3:0] index;
  logic [71:0] mask;
  logic [63:0] data,registers[4];
  logic link_fail,log_event;
  status_t status;
  report_t mem_report,record;
  logic [1:0] source;
  logic rejected;
  cpu26_secure_debug gate(.clk,.rst_n,.warm_i,.busy_i(busy_o),.idle_i(state==EMPTY && !fire),
    .failed_i(fail_o),.debug_i,.boot_o,.halt_o,.allow_o(allowed_o),.locked_o,.test_o);
  injection_t plan;
  always_comb begin
    plan=injection_i;
    plan.arm=injection_i.arm && allowed_o && debug_i.op==INJECT;
  end
  cpu26_fault_inject fi(.clk,.rst_n,.enable_i(test_o),.plan_i(plan),
    .fire_o(fire),.stuck_o(stuck),.index_o(index),.mask_o(mask),.cycle_o(injection_cycle_o));
  assign service=rst_n && !warm_i && boot_o && !busy_o;
  assign ready_o=service && state==EMPTY && !halt_o && !allowed_o;
  assign valid_o=service && state==HOLD;
  assign mbist=allowed_o && debug_i.op==MBIST;
  assign debug_mem=allowed_o && debug_i.op inside {MEM_READ,MEM_WRITE} && !fire;
  assign transaction=service && state==APPLY && !fire;
  assign link_fail=service && state==CHECK && !rejected &&
    (crc8(saved)!=(crc ^ link_xor_i)) && retries>=limit;
  always_comb begin
    port=saved;
    if(debug_mem) begin
      port='0;port.id.domain=debug_i.target;port.addr=debug_i.addr;
      port.op=debug_i.op==MEM_WRITE ? REPAIR : LOAD;port.mask='1;port.data=debug_i.data;
    end
    debug_data_o='0;
    if(allowed_o && debug_i.op==REG_READ) debug_data_o=registers[debug_i.target];
    if(debug_mem && debug_i.op==MEM_READ) debug_data_o=data;
    record=mem_report;log_event=mem_event;
    if(link_fail) begin
      record='{LINK,source,20'(saved.addr),saved.id.device,saved.id.ticket};
      log_event=1;
    end
  end
  // A terminal link error owns the report port. Pause scanning on
  // that edge. An invalid context is rejected before any SRAM lookup.
  cpu26_ecc_sram_wrap storage(.clk,.rst_n(rst_n && !(warm_i && busy_o)),.run_i(service),.hold_i(link_fail),.access_i(transaction || debug_mem),
    .maintenance_i(debug_mem),.req_i(port),.status_o(status),.data_o(data),
    .period_i,.inject_i(fire),.stuck_i(stuck && test_o),.index_i(index),.mask_i(mask),
    .mbist_i(mbist),.busy_o,.done_o,.fail_o,.event_o(mem_event),.report_o(mem_report),
    .pending_o,.scans_o,.repairs_o,.drops_o);
  cpu26_telemetry telemetry(.clk,.rst_n,.valid_i(log_event),.report_i(record),
    .reader_i,.clear_i(clear_i && service),.log_o,.irq_o);
  always_ff @(posedge clk) begin
    if(!rst_n || warm_i) begin
      state<=EMPTY;crc<=0;saved<='0;limit<=0;retries<=0;source<=0;rejected<=0;rsp_o<='0;
      for(int i=0;i<4;i++) registers[i]<=0;
    end else begin
      if(allowed_o && debug_i.op==REG_WRITE) registers[debug_i.target]<=debug_i.data;
      case(state)
        EMPTY: if(valid_i && ready_o) begin
          saved<=req_i;source<=principal_i;crc<=crc8(req_i);
          limit<=retry_limit_i;retries<=0;state<=CHECK;
          rejected<=principal_i!=req_i.id.domain || req_i.op inside {REPAIR,RESERVED} ||
            (req_i.op inside {DMA_READ,DMA_WRITE} && assigned_device_i!=req_i.id.device);
        end
        CHECK: if(rejected || link_fail) begin
          rsp_o<='{saved.id,rejected ? REJECT : LINK,retries,64'b0};state<=HOLD;
        end else if(crc8(saved)!=(crc ^ link_xor_i)) retries<=retries+1'b1;
        else state<=APPLY;
        APPLY: if(transaction) begin
          rsp_o<='{saved.id,status,retries,data};state<=HOLD;
        end
        HOLD: if(ready_i) begin state<=EMPTY;rsp_o<='0;end
        default: state<=EMPTY;
      endcase
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk) disable iff(!rst_n || warm_i)
    valid_o && !ready_i |=> valid_o && $stable(rsp_o));
  assert property(@(posedge clk) transaction |-> !rejected && saved.id.domain==source);
  assert property(@(posedge clk) valid_o && rsp_o.status inside {POISON,LINK,REJECT} |-> rsp_o.data==0);
`endif
endmodule
