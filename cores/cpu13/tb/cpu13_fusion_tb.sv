`timescale 1ns/1ps
// Independent architectural encoding and two-completion scoreboard. The
// checker never calls cpu13_fusion_pkg::lui_addi_pair or a DUT execute helper.
module cpu13_fusion_tb;
  import cpu05_pkg::*;
  import cpu08_pkg::*;
  import cpu13_fusion_pkg::*;
  logic clk,rst_n,enable,single_step,eligible,ready;
  logic[31:0] raw[2];logic[63:0] pc[2];
  csr_state_t csr_state;
  uop_t decoded[2],first,second;
  fusion_request_t request,owner,expected_owner;
  result_t result[2],expected_result[2];logic[1:0] result_ready;
  logic[63:0] operations;
  longint unsigned accepted,delivered,checks;
  int seed;
  cpu08_decode decode_first(.raw_i(raw[0]),.pc_i(pc[0]),.csr_i(csr_state),.uop_o(decoded[0]));
  cpu08_decode decode_second(.raw_i(raw[1]),.pc_i(pc[1]),.csr_i(csr_state),.uop_o(decoded[1]));
  cpu13_fusion_match matcher(.first_i(first),.second_i(second),.enable_i(enable),.single_step_i(single_step),.eligible_o(eligible));
  cpu13_fused_execute execute(.clk_i(clk),.rst_ni(rst_n),.request_i(request),.ready_o(ready),
    .result_o(result),.result_ready_i(result_ready),.accepted_operations_o(operations),.owner_o(owner));

  function automatic logic[31:0] upper_raw(input int rd,length,sign_index);
    int immediate;
    if(length==2)begin
      case(sign_index)0:immediate=1;1:immediate=31;2:immediate=-32;default:immediate=-1;endcase
      return 32'(16'h6001)|(32'((immediate>>5)&1)<<12)|(32'(rd)<<7)|(32'(immediate&31)<<2);
    end
    case(sign_index)0:immediate=1;1:immediate='h7ffff;2:immediate='h80000;default:immediate='hfffff;endcase
    return (32'(immediate)<<12)|(32'(rd)<<7)|32'h37;
  endfunction
  function automatic logic[31:0] lower_raw(input int rd,rs,length,sign_index);
    int immediate;
    if(length==2)begin
      case(sign_index)0:immediate=0;1:immediate=31;2:immediate=-32;default:immediate=-1;endcase
      return 32'h1|(32'((immediate>>5)&1)<<12)|(32'(rd)<<7)|(32'(immediate&31)<<2);
    end
    case(sign_index)0:immediate=0;1:immediate=2047;2:immediate=-2048;default:immediate=-1;endcase
    return (32'(immediate&4095)<<20)|(32'(rs)<<15)|(32'(rd)<<7)|32'h13;
  endfunction
  task automatic pair(input int rd,l0,l1,sign_index);
    raw[0]=upper_raw(rd,l0,sign_index);raw[1]=lower_raw(rd,rd,l1,sign_index);
    pc[0]=64'h80000102;pc[1]=pc[0]+64'(l0);#1;first=decoded[0];second=decoded[1];#1;
  endtask
  task automatic expect_match(input bit expected,input string label_text);
    #1;
    if(eligible!==expected)$fatal(1,"CPU13_FUSION_ELIGIBILITY %s raw=%h/%h got=%b expected=%b",label_text,raw[0],raw[1],eligible,expected);
    checks++;
  endtask
  task automatic compare_results();
    if(ready!==(!expected_result[0].valid&&!expected_result[1].valid))$fatal(1,"CPU13_FUSION_READY");
    if(operations!=accepted||owner!==expected_owner)$fatal(1,"CPU13_FUSION_OWNER_COUNT");
    for(int lane=0;lane<2;lane++)begin
      if(result[lane].valid!==expected_result[lane].valid)$fatal(1,"CPU13_FUSION_RESULT_VALID lane=%0d",lane);
      if(expected_result[lane].valid&&result[lane]!==expected_result[lane])
        $fatal(1,"CPU13_FUSION_RESULT lane=%0d got=%h expected=%h",lane,result[lane],expected_result[lane]);
      checks++;
    end
  endtask
  task automatic edge_cycle();
    bit can_accept;
    logic signed[31:0] upper_value;
    logic signed[11:0] addend;
    logic[63:0] intermediate,final_value;
    #1;if(rst_n)compare_results();can_accept=!expected_result[0].valid&&!expected_result[1].valid;
    if(!rst_n)begin
      accepted=0;expected_result[0]='0;expected_result[1]='0;expected_owner='0;
    end else begin
      for(int lane=0;lane<2;lane++)if(expected_result[lane].valid&&result_ready[lane])begin
        expected_result[lane].valid=0;delivered++;
      end
      if(request.valid&&can_accept)begin
        upper_value=$signed({request.first_uop.insn[31:12],12'b0});
        addend=$signed(request.second_uop.insn[31:20]);
        intermediate=64'(upper_value);final_value=intermediate+64'(addend);
        expected_owner=request;accepted++;
        for(int lane=0;lane<2;lane++)begin expected_result[lane]='0;expected_result[lane].valid=1;end
        expected_result[0].token=request.first_token;expected_result[0].value=intermediate;
        expected_result[0].next_pc=request.first_uop.pc+64'(request.first_uop.length);
        expected_result[1].token=request.second_token;expected_result[1].value=final_value;
        expected_result[1].next_pc=request.second_uop.pc+64'(request.second_uop.length);
      end
    end
    #3;clk=1;#1;compare_results();#5;clk=0;
  endtask
  initial begin
    clk=0;rst_n=0;enable=1;single_step=0;request='0;result_ready=0;
    first='0;second='0;raw[0]=0;raw[1]=0;pc[0]=0;pc[1]=0;
    csr_state='0;csr_state.privilege=PRIV_M;csr_state.mstatus[14:13]=3;
    expected_result[0]='0;expected_result[1]='0;expected_owner='0;accepted=0;delivered=0;checks=0;seed=1;
    void'($value$plusargs("SEED=%d",seed));
    // Actual raw encodings: C.LUI x0 and C.ADDI16SP are not LUI candidates.
    for(int l0=2;l0<=4;l0+=2)for(int l1=2;l1<=4;l1+=2)
      for(int rd=0;rd<32;rd++)for(int sign_index=0;sign_index<4;sign_index++)begin
        bit legal_pair;
        pair(rd,l0,l1,sign_index);legal_pair=rd!=0&&(l0!=2||rd!=2);
        expect_match(legal_pair,"encoding");
        if(legal_pair&&(first.raw!=raw[0]||second.raw!=raw[1]||first.length!=3'(l0)||second.length!=3'(l1)))
          $fatal(1,"CPU13_FUSION_ORIGINAL_ENCODING");
        $display("CPU13_MATRIX id=CPU13-V001 group=encoding cell=first_length=%0d,second_length=%0d,rd=%0d,sign=%0d checks=1",l0,l1,rd,sign_index);
      end
    // Near matches cross every length geometry. C.ADDI encodes rs1=rd, so
    // independently changed source-only/destination-only aliases are excluded
    // when the second encoding is compressed (recorded in the domain file).
    for(int l0=2;l0<=4;l0+=2)for(int l1=2;l1<=4;l1+=2)
      for(int rd_class=0;rd_class<4;rd_class++)for(int alias_case=0;alias_case<4;alias_case++)
      for(int opcode_case=0;opcode_case<5;opcode_case++)for(int sign_index=0;sign_index<4;sign_index++)
        for(int enabled=0;enabled<2;enabled++)for(int stepped=0;stepped<2;stepped++)
          if(l1==4||alias_case==0||alias_case==3)begin
          int rd,rs,rd2;bit expected;
          case(rd_class)0:rd=0;1:rd=1;2:rd=2;default:rd=31;endcase
          rs=rd;rd2=rd;if(alias_case==1)rs=(rd+1)%32;if(alias_case==2)rd2=(rd+1)%32;if(alias_case==3)begin rs=(rd+1)%32;rd2=rs;end
          raw[0]=upper_raw(rd,l0,sign_index);raw[1]=lower_raw(rd2,rs,l1,sign_index);
          case(opcode_case)
            1:if(l0==2)raw[0][15:13]=3'b010;else raw[0][6:0]=7'h17;
            2:if(l1==2)raw[1][15:13]=3'b001;else raw[1][6:0]=7'h1b;
            3:if(l1==2)raw[1][15:13]=3'b010;else raw[1][14:12]=3'b110;
            4:if(l1==2)begin raw[1][1:0]=2'b10;raw[1][6:2]=5'b00001;raw[1][12]=0;end
              else begin raw[1][6:0]=7'h03;raw[1][14:12]=3'b011;end
            default:begin end
          endcase
          pc[0]=64'h80000100;pc[1]=pc[0]+64'(l0);#1;first=decoded[0];second=decoded[1];enable=1'(enabled);single_step=1'(stepped);
          expected=enabled!=0&&stepped==0&&rd!=0&&(l0!=2||rd!=2)&&alias_case==0&&opcode_case==0;
          expect_match(expected,"near_match");
          $display("CPU13_MATRIX id=CPU13-V001 group=near_match cell=first_length=%0d,second_length=%0d,rd_class=%0d,alias=%0d,opcode=%0d,sign=%0d,enabled=%0d,step=%0d checks=1",l0,l1,rd_class,alias_case,opcode_case,sign_index,enabled,stepped);
        end
    enable=1;single_step=0;
    // Fault/interrupt/control/security/metadata boundaries are externally
    // supplied decoded records; mutate one member and require no pairing.
    for(int boundary=0;boundary<14;boundary++)for(int member=0;member<2;member++)
      for(int lengths=0;lengths<4;lengths++)begin
        uop_t changed;
        pair(5,2+2*(lengths&1),2+2*((lengths>>1)&1),3);changed=member==0?first:second;
        case(boundary)
          0:changed.fault=1;1:changed.interrupt_taken=1;2:changed.serializing=1;
          3:changed.kind=OP_CONTROL;4:changed.privilege=PRIV_U;5:changed.destination_fp=1;
          6:changed.source_fp=3'b001;7:changed.destination_valid=0;8:changed.fp_dirty=1;
          9:changed.length=3;10:changed.predicted_pc+=2;11:changed.pc+=2;
          12:changed.destination=6;13:changed.source_used=3'b010;default:begin end
        endcase
        if(member==0)first=changed;else second=changed;
        expect_match(0,"boundary");
        $display("CPU13_MATRIX id=CPU13-V004 group=eligibility_boundary cell=boundary=%0d,member=%0d,lengths=%0d checks=1",boundary,member,lengths);
      end
    // Edge-sensitive output scoreboard checks all transport orders, including
    // completion 1 delivered before completion 0. Retirement order is checked
    // separately against the real CPU13 backend/full core.
    edge_cycle();rst_n=1;
    for(int lengths=0;lengths<4;lengths++)for(int sign_index=0;sign_index<4;sign_index++)for(int stalls=0;stalls<4;stalls++)begin
      longint unsigned before_operations,before_delivered;
      pair(5,2+2*(lengths&1),2+2*((lengths>>1)&1),sign_index);
      before_operations=accepted;before_delivered=delivered;
      request='0;request.valid=1;request.first_token=1+accepted*2;request.second_token=request.first_token+1;
      request.first_uop=first;request.second_uop=second;result_ready=0;edge_cycle();
      // A valid competing request during occupation must never acquire owner.
      request.first_token+=1000;request.second_token+=1000;edge_cycle();request.valid=0;
      case(stalls)
        0:result_ready=2'b11;
        1:result_ready=2'b01;
        2:result_ready=2'b10;
        3:begin result_ready=0;repeat(4)edge_cycle();result_ready=2'b10;end
        default:begin end
      endcase
      edge_cycle();result_ready=2'b11;edge_cycle();
      if(accepted!=before_operations+1||delivered!=before_delivered+2)$fatal(1,"CPU13_FUSION_TWO_RESULTS");
      $display("CPU13_MATRIX id=CPU13-V002 group=execution_boundary cell=lengths=%0d,sign=%0d,stall=%0d checks=2",lengths,sign_index,stalls);
    end
    for(int pending_mask=1;pending_mask<4;pending_mask++)begin
      pair(31,4,4,2);request='0;request.valid=1;request.first_token=1+accepted*2;request.second_token=request.first_token+1;
      request.first_uop=first;request.second_uop=second;result_ready=0;edge_cycle();request.valid=0;
      result_ready=2'(~pending_mask);edge_cycle();rst_n=0;edge_cycle();rst_n=1;result_ready=3;edge_cycle();
      if(result[0].valid||result[1].valid||operations!=0)$fatal(1,"CPU13_FUSION_RESET_OWNER");
    end
    $display("CPU13_FUSION_PASS checks=%0d completions=%0d seed=%0d",checks,delivered,seed);$finish;
  end
endmodule
