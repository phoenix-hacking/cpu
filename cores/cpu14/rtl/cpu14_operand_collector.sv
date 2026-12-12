`timescale 1ns/1ps
// Registered, token-owned collectors. A bank response is sampled on a granted
// read edge, not an unconditional wakeup. A missing/stale response leaves the
// request pending. PRF response production is external to this component; a
// physical implementation must meet that declared granted-read interface.
// Matching bypass has priority and consumes no bank read. Captured operands
// are immutable through producer-index reuse until this consumer leaves.
module cpu14_operand_collector #(
  parameter int CONSUMERS=6,BANKS=4,READ_PORTS=1,BYPASS_PORTS=2
)(
  input logic clk_i,rst_ni,flush_i,
  input logic[CONSUMERS-1:0] allocate_valid_i,
  input cpu14_operand_pkg::collector_request_t allocate_i[CONSUMERS],
  output logic[CONSUMERS-1:0] allocate_ready_o,
  input logic[CONSUMERS-1:0] kill_i,
  input logic[63:0] kill_token_i[CONSUMERS],
  input cpu14_operand_pkg::operand_bypass_t bypass_i[BYPASS_PORTS],
  output cpu14_operand_pkg::bank_request_t read_o[CONSUMERS][cpu14_operand_pkg::OPERANDS],
  output logic[cpu14_operand_pkg::OPERANDS-1:0] read_grant_o[CONSUMERS],
  input cpu14_operand_pkg::bank_response_t response_i[CONSUMERS][cpu14_operand_pkg::OPERANDS],
  output cpu14_operand_pkg::operand_packet_t operand_o[CONSUMERS],
  input logic[CONSUMERS-1:0] consume_ready_i,
  output logic[CONSUMERS-1:0] occupied_o,
  output logic[cpu14_operand_pkg::OPERANDS-1:0] captured_o[CONSUMERS],
  output logic[63:0] bank_reads_o,bank_conflicts_o,bypass_captures_o,stale_responses_o
);
  import cpu14_operand_pkg::*;
  localparam int REQUESTS=CONSUMERS*OPERANDS;
  logic[CONSUMERS-1:0] valid_q,valid_d;
  collector_request_t owner_q[CONSUMERS],owner_d[CONSUMERS];
  logic[OPERANDS-1:0] captured_q[CONSUMERS],captured_d[CONSUMERS];
  logic[OPERANDS-1:0][63:0] value_q[CONSUMERS],value_d[CONSUMERS];
  logic[REQUESTS-1:0] requests,grants;
  int unsigned banks[REQUESTS],per_bank[BANKS];
  logic[CONSUMERS-1:0] killed;
  logic[OPERANDS-1:0] bypass_match[CONSUMERS];
  logic[63:0] bypass_value[CONSUMERS][OPERANDS];
  logic[63:0] reads_q,reads_d,conflicts_q,conflicts_d,bypasses_q,bypasses_d,stale_q,stale_d;
  cpu14_bank_arbiter #(.REQUESTS(REQUESTS),.BANKS(BANKS),.READ_PORTS(READ_PORTS)) arbiter(
    .clk_i,.rst_ni,.request_i(requests),.bank_i(banks),.grant_o(grants),.grants_o(per_bank));
  always_comb begin
    requests='0;killed='0;allocate_ready_o='0;occupied_o=valid_q;
    bank_reads_o=reads_q;bank_conflicts_o=conflicts_q;
    bypass_captures_o=bypasses_q;stale_responses_o=stale_q;
    for(int c=0;c<CONSUMERS;c++)begin
      killed[c]=flush_i||(kill_i[c]&&valid_q[c]&&kill_token_i[c]==owner_q[c].token);
      allocate_ready_o[c]=rst_ni&&!flush_i&&!valid_q[c]&&!kill_i[c];
      operand_o[c]='0;captured_o[c]=captured_q[c];
      operand_o[c].valid=rst_ni&&valid_q[c]&&!killed[c]&&(&captured_q[c]);
      operand_o[c].token=owner_q[c].token;
      operand_o[c].captured=captured_q[c];operand_o[c].value=value_q[c];
      for(int s=0;s<OPERANDS;s++)begin
        operand_o[c].used[s]=owner_q[c].source[s].used;
        operand_o[c].physical[s]=owner_q[c].source[s].physical;
        operand_o[c].generation[s]=owner_q[c].source[s].generation;
        bypass_match[c][s]=0;bypass_value[c][s]=0;
        for(int p=0;p<BYPASS_PORTS;p++)if(bypass_i[p].valid&&
            bypass_i[p].physical==owner_q[c].source[s].physical&&
            bypass_i[p].generation==owner_q[c].source[s].generation&&!bypass_match[c][s])begin
          bypass_match[c][s]=1;bypass_value[c][s]=bypass_i[p].value;
        end
        banks[c*OPERANDS+s]=32'(owner_q[c].source[s].physical)%BANKS;
        read_o[c][s]='0;
        read_o[c][s].consumer_token=owner_q[c].token;
        read_o[c][s].physical=owner_q[c].source[s].physical;
        read_o[c][s].generation=owner_q[c].source[s].generation;
        read_o[c][s].valid=rst_ni&&valid_q[c]&&!killed[c]&&!captured_q[c][s]&&
          owner_q[c].source[s].used&&owner_q[c].source[s].kind==SOURCE_PRF&&!bypass_match[c][s];
        requests[c*OPERANDS+s]=read_o[c][s].valid;
        read_grant_o[c][s]=grants[c*OPERANDS+s];
      end
    end
  end
  always_comb begin
    valid_d=valid_q;reads_d=reads_q;conflicts_d=conflicts_q;bypasses_d=bypasses_q;stale_d=stale_q;
    for(int c=0;c<CONSUMERS;c++)begin
      owner_d[c]=owner_q[c];captured_d[c]=captured_q[c];value_d[c]=value_q[c];
      if(killed[c])begin valid_d[c]=0;captured_d[c]=0;value_d[c]='0;end
      else if(valid_q[c])begin
        if(operand_o[c].valid&&consume_ready_i[c])begin valid_d[c]=0;captured_d[c]=0;end
        else for(int s=0;s<OPERANDS;s++)if(!captured_q[c][s]&&owner_q[c].source[s].used)begin
          if((owner_q[c].source[s].kind==SOURCE_PRF||owner_q[c].source[s].kind==SOURCE_BYPASS)&&bypass_match[c][s])begin
            captured_d[c][s]=1;value_d[c][s]=bypass_value[c][s];bypasses_d++;
          end else if(read_o[c][s].valid)begin
            if(read_grant_o[c][s])begin
              reads_d++;
              if(response_i[c][s].valid)begin
                if(response_i[c][s].consumer_token==owner_q[c].token&&
                   response_i[c][s].physical==owner_q[c].source[s].physical&&
                   response_i[c][s].generation==owner_q[c].source[s].generation)begin
                  captured_d[c][s]=1;value_d[c][s]=response_i[c][s].value;
                end else stale_d++;
              end
            end else conflicts_d++;
          end
        end
      end
      if(allocate_valid_i[c]&&allocate_ready_o[c])begin
        valid_d[c]=1;owner_d[c]=allocate_i[c];captured_d[c]=0;value_d[c]='0;
        for(int s=0;s<OPERANDS;s++)begin
          if(!allocate_i[c].source[s].used||allocate_i[c].source[s].kind==SOURCE_ZERO)captured_d[c][s]=1;
          else if(allocate_i[c].source[s].kind==SOURCE_IMMEDIATE)begin
            captured_d[c][s]=1;value_d[c][s]=allocate_i[c].source[s].value;
          end
        end
      end
    end
  end
  always_ff @(posedge clk_i)begin
    if(!rst_ni)begin
      valid_q<='0;reads_q<=0;conflicts_q<=0;bypasses_q<=0;stale_q<=0;
      for(int c=0;c<CONSUMERS;c++)begin owner_q[c]<='0;captured_q[c]<=0;value_q[c]<='0;end
    end else begin
      valid_q<=valid_d;reads_q<=reads_d;conflicts_q<=conflicts_d;bypasses_q<=bypasses_d;stale_q<=stale_d;
      for(int c=0;c<CONSUMERS;c++)begin
        owner_q[c]<=owner_d[c];captured_q[c]<=captured_d[c];value_q[c]<=value_d[c];
`ifndef SYNTHESIS
        if(allocate_valid_i[c]&&allocate_ready_o[c])assert(allocate_i[c].token!=0)
          else $fatal(1,"CPU14_COLLECTOR_ZERO_OWNER");
`endif
      end
    end
  end
  logic unused_counts;
  always_comb begin unused_counts=0;for(int b=0;b<BANKS;b++)unused_counts^=^per_bank[b];end
`ifndef SYNTHESIS
  initial assert(CONSUMERS>0&&BYPASS_PORTS>0)else $fatal(1,"CPU14_COLLECTOR_CONFIGURATION");
`endif
endmodule
