  int resource_mix,resource_size,resource_owned,resource_peak,resource_bus_peak;
  int resource_events,resource_serial_waits;
  bit resource_active,resource_negative;
  /* verilator lint_off BLKSEQ */
  /* verilator lint_off SYNCASYNCNET */
  always @(posedge clk)if(rst_n&&resource_active)begin
    if(trace_data.valid)begin
      resource_owned--;
      resource_events++;
      $display("CPU01_RESOURCE_TRACE mix=%0d size=%0d event=%0d trace=%h",resource_mix,resource_size,resource_events,trace_data);
    end
    if(req_valid&&req_ready&&req_instr)resource_owned++;
    if(resource_negative&&resource_events==3)resource_owned+=2;
    if(resource_owned<0||resource_owned>1)$fatal(1,"CPU01_RESOURCE_OWNER");
    if(resource_owned>resource_peak)resource_peak=resource_owned;
    if(pending)resource_bus_peak=1;
    if(resource_owned==1&&!req_valid)resource_serial_waits++;
  end
  /* verilator lint_on BLKSEQ */
  task automatic resource_case(input int mix,input int length);
    resource_active=0;begin_test("controlled_controller_reuse");
    resource_mix=mix;resource_size=length;resource_owned=0;resource_peak=0;resource_bus_peak=0;resource_events=0;resource_serial_waits=0;
    random_stalls=0;li(30,32'h8000);li(1,3);put_word(32'h8000,7);
    for(int n=0;n<length;n++)begin
      case(mix)
        0:emit(enc_i(1,1,0,1));
        1:begin emit(enc_i(0,30,2,2,3));emit(enc_r(0,2,1,0,1));emit(enc_s(0,1,30,2));end
        default:begin emit(enc_b(8,1,1,0));emit(32'hffffffff);emit(enc_i(1,1,0,1));end
      endcase
    end
    emit(32'h00100073);resource_active=1;run_test(50000);resource_active=0;
    if(resource_peak!=1||resource_bus_peak!=1||resource_owned!=0||resource_events!=int'(instret)+1||resource_serial_waits==0)
      $fatal(1,"CPU01_RESOURCE_LIMIT");
    $display("CPU01_RESOURCE_CELL mix=%0d size=%0d retired=%0d events=%0d cycles=%0d requests=%0d data=%0d writes=%0d peak_instructions=%0d peak_bus=%0d serial_cycles=%0d",mix,length,instret,resource_events,cycles,request_count,data_requests,write_requests,resource_peak,resource_bus_peak,resource_serial_waits);
  endtask
  initial begin
    clk=0;rst_n=0;reference=new();tests=0;comparisons=0;program_end=0;bus_rng=32'h12345678;program_rng=1;
    resource_active=0;resource_negative=$test$plusargs("CORRUPT_WITNESS");
    for(int m=0;m<3;m++)begin resource_case(m,64);resource_case(m,256);end
    $display("CPU01_RESOURCE_PASS cases=%0d compared=%0d",tests,comparisons);$finish;
  end
  initial begin #10000000;$fatal(1,"CPU01_RESOURCE_TIMEOUT");end
endmodule
