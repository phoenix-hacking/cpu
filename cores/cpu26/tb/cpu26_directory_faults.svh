  // Backdoor deposits exercise the stored values independently from the
  // DFT syndrome pins. Sample before the next edge and cold reset each
  // damaged machine, so no deliberate corruption enters another case.
  task automatic actual_storage;
    bit [23:0] hits;
    int cells_seen;
    cells_seen=0;
    for(int phase=0;phase<4;phase++) for(int site=0;site<6;site++) begin
      int slot;
      populate(0,1);
      if(phase>0) begin
        returns=0;
        submit(3,MEM_WRITE);
        if(phase>=2) begin
          while(!probing) step();
          repeat(3) step();
          if(phase==3) begin returns='1;#1;if(!acks[0]) $fatal(1,"ACK_SETUP");end
        end
      end
      slot=int'(dut.slot);
      if(stop) $fatal(1,"PREEXISTING");
      case(site)
        0:dut.tags[slot][1]^=1'b1;
        1:dut.domains[slot][0]^=1'b1;
        2:dut.job.req.owner.ticket[0]^=1'b1;
        3:dut.cluster[0].local_directory.modified[slot]^=1'b1;
        4:dut.cluster[0].local_directory.sharers[slot][0]^=1'b1;
        5:dut.cluster[0].local_directory.debt[0]^=1'b1;
      endcase
      #2;
      if(!stop || ev.valid || mem_valid) $fatal(1,"DIRECTORY_STORAGE phase=%d site=%d",phase,site);
      hits[6*phase+site]=1;
      cells_seen++;
      rst_n=0;
    end
    $display("CROSS deposits %h",hits);
    $display("DIRECTORY_STORAGE_PASS cells=%0d",cells_seen);
  endtask
