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

  // Flip stored bits directly in each half. Keep a deliberately broken
  // stale home behind the modified owner to test selection of authority.
  task automatic stored_data;
    bit [23:0] hits;
    int recovered,blocked;
    recovered=0;blocked=0;
    for(int modified=0;modified<2;modified++) for(int lane=0;lane<2;lane++)
      for(int pattern=0;pattern<6;pattern++) begin
        logic [143:0] upset;
        logic [127:0] expected;
        int slot;
        populate(0,modified[0]);
        slot=int'(dut.slot);
        expected=modified!=0 ? {64'b0,NEWEST} : 128'h25;
        upset='0;
        case(pattern)
          0:upset[72*lane+17]=1;
          1:upset[72*lane+64]=1;
          2:upset[72*lane+71]=1;
          3:begin upset[72*lane+31]=1;upset[72*(1-lane)+63]=1;end
          4:upset[72*lane+:2]=2'b11;
          5:begin upset[72*lane+:2]=2'b11;upset[72*(1-lane)+33]=1;end
        endcase
        if(modified!=0) begin
          dut.clean[slot]=144'h3;
          dut.cluster[0].local_directory.owner[slot]^=upset;
        end else dut.clean[slot]^=upset;
        submit(3,MEM_READ);
        while(!ev.valid && !stop) step();
        if(pattern<4) begin
          if(stop || ev.failed || ev.before_data!==expected || fixes!=1)
            $fatal(1,"LINE_CORRECTION modified=%d lane=%d pattern=%d",modified,lane,pattern);
          step();
          // A second reader must see the repaired clean copy with no new CE.
          submit(1,MEM_READ);
          while(!ev.valid && !stop) step();
          if(stop || ev.failed || ev.before_data!==expected || fixes!=1)
            $fatal(1,"LINE_REPAIR");
          recovered++;
        end else begin
          repeat(4) begin
            if(!stop || fixes!=0 || grants!=1 || (modified!=0 && dirty!=1))
              $fatal(1,"LINE_CONTAINMENT");
            step();
          end
          blocked++;
        end
        hits[(modified*2+lane)*6+pattern]=1;
        rst_n=0;
      end
    $display("CROSS lanes %h",hits);
    $display("DIRECTORY_DATA_PASS corrected=%0d contained=%0d",recovered,blocked);
  endtask
