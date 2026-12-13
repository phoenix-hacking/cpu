  // Separate architectural and device images. Only issued write beats
  // change the latter. Only nonfailed write grants change the former.
  cpu21_pkg::cfg_t cfg;
  cpu21_pkg::cmd_t cmd[2];
  cpu21_pkg::req_t req,saved_req[16];
  cpu21_pkg::rsp_t rsp;
  cpu21_pkg::status_t status;
  logic [63:0] rd_data[2];
  logic issue,complete;
  cpu21_history::history hist[2];
  bit [127:0] physical_mem[1<<20],architectural[1<<20],returned_line[16];
  bit [15:0] active;
  int beats[16],accepted_mem,completed_mem,columns[2],peak,refresh,wb,spec,reads,grant_checks;
  int map_mode;
  initial begin
    if(!$value$plusargs("MAP=%d",map_mode)) map_mode=1;
    cfg='{two_channels:1,hashed:map_mode[0],closed_page:map_mode[1],bounded:1,
          half_queue:0,trcd:4,interval:128,banks:8};
    hist[0]=new();hist[1]=new();
  end
  always @(posedge clk) if(rst_n) begin
    if($countones(active)!=int'(status.occupied)) $fatal(1,"G21_COUNT");
    if(int'(status.occupied)>peak) peak=int'(status.occupied);
    if(issue) begin
      int b,a;
      b=int'(req.key.hart);a=int'(req.addr[23:4]);
      if(b>15 || active[b] || req.addr[31:24]!=8'h80 || req.addr[3:0]!=0 ||
         req.len!=16 || req.mask!='1 || b!=(a%16) || req.key.domain>2 ||
         req.write!=(req.key.domain==2)) $fatal(1,"G21_OWNER");
      if(req.write) begin
        if(req.data!==architectural[a]) $fatal(1,"G21_WRITEBACK addr=%h",req.addr);
        wb++;
      end else if(req.key.domain==1) spec++;
      else reads++;
      active[b]=1;beats[b]=0;saved_req[b]=req;accepted_mem++;
    end
    for(int ch=0;ch<2;ch++) begin
      int b,index,byte_addr;
      cpu21_history::fault_t violation;
      violation=hist[ch].observe(cycle+1,cmd[ch]);
      if(violation!=cpu21_history::OK) $fatal(1,"G21_TIMING %s",violation.name());
      if(cmd[ch].op==cpu21_pkg::REF) refresh++;
      if(cmd[ch].op inside {cpu21_pkg::READ,cpu21_pkg::WRITE}) begin
        byte_addr=cpu21_history::physical(ch,cmd[ch],cfg);
        index=byte_addr/16;b=int'(cmd[ch].key.hart);
        if(b>15 || !active[b] || saved_req[b].key!=cmd[ch].key ||
           saved_req[b].write!=(cmd[ch].op==cpu21_pkg::WRITE) ||
           byte_addr!=int'(saved_req[b].addr[23:0])+8*beats[b] ||
           cmd[ch].mask!='1 || beats[b]>1) $fatal(1,"G21_COLUMN");
        if(cmd[ch].op==cpu21_pkg::WRITE) begin
          if(cmd[ch].data!==saved_req[b].data[64*beats[b]+:64]) $fatal(1,"G21_WRITE_DATA");
          physical_mem[index][64*beats[b]+:64]=cmd[ch].data;
        end else begin
          rd_data[ch]<=physical_mem[index][64*beats[b]+:64];
          returned_line[b][64*beats[b]+:64]=physical_mem[index][64*beats[b]+:64];
        end
        beats[b]++;columns[ch]++;
      end
    end
    if(complete) begin
      int b;
      b=int'(rsp.key.hart);
      if(b>15 || !active[b] || saved_req[b].key!=rsp.key || rsp.error || beats[b]!=2 ||
         rsp.data!==(saved_req[b].write ? 128'b0 : returned_line[b])) $fatal(1,"G21_RESPONSE");
      active[b]=0;completed_mem++;
    end
  end
  task automatic check_grant(msg_t msg);
    int a;
    logic [127:0] old_line,next_line;
    a=int'({msg.data[0][35:24],msg.data[0][11:4]});
    if(msg.data[0][23]) return;
    old_line=architectural[a];next_line=msg.data[2:1];
    if(msg.data[3]!==old_line[64*msg.data[0][3]+:64]) $fatal(1,"G21_OLD addr=%h got=%h want=%h",a,msg.data[3],old_line);
    for(int k=0;k<16;k++)
      if(!(msg.data[0][20] && (k/8==int'(msg.data[0][3])) && msg.data[0][12+k%8]) &&
         next_line[8*k+:8]!==old_line[8*k+:8]) $fatal(1,"G21_NEIGHBOR");
    if(msg.data[0][20]) architectural[a]=next_line;
    grant_checks++;
  endtask
  task automatic check_dram();
    if(active!=0 || completed_mem!=accepted_mem || columns[0]+columns[1]!=2*completed_mem ||
       refresh==0 || completed_mem==0) $fatal(1,"G21_DRAIN");
    $display("G21_DRAM map=%0d completed=%0d reads=%0d spec=%0d wb=%0d ch0=%0d ch1=%0d peak=%0d refresh=%0d checked=%0d",
      map_mode,completed_mem,reads,spec,wb,columns[0],columns[1],peak,refresh,grant_checks);
  endtask
