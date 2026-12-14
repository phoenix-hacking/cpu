`timescale 1ns/1ps
// Shared-ready physical memory engine. A single serialized client may be a
// CPU5 core or CPU6's snooping fabric. No translation occurs on this port.
module cpu05_l2 #(
  parameter int LINES=64,
  parameter logic [63:0] CACHE_BASE=64'h0000_0000_8000_0000,
  parameter logic [63:0] CACHE_MASK=64'hffff_ffff_8000_0000
) (
  input logic clk_i,rst_ni,
  input logic req_valid_i,
  output logic req_ready_o,
  input cpu05_pkg::mem_req_t req_i,
  output logic rsp_valid_o,
  input logic rsp_ready_i,
  output cpu05_pkg::mem_rsp_t rsp_o,
  input logic reservation_clear_i,
  input logic flush_i,
  output logic flush_done_o,flush_error_o,
  output logic mem_req_valid_o,
  input logic mem_req_ready_i,
  output cpu05_pkg::mem_req_t mem_req_o,
  input logic mem_rsp_valid_i,
  output logic mem_rsp_ready_o,
  input cpu05_pkg::mem_rsp_t mem_rsp_i,
  output logic [63:0] hit_count_o,miss_count_o,writeback_count_o,
  output logic[31:0] proof_bad,proof_witness,
  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5
);
  import cpu05_pkg::*;
  localparam int IW=$clog2(LINES);
  typedef enum logic [3:0] {IDLE,CHECK,WB_REQ,WB_WAIT,FILL_REQ,FILL_WAIT,
                            EXECUTE,UNC_REQ,UNC_WAIT,RESPONSE,FLUSH_SCAN} state_t;
  typedef struct packed {logic valid,dirty; logic [63:0] base;
                         logic [127:0] data;} line_t;
  state_t state_q;
  line_t lines_q[LINES],victim_q;
  mem_req_t req_q,mem_req_q;
  mem_rsp_t rsp_q;
  logic [IW-1:0] index_q,flush_index_q;
  logic beat_q,flushing_q,reservation_valid_q;
  logic [63:0] reservation_addr_q;
  logic [2:0] reservation_size_q;
  logic [63:0] refill_q;
  logic [15:0] next_id_q;
  logic [63:0] old_word,new_word,atomic_a,atomic_b,atomic_v;
  logic write_access,atomic_access,sc_ok;

  function automatic logic cacheable(input logic [63:0] address);
    return (address&CACHE_MASK)==CACHE_BASE;
  endfunction
  function automatic logic legal_amo(input logic [4:0] op);
    return op inside {5'b00000,5'b00001,5'b00100,5'b01000,5'b01100,
                      5'b10000,5'b10100,5'b11000,5'b11100};
  endfunction
  always_comb begin
    old_word=req_q.addr[3]?lines_q[index_q].data[127:64]:lines_q[index_q].data[63:0];
    atomic_a=old_word; atomic_b=req_q.wdata;
    if(req_q.size==2) begin
      atomic_a=sext32(req_q.addr[2]?old_word[63:32]:old_word[31:0]);
      atomic_b=sext32(req_q.addr[2]?req_q.wdata[63:32]:req_q.wdata[31:0]);
    end
    case(req_q.amo)
      5'b00001: atomic_v=atomic_b;
      5'b00000: atomic_v=atomic_a+atomic_b;
      5'b00100: atomic_v=atomic_a^atomic_b;
      5'b01100: atomic_v=atomic_a&atomic_b;
      5'b01000: atomic_v=atomic_a|atomic_b;
      5'b10000: atomic_v=$signed(atomic_a)<$signed(atomic_b)?atomic_a:atomic_b;
      5'b10100: atomic_v=$signed(atomic_a)>$signed(atomic_b)?atomic_a:atomic_b;
      5'b11000: atomic_v=atomic_a<atomic_b?atomic_a:atomic_b;
      5'b11100: atomic_v=atomic_a>atomic_b?atomic_a:atomic_b;
      default: atomic_v=atomic_a;
    endcase
    new_word=byte_merge(old_word,req_q.wdata,req_q.wstrb);
    if(req_q.kind==MEM_AMO) begin
      new_word=atomic_v;
      if(req_q.size==2) begin
        new_word=old_word;
        if(req_q.addr[2]) new_word[63:32]=atomic_v[31:0];
        else new_word[31:0]=atomic_v[31:0];
      end
    end
    atomic_access=req_q.kind inside {MEM_LR,MEM_SC,MEM_AMO};
    sc_ok=reservation_valid_q&&!reservation_clear_i&&
          reservation_addr_q==req_q.addr&&reservation_size_q==req_q.size;
    write_access=req_q.kind inside {MEM_WRITE,MEM_AMO} || (req_q.kind==MEM_SC&&sc_ok);
  end
  assign req_ready_o=state_q==IDLE&&!flush_i;
  assign rsp_valid_o=state_q==RESPONSE;
  assign rsp_o=rsp_q;
  assign mem_req_valid_o=state_q inside {WB_REQ,FILL_REQ,UNC_REQ};
  assign mem_req_o=mem_req_q;
  assign mem_rsp_ready_o=state_q inside {WB_WAIT,FILL_WAIT,UNC_WAIT};
`ifndef SYNTHESIS
  initial assert(LINES>=2&&(LINES&(LINES-1))==0)
    else $fatal(1,"CPU05 L2 requires power-of-two line count");
`endif

  task automatic issue_read(input logic [63:0] address);
    mem_req_q<='0;
    mem_req_q.addr<=address;
    mem_req_q.kind<=MEM_READ;
    mem_req_q.size<=3;
    mem_req_q.id<=next_id_q;
    next_id_q<=next_id_q+1'b1;
  endtask
  task automatic issue_write(input logic [63:0] address,input logic [63:0] data);
    mem_req_q<='0;
    mem_req_q.addr<=address;
    mem_req_q.kind<=MEM_WRITE;
    mem_req_q.wdata<=data;
    mem_req_q.wstrb<=8'hff;
    mem_req_q.size<=3;
    mem_req_q.id<=next_id_q;
    next_id_q<=next_id_q+1'b1;
  endtask
  task automatic fail_request();
    rsp_q.rdata<=0; rsp_q.error<=1; rsp_q.sc_success<=0;
    reservation_valid_q<=0;
    if(flushing_q) begin
      flush_error_o<=1; flush_done_o<=1;
      flushing_q<=0; state_q<=IDLE;
    end else state_q<=RESPONSE;
  endtask
  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      state_q<=IDLE; req_q<='0; rsp_q<='0; mem_req_q<='0;
      victim_q<='0; index_q<=0; flush_index_q<=0;
      beat_q<=0; flushing_q<=0; reservation_valid_q<=0;
      reservation_addr_q<=0; reservation_size_q<=0; refill_q<=0; next_id_q<=0;
      flush_done_o<=0; flush_error_o<=0;
      hit_count_o<=0; miss_count_o<=0; writeback_count_o<=0;
      for(int n=0;n<LINES;n++) lines_q[n]<='0;
    end else begin
      if(reservation_clear_i) reservation_valid_q<=0;
      if(!flush_i) begin flush_done_o<=0; flush_error_o<=0; end
      case(state_q)
        IDLE: begin
          if(flush_i&&!flush_done_o) begin
            reservation_valid_q<=0; flushing_q<=1; flush_index_q<=0;
            state_q<=FLUSH_SCAN;
          end else if(req_valid_i&&req_ready_o) begin
            req_q<=req_i; rsp_q<='0; rsp_q.id<=req_i.id;
            index_q<=req_i.addr[4+:IW]; state_q<=CHECK;
          end
        end
        CHECK: begin
          if(req_q.size>3 || (req_q.addr&((64'd1<<req_q.size)-1))!=0 ||
             (atomic_access&&(req_q.size<2||!cacheable(req_q.addr))) ||
             (req_q.kind==MEM_AMO&&!legal_amo(req_q.amo))) fail_request();
          else if(req_q.kind==MEM_SC&&!sc_ok) begin
            reservation_valid_q<=0; state_q<=RESPONSE;
          end else if(!cacheable(req_q.addr)) begin
            mem_req_q<=req_q; mem_req_q.id<=next_id_q;
            next_id_q<=next_id_q+1'b1; state_q<=UNC_REQ;
          end else if(lines_q[index_q].valid&&
                      lines_q[index_q].base=={req_q.addr[63:4],4'b0}) begin
            hit_count_o<=hit_count_o+1; state_q<=EXECUTE;
          end else begin
            miss_count_o<=miss_count_o+1; beat_q<=0;
            victim_q<=lines_q[index_q];
            if(lines_q[index_q].valid&&lines_q[index_q].dirty) begin
              issue_write(lines_q[index_q].base,lines_q[index_q].data[63:0]);
              state_q<=WB_REQ;
            end else begin
              issue_read({req_q.addr[63:4],4'b0}); state_q<=FILL_REQ;
            end
          end
        end
        WB_REQ: if(mem_req_valid_o&&mem_req_ready_i) state_q<=WB_WAIT;
        WB_WAIT: if(mem_rsp_valid_i&&mem_rsp_ready_o) begin
          if(mem_rsp_i.error) fail_request();
          else if(!beat_q) begin
            beat_q<=1; issue_write(victim_q.base+8,victim_q.data[127:64]);
            state_q<=WB_REQ;
          end else begin
            writeback_count_o<=writeback_count_o+1;
            lines_q[index_q].dirty<=0;
            if(flushing_q) begin
              lines_q[index_q].valid<=0;
              if(flush_index_q==IW'(LINES-1)) begin
                flushing_q<=0; flush_done_o<=1; state_q<=IDLE;
              end else begin flush_index_q<=flush_index_q+1'b1; state_q<=FLUSH_SCAN; end
            end else begin
              beat_q<=0; issue_read({req_q.addr[63:4],4'b0}); state_q<=FILL_REQ;
            end
          end
        end
        FILL_REQ: if(mem_req_valid_o&&mem_req_ready_i) state_q<=FILL_WAIT;
        FILL_WAIT: if(mem_rsp_valid_i&&mem_rsp_ready_o) begin
          if(mem_rsp_i.error) fail_request();
          else if(!beat_q) begin
            refill_q[63:0]<=mem_rsp_i.rdata; beat_q<=1;
            issue_read({req_q.addr[63:4],4'b0}+8); state_q<=FILL_REQ;
          end else begin
            lines_q[index_q].valid<=1; lines_q[index_q].dirty<=0;
            lines_q[index_q].base<={req_q.addr[63:4],4'b0};
            lines_q[index_q].data<={mem_rsp_i.rdata,refill_q[63:0]};
            state_q<=EXECUTE;
          end
        end
        EXECUTE: begin
          rsp_q.rdata<=old_word;
          rsp_q.sc_success<=req_q.kind==MEM_SC&&sc_ok;
          if(write_access) begin
            if(req_q.addr[3]) lines_q[index_q].data[127:64]<=new_word;
            else lines_q[index_q].data[63:0]<=new_word;
            lines_q[index_q].dirty<=1;
            if(reservation_addr_q[63:4]==req_q.addr[63:4]) reservation_valid_q<=0;
          end
          if(req_q.kind==MEM_LR&&!reservation_clear_i) begin
            reservation_valid_q<=1;
            reservation_addr_q<=req_q.addr; reservation_size_q<=req_q.size;
          end
          if(req_q.kind==MEM_SC) reservation_valid_q<=0;
          state_q<=RESPONSE;
        end
        UNC_REQ: if(mem_req_valid_o&&mem_req_ready_i) state_q<=UNC_WAIT;
        UNC_WAIT: if(mem_rsp_valid_i&&mem_rsp_ready_o) begin
          rsp_q.rdata<=mem_rsp_i.rdata; rsp_q.error<=mem_rsp_i.error;
          state_q<=RESPONSE;
        end
        RESPONSE: if(rsp_valid_o&&rsp_ready_i) state_q<=IDLE;
        FLUSH_SCAN: begin
          index_q<=flush_index_q; victim_q<=lines_q[flush_index_q]; beat_q<=0;
          if(lines_q[flush_index_q].valid&&lines_q[flush_index_q].dirty) begin
            issue_write(lines_q[flush_index_q].base,lines_q[flush_index_q].data[63:0]);
            state_q<=WB_REQ;
          end else begin
            lines_q[flush_index_q].valid<=0;
            if(flush_index_q==IW'(LINES-1)) begin
              flushing_q<=0; flush_done_o<=1; state_q<=IDLE;
            end else flush_index_q<=flush_index_q+1'b1;
          end
        end
        default: state_q<=IDLE;
      endcase
`ifndef SYNTHESIS
      if(mem_rsp_valid_i&&mem_rsp_ready_o)
        assert(mem_rsp_i.id==mem_req_q.id&&!mem_rsp_i.sc_success)
          else $fatal(1,"CPU05_L2_RESPONSE_ID_OR_TYPE");
      if(state_q inside {WB_REQ,WB_WAIT})
        assert(victim_q.valid&&victim_q.dirty) else $fatal(1,"CPU05_L2_WRITEBACK_OWNER");
`endif
    end
  end
`ifndef SYNTHESIS
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    mem_req_valid_o&&!mem_req_ready_i |=> mem_req_valid_o&&$stable(mem_req_o))
    else $fatal(1,"CPU05_L2_HELD_REQUEST");
  assert property(@(posedge clk_i) disable iff(!rst_ni)
    rsp_valid_o&&!rsp_ready_i |=> rsp_valid_o&&$stable(rsp_o))
    else $fatal(1,"CPU05_L2_HELD_RESPONSE");
`endif
  // Read-only reduced-model observer: the complete production cache, two lines.
  logic seen=0;
  logic client_owner;
  logic [15:0] client_id;
  logic [7:0] client_age;
  logic [2:0] request_wait,response_wait,consumer_wait;
  logic [63:0] formal_atomic,formal_expected;
  always_comb begin
    logic [63:0] operand,old;
    logic [31:0] ow,nw;
    old=old_word;operand=req_q.wdata;formal_atomic=0;
    ow=req_q.addr[2]?old_word[63:32]:old_word[31:0];
    nw=req_q.addr[2]?req_q.wdata[63:32]:req_q.wdata[31:0];
    if(req_q.size==2)begin
      case(req_q.amo)
        1:formal_atomic={32'b0,nw};0:formal_atomic={32'b0,ow+nw};4:formal_atomic={32'b0,ow^nw};
        8:formal_atomic={32'b0,ow|nw};12:formal_atomic={32'b0,ow&nw};
        16:formal_atomic={32'b0,$signed(ow)<$signed(nw)?ow:nw};
        20:formal_atomic={32'b0,$signed(ow)>$signed(nw)?ow:nw};
        24:formal_atomic={32'b0,ow<nw?ow:nw};28:formal_atomic={32'b0,ow>nw?ow:nw};
        default:formal_atomic={32'b0,ow};
      endcase
    end else begin
      case(req_q.amo)
        1:formal_atomic=operand;0:formal_atomic=old+operand;4:formal_atomic=old^operand;
        8:formal_atomic=old|operand;12:formal_atomic=old&operand;
        16:formal_atomic=$signed(old)<$signed(operand)?old:operand;
        20:formal_atomic=$signed(old)>$signed(operand)?old:operand;
        24:formal_atomic=old<operand?old:operand;28:formal_atomic=old>operand?old:operand;
        default:formal_atomic=old;
      endcase
    end
    formal_expected=old_word;
    if(req_q.kind==MEM_AMO)begin
      if(req_q.size==2)begin
        if(req_q.addr[2])formal_expected[63:32]=formal_atomic[31:0];
        else formal_expected[31:0]=formal_atomic[31:0];
      end else formal_expected=formal_atomic;
    end else for(int b=0;b<8;b++)if(req_q.wstrb[b])formal_expected[8*b+:8]=req_q.wdata[8*b+:8];
  end
  always_ff @(posedge clk_i)begin
    seen<=1;
    if(!rst_ni)begin
      proof_bad<=0;proof_witness<=0;client_owner<=0;client_id<=0;client_age<=0;
      request_wait<=0;response_wait<=0;consumer_wait<=0;
    end else begin
      proof_bad<=0;
      if(req_valid_i&&req_ready_o)begin client_owner<=1;client_id<=req_i.id;client_age<=0;end
      else if(rsp_valid_o&&rsp_ready_i)begin client_owner<=0;client_age<=0;end
      else if(client_owner&&client_age<255)client_age<=client_age+1;
      // State/owner correspondence strengthens induction, never restricts the DUT.
      if(state_q>FLUSH_SCAN)proof_bad[0]<=1;
      if(flushing_q&&!(state_q inside {WB_REQ,WB_WAIT,FLUSH_SCAN}))proof_bad[0]<=1;
      if(state_q==FLUSH_SCAN&&!flushing_q)proof_bad[0]<=1;
      if(client_owner&&(req_q.id!=client_id||rsp_q.id!=client_id))proof_bad[0]<=1;
      if(client_owner!=(state_q!=IDLE&&state_q!=FLUSH_SCAN&&!flushing_q))proof_bad[0]<=1;
      if(rsp_valid_o&&(!client_owner||rsp_o.id!=client_id))proof_bad[0]<=1;
      if(req_ready_o&&client_owner)proof_bad[0]<=1;
      if(state_q==WB_REQ||state_q==WB_WAIT)begin
        if(!victim_q.valid||!victim_q.dirty||!lines_q[index_q].valid||!lines_q[index_q].dirty)proof_bad[4]<=1;
      end
      if(seen&&$past(rst_ni))begin
        if($past(mem_req_valid_o&&!mem_req_ready_i)&&(!mem_req_valid_o||mem_req_o!=$past(mem_req_o)))proof_bad[1]<=1;
        if($past(rsp_valid_o&&!rsp_ready_i)&&(!rsp_valid_o||rsp_o!=$past(rsp_o)))proof_bad[1]<=1;
        if($past(state_q==EXECUTE))begin
          if(!rsp_valid_o||rsp_o.rdata!=$past(old_word))proof_bad[2]<=1;
          if(rsp_o.sc_success!=$past(req_q.kind==MEM_SC&&reservation_valid_q&&!reservation_clear_i&&reservation_addr_q==req_q.addr&&reservation_size_q==req_q.size))proof_bad[3]<=1;
          if($past(write_access))begin
            if((($past(req_q.addr[3]))?lines_q[$past(index_q)].data[127:64]:lines_q[$past(index_q)].data[63:0])!=$past(formal_expected))proof_bad[2]<=1;
            if(!lines_q[$past(index_q)].dirty)proof_bad[2]<=1;
          end else if(lines_q[$past(index_q)].data!=$past(lines_q[index_q].data))proof_bad[2]<=1;
          if($past(req_q.kind==MEM_SC)&&reservation_valid_q)proof_bad[3]<=1;
          if($past(req_q.kind==MEM_LR&&!reservation_clear_i)&&(!reservation_valid_q||reservation_addr_q!=$past(req_q.addr)||reservation_size_q!=$past(req_q.size)))proof_bad[3]<=1;
        end
        if($past(reservation_clear_i)&&reservation_valid_q)proof_bad[3]<=1;
        if($past(state_q==CHECK&&req_q.kind==MEM_SC&&!sc_ok)&&!rsp_o.error&&rsp_o.sc_success)proof_bad[3]<=1;
        if($past(state_q==WB_WAIT&&mem_rsp_valid_i&&mem_rsp_i.error))begin
          if(lines_q[$past(index_q)].data!=$past(lines_q[index_q].data)||!lines_q[$past(index_q)].dirty)proof_bad[4]<=1;
        end
      end
      request_wait<=mem_req_valid_o&&!mem_req_ready_i?request_wait+1:0;
      response_wait<=mem_rsp_ready_o&&!mem_rsp_valid_i?response_wait+1:0;
      consumer_wait<=rsp_valid_o&&!rsp_ready_i?consumer_wait+1:0;
`ifdef BOUNDED_FAIRNESS
      assume(!flush_i);
      if(request_wait>2||response_wait>2||consumer_wait>2)proof_bad[5]<=1;
      if(request_wait==2)assume(mem_req_ready_i);
      if(response_wait==2)assume(mem_rsp_valid_i);
      if(consumer_wait==2)assume(rsp_ready_i);
      if(client_owner&&client_age>31)proof_bad[5]<=1;
`endif
      // The single endpoint owns exactly the response being awaited. Data and
      // errors remain symbolic; no success/fault outcome is assumed away.
      if(mem_rsp_valid_i&&mem_rsp_ready_o)begin assume(mem_rsp_i.id==mem_req_o.id);assume(!mem_rsp_i.sc_success);end
      proof_witness[0]<=proof_witness[0]||req_valid_i&&req_ready_o;
      proof_witness[1]<=proof_witness[1]||state_q==EXECUTE&&req_q.kind==MEM_LR;
      proof_witness[2]<=proof_witness[2]||rsp_valid_o&&rsp_o.sc_success;
      proof_witness[3]<=proof_witness[3]||rsp_valid_o&&req_q.kind==MEM_SC&&!rsp_o.sc_success;
      proof_witness[4]<=proof_witness[4]||state_q==EXECUTE&&req_q.kind==MEM_AMO;
      proof_witness[5]<=proof_witness[5]||state_q==EXECUTE&&req_q.kind==MEM_AMO&&req_q.size==2;
      proof_witness[6]<=proof_witness[6]||state_q==WB_WAIT&&mem_rsp_valid_i&&mem_rsp_i.error;
      proof_witness[7]<=proof_witness[7]||mem_req_valid_o&&!mem_req_ready_i;
      proof_witness[8]<=proof_witness[8]||rsp_valid_o&&!rsp_ready_i;
      proof_witness[9]<=proof_witness[9]||reservation_valid_q&&reservation_clear_i;
      proof_witness[10]<=proof_witness[10]||client_owner&&client_age>=8;
    end
  end

assign proof_target0=proof_bad[0];
assign proof_target1=proof_bad[1];
assign proof_target2=proof_bad[2];
assign proof_target3=proof_bad[3];
assign proof_target4=proof_bad[4];
assign proof_target5=proof_bad[5];

logic formal_reset_seen=0;
  always_ff @(posedge clk_i) begin
    formal_reset_seen<=1;
    if(!formal_reset_seen) assume(!rst_ni);
  end
  always_comb if(formal_reset_seen) assert(proof_bad[4:0]==0);
always_comb cover(formal_reset_seen&&proof_witness[0]);
always_comb cover(formal_reset_seen&&proof_witness[1]);
always_comb cover(formal_reset_seen&&proof_witness[2]);
always_comb cover(formal_reset_seen&&proof_witness[3]);
always_comb cover(formal_reset_seen&&proof_witness[4]);
always_comb cover(formal_reset_seen&&proof_witness[5]);
always_comb cover(formal_reset_seen&&proof_witness[6]);
always_comb cover(formal_reset_seen&&proof_witness[7]);
always_comb cover(formal_reset_seen&&proof_witness[8]);
always_comb cover(formal_reset_seen&&proof_witness[9]);
always_comb cover(formal_reset_seen&&proof_witness[10]);

endmodule
