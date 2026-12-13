`timescale 1ns/1ps
// An in-order architectural scoreboard uses only accepted instructions.
// The checker predicts every operand before any execution or writeback.
module engine_sweep;
  import cpu27_pkg::*;
  localparam int LENGTH=384;
  bit clk,rst_n,run,reply;
  logic read_req,empty;
  cpu23_pkg::dma_t read_cmd;
  cpu23_pkg::completion_t feedback;
  config_t policy[2];
  control_t recover[2];
  uop_t bundle[2][8];
  logic [3:0] count[2],accepted[2];
  retire_t commits[2][8];
  issue_t launched[2][8];
  id_t names[2][8],trapped[2];
  stats_t status[2];
  logic [1:0] trap;
  logic [15:0] epoch;
  cpu27_engine dut(.clk,.rst_n,.run_i(run),.epoch_i(epoch),.policy_i(policy),
    .count_i(count),.bundle_i(bundle),.recover_i(recover),.accepted_o(accepted),
    .rename_o(names),.commit_o(commits),.status_o(status),.trap_o(trap),
    .trap_id_o(trapped),.launch_o(launched),.empty_o(empty),.device_i(8'h23),
    .read_o(read_req),.read_ready_i(1),.request_o(read_cmd),.response_i(reply),.data_i(feedback));

  logic [63:0] registers[2][32],expected[2][LENGTH],digest;
  logic [2:0][63:0] operands[2][LENGTH];
  uop_t program_q[2][LENGTH];
  id_t ledger[2][LENGTH];
  int dispatched[2],finished[2],issued[2],born[2][LENGTH],producer[2][32],parent_seq[2][LENGTH];
  int issue_at[2][LENGTH],promoted,cycle,high_water,pressure,sum_active,sum_back,sum_delay;
  int idle_cycles,dependents,dep_delay,reads,first_full[2];
  int cycle_issue,cycle_commit,lost;
  bit launched_once[2][LENGTH];
  function automatic logic [63:0] memory(input logic [63:0] a);
    return 64'h75002700+(a>>3);
  endfunction
  function automatic uop_t code(input int kind,h,i);
    uop_t x;
    x='0;x.op=ADDI;x.imm=64'(h*1000+64'(i)+1);x.rd=5'(i%28+1);
    case(kind)
      0: if(i>28 && i%3==0) begin x.op=MUL;x.rs[0]=x.rd;x.rs[1]=1;end
      1: if(i%3==0) begin x.op=BEQ;x.rd=0;x.rs[0]=1;x.rs[1]=2;x.hold_check=1;end
      2: if(i%16==0) begin x.op=LD;x.imm=64'(i*8);end
         else if(i%16==1) x.rs[0]=5'((i-1)%28+1);
      3: if(i>3) begin
        x.op=VEC;x.rs[0]=5'((i-1)%28+1);x.rs[1]=5'((i-2)%28+1);x.rs[2]=5'((i-3)%28+1);
      end
      4: if(h==0 && i%64==0) begin x.op=LD;x.imm=64'(i*8);end
         else if(i%7==1) begin x.op=BEQ;x.rd=0;x.hold_check=1;x.rs[0]=1;end
         else if(i%3==1) begin x.op=VEC;x.rs[1]=2;x.rs[2]=3;end
      5: begin x.rd=1;x.rs[0]=1;end
      default: ;
    endcase
    return x;
  endfunction
  task automatic predict(int h,i,l);
    uop_t inst;
    logic [63:0] a,b,c,r;
    inst=bundle[h][l];program_q[h][i]=inst;
    for(int s=0;s<3;s++) operands[h][i][s]=registers[h][inst.rs[s]];
    a=operands[h][i][0];b=operands[h][i][1];c=operands[h][i][2];
    case(inst.op)
      ADDI:r=a+inst.imm;
      MUL:r=a*b;
      BEQ:r=64'(a==b);
      LD:r=memory(a+inst.imm);
      VEC:r=(c+b)+a;
      default:$fatal(1,"unexpected opcode");
    endcase
    parent_seq[h][i]=producer[h][inst.rs[0]];
    if(inst.rd!=0) begin
      registers[h][inst.rd]=r;
      producer[h][inst.rd]=i;
    end
    expected[h][i]=r;
    born[h][i]=cycle;ledger[h][i]=names[h][l];
    if(int'(names[h][l].seq)!=i || names[h][l].epoch!=epoch || int'(names[h][l].hart)!=h)
      $fatal(1,"rename identity");
  endtask
  task automatic tick();
    #1;clk=1;#1;clk=0;#1;
  endtask
  task automatic campaign(int mode,work);
    config_t cfg;
    int total,expected_used,read_delay;
    bit validated[2][LENGTH];
    cfg='{192,12,64,1,1,1,0};
    case(mode)
      1:cfg.depth=256;
      2:cfg.iq=32;
      3:cfg.prfs=200;
      4:cfg.hierarchical=0;
      5:cfg.indexed=0;
      6:cfg.early=1;
      7:cfg.prefer_ready=0;
      8:cfg='{256,32,264,1,1,1,1};
      9:cfg='{192,32,200,1,1,1,1};
      default: ;
    endcase
    epoch++;rst_n=0;run=0;reply=0;feedback='0;
    cycle=0;total=0;promoted=0;high_water=0;pressure=0;sum_active=0;sum_back=0;sum_delay=0;
    dependents=0;dep_delay=0;idle_cycles=0;reads=0;lost=0;digest=0;read_delay=0;
    for(int h=0;h<2;h++) begin
      policy[h]=cfg;recover[h]='0;count[h]=0;
      dispatched[h]=0;finished[h]=0;issued[h]=0;first_full[h]=0;
      for(int k=0;k<32;k++) begin registers[h][k]=0;producer[h][k]=-1;end
      for(int i=0;i<LENGTH;i++) begin launched_once[h][i]=0;validated[h][i]=0;end
    end
    tick();rst_n=1;run=1;
    while(total<2*LENGTH || !empty) begin
      int occupancy,ready_total;
      if(cycle>10000) $fatal(1,"deadlock %d %d %d %d",mode,work,finished[0],finished[1]);
      reply=(read_delay==1);
      if(read_delay>0) read_delay--;
      for(int h=0;h<2;h++) begin
        count[h]=4'((LENGTH-dispatched[h])<8 ? LENGTH-dispatched[h] : 8);
        for(int k=0;k<8;k++) bundle[h][k]=code(work,h,dispatched[h]+k);
        recover[h]='0;
        for(int i=0;i<LENGTH;i++) if(i<dispatched[h] && !validated[h][i] &&
            program_q[h][i].hold_check && cycle-born[h][i]>=6 && !recover[h].validate) begin
          recover[h].validate=1;recover[h].check_id=ledger[h][i];validated[h][i]=1;
        end
      end
      #1;
      if(|trap) $fatal(1,"unexpected trap");
      if(read_req) begin
        if(read_delay!=0 || reply || read_cmd.did!=35 || read_cmd.write || read_cmd.iova[2:0]!=0)
          $fatal(1,"read ownership");
        feedback.owner=read_cmd;feedback.data=memory(read_cmd.iova);
        read_delay=work==4 ? 70 : 9;
        reads++;
      end
      occupancy=0;cycle_issue=0;cycle_commit=0;ready_total=0;
      for(int h=0;h<2;h++) begin
        expected_used=dispatched[h]-finished[h];
        if(int'(status[h].used)!=expected_used || expected_used>int'(cfg.depth)) $fatal(1,"conservation");
        if(status[h].used==cfg.depth && first_full[h]==0) first_full[h]=cycle;
        occupancy+=expected_used;
        pressure=pressure>int'(status[h].allocated) ? pressure : int'(status[h].allocated);
        promoted+=int'(status[h].promoted);
        sum_active+=int'(status[h].active);
        sum_back+=int'(status[h].waiting)-int'(status[h].active);
        ready_total+=int'(status[h].ready_count);
        if(status[h].active>status[h].waiting || (cfg.hierarchical && status[h].active>cfg.iq))
          $fatal(1,"partition");
        for(int k=0;k<8;k++) begin
          if(launched[h][k].valid) begin
            int i,j;
            i=int'(launched[h][k].id.seq);
            if(i>=dispatched[h] || launched_once[h][i] || launched[h][k].id!=ledger[h][i] ||
               launched[h][k].src!=operands[h][i] || launched[h][k].uop!=program_q[h][i])
              $fatal(1,"provenance mode=%d workload=%d h=%d seq=%d",mode,work,h,i);
            launched_once[h][i]=1;issued[h]++;cycle_issue++;
            issue_at[h][i]=cycle;sum_delay+=cycle-born[h][i];
            j=parent_seq[h][i];
            if(j>=0) begin
              if(!launched_once[h][j] || issue_at[h][j]>=cycle) $fatal(1,"dependency time");
              dependents++;dep_delay+=cycle-issue_at[h][j];
            end
          end
          if(commits[h][k].valid) begin
            int i;
            i=finished[h];
            if(!launched_once[h][i] || commits[h][k].id!=ledger[h][i] ||
               commits[h][k].rd!=program_q[h][i].rd || commits[h][k].data!=expected[h][i])
              $fatal(1,"retire mode=%d workload=%d h=%d seq=%d",mode,work,h,i);
            digest+=commits[h][k].data*64'(1+64'(i)+17*h);
            finished[h]++;total++;cycle_commit++;
          end
          if(k<int'(accepted[h])) begin
            predict(h,dispatched[h],k);dispatched[h]++;
          end
        end
      end
      if(cycle_issue>8 || cycle_commit>8) $fatal(1,"shared port budget");
      if(cycle_issue==0 && ready_total!=0) lost++;
      if(cycle_commit==0) idle_cycles++;
      if(occupancy>high_water) high_water=occupancy;
      cycle++;tick();
    end
    if(issued[0]!=LENGTH || issued[1]!=LENGTH || promoted<2*LENGTH)
      $fatal(1,"workload totals");
    $display("SWEEP mode=%0d work=%0d cycles=%0d retired=%0d digest=%h peak=%0d prf=%0d active=%0d backing=%0d promotions=%0d dispatch_delay=%0d dep_count=%0d dep_delay=%0d idle=%0d lost=%0d reads=%0d full0=%0d full1=%0d",
      mode,work,cycle,total,digest,high_water,pressure,sum_active,sum_back,promoted,sum_delay,dependents,dep_delay,idle_cycles,lost,reads,first_full[0],first_full[1]);
  endtask
  initial begin
    for(int m=0;m<10;m++) for(int w=0;w<6;w++) campaign(m,w);
    $display("SWEEP_PASS campaigns=60 retires=46080");
    $finish;
  end
endmodule
