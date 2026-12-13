`timescale 1ns/1ps
// Replay architectural observations without the CPU, Linux, or the DUT's
// decoder. The task images evolve only through the specified increments.
module cpu16_kernel_check;
  typedef logic [63:0] word_t;
  word_t expected[2][128];
  word_t kind,a,b,c,d,e,base;
  int fd, records, step, owner, vs, transfers, compares;
  bit [17:0] seen;
  string path;

  covergroup switched with function sample(int task_id, int state_id, int event_id);
    profile: coverpoint task_id { bins tasks[] = {[0:1]}; }
    state_cp: coverpoint state_id { bins modes[] = {[0:2]}; }
    cause_cp: coverpoint event_id { bins events[] = {[0:2]}; }
    switches: cross profile, state_cp, cause_cp;
  endgroup
  switched coverage = new();

  task automatic take(int code);
    if ($fscanf(fd,"%h %h %h %h %h %h\n",kind,a,b,c,d,e)!=6 || kind!==64'(code))
      $fatal(1,"K9_ORDER step=%0d record=%0d",step,records);
    records++;
  endtask

  task automatic marker(int value);
    take(1);
    if (a!==64'(value+step) || b!=0) $fatal(1,"K9_PRIVILEGE step=%0d",step);
  endtask

  task automatic check_bytes(bit writing);
    for (int off=0; off<1024; off++) begin
      word_t addr, data;
      addr=base+1024*64'(owner)+64'(off);
      data=writing ? 64'(expected[owner][off/8][8*(off%8)+:8]) : 0;
      take(4);
      if (b!==addr || a!==64'(writing) || d!==64'(off%256) || e!==0)
        $fatal(1,"K9_OWNER step=%0d write=%0d off=%0d",step,writing,off);
      if (c!==data) $fatal(1,"K9_SAVED_BYTE step=%0d off=%0d",step,off);
      transfers++;
    end
  endtask

  task automatic check_file(bit outgoing);
    word_t cause;
    case (step%3)
      0: cause=64'h8000_0000_0000_0005;
      1: cause=vs==0 ? 2 : 3;
      default: cause=9;
    endcase
    take(outgoing ? 2:1);
    if (a!==(outgoing ? cause : 64'h200+64'(step))) $fatal(1,"K9_CAUSE step=%0d",step);
    if (b!==(outgoing ? 64'(vs) : 64'd3)) $fatal(1,"K9_VS step=%0d",step);
    if (c!==(owner==0 ? 16:8) || d!==(owner==0 ? 6:13) || e!==(owner==0 ? 3:5))
      $fatal(1,"K9_CONFIGURATION step=%0d",step);
    take(5);
    if (a!==(owner==0 ? 5:2)) $fatal(1,"K9_VCSR step=%0d",step);
    for (int j=0;j<128;j++) begin
      take(6);
      if (a!==64'(j) || b!==expected[owner][j])
        $fatal(1,"K9_REGISTER step=%0d outgoing=%0d word=%0d wanted=%h got=%h",
               step,outgoing,j,expected[owner][j],b);
      compares++;
    end
  endtask

  initial begin
    if (!$value$plusargs("LOG=%s",path) || !$value$plusargs("BUFFERS=%h",base))
      $fatal(1,"K9_INPUT");
    fd=$fopen(path,"r");
    if (fd==0) $fatal(1,"K9_FILE");
    for (int id=0;id<2;id++) for (int i=0;i<128;i++)
      expected[id][i]=(id==0 ? 64'h1234_231a_1f53_9f75 : 64'ha8e1_7bf2_9132_ad56)
                      ^ (64'h0182_4041_0203_0507*64'(i));
    for (step=0;step<18;step++) begin
      int index;
      owner=step%2;
      vs=step<6 ? 3 : step<12 ? 2 : 0;
      marker(256);
      check_bytes(0);
      check_file(0);
      if (vs==3) begin
        if (owner==0) begin
          for (int j=3;j<6;j++) expected[0][32+j/2][32*(j%2)+:32]+=32'd1;
        end else begin
          for (int j=5;j<13;j++) expected[1][32+j/4][16*(j%4)+:16]+=16'd1;
        end
      end
      check_file(1);
      take(3);
      if (a!==64'(step+1)) $fatal(1,"K9_RETURN");
      if (vs==3) check_bytes(1);
      marker(768);
      index=9*owner+3*(step/6)+step%3;
      if (seen[index]) $fatal(1,"K9_DUPLICATE");
      seen[index]=1;
      coverage.sample(owner,step/6,step%3);
      $display("K9_CELL owner=%0d vs=%0d event=%0d vstart=%0d saved=%0d",
               owner,vs,step%3,owner==0 ? 3:5,vs==3 ? 1024:0);
    end
    take(9);
    if (seen!='1 || transfers!=24576 || compares!=4608 || a!=18 || b!=24576 ||
        records!=29311 || $fgetc(fd)!=-1) $fatal(1,"K9_TOTAL");
    $fclose(fd);
    $display("K9_CHECK_PASS cells=18 restores=18 dirty_saves=6 skips=12 words=4608 bytes=24576");
    $finish;
  end
endmodule
