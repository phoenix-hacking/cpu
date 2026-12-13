// Included inside the inherited SMT bench. Mutate one real storage bit
// between edges. Check the combinational commit cut before cold reset.
// Separate system runs exercise the sticky stop for multiple clocks.
`define BACKEND dut.hart_state[0].thread_state.backend
task automatic storage_campaign;
  int count;
  count=0;
  for(int phase=0;phase<6;phase++) for(int field=0;field<8;field++) begin
    bit reached;
    int idx;
    reached=0;rst_n=0;
    @(negedge clk);
    hart[0].endpoint.prepare(6,2,26);
    hart[1].endpoint.prepare(1,1,26);
    // Intercept a real exception before the endpoint observes a trap.
    if(phase==5) hart[0].endpoint.mem[0][31:0]=32'h0000_0073; // ECALL
    repeat(5) @(negedge clk);
    rst_n=1;
    while(!reached) begin
      @(negedge clk);
      case(phase)
        0: reached=| `BACKEND.dispatch_valid_i && `BACKEND.count_q!=0;
        1: reached=| `BACKEND.durable_accept_o;
        2: reached=`BACKEND.retire_plan!=0;
        3: reached=`BACKEND.redirect_valid_o;
        4: reached=`BACKEND.redirect_valid_o &&
             `BACKEND.redirect_pc_o==64'h8000_0000+64'(hart[0].endpoint.loop_pc);
        5: reached=`BACKEND.trap_wait_o;
      endcase
      if(cycles>20000) $fatal(1,"UNREACHED_PHASE %d",phase);
    end
    idx=int'(`BACKEND.head_q);
    if(`BACKEND.ras_o) $fatal(1,"EARLY_RAS");
    case(field)
      0: `BACKEND.queue_q[idx].destination_physical[0]^=1'b1;
      1: `BACKEND.queue_q[idx].token[0]^=1'b1;
      2: `BACKEND.integer_map_q[3][0]^=1'b1;
      3: `BACKEND.fp_commit_q[5][0]^=1'b1;
      4: `BACKEND.delivery.value_q[0][0][0][1][0][17]^=1'b1;
      5: `BACKEND.delivery.generation_q[0][1][1][1][0][1]^=1'b1;
      6: `BACKEND.token_q[4]^=1'b1;
      7: `BACKEND.order_q[7]^=1'b1;
    endcase
    #2;
    if(!`BACKEND.ras_o || `BACKEND.bad!=(4'b1<<(field/2)) || `BACKEND.retire_plan!=0)
      $fatal(1,"PROTECTION phase=%0d field=%0d bad=%b",phase,field,`BACKEND.bad);
    for(int lane=0;lane<4;lane++) if(trace[0][lane].valid) $fatal(1,"WRONG_COMMIT");
    $display("STORAGE_HIT phase=%0d site=%0d cycle=%0d",phase,field,cycles);
    count++;
    rst_n=0;
  end
  $display("V005_PASS storage_cells=%0d",count);
endtask
`undef BACKEND

// Keep program images, addresses and backpressure fixed. Change only
// private data in hart 1, checking hart 0's exact retirement trace.
task automatic paired_execution;
  cpu05_pkg::retire_t baseline[$];
  int times[$];
  int n;
  logic [63:0] original;
  for(int pass=0;pass<2;pass++) begin
    rst_n=0;@(negedge clk);
    hart[0].endpoint.prepare(6,2,26);
    hart[1].endpoint.prepare(3,2,26);
    if(pass==0) original=hart[1].endpoint.mem['h1ff0/8];
    else begin
      hart[1].endpoint.seed=277;
      hart[1].endpoint.prepare_data();
      hart[1].endpoint.seed=26;
      if(original==hart[1].endpoint.mem['h1ff0/8]) $fatal(1,"IDENTICAL_INPUT");
    end
    repeat(5) @(negedge clk);
    rst_n=1;n=0;
    do begin
      @(posedge clk);
      for(int lane=0;lane<4;lane++) if(trace[0][lane].valid) begin
        if(pass==0) begin
          baseline.push_back(trace[0][lane]);times.push_back(cycles);
        end else if(n>=baseline.size() || trace[0][lane]!==baseline[n] || cycles!=times[n])
          $fatal(1,"PUBLIC_DIVERGENCE record=%d",n);
        n++;
      end
      @(negedge clk);
    end while(!(&done));
    hart[0].endpoint.verify();hart[1].endpoint.verify();
    if(n==0 || n!=baseline.size()) $fatal(1,"PUBLIC_COUNT");
  end
  rst_n=0;
  $display("SMT_PAIR_PASS public_records=%0d",n);
endtask
