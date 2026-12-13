`timescale 1ns/1ps
module cpu26_ecc_sram_wrap import cpu26_pkg::*; (
  input logic clk,rst_n,run_i,hold_i,access_i,maintenance_i,
  input request_t req_i,output status_t status_o,output logic [63:0] data_o,
  input logic [7:0] period_i,
  input logic inject_i,stuck_i,input logic [3:0] index_i,input logic [71:0] mask_i,
  input logic mbist_i,output logic busy_o,done_o,fail_o,
  output logic event_o,output report_t report_o,
  output logic pending_o,output logic [31:0] scans_o,repairs_o,drops_o
);
  import cpu26_ecc_pkg::*;
  code_t ram[16],raw,wdata;
  result_t checked;
  typedef enum logic [2:0] {IDLE,ZERO,UP,DOWN,VERIFY} bist_t;
  bist_t phase;
  logic [3:0] ptr,addr,cursor;
  logic scan,repair,poisoned,write_en,replace_word,mark,change,read_en;
  logic [63:0] saved,merged;
  assign busy_o=phase!=IDLE;
  // A fault pulse occupies the write port and is arbitrated above traffic.
  assign addr=busy_o ? ptr : access_i ? {req_i.id.domain,req_i.addr} : cursor;
  assign raw=ram[addr];
  assign checked=decode(raw);
  assign read_en=access_i || scan;
  assign replace_word=access_i && req_i.op==REPAIR && maintenance_i && &req_i.mask;
  assign mark=read_en && checked.ue && !replace_word;
  cpu26_poison_tracker ledger(.clk,.rst_n,.set_i(mark),
    .clear_i(replace_word || (busy_o && phase==ZERO)),.index_i(addr),.poisoned_o(poisoned));
  always_comb begin
    merged=checked.data;
    for(int i=0;i<8;i++) if(req_i.mask[i]) merged[i*8+:8]=req_i.data[i*8+:8];
    status_o=OK;data_o=0;write_en=0;wdata='0;
    if(busy_o) begin
      write_en=phase!=VERIFY;
      wdata=encode(phase==UP ? '1 : '0);
    end else if(access_i) begin
      if(replace_word) begin
        write_en=1;wdata=encode(req_i.data);
      end else if(req_i.op inside {RESERVED,REPAIR}) status_o=REJECT;
      else if(poisoned || checked.ue) status_o=POISON;
      else begin
        data_o=checked.data;
        status_o=checked.ce ? CORRECTED : OK;
        if(req_i.op inside {STORE,DMA_WRITE}) begin
          write_en=1;wdata=encode(merged);
        end else if(checked.ce || req_i.op==EVICT) begin
          write_en=1;wdata=encode(checked.data);
        end
      end
    end else if(repair) begin
      write_en=1;wdata=encode(saved);
    end
    event_o=(access_i && status_o!=OK) || (scan && !poisoned && (checked.ce || checked.ue));
    report_o='0;
    report_o.domain=addr[3:2];report_o.address=20'(addr[1:0]);
    report_o.status=access_i ? status_o : checked.ue ? POISON : CORRECTED;
    if(access_i) begin report_o.device=req_i.id.device;report_o.ticket=req_i.id.ticket;end
  end
  assign change=inject_i || (access_i && (write_en || mark));
  cpu26_scrubber scrub(.clk,.rst_n,.enable_i(run_i && !busy_o),.period_i,
    .occupied_i(access_i || inject_i || hold_i),.change_i(change),.changed_i(inject_i ? index_i : addr),
    .repair_i(checked.ce && !poisoned),.corrected_i(checked.data),
    .scan_o(scan),.pending_o,.commit_o(repair),.index_o(cursor),.data_o(saved),
    .scans_o,.repairs_o,.drops_o);
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      phase<=IDLE;ptr<=0;done_o<=0;fail_o<=0;
      for(int i=0;i<16;i++) ram[i]<=0;
    end else begin
      done_o<=0;
      if(inject_i && !busy_o) ram[index_i]<=ram[index_i]^mask_i;
      else if(write_en) ram[addr]<=wdata ^ ((stuck_i && index_i==addr) ? mask_i : 0);
      if(phase==IDLE) begin
        if(mbist_i) begin phase<=ZERO;ptr<=0;fail_o<=0;end
      end else begin
        if(phase!=ZERO && raw!=encode(phase==DOWN ? '1 : '0)) fail_o<=1;
        case(phase)
          ZERO: begin ptr<=ptr+1'b1;if(&ptr) phase<=UP;end
          UP: if(&ptr) phase<=DOWN;else ptr<=ptr+1'b1;
          DOWN: if(ptr==0) phase<=VERIFY;else ptr<=ptr-1'b1;
          VERIFY: if(&ptr) begin phase<=IDLE;done_o<=1;end else ptr<=ptr+1'b1;
          default: phase<=IDLE;
        endcase
      end
    end
  end
`ifndef SYNTHESIS
  always_ff @(posedge clk) if(rst_n) begin
    assert(!(access_i && (busy_o || inject_i || repair)));
    if(access_i && status_o==POISON) assert(!write_en && data_o==0);
  end
`endif
endmodule
