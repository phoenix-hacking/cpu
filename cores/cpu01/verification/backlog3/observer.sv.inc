  // Verification-only observer. Raw encoding and bit-vector arithmetic are
  // independent of dec, alu_result and branch_taken. Production logic is intact.
  logic [31:0] ref_a,ref_b,ref_result,ref_delta,ref_target;
  logic ref_alu,ref_branch,ref_condition,ref_trap;
  logic exp_valid,exp_branch,exp_trap;
  logic [31:0] exp_pc,exp_next,exp_value,exp_word;
  logic [4:0] exp_rd;
  wire proof_retired = retire_o.valid;
  logic owner,instruction_owner,data_sent,was_held;
  logic [69:0] held_payload;
  logic [5:0] age;
  state_e previous_state;
  logic previous_valid,legal_edge;
  logic [2:0] request_wait,response_wait;
  always_comb begin
    ref_a=insn_q[19:15]==0 ? 32'b0:gpr_q[insn_q[19:15]];
    ref_b=insn_q[6:0]==7'h13 ? {{20{insn_q[31]}},insn_q[31:20]}:
      (insn_q[24:20]==0 ? 32'b0:gpr_q[insn_q[24:20]]);
    ref_alu=(insn_q[6:0]==7'h33 && (insn_q[31:25]==0 ||
      (insn_q[31:25]==32 && (insn_q[14:12]==0 || insn_q[14:12]==5)))) ||
      (insn_q[6:0]==7'h13 && ((insn_q[14:12]!=1&&insn_q[14:12]!=5) ||
      insn_q[31:25]==0 || (insn_q[14:12]==5&&insn_q[31:25]==32)));
    case(insn_q[14:12])
      0:ref_result=insn_q[6:0]==7'h33&&insn_q[30] ? ref_a-ref_b:ref_a+ref_b;
      1:ref_result=ref_a<<ref_b[4:0];
      2:ref_result={31'b0,ref_a[31]!=ref_b[31] ? ref_a[31]:ref_a<ref_b};
      3:ref_result={31'b0,ref_a<ref_b};
      4:ref_result=ref_a^ref_b;
      5:begin if(insn_q[30])ref_result=$signed(ref_a)>>>ref_b[4:0];else ref_result=ref_a>>ref_b[4:0];end
      6:ref_result=ref_a|ref_b;
      default:ref_result=ref_a&ref_b;
    endcase
    ref_branch=insn_q[6:0]==7'h63&&(insn_q[14:12]<2||insn_q[14]);
    case(insn_q[14:12])
      0:ref_condition=ref_a==ref_b;
      1:ref_condition=ref_a!=ref_b;
      4:ref_condition=ref_a[31]!=ref_b[31] ? ref_a[31]:ref_a<ref_b;
      5:ref_condition=ref_a[31]!=ref_b[31] ? !ref_a[31]:ref_a>=ref_b;
      6:ref_condition=ref_a<ref_b;
      7:ref_condition=ref_a>=ref_b;
      default:ref_condition=0;
    endcase
    ref_delta={{19{insn_q[31]}},insn_q[31],insn_q[7],insn_q[30:25],insn_q[11:8],1'b0};
    ref_target=pc_q+ref_delta;
    ref_trap=ref_condition&&ref_target[1:0]!=0;
  end
  always_comb begin
    legal_edge=0;
    case(previous_state)
      FETCH_REQ:legal_edge=state_q==FETCH_REQ||state_q==FETCH_RSP||state_q==HALTED;
      FETCH_RSP:legal_edge=state_q==FETCH_RSP||state_q==EXECUTE||state_q==HALTED;
      EXECUTE:legal_edge=state_q==FETCH_REQ||state_q==DATA_REQ||state_q==HALTED;
      DATA_REQ:legal_edge=state_q==DATA_REQ||state_q==DATA_RSP;
      DATA_RSP:legal_edge=state_q==DATA_RSP||state_q==FETCH_REQ||state_q==HALTED;
      HALTED:legal_edge=state_q==HALTED;
      default:legal_edge=0;
    endcase
  end
  always @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni)begin
      exp_valid<=0;exp_branch<=0;exp_trap<=0;exp_pc<=0;exp_next<=0;exp_value<=0;exp_word<=0;exp_rd<=0;
      previous_state<=FETCH_REQ;previous_valid<=0;
      owner<=0;instruction_owner<=0;data_sent<=0;was_held<=0;held_payload<=0;age<=0;request_wait<=0;response_wait<=0;
    end else begin
      previous_state<=state_q;previous_valid<=1;
      exp_valid<=state_q==EXECUTE&&(ref_alu||ref_branch);
      exp_branch<=ref_branch;exp_trap<=ref_branch&&ref_trap;
      exp_pc<=pc_q;exp_next<=ref_branch ? (ref_trap ? pc_q:ref_condition ? ref_target:pc_q+4):pc_q+4;
      exp_value<=ref_result;exp_word<=insn_q;exp_rd<=insn_q[11:7];
      if(mem_rsp_ready_o&&mem_rsp_valid_i)owner<=0;
      if(mem_req_valid_o&&mem_req_ready_i)owner<=1;
      if(retire_o.valid)instruction_owner<=0;
      if(mem_req_valid_o&&mem_req_ready_i&&mem_req_instr_o)begin instruction_owner<=1;data_sent<=0;end
      if(mem_req_valid_o&&mem_req_ready_i&&!mem_req_instr_o)data_sent<=1;
      was_held<=mem_req_valid_o&&!mem_req_ready_i;
      held_payload<={mem_req_instr_o,mem_req_write_o,mem_req_wstrb_o,mem_req_addr_o,mem_req_wdata_o};
      if(!instruction_owner||retire_o.valid)age<=0;else age<=age+1;
      if(mem_req_valid_o&&!mem_req_ready_i)request_wait<=request_wait+1;else request_wait<=0;
      if(mem_rsp_ready_o&&!mem_rsp_valid_i)response_wait<=response_wait+1;else response_wait<=0;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&(gpr_q[0]!=0 || state_q>HALTED || pc_q[1:0]!=0);
    proof_bad[1]=rst_ni&&exp_valid&&(!retire_o.valid || retire_o.insn!=exp_word || retire_o.pc!=exp_pc || retire_o.next_pc!=exp_next ||
      retire_o.trap!=exp_trap || retire_o.rd_we!=(!exp_branch&&exp_rd!=0) ||
      (!exp_branch&&exp_rd!=0&&(retire_o.rd_addr!=exp_rd || retire_o.rd_wdata!=exp_value || gpr_q[exp_rd]!=exp_value)) ||
      (exp_branch&&(retire_o.rd_addr!=0 || retire_o.rd_wdata!=0)));
    proof_bad[2]=rst_ni&&((previous_valid&&!legal_edge) || (pc_q[1:0]!=0) || (instruction_owner!=((state_q>=FETCH_RSP&&state_q<=DATA_RSP)||retire_o.valid)) ||
      ((state_q==DATA_REQ||state_q==FETCH_RSP||state_q==EXECUTE)&&data_sent) || (state_q>HALTED) || (owner!=(state_q==FETCH_RSP||state_q==DATA_RSP)) ||
      (mem_req_valid_o&&mem_req_ready_i&&owner) || (retire_o.valid&&!instruction_owner) ||
      (mem_req_valid_o&&mem_req_ready_i&&!mem_req_instr_o&&data_sent) ||
      (was_held&&(!mem_req_valid_o||held_payload!={mem_req_instr_o,mem_req_write_o,mem_req_wstrb_o,mem_req_addr_o,mem_req_wdata_o})));
    proof_bad[3]=rst_ni&&((request_wait>3)||(response_wait>3)||
      (instruction_owner&&!retire_o.valid&&(age>20 ||
      (state_q==FETCH_RSP&&age>response_wait+1) ||
      (state_q==EXECUTE&&age>5) ||
      (state_q==DATA_REQ&&age>request_wait+6) ||
      (state_q==DATA_RSP&&age>response_wait+10))));
    proof_witness=0;
    for(integer p=0;p<6;p=p+1)proof_witness[p]=rst_ni&&state_q==p;
    proof_witness[6]=rst_ni&&exp_valid&&!exp_branch&&exp_rd!=0;
    proof_witness[7]=rst_ni&&exp_valid&&!exp_branch&&exp_rd==0;
    proof_witness[8]=rst_ni&&exp_valid&&exp_branch&&exp_next!=exp_pc+4&&!exp_trap;
    proof_witness[9]=rst_ni&&exp_valid&&exp_branch&&exp_next==exp_pc+4;
    proof_witness[10]=rst_ni&&exp_valid&&exp_branch&&exp_trap;
    proof_witness[11]=rst_ni&&mem_req_valid_o&&mem_req_write_o;
    proof_witness[12]=rst_ni&&mem_req_valid_o&&!mem_req_instr_o&&!mem_req_write_o;
    proof_witness[13]=rst_ni&&was_held&&mem_req_valid_o;
    proof_witness[14]=rst_ni&&owner&&!mem_rsp_valid_i;
    proof_witness[15]=rst_ni&&retire_o.valid&&instruction_owner;
    proof_witness[16]=rst_ni&&previous_valid&&previous_state==0&&state_q==0;
    proof_witness[17]=rst_ni&&previous_valid&&previous_state==0&&state_q==1;
    proof_witness[18]=rst_ni&&previous_valid&&previous_state==1&&state_q==1;
    proof_witness[19]=rst_ni&&previous_valid&&previous_state==1&&state_q==2;
    proof_witness[20]=rst_ni&&previous_valid&&previous_state==1&&state_q==5;
    proof_witness[21]=rst_ni&&previous_valid&&previous_state==2&&state_q==0;
    proof_witness[22]=rst_ni&&previous_valid&&previous_state==2&&state_q==3;
    proof_witness[23]=rst_ni&&previous_valid&&previous_state==2&&state_q==5;
    proof_witness[24]=rst_ni&&previous_valid&&previous_state==3&&state_q==3;
    proof_witness[25]=rst_ni&&previous_valid&&previous_state==3&&state_q==4;
    proof_witness[26]=rst_ni&&previous_valid&&previous_state==4&&state_q==4;
    proof_witness[27]=rst_ni&&previous_valid&&previous_state==4&&state_q==0;
    proof_witness[28]=rst_ni&&previous_valid&&previous_state==4&&state_q==5;
    proof_witness[29]=rst_ni&&previous_valid&&previous_state==5&&state_q==5;
    proof_witness[30]=rst_ni&&request_wait==3&&mem_req_valid_o;
    proof_witness[31]=rst_ni&&response_wait==3&&owner;
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni)begin
    assume(request_wait<3 || mem_req_ready_i);
    assume(response_wait<3 || mem_rsp_valid_i);
  end
`endif
