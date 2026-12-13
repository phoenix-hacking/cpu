`timescale 1ns/1ps
// Shared dispatch reservations. Physical storage remains banked per hart.
// Release/kill is evaluated against OLD identities before assigning slots.
// Grant is a maximum prefix. Only actual backend allocations acquire credits.
module cpu17_pool #(parameter int WIDTH=4)(
  input logic clk_i,rst_ni,static_i,input logic [31:0] epoch_i,input logic [1:0] enabled_i,
  input logic [WIDTH-1:0] offer_i[2],input cpu17_pkg::demand_t need_i[2][WIDTH],
  output logic [WIDTH-1:0] admit_o[2],
  input cpu17_pkg::event_t alloc_i[2][WIDTH],retire_i[2][WIDTH],
  input cpu17_pkg::cut_t cut_i[2],
  output cpu17_pkg::credit_t slot_o[cpu17_pkg::SLOTS],
  output cpu17_pkg::counts_t counts_o[2],
  output logic [cpu17_pkg::SLOTS-1:0] free_o,kill_o
);
  import cpu17_pkg::*;
  // Packed literals put ROB at the low end.
  localparam counts_t CAP='{4'd4,4'd4,4'd6,4'd6,4'd6,4'd8};
  localparam counts_t MINIMUM='{4'd1,4'd1,4'd2,4'd2,4'd2,4'd2};
  credit_t kept[SLOTS],next_slot[SLOTS];
  counts_t remaining[2];
  logic priority_q;
  logic [2:0] assigned[2][WIDTH];

  always_comb begin: release_owners
    counts_o[0]='0;
    counts_o[1]='0;
    remaining[0]='0;
    remaining[1]='0;
    free_o='0;
    kill_o='0;
    for(int j=0;j<SLOTS;j++) begin
      credit_t old;
      cut_t cut;
      old=slot_o[j];
      cut=cut_i[old.hart];
      kept[j]=old;
      if(old.valid) begin
        for(int l=0;l<WIDTH;l++) if(retire_i[old.hart][l].valid &&
          retire_i[old.hart][l].token==old.token) free_o[j]=1;
        kill_o[j]=!free_o[j] && cut.valid && (cut.kind==FLUSH || old.token>cut.token ||
                  (cut.kind!=BRANCH && old.token==cut.token));
        kept[j].valid=!(kill_o[j] || free_o[j]);
        for(int r=0;r<RESOURCES;r++) if(old.need[r]) begin
          counts_o[old.hart][r]++;
          if(kept[j].valid) remaining[old.hart][r]++;
        end
      end
    end
  end

  always_comb begin: propose
    counts_t used[2];
    logic [SLOTS-1:0] taken;
    used=remaining;
    assigned='{default:'{default:0}};
    for(int j=0;j<SLOTS;j++) taken[j]=kept[j].valid;
    for(int n=0;n<2;n++) begin
      int h,other;
      logic prefix;
      h=n^int'(priority_q);
      other=1-h;
      prefix=enabled_i[h] && !cut_i[h].valid;
      admit_o[h]='0;
      for(int l=0;l<WIDTH;l++) begin
        int index;
        index=-1;
        for(int j=0;j<SLOTS;j++) if(!taken[j] && index<0) index=j;
        prefix=prefix && offer_i[h][l] && index>=0;
        for(int r=0;r<RESOURCES;r++) begin
          logic [3:0] protected_count;
          protected_count=(enabled_i[other] && used[other][r]<MINIMUM[r]) ?
            MINIMUM[r] : used[other][r];
          if(need_i[h][l][r] && (used[h][r]+protected_count>=CAP[r] ||
             (static_i && enabled_i[other] && used[h][r]>=(CAP[r]>>1)))) prefix=0;
        end
        assigned[h][l]=3'(index);
        if(prefix) begin
          admit_o[h][l]=1;
          taken[index]=1;
          for(int r=0;r<RESOURCES;r++) if(need_i[h][l][r]) used[h][r]++;
        end
      end
    end
  end

  always_comb begin
    next_slot=kept;
    for(int h=0;h<2;h++) for(int l=0;l<WIDTH;l++) if(alloc_i[h][l].valid)
      next_slot[assigned[h][l]]='{1'b1,bit'(h),epoch_i,alloc_i[h][l].token,need_i[h][l]};
  end
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      priority_q<=0;
      for(int j=0;j<SLOTS;j++) slot_o[j]<='0;
    end else begin
      if(|admit_o[0] && |admit_o[1]) priority_q<=!priority_q;
      else if(|admit_o[0] || |admit_o[1]) priority_q<=|admit_o[0];
      slot_o<=next_slot;
    end
  end
`ifndef SYNTHESIS
  always @(posedge clk_i) if(rst_ni) begin: validate
    int before_count,after_count;
    before_count=0;
    after_count=0;
    for(int j=0;j<SLOTS;j++) begin
      before_count+=int'(kept[j].valid);
      after_count+=int'(next_slot[j].valid);
      if(slot_o[j].valid) begin
        assert(slot_o[j].epoch==epoch_i) else $fatal(1,"CPU17_POOL_EPOCH");
        for(int k=0;k<j;k++)
          assert(!slot_o[k].valid || slot_o[k].hart!=slot_o[j].hart || slot_o[k].token!=slot_o[j].token)
            else $fatal(1,"CPU17_POOL_DUPLICATE");
      end
    end
    for(int h=0;h<2;h++) for(int l=0;l<WIDTH;l++) begin
      if(alloc_i[h][l].valid) begin
        before_count++;
        assert(admit_o[h][l] && need_i[h][l][ROB]) else $fatal(1,"CPU17_POOL_DENIED");
      end
      if(retire_i[h][l].valid) begin
        int hits;
        hits=0;
        for(int j=0;j<SLOTS;j++) if(free_o[j] && slot_o[j].hart==bit'(h) &&
          slot_o[j].token==retire_i[h][l].token) hits++;
        assert(hits==1) else $fatal(1,"CPU17_POOL_RETIRE");
      end
    end
    assert(before_count==after_count) else $fatal(1,"CPU17_POOL_CONSERVATION");
    for(int r=0;r<RESOURCES;r++) begin
      assert(counts_o[0][r]+counts_o[1][r]<=CAP[r]) else $fatal(1,"CPU17_POOL_CAP");
      for(int h=0;h<2;h++) if(enabled_i[1-h])
        assert(counts_o[h][r]<=CAP[r]-MINIMUM[r]) else $fatal(1,"CPU17_POOL_RESERVE");
    end
  end
`endif
endmodule
