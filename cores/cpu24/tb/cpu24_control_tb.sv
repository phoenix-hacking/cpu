`timescale 1ns/1ps
module cpu24_control_tb;
  import cpu24_pkg::*;
  bit clk,rst_n;
  always #5 clk=~clk;
  task automatic tick;
    @(negedge clk);
  endtask
  bit req,src_idle,dst_idle,affinity,take;
  logic [6:0] from_id,to_id,target;
  logic ready,reject,valid,fired,sp,dp;
  logic [11:0] interrupts,pending;
  image_t frame,copy,reference;
  capability_t src,dst,altered;
  cpu24_cap_rom src_rom(.hart_i(from_id),.cap_o(src),.present_o(sp));
  cpu24_cap_rom dst_rom(.hart_i(to_id),.cap_o(dst),.present_o(dp));
  int defect;
  always_comb begin
    altered=dst;
    case(defect)
      1: altered.profile.isa[8]=0;
      2: altered.profile.vlen=128;
      3: altered.profile.elen=32;
      4: altered.profile.privileges[1]=0;
      5: altered.profile.flen=32;
      6: altered.profile.vm_modes=1;
      7: altered.profile.vector_profile=0;
      8: altered.hart=src.hart;
      default: ;
    endcase
  end
  cpu24_migration dut(.clk,.rst_n,.request_i(req),.source_quiet_i(src_idle),
    .target_quiet_i(dst_idle),.allowed_i(affinity),.src_i(src),.dst_i(altered),
    .required_i(src.profile),.saved_i(frame),.irq_i(interrupts),.ready_o(ready),
    .rejected_o(reject),.restore_o(valid),.restored_i(take),.image_o(copy),
    .target_o(target),.pending_o(pending),.transferred_o(fired));
  bit sleep,wake;
  logic freeze,isolated,off,retained;
  logic [3:0] busy;
  cpu24_power power(.clk,.rst_n,.sleep_i(sleep),.wake_i(wake),.busy_i(busy),
    .freeze_o(freeze),.isolate_o(isolated),.off_o(off),.retained_o(retained));
  int accepted,negative,transitions;
  initial begin
    repeat(3) tick();
    rst_n=1;
    for(int h=0;h<128;h++) begin
      from_id=7'(h);to_id=7'(h^64);tick();
      if(!sp || !dp || src.tile!=6'(h/2) || src.node!=2'(h/32) || src.hart!=7'(h) ||
        src.compact_core!=(h>=64) || dst.compact_core!=(h<64) || src.lanes!=(h<64?2:1) ||
        src.profile!=dst.profile || src.profile.vlen!=256) $fatal(1,"ENUMERATION");
    end
    for(int dir=0;dir<2;dir++) for(int live=0;live<8;live++)
    for(int start=0;start<2;start++) for(int intr=0;intr<4;intr++)
    for(int bad=0;bad<=8;bad++) for(int allow=0;allow<2;allow++) begin
      from_id=7'(64*dir+live);to_id=from_id^64;defect=bad;affinity=allow!=0;
      frame.x[31]={$urandom,$urandom};for(int w=0;w<$bits(image_t)/32;w++) frame[32*w+:32]=$urandom;
      frame.x[0]=0;frame.privilege_level=2'd1;
      if(!live[0]) frame.x=0;
      if(!live[1]) frame.f=0;
      if(!live[2]) frame.v=0;
      frame.vstart=64'(start);
      reference=frame;
      req=1;src_idle=0;dst_idle=1;interrupts=intr[0]?12'h004:0;tick();
      if(ready || valid || reject) $fatal(1,"BUSY_SOURCE");
      src_idle=1;dst_idle=0;tick();
      if(ready || valid || reject) $fatal(1,"BUSY_DEST");
      dst_idle=1;tick();req=0;frame=0;
      if(bad!=0 || allow==0) begin
        if(!reject || valid || fired || copy!='0) $fatal(1,"CAPABILITY bad=%0d",bad);
        negative++;
      end else begin
        repeat(3) begin
          if(reject || !valid || copy!==reference || target!=to_id) $fatal(1,"SNAPSHOT");
          tick();
        end
        take=1;interrupts=intr[1] ? 12'h800 : 0;tick();take=0;
        if(!fired || valid || copy!=0 || pending!={intr[1],8'b0,intr[0],2'b0})
          $fatal(1,"INTERRUPT");
        accepted++;
      end
    end
    for(int mask=0;mask<16;mask++) for(int interrupt_at=0;interrupt_at<=6;interrupt_at++) begin
      busy=4'(mask);sleep=1;wake=0;tick();
      if(!freeze) $fatal(1,"DRAIN");
      if(mask!=0) repeat(4) begin
        tick();
        if(isolated || off || !freeze) $fatal(1,"QUIESCENCE mask=%h",mask);
      end
      busy=0;
      for(int i=0;i<7;i++) begin
        wake=interrupt_at==i;
        if(wake) sleep=0;
        tick();
        if(off && (!isolated || !retained)) $fatal(1,"ISOLATION");
        if(i==3 && interrupt_at>3 && !off) $fatal(1,"NO_SLEEP");
      end
      wake=0;repeat(4) tick();
      if(freeze || isolated || off || retained) $fatal(1,"RESUME");
      transitions++;
    end
    $display("CONTROL_PASS harts=128 frame_bits=%0d accepted=%0d rejected=%0d power=%0d",
      $bits(image_t),accepted,negative,transitions);
    $finish;
  end
endmodule
