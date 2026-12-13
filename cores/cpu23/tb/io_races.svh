  int ring_cases,alias_cases,reset_cases;
  task automatic cold_start();
    rst_n=0;tick();rst_n=1;tick();reused=0;dma='0;setup_queues();
  endtask
  // Fill the hardware ring across its wrap boundary with either a
  // translation or a directory invalidation, followed by a completion.
  task automatic ring_race(int op,bit wrap,full,delay_completion);
    int head,n;
    bit [63:0] opcode;
    cold_start();head=wrap ? 6 : 0;n=full ? 7 : 2;
    for(int i=0;i<head;i++) command(i,1,0);
    if(wrap) begin wr(36,64'(head));wait_head(head);end
    case(op)
      0:opcode=1;
      1:opcode='h81;
      2:opcode=3;
      default:opcode=64'h200000083;
    endcase
    for(int i=0;i<n-1;i++) command((head+i)%8,opcode,0);
    command((head+n-1)%8,64'hfeedbabe00003402,'h3800);
    mem[7168]=0;mem[4608+4]='h28df;mem[5120]='h1234;
    dma.did=1;submit();
    while(!(mem_valid && address=='h4000)) tick();
    hold_bus=1;wr(36,(64'(head)+64'(n))%8);
    repeat(4) begin tick();if(commands!=head || fences!=0 || ready) $fatal(1,"CQ passed walker");end
    hold_bus=0;
    while(!(mem_valid && address=='he000)) tick();
    if(delay_completion) begin
      hold_bus=1;
      repeat(7) begin
        tick();if(commands!=head+n-1 || fences!=0 || mem[7168]!=0) $fatal(1,"early fence");
      end
      hold_bus=0;
    end
    wait_head((head+n)%8);
    if(!done || response.data!='h1234 || mem[7168]!=64'hfeedbabe ||
       commands!=head+n || fences!=1) $fatal(1,"CQ final");
    collect(0);ring_cases++;
  endtask
  // Change a validated DC or PC in memory. A valid warm hit can use the
  // existing cached context only until the directory invalidate retires.
  task automatic descriptor_race(bit process_id,warm,malformed,full);
    int slot,code;
    bit [63:0] saved;
    cold_start();mem[4608+4]='h28df;mem[5120]='hdc;mem[11264]='hbc;
    if(full) begin
      dma.did=4;repeat(7) send(258);expect_reg(52,7);
    end
    dma.did=process_id ? 2 : 1;dma.pid=process_id ? 1 : 0;dma.pv=process_id;
    slot=process_id ? 7682 : 516;saved=mem[slot];
    code=(process_id ? 266 : 258)+int'(malformed);
    if(warm) send(0);
    mem[slot]=malformed ? 'h9 : 0;
    if(warm) begin
      send(0);
      if(response.data!=(process_id ? 'hbc : 'hdc) || cache_hits!=1) $fatal(1,"context hit");
    end
    command(0,3,0);wr(36,1);wait_head(1);send(code);
    if(full) begin
      expect_reg(76,'h10203);expect_reg(52,7);
      if(mem[1536][63:40]!=4) $fatal(1,"fault overwrite");
    end else begin
      expect_reg(52,1);
      if(mem[1536]!={dma.did,6'd2,1'b0,dma.pv,dma.pid,12'(code)} ||
         mem[1538]!=dma.iova || mem[1539]!=0) $fatal(1,"descriptor record");
    end
    mem[slot]=saved;command(1,3,0);wr(36,2);wait_head(2);send(0);
    if(response.data!=(process_id ? 'hbc : 'hdc)) $fatal(1,"descriptor repair");
    alias_cases++;
  endtask
  // A cold, synchronous reset cancels an unacknowledged beat. The RAM
  // and ring contents persist. Enabling an empty queue cannot replay them.
  task automatic reset_race(int point);
    bit [63:0] addr;
    cold_start();mem[4608+4]='h28df;mem[5120]='hface;mem[7168]=0;
    command(0,64'hfeedbabe00003402,'h3800);
    dma.did=1;dma.write=1;dma.data='h88;
    if(point==3) wr(36,1);else submit();
    case(point)
      0:addr='h1020;
      1:addr='h4000;
      2:addr='ha000;
      default:addr='he000;
    endcase
    while(!(mem_valid && address==addr)) tick();
    hold_bus=1;repeat(2) tick();cold_start();hold_bus=0;
    if(point!=3) retired++;
    repeat(6) begin
      tick();
      if(!idle || done || mem_valid || irq || mem[5120]!='hface || mem[7168]!=0 || fences!=0)
        $fatal(1,"old epoch escaped");
    end
    dma.did=1;send(0);
    if(response.data!='hface || issued!=retired) $fatal(1,"context reset");
    reset_cases++;
  endtask
