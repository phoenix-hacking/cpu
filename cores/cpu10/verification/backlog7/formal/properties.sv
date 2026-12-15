`timescale 1ns/1ps
// Induction over the production transition, not a second implementation.
// q and d use the identical invariant; each conjunct is proved separately.
`define STATE_CHECKS(C,R,H,XM,XC,FM,FC,XD,FD,XB,FB,XF,FF,XO,FO,HEAD,TAIL,COUNT,TOKEN,RR) \
  C='1; \
  C[0]=(COUNT<=2&&HEAD<2&&TAIL<2&&TOKEN>=1&&TOKEN<=7&&RR<5); \
  C[1]=(TAIL==(HEAD^COUNT[0]))&&R[HEAD].valid==(COUNT!=0)&&R[!HEAD].valid==(COUNT==2); \
  if(COUNT==2)C[2]=(R[HEAD].token<R[!HEAD].token); \
  for(int ns=0;ns<2;ns++)begin \
    logic [33:0] protected_set; \
    protected_set=0; \
    for(int a=0;a<32;a++)begin \
      logic [7:0] cm,sm,expected_map; \
      logic [63:0] youngest; \
      cm=ns?FC[a]:XC[a];sm=ns?FM[a]:XM[a];expected_map=cm;youngest=0; \
      C[8]&=cm<34&&sm<34; \
      if(a>=4)C[8]&=cm==8'(a)&&sm==8'(a); \
      else C[8]&=(cm<4||cm>=32)&&(sm<4||sm>=32); \
      C[9]&=!protected_set[cm];protected_set[cm]=1; \
      C[10]&=!(ns?FB[cm]:XB[cm])&&(ns?FO[cm]:XO[cm])<TOKEN; \
      for(int i=0;i<2;i++)if(R[i].valid)begin \
        C[10]&=(ns?FO[cm]:XO[cm])<R[i].token; \
        if(R[i].destination_valid&&R[i].uop.destination_fp==1'(ns)&&R[i].uop.destination==5'(a)&&R[i].token>youngest)begin \
          expected_map=R[i].destination_physical;youngest=R[i].token; \
        end \
      end \
      C[11]&=sm==expected_map; \
    end \
    for(int i=0;i<2;i++)if(R[i].valid&&R[i].destination_valid&&R[i].uop.destination_fp==1'(ns))begin \
      logic [7:0] p;p=R[i].destination_physical; \
      C[12]&=p<34&&(p<4||p>=32)&&!protected_set[p]&&(ns||p!=0); \
      protected_set[p]=1; \
      C[13]&=(ns?FO[p]:XO[p])==R[i].token&&(ns?FB[p]:XB[p])==(!R[i].done||R[i].metadata.fault); \
    end \
    C[14]&=(ns?FF:XF)==~protected_set; \
    for(int p=0;p<34;p++)begin \
      if(ns?FF[p]:XF[p])C[15]&=!(ns?FB[p]:XB[p])&&(ns?FO[p]:XO[p])==0; \
      if(p>=4&&p<32)C[16]&=(ns?FD[p]:XD[p])==0&&(ns?FO[p]:XO[p])==0&&!(ns?FB[p]:XB[p]); \
    end \
  end \
  for(int i=0;i<2;i++)if(R[i].valid)begin \
    int held_count;held_count=0; \
    C[3]&=R[i].token!=0&&R[i].token<TOKEN&&R[i].uop.kind<=OP_SERIAL&&R[i].uop.destination<4; \
    C[4]&=R[i].destination_valid==(R[i].uop.destination_valid&&(R[i].uop.destination_fp||R[i].uop.destination!=0)); \
    C[5]&=(!R[i].issued||R[i].reserved)&&(!R[i].done||R[i].issued||R[i].uop.fault); \
    C[6]&=R[i].metadata.value==0&&(!R[i].done||(R[i].metadata.valid&&R[i].metadata.token==R[i].token)); \
    if(R[i].uop.fault)C[6]&=R[i].done&&R[i].metadata.fault; \
    if(R[i].destination_valid)C[7]&=R[i].stale_physical<34&&(R[i].stale_physical<4||R[i].stale_physical>=32); \
    for(int j=i+1;j<2;j++)if(R[j].valid)C[2]&=R[i].token!=R[j].token; \
    for(int s=0;s<3;s++)begin \
      logic [63:0] youngest;logic [7:0] expected_physical;logic ns; \
      C[3]&=R[i].uop.source_reg[s]<4; \
      C[17]&=R[i].source_token[s]<R[i].token; \
      if(R[i].uop.source_used[s])begin \
        ns=R[i].uop.source_fp[s];youngest=0; \
        expected_physical=ns?FC[R[i].uop.source_reg[s]]:XC[R[i].uop.source_reg[s]]; \
        for(int j=0;j<2;j++)if(R[j].valid&&R[j].token<R[i].token&&R[j].token>youngest&&R[j].destination_valid&& \
          R[j].uop.destination_fp==ns&&R[j].uop.destination==R[i].uop.source_reg[s])begin \
          youngest=R[j].token;expected_physical=R[j].destination_physical; \
        end \
        C[18]&=R[i].source_physical[s]==expected_physical; \
        C[19]&=!(ns?FF[R[i].source_physical[s]]:XF[R[i].source_physical[s]]); \
        if(youngest!=0)C[17]&=R[i].source_token[s]==youngest; \
        if(R[i].source_token[s]!=0)C[19]&=(ns?FO[R[i].source_physical[s]]:XO[R[i].source_physical[s]])==R[i].source_token[s]; \
      end else C[17]&=R[i].source_token[s]==0&&R[i].source_physical[s]==0; \
    end \
    for(int p=0;p<5;p++)if(H[p].valid&&H[p].token==R[i].token)held_count++; \
    C[20]&=!(R[i].reserved&&!R[i].issued)||(held_count==1); \
  end \
  for(int p=0;p<5;p++)if(H[p].valid)begin \
    logic present,payload;present=0;payload=0; \
    for(int i=0;i<2;i++)if(R[i].valid&&R[i].token==H[p].token)begin \
      present=R[i].reserved&&!R[i].issued&&!R[i].done; \
      payload=H[p].uop==R[i].uop&&H[p].source_token==R[i].source_token&&compatible_unit(p,R[i].uop.kind); \
      for(int s=0;s<3;s++)if(R[i].uop.source_used[s])begin \
        payload&=!(R[i].uop.source_fp[s]?FB[R[i].source_physical[s]]:XB[R[i].source_physical[s]]); \
        payload&=H[p].operand[s]==(R[i].uop.source_fp[s]?FD[R[i].source_physical[s]]:XD[R[i].source_physical[s]]); \
      end else payload&=H[p].operand[s]==0; \
    end \
    C[21]&=present;C[22]&=payload; \
    for(int j=p+1;j<5;j++)C[23]&=!H[j].valid||H[j].token!=H[p].token; \
  end \
  C[24]=!H[FU_SERIAL].valid||(COUNT!=0&&H[FU_SERIAL].token==R[HEAD].token); \
  C[25]=XM[0]==0&&XC[0]==0&&XD[0]==0&&XO[0]==0&&!XF[0]&&!XB[0];

module cpu10_backlog7_properties #(parameter bit BASE=0)(
  input logic clk_i,
  input logic [5:0] property_select,
  input logic [1:0] offer,
  input cpu08_pkg::uop_t supplied_operation[2],
  input logic [4:0] unit_ready,
  input cpu08_pkg::result_t response[5],
  input logic commit,flush,
  input logic [4:0] observed_register,
  output logic bad,
  output logic [25:0] current_checks,next_checks,
  output logic [15:0] consequences
);
  import cpu05_pkg::*;import cpu08_pkg::*;
  uop_t operation[2];logic [1:0] valid,ready;
  logic rst=0;always_ff @(posedge clk_i)rst<=1;
  issue_t issue[5];logic [4:0] result_ready;
  retire_t retire0,retire1;logic redirect,empty;
  logic [63:0] redirect_pc,x[32],f[32];allocation_t allocation[2];backend_debug_t debug;
  cpu10_backend #(.ENTRIES(2),.INTEGER_REGS(34),.FP_REGS(34)) dut(
    .clk_i,.rst_ni(BASE?rst:1'b1),.dispatch_valid_i(valid),.dispatch_i(operation),.dispatch_ready_o(ready),
    .issue_ready_i(unit_ready),.issue_o(issue),.result_i(response),.result_ready_o(result_ready),
    .commit_ready_i(commit),.flush_i(flush),.retire0_o(retire0),.retire1_o(retire1),
    .redirect_valid_o(redirect),.redirect_pc_o(redirect_pc),.empty_o(empty),.x_o(x),.f_o(f),.allocation_o(allocation),.debug_o(debug));
  function automatic logic compatible_unit(input int p,input op_kind_t k);
    case(p)
      FU_ALU0,FU_ALU1:return k==OP_ALU||k==OP_CONTROL;
      FU_MDU:return k==OP_MDU;
      FU_FP:return k==OP_FP;
      default:return k==OP_SERIAL;
    endcase
  endfunction
  function automatic logic [3:0] rr_distance(input logic [2:0] start,input int p);
    return 4'(p)>=4'(start)?4'(p)-4'(start):4'(p)+4'd5-4'(start);
  endfunction
  logic safe_birth,safe_release,safe_storage,safe_delivery,safe_holds,stable_identity;
  logic architecture,live_conservation,recovery_conservation,head_ready,head_service,safe_rr;
  logic [4:0] current_rank,next_rank;
  always_comb begin
    for(int l=0;l<2;l++)begin
      operation[l]=supplied_operation[l];operation[l].destination={3'b0,supplied_operation[l].destination[1:0]};
      for(int s=0;s<3;s++)operation[l].source_reg[s]={3'b0,supplied_operation[l].source_reg[s][1:0]};
    end
    valid={offer[1]&&offer[0]&&dut.token_q<6,offer[0]&&dut.token_q<7};
    assume(operation[0].kind<=OP_SERIAL&&operation[1].kind<=OP_SERIAL);
    `STATE_CHECKS(current_checks,dut.queue_q,dut.request_q,dut.integer_map_q,dut.integer_commit_q,dut.fp_map_q,dut.fp_commit_q,dut.integer_data_q,dut.fp_data_q,dut.integer_busy_q,dut.fp_busy_q,dut.integer_free_q,dut.fp_free_q,dut.integer_owner_q,dut.fp_owner_q,dut.head_q,dut.tail_q,dut.count_q,dut.token_q,dut.result_turn_q)
    `STATE_CHECKS(next_checks,dut.queue_d,dut.request_d,dut.integer_map_d,dut.integer_commit_d,dut.fp_map_d,dut.fp_commit_d,dut.integer_data_d,dut.fp_data_d,dut.integer_busy_d,dut.fp_busy_d,dut.integer_free_d,dut.fp_free_d,dut.integer_owner_d,dut.fp_owner_d,dut.head_d,dut.tail_d,dut.count_d,dut.token_d,dut.result_turn_d)
    if(!BASE)assume(&current_checks);
    safe_birth=1;safe_release=1;safe_storage=1;safe_delivery=1;safe_holds=1;stable_identity=1;
    for(int i=0;i<2;i++)begin
      if(dut.queue_d[i].valid&&dut.queue_d[i].token>=dut.token_q)begin
        for(int s=0;s<3;s++)begin
          logic [63:0] youngest;logic [7:0] expected;logic ns;
          youngest=0;expected=0;ns=dut.queue_d[i].uop.source_fp[s];
          if(dut.queue_d[i].uop.source_used[s])begin
            expected=ns?dut.fp_commit_d[dut.queue_d[i].uop.source_reg[s]]:dut.integer_commit_d[dut.queue_d[i].uop.source_reg[s]];
            for(int j=0;j<2;j++)if(dut.queue_d[j].valid&&dut.queue_d[j].token<dut.queue_d[i].token&&dut.queue_d[j].token>youngest&&dut.queue_d[j].destination_valid&&
              dut.queue_d[j].uop.destination_fp==ns&&dut.queue_d[j].uop.destination==dut.queue_d[i].uop.source_reg[s])begin
              youngest=dut.queue_d[j].token;expected=dut.queue_d[j].destination_physical;
            end
          end
          safe_birth&=dut.queue_d[i].source_token[s]==youngest&&dut.queue_d[i].source_physical[s]==expected;
        end
        if(dut.queue_d[i].destination_valid)begin
          logic [63:0] youngest;logic [7:0] expected;logic ns;
          youngest=0;ns=dut.queue_d[i].uop.destination_fp;
          expected=ns?dut.fp_commit_d[dut.queue_d[i].uop.destination]:dut.integer_commit_d[dut.queue_d[i].uop.destination];
          for(int j=0;j<2;j++)if(dut.queue_d[j].valid&&dut.queue_d[j].token<dut.queue_d[i].token&&dut.queue_d[j].token>youngest&&dut.queue_d[j].destination_valid&&
            dut.queue_d[j].uop.destination_fp==ns&&dut.queue_d[j].uop.destination==dut.queue_d[i].uop.destination)begin
            youngest=dut.queue_d[j].token;expected=dut.queue_d[j].destination_physical;
          end
          safe_birth&=dut.queue_d[i].stale_physical==expected;
        end
      end
      for(int j=0;j<2;j++)if(dut.queue_q[i].valid&&dut.queue_d[j].valid&&dut.queue_q[i].token==dut.queue_d[j].token)begin
        stable_identity&=dut.queue_d[j].uop==dut.queue_q[i].uop&&dut.queue_d[j].source_physical==dut.queue_q[i].source_physical&&
          dut.queue_d[j].source_token==dut.queue_q[i].source_token&&dut.queue_d[j].destination_physical==dut.queue_q[i].destination_physical&&
          dut.queue_d[j].stale_physical==dut.queue_q[i].stale_physical&&(!dut.queue_q[i].reserved||dut.queue_d[j].reserved)&&
          (!dut.queue_q[i].issued||dut.queue_d[j].issued)&&(!dut.queue_q[i].done||(dut.queue_d[j].done&&dut.queue_d[j].metadata==dut.queue_q[i].metadata));
      end
    end
    for(int ns=0;ns<2;ns++)for(int p=0;p<34;p++)begin
      logic writes;logic [63:0] expected;writes=0;expected=ns?dut.fp_data_q[p]:dut.integer_data_q[p];
      for(int u=0;u<5;u++)for(int i=0;i<2;i++)if(response[u].valid&&result_ready[u]&&!response[u].fault&&
        dut.queue_q[i].valid&&dut.queue_q[i].issued&&!dut.queue_q[i].done&&dut.queue_q[i].token==response[u].token&&
        dut.queue_q[i].destination_valid&&dut.queue_q[i].uop.destination_fp==1'(ns)&&dut.queue_q[i].destination_physical==8'(p))begin
        writes=1;expected=response[u].value;
      end
      if(!ns&&p==0)expected=0;
      safe_storage&=(ns?dut.fp_data_d[p]:dut.integer_data_d[p])==expected;
      if(writes)safe_delivery&=!(ns?dut.fp_busy_d[p]:dut.integer_busy_d[p]);
      if((ns?dut.fp_free_d[p]:dut.integer_free_d[p])&&!(ns?dut.fp_free_q[p]:dut.integer_free_q[p]))begin
        for(int a=0;a<32;a++)safe_release&=(ns?dut.fp_commit_d[a]:dut.integer_commit_d[a])!=8'(p);
        for(int i=0;i<2;i++)if(dut.queue_d[i].valid)begin
          if(dut.queue_d[i].destination_valid&&dut.queue_d[i].uop.destination_fp==1'(ns))safe_release&=dut.queue_d[i].destination_physical!=8'(p);
          for(int s=0;s<3;s++)if(dut.queue_d[i].uop.source_used[s]&&dut.queue_d[i].uop.source_fp[s]==1'(ns))safe_release&=dut.queue_d[i].source_physical[s]!=8'(p);
        end
      end
    end
    for(int p=0;p<5;p++)begin
      logic survives;survives=0;
      for(int i=0;i<2;i++)if(dut.queue_d[i].valid&&dut.queue_d[i].token==dut.request_q[p].token)survives=1;
      if(dut.request_q[p].valid&&!unit_ready[p]&&survives)safe_holds&=dut.request_d[p]==dut.request_q[p]&&issue[p]==dut.request_q[p];
      if(issue[p].valid)safe_holds&=survives&&issue[p]==dut.request_q[p];
    end
    architecture=1;
    for(int ns=0;ns<2;ns++)begin
      logic [63:0] expected;expected=ns?dut.fp_data_q[dut.fp_commit_q[observed_register]]:dut.integer_data_q[dut.integer_commit_q[observed_register]];
      if(retire0.valid&&(ns?retire0.fp_write:retire0.rd_write)&&(ns?retire0.fd:retire0.rd)==observed_register)expected=ns?retire0.fd_data:retire0.rd_data;
      if(retire1.valid&&(ns?retire1.fp_write:retire1.rd_write)&&(ns?retire1.fd:retire1.rd)==observed_register)expected=ns?retire1.fd_data:retire1.rd_data;
      architecture&=(ns?dut.fp_data_d[dut.fp_commit_d[observed_register]]:dut.integer_data_d[dut.integer_commit_d[observed_register]])==expected;
    end
    if(retire1.valid)architecture&=retire0.valid&&!retire0.trap&&!retire1.trap&&retire1.order==retire0.order+1;
    if(retire0.valid&&retire0.trap)architecture&=!retire0.rd_write&&!retire0.fp_write&&!retire0.mem_valid&&!retire0.mem_write&&retire0.fflags==0&&!retire1.valid&&dut.count_d==0;
    if(dut.count_q!=0&&!dut.queue_q[dut.head_q].done)architecture&=!retire0.valid&&!retire1.valid;
    architecture&=dut.order_d==dut.order_q+64'(retire0.valid)+64'(retire1.valid);
    live_conservation=1;recovery_conservation=1;
    if(!flush&&!redirect)begin
      live_conservation&=dut.count_d==dut.count_q-32'(retire0.valid)-32'(retire1.valid)+32'(allocation[0].valid)+32'(allocation[1].valid);
      for(int i=0;i<2;i++)if(dut.queue_q[i].valid&&!(retire0.valid&&i==int'(dut.head_q))&&!(retire1.valid&&i==int'(!dut.head_q)))begin
        logic survives;survives=0;for(int j=0;j<2;j++)if(dut.queue_d[j].valid&&dut.queue_d[j].token==dut.queue_q[i].token)survives=1;
        live_conservation&=survives;
      end
    end
    if(redirect&&!flush&&!(retire0.valid&&(retire0.trap||dut.queue_q[dut.head_q].metadata.serial_flush)))begin
      logic [63:0] recovering;recovering=0;
      for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p])recovering=response[p].token;
      recovery_conservation&=recovering!=0&&!allocation[0].valid&&!allocation[1].valid;
      for(int i=0;i<2;i++)if(dut.queue_q[i].valid&&!(retire0.valid&&i==int'(dut.head_q))&&!(retire1.valid&&i==int'(!dut.head_q)))begin
        logic survives;survives=0;for(int j=0;j<2;j++)if(dut.queue_d[j].valid&&dut.queue_d[j].token==dut.queue_q[i].token)survives=1;
        recovery_conservation&=survives==(dut.queue_q[i].token<=recovering);
      end
    end
    head_ready=1;
    if(dut.count_q!=0)for(int s=0;s<3;s++)if(dut.queue_q[dut.head_q].uop.source_used[s])head_ready&=!
      (dut.queue_q[dut.head_q].uop.source_fp[s]?dut.fp_busy_q[dut.queue_q[dut.head_q].source_physical[s]]:dut.integer_busy_q[dut.queue_q[dut.head_q].source_physical[s]]);
    current_rank=dut.count_q==0?0:5'(dut.count_q)*4+(dut.queue_q[dut.head_q].done?0:dut.queue_q[dut.head_q].issued?1:dut.queue_q[dut.head_q].reserved?2:3);
    next_rank=dut.count_d==0?0:5'(dut.count_d)*4+(dut.queue_d[dut.head_d].done?0:dut.queue_d[dut.head_d].issued?1:dut.queue_d[dut.head_d].reserved?2:3);
    head_service=0;
    if(dut.count_q!=0)begin
      if(dut.queue_q[dut.head_q].done)head_service=commit;
      else if(dut.queue_q[dut.head_q].issued)begin
        for(int p=0;p<5;p++)if(response[p].valid&&result_ready[p]&&response[p].token==dut.queue_q[dut.head_q].token)head_service=1;
      end else if(dut.queue_q[dut.head_q].reserved)begin
        for(int p=0;p<5;p++)if(dut.request_q[p].valid&&dut.request_q[p].token==dut.queue_q[dut.head_q].token&&unit_ready[p])head_service=1;
      end else for(int p=0;p<5;p++)if(!redirect&&compatible_unit(p,dut.queue_q[dut.head_q].uop.kind)&&(!dut.request_q[p].valid||unit_ready[p]))head_service=1;
    end
    safe_rr=1;
    if(!flush&&!(retire0.valid&&(retire0.trap||dut.queue_q[dut.head_q].metadata.serial_flush)))for(int p=0;p<5;p++)if(response[p].valid&&!result_ready[p])
      safe_rr&=rr_distance(3'(dut.result_turn_d),p)<rr_distance(3'(dut.result_turn_q),p);
    consequences='1;
    consequences[0]=safe_birth;consequences[1]=safe_release;consequences[2]=safe_storage;consequences[3]=safe_delivery;
    consequences[4]=safe_holds;consequences[5]=stable_identity;consequences[6]=architecture;
    consequences[7]=live_conservation;consequences[8]=recovery_conservation;consequences[9]=head_ready;
    consequences[10]=allocation[0].valid||allocation[1].valid||next_rank<=current_rank;
    consequences[11]=allocation[0].valid||allocation[1].valid||dut.count_q==0||!head_service||next_rank<current_rank;
    consequences[12]=safe_rr;
    consequences[13]=$onehot0(result_ready)&&(!allocation[1].valid||allocation[0].valid)&&allocation[0].valid==(valid[0]&&ready[0])&&allocation[1].valid==(valid[1]&&ready[1]);
    consequences[14]=!issue[FU_SERIAL].valid||(dut.count_q!=0&&issue[FU_SERIAL].token==dut.queue_q[dut.head_q].token);
    consequences[15]=(!flush&&!redirect)||(!allocation[0].valid&&!allocation[1].valid);
    bad=property_select<26?!next_checks[property_select]:!consequences[property_select-26];
    if(BASE)bad=rst&&!(&current_checks);
    assert(!bad);
  end
endmodule
`undef STATE_CHECKS
