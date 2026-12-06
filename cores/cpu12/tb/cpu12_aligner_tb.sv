`timescale 1ns/1ps
// Independent byte-level oracle. It deliberately does not use package decode,
// instruction-length or aligner helpers.
module cpu12_aligner_tb;
  logic valid;logic[63:0] pc;logic[255:0] bytes_value;logic[15:0] authorized,fault;
  logic[63:0] cause[16],tval[16];logic[3:0] lanes,faults;
  logic[31:0] raw[4];logic[63:0] pcs[4],causes[4],tvals[4];logic[2:0] lengths[4],count;
  logic need;logic[63:0] needed;
  int cases_checked,length_masks,offsets,fault_lanes,partial_permissions;
  bit[127:0] layout_seen;bit[15:0] length_seen;bit[7:0] offset_seen;bit[3:0] fault_seen;
  cpu12_aligner4 dut(.valid_i(valid),.pc_i(pc),.bytes_i(bytes_value),.authorized_i(authorized),.fault_i(fault),
    .cause_i(cause),.tval_i(tval),.valid_o(lanes),.fault_o(faults),.raw_o(raw),.pc_o(pcs),.cause_o(causes),.tval_o(tvals),.length_o(lengths),.count_o(count),.need_o(need),.need_address_o(needed));
  covergroup coverage with function sample(int offset_value,int length_mask,int fault_lane,int permission_case);
    option.per_instance=1;
    offset_cp:coverpoint offset_value{bins legal[]={[0:7]};}
    length_cp:coverpoint length_mask{bins legal[]={[0:15]};}
    fault_cp:coverpoint fault_lane{bins legal[]={[0:3]};bins no_fault={4};}
    permission_cp:coverpoint permission_case{bins all={0};bins first={1};bins second={2};}
    layout_cross:cross offset_cp,length_cp;
  endgroup
  coverage cv=new;
  task automatic check;
    int position,expected_count,bytes_needed;
    logic stopped,expected_need;logic[63:0] expected_address,current;
    logic[31:0] expected_raw;logic expected_fault;logic[63:0] expected_cause,expected_tval;
    #1;position=int'(pc[3:1]);expected_count=0;stopped=!valid;expected_need=0;expected_address=0;current=pc;
    for(int lane=0;lane<4;lane++)begin
      expected_raw=0;expected_fault=0;expected_cause=0;expected_tval=0;bytes_needed=2;
      if(!stopped)begin
        if(pc[0])begin expected_fault=1;expected_cause=0;expected_tval=pc;end
        else if(position>=16||(!authorized[position]&&!fault[position]))begin stopped=1;expected_need=1;expected_address=current;end
        else if(fault[position])begin expected_fault=1;expected_cause=cause[position];expected_tval=tval[position];end
        else begin
          expected_raw[15:0]=bytes_value[position*16+:16];
          if(expected_raw[1:0]==3)begin
            bytes_needed=4;
            if(position+1>=16||(!authorized[position+1]&&!fault[position+1]))begin stopped=1;expected_need=1;expected_address=current+2;end
            else if(fault[position+1])begin expected_fault=1;expected_cause=cause[position+1];expected_tval=tval[position+1];end
            else expected_raw[31:16]=bytes_value[(position+1)*16+:16];
          end
        end
        if(!stopped)begin
          assert(lanes[lane]&&pcs[lane]==current&&lengths[lane]==(expected_fault?3'b0:3'(bytes_needed))&&faults[lane]==expected_fault)
            else $fatal(1,"ALIGNER_ORACLE lane=%0d pc=%h length=%0d fault=%b",lane,current,lengths[lane],faults[lane]);
          if(expected_fault)assert(causes[lane]==expected_cause&&tvals[lane]==expected_tval)else $fatal(1,"ALIGNER_FAULT_PRECISION");
          else assert(raw[lane]==expected_raw)else $fatal(1,"ALIGNER_BYTE_ORACLE expected=%h got=%h",expected_raw,raw[lane]);
          expected_count++;position+=bytes_needed/2;current+=64'(bytes_needed);stopped=expected_fault;
        end else assert(!lanes[lane])else $fatal(1,"ALIGNER_UNAUTHORIZED_LANE");
      end else assert(!lanes[lane])else $fatal(1,"ALIGNER_SUFFIX_LEAK");
    end
    assert(count==3'(expected_count)&&need==expected_need&&(!need||needed==expected_address))else $fatal(1,"ALIGNER_PREFIX_OR_NEED");
    cases_checked++;
  endtask
  task automatic pattern(input int offset_value,input int length_mask);
    int p;
    pc=64'h8000_0000+64'(offset_value*2);bytes_value=0;authorized='1;fault=0;valid=1;p=offset_value;
    for(int h=0;h<16;h++)begin cause[h]=12;tval[h]=64'h8000_0000+64'(h*2);end
    for(int lane=0;lane<4;lane++)begin
      bytes_value[p*16+:16]=length_mask[lane]?16'h0093:16'h0085;
      if(length_mask[lane])begin bytes_value[(p+1)*16+:16]=16'(16'h1000+lane);p+=2;end else p++;
    end
  endtask
  initial begin
    valid=0;pc=0;bytes_value=0;authorized=0;fault=0;
    for(int h=0;h<16;h++)begin cause[h]=0;tval[h]=0;end
    check();
    for(int off=0;off<8;off++)for(int mask=0;mask<16;mask++)begin
      pattern(off,mask);check();length_seen[mask]=1;offset_seen[off]=1;layout_seen[off*16+mask]=1;cv.sample(off,mask,4,0);
      for(int victim=0;victim<4;victim++)begin
        int p;p=off;for(int k=0;k<victim;k++)p+=mask[k]?2:1;
        pattern(off,mask);fault[p]=1;authorized[p]=0;check();fault_seen[victim]=1;cv.sample(off,mask,victim,0);
        pattern(off,mask);authorized[p]=0;check();partial_permissions++;cv.sample(off,mask,4,1);
        if(mask[victim])begin
          pattern(off,mask);fault[p+1]=1;authorized[p+1]=0;check();cv.sample(off,mask,victim,2);
          pattern(off,mask);authorized[p+1]=0;check();partial_permissions++;cv.sample(off,mask,4,2);
        end
      end
    end
    pattern(0,0);pc++;check();
    length_masks=$countones(length_seen);offsets=$countones(offset_seen);fault_lanes=$countones(fault_seen);
    assert(layout_seen=='1&&length_masks==16&&offsets==8&&fault_lanes==4&&partial_permissions==768)else $fatal(1,"ALIGNER_COVERAGE_OPEN");
    $display("CPU12_ALIGNER_PASS cases=%0d layouts=128 length_masks=%0d offsets=%0d fault_lanes=%0d permissions=%0d layout_mask=0x%032h",cases_checked,length_masks,offsets,fault_lanes,partial_permissions,layout_seen);
    $finish;
  end
endmodule
