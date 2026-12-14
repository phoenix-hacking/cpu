  int b3_rep,b3_timing,b3_kind,b3_target,b3_fence,b3_store,b3_newret,b3_oldret,b3_stores,b3_fences;
  bit b3_active,b3_released,b3_cached,b3_buffered,b3_inflight;
  logic [31:0] b3_old,b3_new;
  always @(posedge clk)if(rst&&b3_active)begin
    if(dut.system_i.p_dreq_valid&&dut.system_i.p_dreq_ready&&dut.system_i.p_dreq_write)begin
      b3_stores<=b3_stores+1;
      if(dut.system_i.icache.valid_q[(b3_target>>4)&1]&&dut.system_i.icache.tags_q[(b3_target>>4)&1]==27'(b3_target>>5))
        b3_cached<=1;
    end
    if(((dbg.pipe.stage_valid[2]&&dbg.pipe.ex_pc==32'(b3_fence))||(dbg.pipe.stage_valid[1]&&dbg.pipe.id_pc==32'(b3_fence)))&&
      ((dbg.pipe.stage_valid[1]&&dbg.pipe.id_pc==32'(b3_target)) ||
       (dbg.pipe.stage_valid[0]&&dbg.pipe.if_pc==32'(b3_target))))b3_buffered<=1;
    if(pending[0]&&saved_addr[0]==32'(b3_target)&&dbg.maintenance&&!b3_released)b3_inflight<=1;
    if(sv[0]&&sr[0]&&saved_addr[0]==32'(b3_target))b3_released<=1;
    if(retired.valid)begin
      if(retired.pc==32'(b3_fence))b3_fences<=b3_fences+1;
      if(retired.pc==32'(b3_target))begin
        if(retired.rd_wdata==21)b3_newret<=b3_newret+1;
        else if(retired.rd_wdata==1)b3_oldret<=b3_oldret+1;
        else $fatal(1,"CPU03_B3_MODIFIED_VALUE");
      end
    end
  end
  task automatic b3_fence_case(input int kind,input int representation,input int timing);
    int target,storepc,fencepc,stop,width;logic[31:0] value;
    b3_active=0;begin_case();b3_kind=kind;b3_rep=representation;b3_timing=timing;
    b3_released=0;b3_cached=0;b3_buffered=0;b3_inflight=0;b3_stores=0;b3_newret=0;b3_oldret=0;b3_fences=0;
    current_matrix=10;target=representation==0?'h100:(representation==1?'h5c:'h60);
    storepc=representation==0?'h108:(representation==1?'h50:'h54);fencepc=storepc+8;
    width=kind==0?2:4;b3_old=kind==0?32'h4285:32'h00100293;b3_new=kind==0?32'h42d5:32'h01500293;
    value=kind==1?b3_new>>16:b3_new;
    b3_target=target;b3_store=storepc;b3_fence=fencepc;
    li(1,32'(target+(kind==1?2:0)));li(2,value);li(3,32'(target));
    if(representation==0)begin
      li(31,32'(storepc));emit(enc_i(0,3,0,0,'h67));
      put(target,b3_old,width);put(target+width,enc_i(0,31,0,0,'h67));
      put(storepc,enc_s(0,2,1,kind==2?2:1));put(storepc+4,enc_i('h120,0,0,31));
      put(fencepc,32'h0000100f);put(fencepc+4,enc_i(0,3,0,0,'h67));put('h120,32'h00100073);stop='h120;
    end else begin
      while(program_end<storepc)emit(enc_i(0,0,0,0));
      emit(enc_s(0,2,1,kind==2?2:1));emit(enc_i(0,0,0,0));emit(32'h0000100f);emit(b3_old,width);stop=program_end;emit(32'h00100073);
    end
    delay=timing*2;b3_active=1;run_case(stop);b3_active=0;
    if(b3_stores!=1||b3_fences!=1||b3_newret!=1||b3_oldret!=(representation==0?1:0)||model.regs[5]!=21)
      $fatal(1,"CPU03_B3_FENCE_RETIRE rep=%0d stores=%0d fences=%0d old=%0d new=%0d",representation,b3_stores,b3_fences,b3_oldret,b3_newret);
    if((representation==0&&!b3_cached)||(representation==1&&!b3_buffered)||(representation==2&&!b3_inflight))
      $fatal(1,"CPU03_B3_REPRESENTATION rep=%0d cached=%0d buffered=%0d inflight=%0d",representation,b3_cached,b3_buffered,b3_inflight);
    if(word(32'(target))!=model.get_word(32'(target)))$fatal(1,"CPU03_B3_WRITEBACK_CODE");
    $display("CPU03_B3_CELL kind=%0d representation=%0d timing=%0d hits=1 compared=%0d stores=%0d fences=%0d new=%0d old=%0d",kind,representation,timing,test_compared,b3_stores,b3_fences,b3_newret,b3_oldret);cells++;
  endtask
  initial begin
    model=new();b3_active=0;
    for(int k=0;k<3;k++)for(int r=0;r<3;r++)for(int t=0;t<2;t++)b3_fence_case(k,r,t);
    $display("CPU03_B3_PASS cells=%0d compared=%0d",cells,compared);$finish;
  end
  initial begin #1000000000;$fatal(1,"CPU03_B3_TIMEOUT");end
endmodule
