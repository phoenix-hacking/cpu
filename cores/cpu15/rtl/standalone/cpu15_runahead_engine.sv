`timescale 1ns/1ps
`default_nettype none
// Bounded exploration of actual fetched RV64 instructions. This engine has no
// architectural register, retirement or memory-write port. Its wrapper owns
// checkpoint restoration, complete request lifetime, and cache permissions.
module cpu15_runahead_engine #(
  parameter int OWNER_W=280, MAX_PSEUDO=64, TEMP_WORDS=4
) (
  input logic clk_i, rst_ni,
  input logic start_i, active_i, clear_i,
  input logic [OWNER_W-1:0] context_i,
  input logic [63:0] snapshot_x_i[32], trigger_pc_i,
  input logic [4:0] trigger_rd_i,
  output logic initialized_o, busy_o, stop_o,
  output logic [2:0] stop_reason_o,
  output logic [63:0] pseudo_count_o,
  output logic request_valid_o,
  input logic request_ready_i,
  output logic request_instruction_o,
  output logic [OWNER_W-1:0] request_context_o,
  output logic [63:0] request_sequence_o, request_address_o, request_pc_o,
  input logic response_valid_i,
  output logic response_ready_o,
  input logic response_instruction_i,
  input logic [OWNER_W-1:0] response_context_i,
  input logic [63:0] response_sequence_i, response_data_i,
  input logic response_error_i,
  output logic fetch_response_accepted_o, fetch_response_rejected_o,
  output logic pseudo_valid_o,
  input logic pseudo_ready_i,
  output cpu15_runahead_integration_pkg::pseudo_event_t pseudo_o
);
  import cpu15_runahead_integration_pkg::*;
  typedef enum logic [3:0] {
    IDLE, INITIALIZE, READY, FETCH, FETCH_WAIT, EXECUTE,
    STORE_READ, STORE_FINISH, LOAD_CHECK, PREFETCH, LOAD_FINISH, STOPPED
  } state_t;
  typedef enum logic [3:0] {
    D_BAD,D_ADD,D_XOR,D_BEQ,D_BNE,D_LOAD,D_STORE,D_LUI,D_AUIPC,D_JAL
  } decoded_t;
  state_t state_q;
  decoded_t decoded;
  logic [OWNER_W-1:0] context_q;
  logic [63:0] snapshot_q[32], pc_q, address_q, store_data_q, address_source_q;
  logic [63:0] sequence_q, fetch_sequence_q, fetch_pc_q, count_q;
  logic [31:0] instruction_q;
  logic [4:0] init_index_q, trigger_rd_q, rs1, rs2, rd;
  logic address_poison_q, store_poison_q, fetch_live_q, eviction_seen_q;
  logic [2:0] stop_reason_q;
  logic [63:0] immediate, direct_value, next_pc;
  logic [7:0] memory_mask;
  logic arithmetic, branch, direct, address_allowed, fetch_allowed;
  logic pseudo_fire, request_fire, fetch_match, map_active, map_clear;
  logic map_alloc, map_execute, map_execute_ready, map_accepted, map_rejected;
  logic [4:0] map_alloc_index, map_source0, map_source1, map_destination;
  logic [63:0] map_alloc_value, map_immediate, map_result, map_source0_value, map_source1_value;
  logic map_alloc_poison, map_source0_used, map_source1_used, map_destination_write;
  logic map_poison, map_address, map_branch, map_taken, map_source0_poison, map_source1_poison;
  logic [1:0] map_operation;
  logic temporary_store_valid, temporary_store_ready, temporary_store_accepted;
  logic temporary_store_rejected, temporary_eviction, temporary_load_valid;
  logic [63:0] temporary_data;
  logic [7:0] temporary_forward, temporary_poison, temporary_miss;
  logic temporary_invalid, temporary_complete, local_load_result, prefetch_needed;
  logic [63:0] load_value;
  logic load_poison;

  function automatic logic cacheable(input logic [63:0] address);
    return (address & 64'hffff_ffff_8000_0000)==64'h8000_0000;
  endfunction
  function automatic logic [63:0] load_extend(input logic [63:0] value,input logic [2:0] size);
    case(size)
      0:return {{56{value[7]}},value[7:0]};
      1:return {{48{value[15]}},value[15:0]};
      2:return {{32{value[31]}},value[31:0]};
      3:return value;
      4:return {56'b0,value[7:0]};
      5:return {48'b0,value[15:0]};
      6:return {32'b0,value[31:0]};
      default:return '0;
    endcase
  endfunction

  always_comb begin : decode
    decoded=D_BAD;rs1=instruction_q[19:15];rs2=instruction_q[24:20];rd=instruction_q[11:7];
    immediate={{52{instruction_q[31]}},instruction_q[31:20]};
    if(instruction_q[1:0]==2'b11)case(instruction_q[6:0])
      7'h13:case(instruction_q[14:12])
        0:decoded=D_ADD;
        4:decoded=D_XOR;
        default:decoded=D_BAD;
      endcase
      7'h33:if(instruction_q[31:25]==0)case(instruction_q[14:12])
        0:decoded=D_ADD;
        4:decoded=D_XOR;
        default:decoded=D_BAD;
      endcase
      7'h63:begin
        immediate={{51{instruction_q[31]}},instruction_q[31],instruction_q[7],instruction_q[30:25],instruction_q[11:8],1'b0};
        case(instruction_q[14:12])
          0:decoded=D_BEQ;
          1:decoded=D_BNE;
          default:decoded=D_BAD;
        endcase
      end
      7'h03:if(instruction_q[14:12]!=3'd7)decoded=D_LOAD;
      7'h23:begin
        immediate={{52{instruction_q[31]}},instruction_q[31:25],instruction_q[11:7]};
        if(instruction_q[14:12]<4)decoded=D_STORE;
      end
      7'h37:begin decoded=D_LUI;immediate={{32{instruction_q[31]}},instruction_q[31:12],12'b0};end
      7'h17:begin decoded=D_AUIPC;immediate={{32{instruction_q[31]}},instruction_q[31:12],12'b0};end
      7'h6f:begin
        decoded=D_JAL;
        immediate={{43{instruction_q[31]}},instruction_q[31],instruction_q[19:12],instruction_q[20],instruction_q[30:21],1'b0};
      end
      default:decoded=D_BAD;
    endcase
    arithmetic=decoded==D_ADD||decoded==D_XOR;
    branch=decoded==D_BEQ||decoded==D_BNE;
    direct=decoded==D_LUI||decoded==D_AUIPC||decoded==D_JAL;
    direct_value=immediate;
    if(decoded==D_AUIPC)direct_value=pc_q+immediate;
    if(decoded==D_JAL)direct_value=pc_q+64'd4;
    memory_mask=8'hff>>(8-(1<<instruction_q[13:12]));
    address_allowed=cacheable(address_q);
    // Every byte in a temporary access must remain in the admitted RAM region.
    for(int b=0;b<8;b++)if(memory_mask[b]&&!cacheable(address_q+64'(b)))address_allowed=0;
    fetch_allowed=pc_q[1:0]==0&&cacheable(pc_q)&&cacheable(pc_q+64'd3);
  end

  assign initialized_o=state_q!=IDLE&&state_q!=INITIALIZE;
  assign busy_o=state_q!=IDLE;
  assign stop_o=state_q==STOPPED;
  assign stop_reason_o=stop_reason_q;
  assign pseudo_count_o=count_q;
  assign map_active=state_q!=IDLE;
  assign map_clear=start_i||clear_i;
  assign pseudo_fire=pseudo_valid_o&&pseudo_ready_i;
  assign request_fire=request_valid_o&&request_ready_i;
  assign response_ready_o=rst_ni;
  assign fetch_match=response_context_i==context_q&&
    ((fetch_live_q&&response_sequence_i==fetch_sequence_q)||
     (state_q==FETCH&&request_fire&&response_sequence_i==sequence_q));
  assign fetch_response_accepted_o=response_valid_i&&response_ready_o&&response_instruction_i&&fetch_match;
  assign fetch_response_rejected_o=response_valid_i&&response_ready_o&&response_instruction_i&&!fetch_match;

  always_comb begin : request
    request_valid_o=rst_ni&&active_i&&!clear_i&&
      ((state_q==FETCH&&fetch_allowed)||(state_q==PREFETCH&&address_allowed&&!address_poison_q));
    request_instruction_o=state_q==FETCH;
    request_address_o=(state_q==FETCH?pc_q:address_q)&~64'd7;
    request_pc_o=pc_q;request_context_o=context_q;request_sequence_o=sequence_q;
  end

  always_comb begin : temporary_interface
    temporary_store_valid=state_q==STORE_FINISH&&active_i&&pseudo_ready_i&&rst_ni&&!clear_i&&address_allowed;
    temporary_load_valid=(state_q==LOAD_CHECK||state_q==LOAD_FINISH)&&active_i;
    local_load_result=address_poison_q||!address_allowed||temporary_invalid||temporary_complete||
      temporary_forward!='0||temporary_poison!='0||eviction_seen_q;
    prefetch_needed=state_q==LOAD_CHECK&&!local_load_result;
    load_poison=!temporary_complete||address_poison_q||!address_allowed;
    if(state_q==LOAD_FINISH)load_poison=1;
    load_value=load_poison?'0:load_extend(temporary_data,instruction_q[14:12]);
  end
  cpu15_runahead_temp_store #(.WORDS(TEMP_WORDS),.BYTES(8),.ADDR_W(64),.CONTEXT_W(OWNER_W)) temporary(
    .clk(clk_i),.rst_n(rst_ni),.active_i(map_active),.clear_i(map_clear),.context_i(context_q),
    .store_valid_i(temporary_store_valid),.store_ready_o(temporary_store_ready),
    .store_accepted_o(temporary_store_accepted),.store_rejected_o(temporary_store_rejected),.eviction_o(temporary_eviction),
    .store_address_i(address_q),.store_address_poison_i(address_poison_q),.store_mask_i(memory_mask),
    .store_poison_i(store_poison_q?memory_mask:8'b0),.store_data_i(store_data_q),
    .load_valid_i(temporary_load_valid),.load_address_i(address_q),.load_address_poison_i(address_poison_q),
    .load_mask_i(memory_mask),.load_data_o(temporary_data),.forward_mask_o(temporary_forward),
    .poison_mask_o(temporary_poison),.miss_mask_o(temporary_miss),.load_invalid_o(temporary_invalid),.load_complete_o(temporary_complete));

  always_comb begin : operand_interface
    map_alloc=0;map_alloc_index=rd;map_alloc_value='0;map_alloc_poison=0;
    map_execute=0;map_operation=0;map_source0=rs1;map_source1=rs2;
    map_source0_used=1;map_source1_used=instruction_q[6:0]==7'h33||branch;
    map_destination=rd;map_destination_write=0;map_immediate=immediate;
    if(state_q==INITIALIZE)begin
      map_alloc=1;map_alloc_index=init_index_q;
      map_alloc_value=init_index_q==0?64'b0:snapshot_q[init_index_q];
      // Mutation anchor: the unresolved trigger result cannot become known.
      map_alloc_poison=init_index_q!=0&&init_index_q==trigger_rd_q;
    end
    if(state_q==EXECUTE&&active_i)begin
      if(arithmetic||branch)begin
        map_execute=pseudo_ready_i;map_operation=decoded==D_XOR?2'd1:(branch?2'd2:2'd0);
        map_destination_write=arithmetic&&rd!=0;
      end else if(decoded==D_LOAD||decoded==D_STORE)begin
        map_execute=1;map_operation=3;map_source1_used=0;
      end
      if(direct&&pseudo_fire&&rd!=0)begin map_alloc=1;map_alloc_value=direct_value;end
    end
    if(state_q==STORE_READ&&active_i)begin
      map_execute=1;map_operation=0;map_source0=rs2;map_source1_used=0;map_immediate='0;
    end
    if((state_q==LOAD_CHECK||state_q==LOAD_FINISH)&&pseudo_fire&&rd!=0)begin
      map_alloc=1;map_alloc_value=load_value;map_alloc_poison=load_poison;
    end
  end
  cpu15_runahead_operand_map #(.REGS(32),.OWNER_W(OWNER_W),.XLEN(64),.INDEX_W(5)) operands(
    .clk(clk_i),.rst_n(rst_ni),.active_i(map_active),.clear_i(map_clear),
    .alloc_valid_i(map_alloc),.alloc_index_i(map_alloc_index),.alloc_owner_i(context_q),
    .alloc_value_i(map_alloc_value),.alloc_poison_i(map_alloc_poison),
    .execute_valid_i(map_execute),.execute_ready_o(map_execute_ready),.execute_accepted_o(map_accepted),.execute_rejected_o(map_rejected),
    .operation_i(map_operation),.source0_used_i(map_source0_used),.source1_used_i(map_source1_used),
    .source0_index_i(map_source0),.source1_index_i(map_source1),.source0_owner_i(context_q),.source1_owner_i(context_q),
    .immediate_i(map_immediate),.force_poison_i(1'b0),.destination_write_i(map_destination_write),
    .destination_index_i(map_destination),.destination_owner_i(context_q),
    .source0_value_o(map_source0_value),.source1_value_o(map_source1_value),
    .source0_poison_o(map_source0_poison),.source1_poison_o(map_source1_poison),
    .result_value_o(map_result),.result_poison_o(map_poison),
    .address_request_o(map_address),.branch_valid_o(map_branch),.branch_taken_o(map_taken));

  always_comb begin : observation
    pseudo_valid_o=0;pseudo_o='0;next_pc=pc_q+64'd4;
    pseudo_o.context_owner=280'(context_q);pseudo_o.fetch_sequence=fetch_sequence_q;
    pseudo_o.pc=pc_q;pseudo_o.insn=instruction_q;pseudo_o.rd=rd;pseudo_o.kind=RA_ALU;
    if(state_q==EXECUTE&&active_i&&(arithmetic||branch||direct))begin
      pseudo_valid_o=1;pseudo_o.rd_write=(arithmetic||direct)&&rd!=0;
      pseudo_o.value=direct?direct_value:map_result;pseudo_o.poison=!direct&&map_poison;
      pseudo_o.source0_used=!direct;pseudo_o.source1_used=!direct&&map_source1_used;
      pseudo_o.source0_value=direct?'0:map_source0_value;pseudo_o.source1_value=direct?immediate:map_source1_value;
      pseudo_o.source0_poison=!direct&&map_source0_poison;pseudo_o.source1_poison=!direct&&map_source1_poison;
      if(branch)begin
        pseudo_o.kind=RA_BRANCH;pseudo_o.branch_suppressed=map_poison;
        pseudo_o.branch_taken=!map_poison&&(decoded==D_BEQ?map_taken:!map_taken);
        if(pseudo_o.branch_taken)next_pc=pc_q+immediate;
      end
      if(decoded==D_JAL)begin pseudo_o.kind=RA_JUMP;next_pc=pc_q+immediate;end
    end
    if((state_q==LOAD_CHECK&&local_load_result)||state_q==LOAD_FINISH)begin
      pseudo_valid_o=active_i;pseudo_o.kind=RA_LOAD;pseudo_o.rd_write=rd!=0;
      pseudo_o.value=load_value;pseudo_o.poison=load_poison;pseudo_o.prefetched=state_q==LOAD_FINISH;
      pseudo_o.source0_used=1;pseudo_o.source0_value=address_source_q;
      pseudo_o.source0_poison=address_poison_q;pseudo_o.source1_value=immediate;
    end
    if(state_q==STORE_FINISH)begin
      pseudo_valid_o=active_i;pseudo_o.kind=RA_STORE;pseudo_o.store_data=store_data_q;
      pseudo_o.data_poison=store_poison_q;pseudo_o.poison=address_poison_q||store_poison_q;
      pseudo_o.temporary_store=temporary_store_accepted;
      pseudo_o.temporary_reject=temporary_store_rejected||!address_allowed;
      pseudo_o.temporary_eviction=temporary_eviction;
      pseudo_o.source0_used=1;pseudo_o.source0_value=address_source_q;pseudo_o.source0_poison=address_poison_q;
      pseudo_o.source1_used=1;pseudo_o.source1_value=store_data_q;pseudo_o.source1_poison=store_poison_q;
    end
    if(pseudo_o.kind==RA_LOAD||pseudo_o.kind==RA_STORE)begin
      pseudo_o.address=address_q;pseudo_o.address_poison=address_poison_q;
      pseudo_o.mask=memory_mask;pseudo_o.forward_mask=temporary_forward;
      pseudo_o.poison_mask=temporary_poison;pseudo_o.miss_mask=temporary_miss;
    end
    pseudo_valid_o=pseudo_valid_o&&rst_ni&&!clear_i;
    pseudo_o.next_pc=next_pc;pseudo_o.valid=pseudo_fire;
  end

  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      state_q<=IDLE;context_q<='0;pc_q<='0;address_q<='0;store_data_q<='0;address_source_q<='0;
      sequence_q<=1;fetch_sequence_q<='0;fetch_pc_q<='0;count_q<='0;instruction_q<='0;
      init_index_q<='0;trigger_rd_q<='0;address_poison_q<=0;store_poison_q<=0;
      fetch_live_q<=0;stop_reason_q<=0;eviction_seen_q<=0;
      for(int r=0;r<32;r++)snapshot_q[r]<='0;
    end else if(clear_i)begin
`ifndef SYNTHESIS
      assert(!fetch_live_q||fetch_response_accepted_o)else $fatal(1,"CPU15_RA_ENGINE_CLEAR_LIVE_FETCH");
`endif
      state_q<=IDLE;fetch_live_q<=0;stop_reason_q<=0;count_q<=0;eviction_seen_q<=0;
    end else begin
      if(start_i)begin
`ifndef SYNTHESIS
        assert(state_q==IDLE&&!fetch_live_q)else $fatal(1,"CPU15_RA_ENGINE_REENTRY");
`endif
        state_q<=INITIALIZE;context_q<=context_i;pc_q<=trigger_pc_i+64'd4;
        trigger_rd_q<=trigger_rd_i;init_index_q<=0;sequence_q<=1;count_q<=0;stop_reason_q<=0;eviction_seen_q<=0;
        for(int r=0;r<32;r++)snapshot_q[r]<=snapshot_x_i[r];
      end else begin
        if(request_fire)begin
`ifndef SYNTHESIS
          assert(sequence_q!=64'hffff_ffff_ffff_ffff)else $fatal(1,"CPU15_RA_ENGINE_SEQUENCE_EXHAUSTED");
`endif
          sequence_q<=sequence_q+1'b1;
          if(request_instruction_o)begin fetch_live_q<=1;fetch_sequence_q<=sequence_q;fetch_pc_q<=pc_q;end
        end
        if(fetch_response_accepted_o)begin
          fetch_live_q<=0;
          if(active_i&&state_q!=STOPPED)begin
            if(response_error_i)begin state_q<=STOPPED;stop_reason_q<=3;end
            else begin
              instruction_q<=((fetch_live_q?fetch_pc_q:pc_q)&64'd4)!=0?response_data_i[63:32]:response_data_i[31:0];
              state_q<=EXECUTE;
            end
          end
        end
        if(temporary_eviction)eviction_seen_q<=1;
        case(state_q)
          IDLE:begin end
          INITIALIZE:if(init_index_q==31)state_q<=READY;else init_index_q<=init_index_q+1'b1;
          READY:if(active_i)state_q<=FETCH;
          FETCH:begin
            if(!fetch_allowed)begin state_q<=STOPPED;stop_reason_q<=4;end
            else if(request_fire&&!fetch_response_accepted_o)state_q<=FETCH_WAIT;
          end
          FETCH_WAIT:begin end
          EXECUTE:begin
            if(decoded==D_BAD)begin state_q<=STOPPED;stop_reason_q<=2;end
            else if((decoded==D_LOAD||decoded==D_STORE)&&map_accepted)begin
              address_q<=map_result;address_poison_q<=map_poison;address_source_q<=map_source0_value;
              state_q<=decoded==D_LOAD?LOAD_CHECK:STORE_READ;
            end
          end
          STORE_READ:if(map_accepted)begin store_data_q<=map_result;store_poison_q<=map_poison;state_q<=STORE_FINISH;end
          STORE_FINISH:begin end
          LOAD_CHECK:if(active_i&&prefetch_needed)state_q<=PREFETCH;
          PREFETCH:if(request_fire)state_q<=LOAD_FINISH;
          LOAD_FINISH:begin end
          STOPPED:begin end
          default:state_q<=IDLE;
        endcase
        if(pseudo_fire)begin
          count_q<=count_q+1'b1;pc_q<=next_pc;
          if(count_q+1>=64'(MAX_PSEUDO))begin state_q<=STOPPED;stop_reason_q<=1;end
          else state_q<=FETCH;
        end
        if(!active_i&&state_q!=IDLE&&state_q!=INITIALIZE&&state_q!=READY&&state_q!=STOPPED)begin
          state_q<=STOPPED;stop_reason_q<=5;
        end
`ifndef SYNTHESIS
        if(map_execute)assert(map_execute_ready&&map_accepted&&!map_rejected)else $fatal(1,"CPU15_RA_ENGINE_OPERAND_OWNER");
        if(temporary_store_valid)assert(temporary_store_ready)else $fatal(1,"CPU15_RA_ENGINE_TEMP_READY");
`endif
      end
    end
  end
  logic unused_map_observations;
  assign unused_map_observations=^{map_address,map_branch};
`ifndef SYNTHESIS
  initial begin
    if(OWNER_W<1||MAX_PSEUDO<1||TEMP_WORDS<1||(TEMP_WORDS&(TEMP_WORDS-1))!=0)
      $fatal(1,"CPU15_RA_ENGINE_PARAMETERS");
  end
`endif
endmodule
`default_nettype wire
