`timescale 1ns/1ps
module cpu06_backlog3_l1_tb;
  import cpu06_pkg::*;
  bit clk;initial begin clk=0;forever #5 clk=~clk;end
  logic rst_n=0,cv=0,cr,rv,rr=0;
  l1_cmd_t command; l1_rsp_t response;
  cache_entry_t entries[2];
  cache_entry_t expected[2];
  int checks=0,cells=0;
  cpu06_l1 #(.LINES(2)) dut(.clk_i(clk),.rst_ni(rst_n),.cmd_valid_i(cv),.cmd_ready_o(cr),.cmd_i(command),.rsp_valid_o(rv),.rsp_ready_i(rr),.rsp_o(response),.entries_o(entries));
  task automatic need(input bit condition,input string why);
    checks++;if(!condition)$fatal(1,"CPU06_B3_L1 %s",why);
  endtask
  task automatic sample;
    #1;
    for(int n=0;n<2;n++)need(entries[n]===expected[n],"acknowledged entries equal independent command ledger");
  endtask
  task automatic apply_command(input l1_cmd_t cmd);
    int n;bit hit;n=int'(cmd.addr[4]);hit=expected[n].state!=MSI_I&&expected[n].base=={cmd.addr[63:4],4'b0};
    case(cmd.op)
      L1_SHARE:if(hit)expected[n].state=MSI_S;
      L1_INVALIDATE:if(hit)expected[n].state=MSI_I;
      L1_INSTALL_S,L1_INSTALL_M:begin
        expected[n].state=cmd.op==L1_INSTALL_M?MSI_M:MSI_S;expected[n].base={cmd.addr[63:4],4'b0};expected[n].data=cmd.data;
      end
      default:;
    endcase
  endtask
  task automatic check_response(input l1_cmd_t cmd,input cache_entry_t prior);
    need(rv&&response.entry===prior&&response.hit==(prior.state!=MSI_I&&prior.base=={cmd.addr[63:4],4'b0}),"response describes prior committed tag, permission and bytes");
  endtask
  task automatic transfer(input l1_cmd_t cmd);
    cache_entry_t prior;
    @(negedge clk);prior=expected[int'(cmd.addr[4])];command=cmd;cv=1;
    @(posedge clk);need(cr,"setup request ready");@(negedge clk);cv=0;check_response(cmd,prior);rr=1;
    @(posedge clk);apply_command(cmd);sample();@(negedge clk);rr=0;
  endtask
  initial begin
    l1_cmd_t setup,pending,probe;cache_entry_t before_state,probe_before;l1_rsp_t held;
    int delays[3];delays='{0,3,13};command='0;
    for(int kind=0;kind<3;kind++)for(int phase=0;phase<4;phase++)for(int dirty=0;dirty<2;dirty++)
      for(int tag=0;tag<2;tag++)for(int block=0;block<3;block++)begin
        @(negedge clk);rst_n=0;cv=0;rr=0;expected[0]='0;expected[1]='0;
        repeat(3)@(negedge clk);rst_n=1;
        setup='{op:dirty!=0?L1_INSTALL_M:L1_INSTALL_S,addr:64'h80000000,data:128'h0123456789abcdef_fedcba9876543210};transfer(setup);
        pending=setup;pending.data=128'hdeadcafe76543210_123456789abcdef0;
        case(phase)
          0:begin pending.op=L1_INSTALL_S;pending.addr+=64;end // refill allocation
          1:pending.op=L1_INVALIDATE;                         // eviction permission removal
          2:pending.op=L1_INSTALL_M;                          // pending store/upgrade bytes
          3:begin pending.op=L1_INSTALL_M;pending.addr+=64;end // replacement-tag installation
        endcase
        probe='{op:kind==0?L1_PEEK:kind==1?L1_SHARE:L1_INVALIDATE,addr:tag!=0?64'h80000040:64'h80000000,data:'0};
        before_state=expected[0];@(negedge clk);command=pending;cv=1;
        @(posedge clk);need(cr,"pending operation accepted");@(negedge clk);cv=0;check_response(pending,before_state);held=response;
        // A second request (the peer probe) must wait throughout the response
        // phase. Neither a new tag nor a permission change is visible yet.
        command=probe;cv=1;
        repeat(delays[block]+1)begin @(posedge clk);need(!cr,"probe held behind pending owner");sample();need(rv&&response===held,"pending response held exact");end
        @(negedge clk);rr=1;@(posedge clk);need(!cr,"no early probe acceptance on pending ack edge");apply_command(pending);sample();
        @(negedge clk);rr=0;probe_before=expected[0];
        @(posedge clk);need(cr,"probe accepted after previous owner completed");@(negedge clk);cv=0;check_response(probe,probe_before);held=response;
        repeat(delays[block])begin @(posedge clk);sample();need(rv&&response===held,"probe response held exact");end
        @(negedge clk);rr=1;@(posedge clk);apply_command(probe);sample();@(negedge clk);rr=0;
        $display("B3_CELL group=probe key=%0d/%0d/%0d/%0d/%0d",kind,phase,dirty,tag,block);cells++;
      end
    $display("B3_PASS cells=%0d checks=%0d",cells,checks);$finish;
  end
endmodule
