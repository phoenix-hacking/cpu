`timescale 1ns/1ps
module cpu19_unit_tb;
  import cpu19_pkg::*;
  bit clk,rst;
  always #5 clk=~clk;
  mask_t accept,fault,have;
  msg_t [3:0] assembled;
  lane_t [3:0] fragments;
  for(genvar c=0;c<4;c++) begin: decoders
    cpu19_adapter rx(.clk_i(clk),.rst_ni(rst),.node_i(5),.vc_i(2'(c)),
      .valid_i(1'b0),.ready_o(),.message_i('0),.reject_o(),.reject_ready_i(1'b1),.rejected_o(),
      .tx_o(),.tx_ready_i(1'b1),.rx_i(fragments[c]),.rx_ready_o(),.valid_o(have[c]),
      .ready_i(accept[c]),.message_o(assembled[c]),.fault_o(fault[c]),.occupied_o());
  end
  logic [3:0][4:0] eligible;
  flit_t [3:0][4:0] heads;
  mask_t opportunity,owners,replace_lock;
  lane_t winner;
  logic [2:0] selected;
  cpu19_switch sw(.clk_i(clk),.rst_ni(rst),.contenders_i(eligible),.item_i(heads),
    .space_i(opportunity),.send_o(winner),.port_o(selected),.lock_o(owners),.replace_o(replace_lock));
  lane_t [3:0] inject;
  mask_t [4:0] free_ports;
  mask_t ready[2];
  lane_t [4:0] outbus[2];
  counts_t [4:0] levels[2];
  for(genvar b=0;b<2;b++) begin: ablate
    cpu19_router #(.D(b==0 ? 2 : 4)) r(.clk_i(clk),.rst_ni(rst),.node_i(4'd5),
      .incoming_i('0),.local_i(inject),.local_ready_o(ready[b]),.space_i(free_ports),
      .forward_o(outbus[b]),.port_o(),.release_o(),.lock_o(),.replace_o(),.level_o(levels[b]));
  end
  lane_t launch,received;
  mask_t freed,refund;
  counts_t credits,pending;
  cpu19_link link(.clk_i(clk),.rst_ni(rst),.advance_i(1'b1),.release_i(freed),.refund_i('1),
    .launch_i(launch),.incoming_o(received),.space_o(),.credits_o(credits),
    .returning_o(pending),.refund_o(refund),.occupied_o());

  function automatic flit_t word(int c,n,j,src=1,dst=5);
    flit_t f;
    f='0;
    f.hdr.words=3'(n);f.hdr.src=4'(src);f.hdr.dst=5'(dst);f.hdr.epoch=19;
    f.hdr.kind=c==0 ? READ : c==1 ? PROBE : c==2 ? ACK : GRANT;
    f.vc=2'(c);f.idx=2'(j);f.first=j==0;f.last=j==n-1;
    f.data=64'hca00000000000000+64'(1000*src+100*c+10*n+j);
    return f;
  endfunction
  task automatic tick();
    @(negedge clk);
  endtask
  task automatic reset();
    rst=0;accept=0;fragments='0;eligible=0;heads='0;opportunity=0;
    inject='0;free_ports='0;launch='0;freed=0;
    repeat(2) tick();rst=1;
  endtask
  task automatic frames();
    int cases;
    cases=0;
    for(int c=0;c<4;c++) for(int n=1;n<=4;n++) for(int cut=0;cut<n;cut++)
      for(int bad=0;bad<6;bad++) begin
        int other;
        msg_t reference;
        reference='0;other=(c+1)%4;reset();
        for(int j=0;j<n;j++) begin
          flit_t f;
          f=word(c,n,j);reference.hdr=f.hdr;reference.data[j]=f.data;
          if(j==cut) begin
            fragments[other]='{1'b1,word(other,1,0)};
            tick();fragments='0;repeat(2) tick();
            if(!have[other] || fault[other] || assembled[other].data[0]!=word(other,1,0).data)
              $fatal(1,"N19_INTERLEAVE");
            case(bad)
              1:f.first=!f.first;
              2:f.last=!f.last;
              3:f.idx=f.idx+1;
              4:f.vc=2'(other);
              5:if(j==0) f.hdr.dst=6;else f.hdr.generation++;
              default:;
            endcase
          end
          fragments[c]='{1'b1,f};tick();fragments='0;
          if(bad!=0 && j==cut) break;
          if(j<n-1 && have[c]) $fatal(1,"N19_EARLY_TAIL");
        end
        repeat(3) tick();
        if(bad==0) begin
          if(fault[c] || !have[c] || assembled[c]!=reference) $fatal(1,"N19_REASSEMBLY");
        end else if(!fault[c] || have[c]) $fatal(1,"N19_MALFORMED");
        accept='1;tick();if(have!=0) $fatal(1,"N19_RESIDUE");
        $display("N19_FRAME_CASE vc=%0d length=%0d gap=%0d error=%0d",c,n,cut,bad);
        cases++;
      end
    $display("N19_FRAMES cases=%0d",cases);
  endtask
  task automatic arbitrate();
    int rotations,coincidences;
    rotations=0;coincidences=0;
    for(int first=0;first<5;first++) for(int width=1;width<=5;width++)
      for(int mix=0;mix<3;mix++) begin
        int pos[5],finish[5],length[5],oldest[5],slots,turn;
        reset();
        // Prime the round-robin pointer without relying on an internal tap.
        eligible[0][(first+4)%5]=1;
        heads[0][(first+4)%5]=word(0,1,0);
        opportunity=1;tick();eligible=0;
        for(int i=0;i<5;i++) begin
          int p;
          p=(first+i)%5;
          length[p]=mix==0 ? 1 : mix==1 ? 4 : (i%2==0 ? 1 : 4);
          pos[p]=0;finish[p]=0;oldest[p]=0;
          if(i<width) eligible[0][p]=1;
        end
        turn=0;slots=0;
        for(int cycle=0;cycle<500 && turn<3*width;cycle++) begin
          int expected;
          expected=(first+turn%width)%5;
          opportunity=cycle%3==1 ? 0 : 1;
          for(int p=0;p<5;p++) heads[0][p]=word(0,length[p],pos[p],p);
          #1;
          if(!opportunity[0]) begin
            if(winner.valid) $fatal(1,"N19_STALL");
          end else begin
            if(!winner.valid || int'(selected)!=expected || winner.item!=heads[0][expected])
              $fatal(1,"N19_FAIR");
            slots++;
            if(slots-oldest[expected]>4*width) $fatal(1,"N19_BOUND");
            oldest[expected]=slots;
            if(winner.item.last) begin
              if(replace_lock[0]!=(width>1)) $fatal(1,"N19_TAIL");
              if(width>1) coincidences++;
              pos[expected]=0;finish[expected]++;turn++;
            end else pos[expected]++;
          end
          tick();
        end
        for(int p=0;p<5;p++) if(eligible[0][p] && finish[p]!=3) $fatal(1,"N19_HUNGER");
        $display("N19_SERVICE first=%0d width=%0d mix=%0d slots=%0d",first,width,mix,slots);
        rotations++;
      end
    $display("N19_ROTATIONS cases=%0d handovers=%0d",rotations,coincidences);
  endtask
  task automatic handoffs();
    int cases;
    cases=0;
    for(int vc=0;vc<4;vc++) for(int n=1;n<=4;n++) for(int stall=0;stall<2;stall++)
      for(int reuse_vc=0;reuse_vc<2;reuse_vc++) begin
        reset();eligible[vc][0]=1;
        for(int j=0;j<n;j++) begin
          heads[vc][0]=word(vc,n,j);
          if(j==n-1 && reuse_vc!=0) begin eligible[vc][1]=1;heads[vc][1]=word(vc,1,0,2);end
          opportunity=0;
          if(stall!=0) repeat(3) begin
            #1;
            if(winner.valid || owners[vc]!=(j!=0)) $fatal(1,"N19_LOCK_HOLD");
            tick();
          end
          opportunity[vc]=1;#1;
          if(!winner.valid || selected!=0 || replace_lock[vc]!=(j==n-1 && reuse_vc!=0)) $fatal(1,"N19_TAIL");
          tick();
        end
        eligible[vc][0]=0;#1;
        if(owners[vc]!=(reuse_vc!=0) || winner.valid!=(reuse_vc!=0) ||
           (winner.valid && selected!=1)) $fatal(1,"N19_TAIL");
        tick();eligible=0;
        if(owners!=0) $fatal(1,"N19_RELEASE");
        $display("N19_OWNER vc=%0d length=%0d stall=%0d reuse=%0d",vc,n,stall,reuse_vc);
        cases++;
      end
    $display("N19_HANDOFF cases=%0d",cases);
  endtask
  function automatic int dest(int d);
    case(d)
      0:return 4;
      1:return 6;
      2:return 1;
      3:return 9;
      default:return 5;
    endcase
  endfunction
  task automatic hol(int bank,blocked,free_dir,split,n);
    int a,b,ra,rb,c,early;
    reset();a=0;b=0;ra=0;rb=0;early=0;
    c=split==0 ? 0 : int'(channel(GRANT));
    for(int i=0;i<40;i++) begin
      free_ports='1;
      if(i<12) free_ports[blocked]=0;
      inject='0;
      if(a<n) inject[0]='{1'b1,word(0,n,a,5,dest(blocked))};
      if(i>=1 && b<n && (a==n || c!=0)) inject[c]='{1'b1,word(c,n,b,5,dest(free_dir))};
      #1;
      if(a<n && ready[bank][0]) a++;
      if(inject[c].valid && int'(inject[c].item.hdr.dst)==dest(free_dir) && ready[bank][c]) b++;
      for(int d=0;d<5;d++) if(outbus[bank][d].valid) begin
        flit_t f;
        f=outbus[bank][d].item;
        if(d==blocked) begin
          if(i<12 || f!=word(0,n,ra,5,dest(blocked))) $fatal(1,"N19_ROUTE");
          ra++;
        end else if(d==free_dir) begin
          if(f!=word(c,n,rb,5,dest(free_dir))) $fatal(1,"N19_ROUTE");
          rb++;if(i<12) early++;
        end else $fatal(1,"N19_ROUTE");
      end
      if(i==11 && early!=(split!=0 ? n : 0)) $fatal(1,"N19_PROGRESS");
      tick();
    end
    $display("N19_HOL depth=%0d blocked=%0d free=%0d split=%0d length=%0d early=%0d",bank==0 ? 2 : 4,blocked,free_dir,split,n,early);
    if(a!=n || b!=n || ra!=n || rb!=n || (|levels[bank])) $fatal(1,"N19_HOL_COUNT");
  endtask
  task automatic blocking();
    int cases;
    cases=0;
    for(int b=0;b<2;b++) for(int x=0;x<5;x++) for(int y=0;y<5;y++) if(x!=y)
      for(int p=0;p<2;p++) for(int n=1;n<=4;n++) begin hol(b,x,y,p,n);cases++;end
    $display("N19_BLOCK cases=%0d",cases);
  endtask
  task automatic tokens();
    reset();
    launch='{1'b1,word(0,1,0)};tick();launch='0;
    if(!received.valid || credits[0]!=3) $fatal(1,"N19_TOKEN_LAUNCH");
    tick();freed=1;tick();freed=0;
    if(pending[0]!=1 || !refund[0]) $fatal(1,"N19_TOKEN_FLIGHT");
    tick();
    if(credits[0]!=4 || pending[0]!=0) $fatal(1,"N19_CREDIT_RETURN");
  endtask
  initial begin
    int which;
    if(!$value$plusargs("FAULT=%d",which)) which=0;
    case(which)
      1:$display("N19_TRACE fault=1 vc=0 launch=1 release=1 refund=1");
      2:$display("N19_TRACE fault=2 vc=0 length=1 stall=0 reuse=0");
      3,4:$display("N19_TRACE fault=%0d source=5 blocked=0 free=1 depth=4 split=%0d",which,which-3);
      default:;
    endcase
    case(which)
      1:tokens();
      2:handoffs();
      3:hol(1,0,1,0,1);
      4:hol(1,0,1,1,1);
      default:begin tokens();frames();arbitrate();handoffs();blocking();end
    endcase
    $display("N19_UNIT_PASS fault=%0d",which);
    $finish;
  end
endmodule
