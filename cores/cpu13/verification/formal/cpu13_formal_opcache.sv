`timescale 1ns/1ps
// Actual one-set/one-way decoded cache, with two arbitrary original encodings.
// The oracle decodes the offered bytes independently; it never reads DUT tags,
// templates, masks or fill state. This bounded harness is not a whole-core proof.
module cpu13_formal_opcache #(parameter int KILL_KIND=0)(
  input logic clk,input logic[31:0] original0,original1,input logic[2:0] frm,
  output logic[5:0] formal_seen
);
  import cpu05_pkg::*;import cpu08_pkg::*;import cpu13_decode_pkg::*;
  typedef struct packed {
    logic[3:0] mask,branches;
    logic[3:0][63:0] pc;
    logic[3:0][31:0] raw;
    logic[3:0][2:0] length;
    decode_context_t context_key;
    logic[63:0] code_epoch;
  } group_t;
  logic[4:0] cycle;
  wire rst_n=cycle!=0&&!(KILL_KIND==5&&cycle==2);
  always @(posedge clk)if(cycle<31)cycle<=cycle+1;
  csr_state_t csr;
  logic enable,lookup_valid,flush,cancel,hit;
  logic[63:0] frontend_epoch,owner;
  logic[3:0] valid_mask,consume,decoder_active;
  logic[31:0] raw[4];logic[63:0] pc[4];logic[2:0] length[4];
  uop_t decoded[4],oracle[4];
  opcache_debug_t debug_state;
  opcache_event_t events[OPCACHE_EVENTS];
  group_t offered,pending_group,resident_group;
  decode_context_t previous_context;
  logic context_valid,context_changed;
  logic pending_valid,resident_valid;
  logic[63:0] code_epoch,next_id,pending_id,pending_owner,pending_epoch;
  logic[63:0] captures,installs,rejects,operations,hit_operations,source_switches;
  logic prior_source_valid,prior_hit;
  logic expected_hit,expected_capture,expected_install,any_fault;
  logic[5:0] formal_cover;
  int event_count[6];

  initial begin cycle=0;formal_seen=0;end
  always_comb begin : input_schedule
    csr='0;csr.privilege=3;csr.mstatus[14:13]=3;csr.fcsr[7:5]=frm;
    // Context protection, recovery, and code visibility are distinct kill paths.
    if(KILL_KIND==2&&cycle>=2)begin
      csr.satp=64'h8000_0000_0000_0001;csr.privilege=1;
      csr.mstatus[14:13]=1;csr.pmpcfg[0]=8'h9f;csr.pmpaddr[0]=54'h1fff;
    end
    frontend_epoch=(KILL_KIND==4&&cycle>=2)?64'd2:64'd1;
    owner=64'(cycle)+1;
    enable=!(KILL_KIND==6&&cycle==2);
    flush=KILL_KIND==1&&cycle==2;
    cancel=KILL_KIND==3&&cycle==2;
    lookup_valid=rst_n&&cycle>=1&&cycle<=11;
    valid_mask=4'b0011;consume=0;
    if(cycle==1||cycle==4||cycle==5||cycle==9)consume=4'b0001;
    if(cycle==8||cycle==11)consume=4'b0011;
    if(!lookup_valid||flush)consume=0;
    // The code-invalidation case changes bytes after killing the old fill;
    // bit 1 can also change a 32-bit instruction into a compressed encoding.
    raw[0]=original0^((KILL_KIND==1&&cycle>=3)?32'h0000_0002:32'b0);
    raw[1]=original1^((KILL_KIND==1&&cycle>=3)?32'h0010_0000:32'b0);
    raw[2]=0;raw[3]=0;
    length[0]=raw[0][1:0]==2'b11 ? 3'd4:3'd2;
    length[1]=raw[1][1:0]==2'b11 ? 3'd4:3'd2;
    length[2]=0;length[3]=0;
    pc[0]=(cycle>=5&&cycle<=8)?64'h8000_0020:64'h8000_0000;
    pc[1]=pc[0]+64'(length[0]);pc[2]=0;pc[3]=0;
  end
  always_comb begin : reference_key
    // Construct the independent key directly from architectural input fields.
    offered='0;offered.mask=valid_mask;offered.code_epoch=code_epoch;
    offered.context_key.satp=csr.satp;offered.context_key.privilege=csr.privilege;
    offered.context_key.fs=csr.mstatus[14:13];offered.context_key.pmpcfg=csr.pmpcfg;
    offered.context_key.pmpaddr=csr.pmpaddr;
    any_fault=0;
    for(int lane=0;lane<4;lane++)begin
      offered.raw[lane]=raw[lane];offered.pc[lane]=pc[lane];offered.length[lane]=length[lane];
      offered.branches[lane]=valid_mask[lane]&&oracle[lane].kind==OP_CONTROL;
      if(valid_mask[lane]&&oracle[lane].fault)any_fault=1;
    end
    context_changed=context_valid&&previous_context!=offered.context_key;
    if(flush||context_changed)offered.code_epoch=code_epoch+1;
    expected_hit=rst_n&&enable&&lookup_valid&&!flush&&!context_changed&&resident_valid&&
      offered==resident_group;
    expected_install=pending_valid&&enable&&!flush&&!context_changed&&!cancel&&
      pending_epoch==frontend_epoch&&pending_group.context_key==offered.context_key&&
      pending_group.code_epoch==code_epoch;
    expected_capture=rst_n&&enable&&lookup_valid&&!flush&&consume!=0&&!expected_hit&&!cancel&&!any_fault;
  end
  always_comb begin : observations
    for(int k=0;k<6;k++)event_count[k]=0;
    for(int e=0;e<OPCACHE_EVENTS;e++)if(events[e].valid)
      for(int k=0;k<6;k++)if(events[e].kind==opcache_kind_t'(k))event_count[k]++;
    formal_cover[0]=rst_n&&consume!=0&&!hit&&!any_fault;
    formal_cover[1]=rst_n&&event_count[int'(OC_INSTALL)]==1;
    formal_cover[2]=rst_n&&consume!=0&&hit&&(KILL_KIND!=1||cycle>=3&&raw[0]!=original0);
    formal_cover[3]=rst_n&&lookup_valid&&consume==0&&hit;
    formal_cover[4]=rst_n&&debug_state.source_switches!=0;
    if(KILL_KIND==0)formal_cover[5]=rst_n&&lookup_valid&&event_count[int'(OC_INSTALL)]==1;
    else if(KILL_KIND==5)formal_cover[5]=!rst_n&&cycle==2&&pending_valid;
    else formal_cover[5]=rst_n&&event_count[int'(OC_REJECT)]==1;
  end

  for(genvar lane=0;lane<4;lane++)begin: independent_decode
    cpu08_decode reference_decoder(.raw_i(raw[lane]),.pc_i(pc[lane]),.csr_i(csr),.uop_o(oracle[lane]));
  end
  cpu13_opcache #(.SETS(1),.WAYS(1)) dut(
    .clk_i(clk),.rst_ni(rst_n),.enable_i(enable),.lookup_valid_i(lookup_valid),.flush_i(flush),.cancel_i(cancel),
    .frontend_epoch_i(frontend_epoch),.owner_i(owner),.slot_valid_i(valid_mask),.slot_fault_i(4'b0),.consume_i(consume),
    .raw_i(raw),.pc_i(pc),.length_i(length),.csr_i(csr),.decoded_o(decoded),.hit_o(hit),.decoder_active_o(decoder_active),
    .debug_o(debug_state),.events_o(events));

  always @(posedge clk)begin
    // Original instructions are arbitrary but stable; FRM remains arbitrary on
    // every cycle, so a hit must restore current dynamic rounding state.
    if(cycle!=0)assume($stable({original0,original1}));
    formal_seen<=formal_seen|formal_cover;
    cover(formal_cover[0]);cover(formal_cover[1]);cover(formal_cover[2]);
    cover(formal_cover[3]);cover(formal_cover[4]);cover(formal_cover[5]);
    if(!rst_n)begin
      pending_valid<=0;resident_valid<=0;context_valid<=0;previous_context<='0;
      pending_group<='0;resident_group<='0;pending_id<=0;pending_owner<=0;pending_epoch<=0;
      code_epoch<=0;next_id<=1;captures<=0;installs<=0;rejects<=0;
      operations<=0;hit_operations<=0;source_switches<=0;prior_source_valid<=0;prior_hit<=0;
      assert(!hit&&decoder_active==0);
      for(int e=0;e<OPCACHE_EVENTS;e++)assert(!events[e].valid);
    end else begin
      assert(hit==expected_hit);
      if(lookup_valid&&!flush)begin
        assert(decoder_active==(hit?4'b0:valid_mask));
        // Full architectural uop equality includes original raw/expanded bits,
        // mixed lengths, PCs, fault metadata, current privilege and current FRM.
        for(int lane=0;lane<4;lane++)if(valid_mask[lane])assert(decoded[lane]==oracle[lane]);
      end
      assert(event_count[int'(OC_LOOKUP)]==int'(lookup_valid&&!flush));
      assert(event_count[int'(OC_CONSUME)]==int'(consume!=0));
      assert(event_count[int'(OC_CAPTURE)]==int'(expected_capture));
      assert(event_count[int'(OC_INSTALL)]==int'(pending_valid&&expected_install));
      assert(event_count[int'(OC_REJECT)]==int'(pending_valid&&!expected_install));
      assert(event_count[int'(OC_INVALIDATE)]==int'(flush||context_changed));
      for(int e=0;e<OPCACHE_EVENTS;e++)if(events[e].valid)begin
        assert(events[e].set_index==0&&events[e].way==0);
        if(events[e].kind==OC_LOOKUP||events[e].kind==OC_CONSUME||events[e].kind==OC_CAPTURE)begin
          assert(events[e].id==next_id&&events[e].owner==owner&&events[e].frontend_epoch==frontend_epoch);
          assert(events[e].code_epoch==offered.code_epoch&&events[e].context_key==offered.context_key);
          assert(events[e].mask==offered.mask&&events[e].branches==offered.branches);
          assert(events[e].pc==offered.pc&&events[e].raw==offered.raw&&events[e].length==offered.length);
          if(events[e].kind==OC_LOOKUP)assert(events[e].accepted==0&&events[e].hit==hit);
          else assert(events[e].accepted==consume);
          if(events[e].kind==OC_CONSUME)assert(events[e].hit==hit);
        end
        if(events[e].kind==OC_INSTALL||events[e].kind==OC_REJECT)begin
          assert(pending_valid&&events[e].id==pending_id&&events[e].owner==pending_owner);
          assert(events[e].frontend_epoch==pending_epoch&&events[e].code_epoch==pending_group.code_epoch);
          assert(events[e].context_key==pending_group.context_key&&events[e].mask==pending_group.mask);
          assert(events[e].branches==pending_group.branches&&events[e].pc==pending_group.pc);
          assert(events[e].raw==pending_group.raw&&events[e].length==pending_group.length);
          if(events[e].kind==OC_INSTALL)assert(expected_install);
          else begin
            assert(!expected_install);
            if(flush)assert(events[e].reason==OC_REASON_CODE);
            else if(context_changed||pending_group.context_key!=offered.context_key)assert(events[e].reason==OC_REASON_CONTEXT);
            else if(cancel)assert(events[e].reason==OC_REASON_RECOVERY);
            else if(!enable)assert(events[e].reason==OC_REASON_DISABLED);
            else assert(events[e].reason==OC_REASON_EPOCH);
          end
        end
      end
      // Accepted source changes are counted once, and a held hit has no effect
      // on delivery/fill accounting. No cache tags or masks seed these totals.
      assert(debug_state.fill_captures==captures&&debug_state.fill_installs==installs&&debug_state.fill_rejects==rejects);
      assert(debug_state.decoded_operations==operations&&debug_state.hit_operations==hit_operations);
      assert(debug_state.source_switches==source_switches&&debug_state.source_switch_bubbles==0);
      assert(debug_state.code_epoch==code_epoch&&debug_state.occupancy==16'(resident_valid));
      context_valid<=1;previous_context<=offered.context_key;
      if(flush||context_changed)begin code_epoch<=code_epoch+1;resident_valid<=0;end
      pending_valid<=0;
      if(pending_valid)begin
        if(expected_install)begin resident_valid<=1;resident_group<=pending_group;installs<=installs+1;end
        else rejects<=rejects+1;
      end
      if(consume!=0)begin
        next_id<=next_id+1;operations<=operations+64'($countones(consume));
        if(hit)hit_operations<=hit_operations+64'($countones(consume));
        if(prior_source_valid&&prior_hit!=hit)source_switches<=source_switches+1;
        prior_source_valid<=1;prior_hit<=hit;
      end
      if(expected_capture)begin
        pending_valid<=1;pending_group<=offered;pending_id<=next_id;pending_owner<=owner;pending_epoch<=frontend_epoch;
        captures<=captures+1;
      end
    end
  end
  initial assert(KILL_KIND>=0&&KILL_KIND<=6);
  logic unused_debug;
  assign unused_debug=^debug_state;
endmodule
