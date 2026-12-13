`timescale 1ns/1ps
module cpu21_units import cpu21_pkg::*; import cpu21_history::*; ;
  bit clk,rst_n;
  cfg_t cfg;
  logic [23:0] addr;
  loc_t loc;
  cmd_t cmd;
  logic [1:0] refresh_ready,maintenance;
  bank_t banks[NB];
  history model;
  int edge_no,checks,negatives,windows,invalid_state;
  cpu21_addr_map mapper(.addr_i(addr),.two_i(cfg.two_channels),.hash_i(cfg.hashed),.loc_o(loc));
  cpu21_timing_guard guard(.clk,.rst_n,.closed_i(1'b0),.cmd_i(cmd),.bank_o(banks),
    .refresh_ready_o(refresh_ready),.maintenance_o(maintenance));

  task automatic exhaustive_map();
    cmd_t p;
    int count;
    count=0; p='0;
    for(int mode=0;mode<3;mode++) begin
      cfg.two_channels=mode!=0;
      cfg.hashed=mode==2;
      for(int a=0;a<16777216;a++) begin
        addr=24'(a);
        #1;
        p.rank=loc.rank; p.bank=loc.bank; p.row=loc.row; p.col=loc.col;
        if(physical(int'(loc.channel),p,cfg)+int'(loc.offset)!=a ||
           (mode==0 && loc.channel) || (mode!=0 && loc.row[11]))
          $fatal(1,"C21_MAP mode=%0d byte=%h",mode,a);
        count++;
      end
    end
    $display("C21_MAP_PASS bytes=%0d modes=3",count);
  endtask

  task automatic tick();
    #1; clk=1; #1; clk=0; #1;
    edge_no++;
  endtask
  task automatic cold();
    rst_n=0; cmd='0; model=new(); edge_no=0; tick(); rst_n=1;
  endtask
  // Commands at the early edge must be refused by both implementations.
  // The legal edge and the next cycle must independently be accepted.
  task automatic probe(int t,op_t op,int b,fault_t want=OK,bit wrong_row=0);
    bit eligible;
    fault_t got;
    cmd='0;
    while(edge_no<t) tick();
    if(edge_no!=t) $fatal(1,"C21_PROBE_EDGE");
    cmd.op=op; cmd.rank=1'(b/8); cmd.bank=3'(b); cmd.row=wrong_row ? 4 : 3;
    #1;
    case(op)
      ACT: eligible=banks[b].can_act;
      PRE: eligible=banks[b].can_pre;
      READ: eligible=banks[b].can_read && banks[b].row==cmd.row;
      WRITE: eligible=banks[b].can_write && banks[b].row==cmd.row;
      REF: eligible=refresh_ready[b/8];
      default: eligible=0;
    endcase
    got=model.observe(t,cmd);
    if(got!=want || eligible!=(want==OK))
      $fatal(1,"C21_PROBE op=%s bank=%0d edge=%0d got=%s eligible=%b expected=%s",
             op.name(),b,t,got.name(),eligible,want.name());
    if(want!=OK) begin negatives++; cmd='0; end
    if(want==STATE) invalid_state++;
    checks++;
    tick();
  endtask
  task automatic boundaries();
    for(int b=0;b<NB;b++) begin
      int start_count,start_neg,start_state,start_windows;
      start_count=checks; start_neg=negatives; start_state=invalid_state; start_windows=windows;
      cold(); probe(1,READ,b,STATE); probe(2,WRITE,b,STATE); probe(3,PRE,b,STATE);
      probe(4,ACT,b); probe(16,ACT,b,STATE); probe(17,READ,b,STATE,1);
      probe(18,WRITE,b,STATE,1); probe(19,REF,b,STATE);
      for(int d=-1;d<=1;d++) begin
        cold(); probe(1,ACT,b); probe(5+d,READ,b,d<0 ? TRCD : OK);
        cold(); probe(1,ACT,b); probe(5+d,WRITE,b,d<0 ? TRCD : OK);
        cold(); probe(1,ACT,b); probe(10+d,PRE,b,d<0 ? TRAS : OK);
        cold(); probe(1,ACT,b); probe(10,PRE,b); probe(14+d,ACT,b,d<0 ? TRP : OK);
        cold(); probe(1,ACT,b); probe(10,READ,b); probe(13+d,PRE,b,d<0 ? TRTP : OK);
        cold(); probe(1,ACT,b); probe(10,WRITE,b); probe(16+d,PRE,b,d<0 ? TWR : OK);
        cold(); probe(1,ACT,b); probe(10,PRE,b); probe(14+d,REF,b,d<0 ? TRP : OK);
        cold(); probe(1,REF,b); probe(13+d,ACT,b,d<0 ? TRFC : OK);
        cold(); probe(1,ACT,b); probe(3+d,ACT,b^1,d<0 ? TRRD : OK);
        cold(); probe(1,ACT,b); probe(5+d,ACT,b^2,d<0 ? TRRD : OK);
        cold(); probe(1,ACT,b); probe(2,ACT,b^8);
        probe(8,READ,b); probe(11+d,READ,b^8,d<0 ? TSWITCH : OK);
        cold(); probe(1,ACT,b); probe(3,ACT,b^1);
        probe(8,WRITE,b); probe(10+d,WRITE,b^1,d<0 ? TCCD : OK);
        cold(); probe(1,ACT,b); probe(5,ACT,b^2);
        probe(10,READ,b); probe(13+d,READ,b^2,d<0 ? TCCD : OK);
        cold(); probe(1,ACT,b); probe(5,READ,b); probe(9+d,WRITE,b,d<0 ? TRTW : OK);
        cold(); probe(1,ACT,b); probe(5,WRITE,b); probe(10+d,READ,b,d<0 ? TWTR : OK);
        for(int relation=0;relation<4;relation++) begin
          int target;
          // Four ACTs to one rank, then a fifth to the same or the other
          // rank, in the same or the opposite group as the fourth.
          target=b^(4+relation%2)^(relation>=2 ? 8 : 0);
          cold();
          for(int k=0;k<4;k++) probe(1+2*k,ACT,b^k);
          probe(13+d,ACT,target,d<0 && relation<2 ? TFAW : OK);
          windows++;
        end
      end
      $display("C21_BANK bank=%0d checks=%0d early=%0d illegal=%0d windows=%0d",b,checks-start_count,
               negatives-start_neg-invalid_state+start_state,invalid_state-start_state,windows-start_windows);
    end
    cold();
    cmd='0; cmd.op=REF;
    if(model.observe(127,cmd)!=OK) $fatal(1,"C21_BEFORE_DEADLINE");
    cmd.rank=1;
    if(model.observe(128,cmd)!=OK) $fatal(1,"C21_AT_DEADLINE");
    cmd='0;
    if(model.observe(255,cmd)!=DEADLINE) $fatal(1,"C21_MISSED_DEADLINE");
    $display("C21_TIMING_PASS checks=%0d early=%0d state=%0d windows=%0d",checks,negatives-invalid_state,invalid_state,windows);
  endtask
  initial begin
    if(!$test$plusargs("TIMING_ONLY")) exhaustive_map();
    boundaries();
    $finish;
  end
endmodule
