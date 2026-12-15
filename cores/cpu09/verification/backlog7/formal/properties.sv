`timescale 1ns/1ps
// Reduced actual-source induction. The identical STATE_CHECKS macro is used on
// q and d: every conjunct of the assumed invariant is independently proved.
// No fairness, response-delay bound, or result-data restriction is a safety
// premise. All token comparisons and values retain the production 64 bits.
`define STATE_CHECKS(C,R,H,XM,FM,X,HEAD,TAIL,COUNT,TOKEN,RR) \
  C='1; \
  C[0]=(COUNT<=2&&HEAD<2&&TAIL<2&&TOKEN>=1&&TOKEN<=7&&RR<5); \
  C[1]=(TAIL==(HEAD^COUNT[0]))&&R[HEAD].valid==(COUNT!=0)&&R[!HEAD].valid==(COUNT==2); \
  if(COUNT==2)C[2]=(R[HEAD].token<R[!HEAD].token); \
  for(int i=0;i<2;i++)begin \
    C[3]&=R[i].token<TOKEN&&R[i].result.token<TOKEN; \
    C[4]&=R[i].uop.destination<4; \
    for(int s=0;s<3;s++)begin \
      C[3]&=R[i].source_token[s]<TOKEN; \
      C[4]&=R[i].uop.source_reg[s]<4; \
    end \
    if(R[i].valid)begin \
      int held_count; \
      held_count=0; \
      C[5]&=R[i].token!=0&&R[i].uop.kind<=OP_SERIAL; \
      C[6]&=(!R[i].accepted||R[i].scheduled)&&(!R[i].scheduled||R[i].ready==7); \
      C[7]&=!R[i].done||(R[i].result.valid&&R[i].result.token==R[i].token); \
      for(int j=i+1;j<2;j++)if(R[j].valid)C[8]&=R[i].token!=R[j].token; \
      for(int s=0;s<3;s++)begin \
        C[9]&=R[i].source_token[s]<R[i].token; \
        if(!R[i].ready[s])begin \
          logic producer_present; \
          producer_present=0; \
          for(int j=0;j<2;j++) \
            if(R[j].valid&&R[j].token==R[i].source_token[s]&&(!R[j].done||R[j].result.fault))producer_present=1; \
          C[10]&=R[i].source_token[s]!=0&&producer_present; \
        end \
        if(R[i].source_token[s]!=0)begin \
          C[20]&=R[i].uop.source_used[s]&&(R[i].uop.source_fp[s]||R[i].uop.source_reg[s]!=0); \
          for(int j=0;j<2;j++)if(R[j].valid&&R[j].token==R[i].source_token[s]) \
            C[20]&=R[j].uop.destination_valid&&R[j].uop.destination_fp==R[i].uop.source_fp[s]&&R[j].uop.destination==R[i].uop.source_reg[s]; \
        end \
      end \
      for(int p=0;p<5;p++)if(H[p].valid&&H[p].token==R[i].token)held_count++; \
      C[11]&=!(R[i].scheduled&&!R[i].accepted)||(held_count==1); \
    end \
  end \
  for(int p=0;p<5;p++)begin \
    logic owner_present,payload_matches; \
    owner_present=0;payload_matches=0; \
    C[12]&=H[p].token<TOKEN; \
    for(int i=0;i<2;i++)if(R[i].valid&&R[i].token==H[p].token)begin \
      if(R[i].scheduled&&!R[i].accepted&&!R[i].done)owner_present=1; \
      if(H[p].uop==R[i].uop&&H[p].operand==R[i].operand&&H[p].source_token==R[i].source_token&&compatible_unit(p,R[i].uop.kind))payload_matches=1; \
    end \
    C[13]&=!H[p].valid||owner_present; \
    C[15]&=!H[p].valid||payload_matches; \
    for(int j=p+1;j<5;j++)C[14]&=!H[p].valid||!H[j].valid||H[p].token!=H[j].token; \
  end \
  C[16]=!H[FU_SERIAL].valid||(COUNT!=0&&H[FU_SERIAL].token==R[HEAD].token); \
  for(int r=0;r<4;r++)begin \
    logic [63:0] youngest_x,youngest_f; \
    youngest_x=0;youngest_f=0; \
    for(int i=0;i<2;i++)if(R[i].valid&&R[i].uop.destination_valid&&R[i].uop.destination==5'(r))begin \
      if(R[i].uop.destination_fp)begin \
        if(R[i].token>youngest_f)youngest_f=R[i].token; \
      end else if(r!=0&&R[i].token>youngest_x)youngest_x=R[i].token; \
    end \
    C[17]&=XM[r]==youngest_x;C[18]&=FM[r]==youngest_f; \
  end \
  C[19]=X[0]==0&&XM[0]==0;

module cpu09_backlog7_properties #(parameter bit BASE=0)(
  input logic clk_i,
  input logic [5:0] property_select,
  input logic [1:0] offer,
  input cpu08_pkg::uop_t supplied_operation[2],
  input logic [4:0] unit_ready,
  input cpu08_pkg::result_t response[5],
  input logic commit,flush,
  input logic [4:0] observed_register,
  output logic bad,
  output logic [20:0] current_checks,next_checks,
  output logic [14:0] consequences
);
  import cpu05_pkg::*;import cpu08_pkg::*;
  uop_t operation[2];logic [1:0] valid,ready;
  logic rst=0;always_ff @(posedge clk_i)rst<=1;
  issue_t issue[5];logic [4:0] result_ready;
  retire_t retire0,retire1;
  logic redirect,empty;logic [63:0] redirect_pc,x[32],f[32];
  allocation_t allocation[2];backend_debug_t debug;
  cpu09_backend #(.ENTRIES(2)) dut(
    .clk_i,.rst_ni(BASE?rst:1'b1),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
    .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),
    .commit_ready_i(commit),.flush_i(flush),.retire0_o(retire0),.retire1_o(retire1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),
    .allocation_o(allocation),.debug_o(debug));

  function automatic logic compatible_unit(input int p,input op_kind_t kind);
    case(p)
      FU_ALU0,FU_ALU1:return kind==OP_ALU||kind==OP_CONTROL;
      FU_MDU:return kind==OP_MDU;
      FU_FP:return kind==OP_FP;
      default:return kind==OP_SERIAL;
    endcase
  endfunction
  function automatic logic [3:0] rr_distance(input logic [2:0] start,input int p);
    return 4'(p)>=4'(start)?4'(p)-4'(start):4'(p)+4'd5-4'(start);
  endfunction

  logic operands_retained,operands_delivered,architectural_effects,stable_identity;
  logic safe_holds,safe_birth,safe_rr,head_service,conditional_clear;
  logic live_conservation,recovery_conservation;
  logic [4:0] current_rank,next_rank;
  logic [63:0] expected_integer,expected_fp;
  always_comb begin
    // Four names per namespace; six allocation lifetimes. The finite allocation
    // domain avoids pretending that a simulation-only overflow assertion enforces
    // an unlimited hardware lifetime. Response identities remain unconstrained.
    for(int lane=0;lane<2;lane++)begin
      operation[lane]=supplied_operation[lane];
      operation[lane].destination={3'b0,supplied_operation[lane].destination[1:0]};
      for(int s=0;s<3;s++)operation[lane].source_reg[s]={3'b0,supplied_operation[lane].source_reg[s][1:0]};
    end
    valid={offer[1]&&offer[0]&&dut.token_q<6,offer[0]&&dut.token_q<7};
    assume(operation[0].kind<=OP_SERIAL&&operation[1].kind<=OP_SERIAL);
    `STATE_CHECKS(current_checks,dut.rob_q,dut.held_q,dut.xmap_q,dut.fmap_q,dut.x_q,dut.head_q,dut.tail_q,dut.count_q,dut.token_q,dut.result_rr_q)
    `STATE_CHECKS(next_checks,dut.rob_d,dut.held_d,dut.xmap_d,dut.fmap_d,dut.x_d,dut.head_d,dut.tail_d,dut.count_d,dut.token_d,dut.result_rr_d)
    if(!BASE)assume(&current_checks);

    operands_retained=1;operands_delivered=1;stable_identity=1;
    for(int i=0;i<2;i++)for(int j=0;j<2;j++)
      if(dut.rob_q[i].valid&&dut.rob_d[j].valid&&dut.rob_q[i].token==dut.rob_d[j].token)begin
        stable_identity&=dut.rob_q[i].uop==dut.rob_d[j].uop&&
          dut.rob_q[i].source_token==dut.rob_d[j].source_token&&
          (!dut.rob_q[i].scheduled||dut.rob_d[j].scheduled)&&
          (!dut.rob_q[i].accepted||dut.rob_d[j].accepted)&&
          (!dut.rob_q[i].done||(dut.rob_d[j].done&&dut.rob_d[j].result==dut.rob_q[i].result));
        for(int s=0;s<3;s++)begin
          if(dut.rob_q[i].ready[s])
            operands_retained&=dut.rob_d[j].ready[s]&&dut.rob_d[j].operand[s]==dut.rob_q[i].operand[s];
          else if(dut.rob_d[j].ready[s])begin
            logic matched;
            matched=0;
            for(int p=0;p<5;p++)
              if(response[p].valid&&result_ready[p]&&!response[p].fault&&
                 response[p].token==dut.rob_q[i].source_token[s]&&response[p].value==dut.rob_d[j].operand[s])matched=1;
            operands_delivered&=matched;
          end
        end
      end

    // Architectural writes are checked from the observable retirement stream,
    // independently of map update or result acceptance internals.
    architectural_effects=1;
    if(retire1.valid)architectural_effects&=retire0.valid&&!retire0.trap&&!retire1.trap&&retire1.order==retire0.order+1;
    if(retire0.valid)architectural_effects&=dut.rob_q[dut.head_q].valid&&dut.rob_q[dut.head_q].done&&
      retire0==retirement(dut.rob_q[dut.head_q].uop,dut.rob_q[dut.head_q].result,dut.order_q);
    // Independent trap/effect checks complement the full retirement projection.
    // A change to the production retirement() helper cannot make its own oracle
    // accept a faulting register write, memory effect or floating-point flag.
    if(retire0.valid)begin
      architectural_effects&=retire0.trap==dut.rob_q[dut.head_q].result.fault&&
        retire0.pc==dut.rob_q[dut.head_q].uop.pc&&retire0.insn==dut.rob_q[dut.head_q].uop.raw&&
        retire0.order==dut.order_q&&retire0.cause==dut.rob_q[dut.head_q].result.cause&&
        retire0.tval==dut.rob_q[dut.head_q].result.tval;
      if(retire0.trap)architectural_effects&=!retire0.rd_write&&!retire0.fp_write&&!retire0.mem_valid&&
        !retire0.mem_write&&retire0.fflags==0;
    end
    if(retire1.valid)architectural_effects&=retire1==retirement(dut.rob_q[!dut.head_q].uop,dut.rob_q[!dut.head_q].result,dut.order_q+1);
    if(dut.count_q!=0&&!dut.rob_q[dut.head_q].done)architectural_effects&=!retire0.valid&&!retire1.valid;
    if(commit&&!flush&&dut.count_q!=0&&dut.rob_q[dut.head_q].done&&dut.rob_q[dut.head_q].result.fault)
      architectural_effects&=retire0.valid&&retire0.trap&&!retire1.valid&&dut.count_d==0&&redirect&&
        redirect_pc==dut.rob_q[dut.head_q].result.next_pc;
    architectural_effects&=dut.order_d==dut.order_q+64'(retire0.valid)+64'(retire1.valid);
    expected_integer=dut.x_q[observed_register];expected_fp=dut.f_q[observed_register];
    if(retire0.valid&&retire0.rd_write&&retire0.rd==observed_register)expected_integer=retire0.rd_data;
    if(retire1.valid&&retire1.rd_write&&retire1.rd==observed_register)expected_integer=retire1.rd_data;
    if(retire0.valid&&retire0.fp_write&&retire0.fd==observed_register)expected_fp=retire0.fd_data;
    if(retire1.valid&&retire1.fp_write&&retire1.fd==observed_register)expected_fp=retire1.fd_data;
    if(observed_register==0)expected_integer=0;
    architectural_effects&=dut.x_d[observed_register]==expected_integer&&dut.f_d[observed_register]==expected_fp;

    safe_holds=1;
    for(int p=0;p<5;p++)begin
      logic surviving;
      surviving=0;
      for(int i=0;i<2;i++)if(dut.rob_d[i].valid&&dut.rob_d[i].token==dut.held_q[p].token)surviving=1;
      if(dut.held_q[p].valid&&!unit_ready[p]&&surviving)safe_holds&=dut.held_d[p]==dut.held_q[p]&&issue[p]==dut.held_q[p];
      if(issue[p].valid)safe_holds&=surviving&&issue[p]==dut.held_q[p];
    end

    // The birth oracle scans older live identities and chooses the maximum
    // dynamic age. It does not read either DUT producer map.
    safe_birth=1;
    for(int i=0;i<2;i++)if(dut.rob_d[i].valid&&dut.rob_d[i].token>=dut.token_q)
      for(int s=0;s<3;s++)begin
        logic [63:0] expected_tag,expected_value;
        logic expected_ready;
        expected_tag=0;expected_value=0;expected_ready=1;
        if(dut.rob_d[i].uop.source_used[s])begin
          if(dut.rob_d[i].uop.source_fp[s])expected_value=dut.f_d[dut.rob_d[i].uop.source_reg[s]];
          else if(dut.rob_d[i].uop.source_reg[s]!=0)expected_value=dut.x_d[dut.rob_d[i].uop.source_reg[s]];
          for(int j=0;j<2;j++)
            if(dut.rob_d[j].valid&&dut.rob_d[j].token<dut.rob_d[i].token&&dut.rob_d[j].token>expected_tag&&
               dut.rob_d[j].uop.destination_valid&&dut.rob_d[j].uop.destination_fp==dut.rob_d[i].uop.source_fp[s]&&
               dut.rob_d[j].uop.destination==dut.rob_d[i].uop.source_reg[s]&&
               (dut.rob_d[j].uop.destination_fp||dut.rob_d[j].uop.destination!=0))begin
              expected_tag=dut.rob_d[j].token;expected_ready=dut.rob_d[j].done&&!dut.rob_d[j].result.fault;
              if(expected_ready)expected_value=dut.rob_d[j].result.value;
            end
        end
        safe_birth&=dut.rob_d[i].source_token[s]==expected_tag&&dut.rob_d[i].ready[s]==expected_ready;
        if(expected_ready)safe_birth&=dut.rob_d[i].operand[s]==expected_value;
      end

    conditional_clear=1;
    for(int i=0;i<2;i++)if(dut.rob_d[i].valid&&dut.rob_d[i].uop.destination_valid)begin
      logic youngest;
      youngest=1;
      for(int j=0;j<2;j++)if(dut.rob_d[j].valid&&dut.rob_d[j].token>dut.rob_d[i].token&&
        dut.rob_d[j].uop.destination_valid&&dut.rob_d[j].uop.destination_fp==dut.rob_d[i].uop.destination_fp&&
        dut.rob_d[j].uop.destination==dut.rob_d[i].uop.destination)youngest=0;
      if(youngest)begin
        if(dut.rob_d[i].uop.destination_fp)conditional_clear&=dut.fmap_d[dut.rob_d[i].uop.destination]==dut.rob_d[i].token;
        else if(dut.rob_d[i].uop.destination!=0)conditional_clear&=dut.xmap_d[dut.rob_d[i].uop.destination]==dut.rob_d[i].token;
      end
    end

    // Fair-service progress is a separate implication; safety has no fairness
    // premises. A service of the oldest instruction decreases this finite rank.
    current_rank=dut.count_q==0?0:5'(dut.count_q)*4+
      (dut.rob_q[dut.head_q].done?0:dut.rob_q[dut.head_q].accepted?1:dut.rob_q[dut.head_q].scheduled?2:3);
    next_rank=dut.count_d==0?0:5'(dut.count_d)*4+
      (dut.rob_d[dut.head_d].done?0:dut.rob_d[dut.head_d].accepted?1:dut.rob_d[dut.head_d].scheduled?2:3);
    head_service=0;
    if(dut.count_q!=0)begin
      if(dut.rob_q[dut.head_q].done)head_service=commit;
      else if(dut.rob_q[dut.head_q].accepted)begin
        for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p]&&response[p].token==dut.rob_q[dut.head_q].token)head_service=1;
      end else if(dut.rob_q[dut.head_q].scheduled)begin
        for(int p=0;p<5;p++)if(dut.held_q[p].valid&&dut.held_q[p].token==dut.rob_q[dut.head_q].token&&unit_ready[p])head_service=1;
      end else begin
        // A younger branch can recover while the head is otherwise eligible.
        // Scheduling is deliberately suppressed on that edge. Each accepted
        // branch can cause this interruption only once in the finite epoch.
        for(int p=0;p<5;p++)if(!redirect&&compatible_unit(p,dut.rob_q[dut.head_q].uop.kind)&&(!dut.held_q[p].valid||unit_ready[p]))head_service=1;
      end
    end
    safe_rr=1;
    if(!flush&&!(retire0.valid&&(retire0.trap||dut.rob_q[dut.head_q].result.serial_flush)))
      for(int p=0;p<5;p++)if(response[p].valid&&!result_ready[p])
        safe_rr&=rr_distance(3'(dut.result_rr_d),p)<rr_distance(3'(dut.result_rr_q),p);

    // Retention must prove that an unretired station still exists. Checking
    // only the payload of entries which happen to survive would be vacuous
    // if a losing request were coherently dropped from ROB and occupancy.
    live_conservation=1;recovery_conservation=1;
    if(!flush&&!redirect)begin
      live_conservation&=dut.count_d==dut.count_q-32'(retire0.valid)-32'(retire1.valid)+
        32'(allocation[0].valid)+32'(allocation[1].valid);
      for(int i=0;i<2;i++)if(dut.rob_q[i].valid&&
        !(retire0.valid&&i==int'(dut.head_q))&&!(retire1.valid&&i==int'(!dut.head_q)))begin
        logic remains;
        remains=0;
        for(int j=0;j<2;j++)if(dut.rob_d[j].valid&&dut.rob_d[j].token==dut.rob_q[i].token)remains=1;
        live_conservation&=remains;
      end
    end
    if(redirect&&!flush&&!(retire0.valid&&(retire0.trap||dut.rob_q[dut.head_q].result.serial_flush)))begin
      logic [63:0] recovering_token;
      recovering_token=0;
      for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p])recovering_token=response[p].token;
      recovery_conservation&=recovering_token!=0&&!allocation[0].valid&&!allocation[1].valid;
      for(int i=0;i<2;i++)if(dut.rob_q[i].valid&&
        !(retire0.valid&&i==int'(dut.head_q))&&!(retire1.valid&&i==int'(!dut.head_q)))begin
        logic remains;
        remains=0;
        for(int j=0;j<2;j++)if(dut.rob_d[j].valid&&dut.rob_d[j].token==dut.rob_q[i].token)remains=1;
        recovery_conservation&=remains==(dut.rob_q[i].token<=recovering_token);
      end
    end

    consequences='1;
    consequences[0]=operands_retained;
    consequences[1]=operands_delivered;
    consequences[2]=architectural_effects;
    consequences[3]=stable_identity;
    consequences[4]=safe_holds;
    consequences[5]=safe_birth;
    consequences[6]=conditional_clear;
    consequences[7]=allocation[0].valid||allocation[1].valid||next_rank<=current_rank;
    consequences[8]=allocation[0].valid||allocation[1].valid||dut.count_q==0||!head_service||next_rank<current_rank;
    consequences[9]=safe_rr;
    consequences[10]=dut.count_q==0||dut.rob_q[dut.head_q].ready==7;
    consequences[11]=$onehot0(result_ready)&&(!allocation[1].valid||allocation[0].valid);
    consequences[12]=!issue[FU_SERIAL].valid||(dut.count_q!=0&&issue[FU_SERIAL].token==dut.rob_q[dut.head_q].token);
    consequences[13]=live_conservation;
    consequences[14]=recovery_conservation;
    bad=property_select<21?!next_checks[property_select]:!consequences[property_select-21];
    if(BASE)bad=rst&&!(&current_checks);
    assert(!bad);
  end
endmodule
`undef STATE_CHECKS
