  // Independent accepted-beat and byte-array monitor, attached read-only to
  // the unchanged cache. Reduced proof configuration: two 16-byte lines.
  logic f_past,f_owned,f_held,f_rspheld,f_failwb,f_failfill;
  logic [68:0] f_payload;
  logic [32:0] f_response;
  logic [3:0] f_received;
  logic [127:0] f_fill;
  logic [LINES-1:0] f_valid;
  logic [TAG_BITS-1:0] f_tags[0:LINES-1];
  logic [127:0] f_bytes[0:LINES-1];
  logic [127:0] f_expected_line;
  logic [LINES-1:0] f_oldvalid,f_olddirty;
  logic [127:0] f_olddata[0:LINES-1];
  logic [TAG_BITS-1:0] f_oldtags[0:LINES-1];
  logic [INDEX_BITS-1:0] f_failed_index;
  logic [2:0] f_request_wait,f_response_wait;
  logic [9:0] f_rank,f_previous_rank;
  logic f_previous_active,f_active;
  logic [31:0] f_owner_addr,f_owner_data;
  logic [3:0] f_owner_mask;
  logic f_owner_write,f_owner_cacheable;
  logic f_install_eligible;
  logic [INDEX_BITS-1:0] f_install_index;
  always_comb begin
    f_expected_line=f_fill;
    f_expected_line[32*int'(beat_q)+:32]=bus_rsp_rdata_i;
    if(owner_write_q&&!READ_ONLY)
      for(integer b=0;b<4;b=b+1)
        if(owner_wstrb_q[b]) f_expected_line[8*(4*int'(owner_addr_q[3:2])+b)+:8]=owner_wdata_q[8*b+:8];
    f_active=state_q!=IDLE&&state_q!=RESPONSE&&state_q!=MAINT_RESPONSE;
    // Each request phase and response phase gets four sampled opportunities.
    // A strict integer descent proves termination, including all four beats
    // of each dirty writeback and refill and both maintenance lines.
    f_rank=0;
    case(state_q)
      LOOKUP:f_rank=66;
      WRITE_REQ:f_rank=(4-int'(beat_q))*8-int'(f_request_wait)+1+
        (maintenance_q ? (LINES-1-int'(scan_q))*34:32);
      WRITE_RSP:f_rank=(4-int'(beat_q))*8-4-int'(f_response_wait)+1+
        (maintenance_q ? (LINES-1-int'(scan_q))*34:32);
      REFILL_REQ:f_rank=(4-int'(beat_q))*8-int'(f_request_wait)+1;
      REFILL_RSP:f_rank=(4-int'(beat_q))*8-4-int'(f_response_wait)+1;
      UNCACHED_REQ:f_rank=9-int'(f_request_wait);
      UNCACHED_RSP:f_rank=5-int'(f_response_wait);
      SCAN:f_rank=(LINES-int'(scan_q))*34;
      default:f_rank=0;
    endcase
  end
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if(!rst_ni) begin
      f_past<=0;f_owned<=0;f_held<=0;f_payload<=0;f_rspheld<=0;f_response<=0;
      f_received<=0;f_fill<=0;f_valid<=0;f_failwb<=0;f_failfill<=0;f_failed_index<=0;
      f_oldvalid<=0;f_olddirty<=0;f_request_wait<=0;f_response_wait<=0;
      f_previous_rank<=0;f_previous_active<=0;
      f_owner_addr<=0;f_owner_data<=0;f_owner_mask<=0;f_owner_write<=0;f_owner_cacheable<=0;
      f_install_eligible<=0;f_install_index<=0;
      for(integer l=0;l<LINES;l=l+1)begin f_tags[l]<=0;f_bytes[l]<=0;f_olddata[l]<=0;f_oldtags[l]<=0;end
    end else begin
      f_past<=1;
      f_install_eligible<=state_q==REFILL_RSP&&bus_response&&!bus_rsp_error_i&&beat_q==3&&f_received==7;
      f_install_index<=owner_index;
      if(req_valid_i&&req_ready_o)begin
        f_owner_addr<=req_addr_i;f_owner_data<=req_wdata_i;f_owner_mask<=req_wstrb_i;
        f_owner_write<=req_write_i&&!READ_ONLY;f_owner_cacheable<=req_cacheable_i;
      end
      if(bus_response)f_owned<=0;
      if(bus_request)f_owned<=1;
      f_held<=bus_req_valid_o&&!bus_req_ready_i;
      f_payload<={bus_req_addr_o,bus_req_write_o,bus_req_wdata_o,bus_req_wstrb_o};
      f_rspheld<=rsp_valid_o&&!rsp_ready_i;f_response<={rsp_rdata_o,rsp_error_o};
      f_failwb<=state_q==WRITE_RSP&&bus_response&&bus_rsp_error_i;
      f_failfill<=state_q==REFILL_RSP&&bus_response&&bus_rsp_error_i;
      f_failed_index<=maintenance_q ? scan_q:owner_index;
      f_oldvalid<=valid_q;f_olddirty<=dirty_q;
      for(integer l=0;l<LINES;l=l+1)begin f_olddata[l]<=data_q[l];f_oldtags[l]<=tags_q[l];end
      if(state_q==LOOKUP&&!hit)begin f_received<=0;f_fill<=0;end
      if(state_q==REFILL_RSP&&bus_response&&!bus_rsp_error_i)begin
        f_received[beat_q]<=1;
        f_fill[32*int'(beat_q)+:32]<=bus_rsp_rdata_i;
      end
      for(integer l=0;l<LINES;l=l+1)begin
        if(state_q==LOOKUP&&owner_cacheable_q&&hit&&owner_write_q&&!READ_ONLY&&owner_index==l)
          for(integer b=0;b<4;b=b+1)
            if(owner_wstrb_q[b]) f_bytes[l][8*(4*int'(owner_addr_q[3:2])+b)+:8]<=owner_wdata_q[8*b+:8];
        if(state_q==REFILL_RSP&&bus_response&&!bus_rsp_error_i&&beat_q==3&&owner_index==l)begin
          f_valid[l]<=1;f_tags[l]<=owner_addr_q[31:INDEX_BITS+4];f_bytes[l]<=f_expected_line;
        end
        if(maintenance_q&&invalidate_q&&scan_q==l&&
           ((state_q==SCAN&&!(valid_q[l]&&dirty_q[l]&&!READ_ONLY))||
            (state_q==WRITE_RSP&&bus_response&&!bus_rsp_error_i&&beat_q==3))) f_valid[l]<=0;
      end
      f_request_wait<=bus_req_valid_o&&!bus_req_ready_i ? f_request_wait+1'b1:0;
      f_response_wait<=bus_rsp_ready_o&&!bus_rsp_valid_i ? f_response_wait+1'b1:0;
      f_previous_rank<=f_rank;f_previous_active<=f_active;
    end
  end
  always_comb begin
    proof_bad=0;
    proof_bad[0]=rst_ni&&(valid_q!=f_valid|||(dirty_q&~valid_q)||state_q>MAINT_RESPONSE);
    proof_bad[0]|=rst_ni&&!maintenance_q&&state_q!=IDLE&&
      ({owner_addr_q,owner_wdata_q,owner_wstrb_q,owner_write_q,owner_cacheable_q}!=
       {f_owner_addr,f_owner_data,f_owner_mask,f_owner_write,f_owner_cacheable});
    for(integer l=0;l<LINES;l=l+1)begin
      if(valid_q[l])begin
        proof_bad[0]|=rst_ni&&tags_q[l]!=f_tags[l];
        proof_bad[1]|=rst_ni&&data_q[l]!=f_bytes[l];
      end
      if(f_failfill)proof_bad[2]|=rst_ni&&(valid_q[l]!=f_oldvalid[l]||dirty_q[l]!=f_olddirty[l]||data_q[l]!=f_olddata[l]||tags_q[l]!=f_oldtags[l]);
      proof_bad[2]|=rst_ni&&valid_q[l]&&(!f_oldvalid[l]||tags_q[l]!=f_oldtags[l])&&
        (!f_install_eligible||f_install_index!=l);
    end
    proof_bad[2]|=rst_ni&&debug_o.install&&(f_received!=4'b0111||f_expected_line!=completed_line);
    proof_bad[2]|=rst_ni&&state_q==REFILL_RSP&&bus_response&&f_received[beat_q];
    proof_bad[2]|=rst_ni&&(state_q==REFILL_REQ||state_q==REFILL_RSP)&&
      (f_received!=((4'b0001<<beat_q)-1'b1)||refill_q!=f_fill);
    proof_bad[2]|=rst_ni&&!maintenance_q&&(state_q==WRITE_REQ||state_q==WRITE_RSP)&&
      (f_received!=0||refill_q!=f_fill||f_fill!=0);
    proof_bad[3]=rst_ni&&((f_failwb&&(!valid_q[f_failed_index]||!dirty_q[f_failed_index]||data_q[f_failed_index]!=f_olddata[f_failed_index]||tags_q[f_failed_index]!=f_oldtags[f_failed_index]))||
      ((state_q==WRITE_REQ||state_q==WRITE_RSP)&&
       (victim_q!=data_q[maintenance_q ? scan_q:owner_index]||!valid_q[maintenance_q ? scan_q:owner_index]||!dirty_q[maintenance_q ? scan_q:owner_index])));
    proof_bad[4]=rst_ni&&((bus_request&&f_owned)||(bus_response&&!f_owned)||
      f_owned!=(state_q==WRITE_RSP||state_q==REFILL_RSP||state_q==UNCACHED_RSP)||
      (f_held&&(!bus_req_valid_o||{bus_req_addr_o,bus_req_write_o,bus_req_wdata_o,bus_req_wstrb_o}!=f_payload))||
      (f_rspheld&&(!rsp_valid_o||{rsp_rdata_o,rsp_error_o}!=f_response)));
    proof_bad[5]=rst_ni&&(f_request_wait>3||f_response_wait>3||
      (f_active&&(f_rank==0||f_rank>LINES*34))||
      (f_previous_active&&!(f_rank<f_previous_rank)));
    proof_witness=0;
    proof_witness[0]=rst_ni&&state_q==IDLE;
    proof_witness[1]=rst_ni&&debug_o.hit;
    proof_witness[2]=rst_ni&&debug_o.miss;
    proof_witness[3]=rst_ni&&debug_o.install;
    proof_witness[4]=rst_ni&&f_failfill;
    proof_witness[5]=rst_ni&&f_failwb;
    proof_witness[6]=rst_ni&&state_q==WRITE_REQ;
    proof_witness[7]=rst_ni&&debug_o.hit&&owner_write_q&&owner_wstrb_q!=0&&owner_wstrb_q!=15;
    proof_witness[8]=rst_ni&&state_q==SCAN;
    proof_witness[9]=rst_ni&&state_q==MAINT_RESPONSE;
    proof_witness[10]=rst_ni&&state_q==UNCACHED_RSP;
    proof_witness[11]=rst_ni&&f_request_wait==3;
    proof_witness[12]=rst_ni&&f_response_wait==3;
    proof_witness[13]=rst_ni&&f_rspheld;
    proof_witness[14]=rst_ni&&state_q==WRITE_RSP&&maintenance_q&&scan_q==1;
  end
`ifdef BOUNDED_FAIRNESS
  always_comb if(rst_ni)begin
    assume(f_request_wait<3||bus_req_ready_i);
    assume(f_response_wait<3||bus_rsp_valid_i);
  end
`endif
