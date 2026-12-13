`timescale 1ns/1ps
`default_nettype none
// Temporary exploration-only byte storage; there is no architectural write port.
module cpu15_runahead_temp_store #(
  parameter int WORDS=4, BYTES=8, ADDR_W=64, CONTEXT_W=128
) (
  input logic clk, rst_n, active_i, clear_i,
  input logic [CONTEXT_W-1:0] context_i,
  input logic store_valid_i,
  output logic store_ready_o, store_accepted_o, store_rejected_o, eviction_o,
  input logic [ADDR_W-1:0] store_address_i,
  input logic store_address_poison_i,
  input logic [BYTES-1:0] store_mask_i, store_poison_i,
  input logic [BYTES*8-1:0] store_data_i,
  input logic load_valid_i,
  input logic [ADDR_W-1:0] load_address_i,
  input logic load_address_poison_i,
  input logic [BYTES-1:0] load_mask_i,
  output logic [BYTES*8-1:0] load_data_o,
  output logic [BYTES-1:0] forward_mask_o, poison_mask_o, miss_mask_o,
  output logic load_invalid_o, load_complete_o
);
  localparam int OFFSET_W=$clog2(BYTES);
  localparam int INDEX_W=(WORDS>1)?$clog2(WORDS):1;
  logic [BYTES-1:0] valid_q[WORDS],valid_d[WORDS],poison_q[WORDS],poison_d[WORDS];
  logic [BYTES*8-1:0] data_q[WORDS],data_d[WORDS];
  logic [ADDR_W-1:0] tag_q[WORDS],tag_d[WORDS];
  logic [CONTEXT_W-1:0] context_q[WORDS],context_d[WORDS];
  logic store_overflow, load_overflow;
  logic [ADDR_W:0] extended_address;
  logic [ADDR_W-1:0] byte_address;
  logic [INDEX_W-1:0] index;
  int offset;
`ifndef SYNTHESIS
  initial begin
    if (WORDS<1 || BYTES<1 || (WORDS&(WORDS-1))!=0 || (BYTES&(BYTES-1))!=0 ||
        ADDR_W<$clog2(WORDS*BYTES)+1 || CONTEXT_W<1)
      $fatal(1,"CPU15_RA_STORE_PARAMETERS");
  end
`endif
  always_comb begin
    for (int w=0;w<WORDS;w++) begin
      valid_d[w]=valid_q[w]; poison_d[w]=poison_q[w]; data_d[w]=data_q[w];
      tag_d[w]=tag_q[w]; context_d[w]=context_q[w];
    end
    store_overflow=0; load_overflow=0; extended_address='0;
    for (int b=0;b<BYTES;b++) begin
      extended_address={1'b0,store_address_i}+(ADDR_W+1)'(b);
      if (store_mask_i[b] && extended_address[ADDR_W]) store_overflow=1;
      extended_address={1'b0,load_address_i}+(ADDR_W+1)'(b);
      if (load_mask_i[b] && extended_address[ADDR_W]) load_overflow=1;
    end
    store_ready_o=rst_n && active_i && !clear_i;
    store_accepted_o=store_valid_i && store_ready_o && store_mask_i!='0 &&
                     !store_address_poison_i && !store_overflow;
    store_rejected_o=store_valid_i && store_ready_o && !store_accepted_o;
    eviction_o=0; byte_address='0; index=0; offset=0;
    if (store_accepted_o) begin
      for (int b=0;b<BYTES;b++) begin
        if (store_mask_i[b]) begin
          byte_address=store_address_i+ADDR_W'(b);
          index=INDEX_W'(byte_address>>OFFSET_W)&INDEX_W'(WORDS-1);
          offset=int'(byte_address)&(BYTES-1);
          if (tag_d[index]!=(byte_address>>OFFSET_W) || context_d[index]!=context_i) begin
            if (valid_d[index]!='0) eviction_o=1;
            valid_d[index]='0; poison_d[index]='0; data_d[index]='0;
            tag_d[index]=byte_address>>OFFSET_W; context_d[index]=context_i;
          end
          valid_d[index][offset]=1;
          // Mutation anchor: unknown bytes overwrite prior known temporary bytes.
          poison_d[index][offset]=store_poison_i[b];
          data_d[index][offset*8+:8]=store_data_i[b*8+:8];
        end
      end
    end
    load_data_o='0; forward_mask_o='0; poison_mask_o='0; miss_mask_o='0;
    load_invalid_o=load_valid_i && (load_address_poison_i || load_overflow || load_mask_i=='0);
    if (rst_n && active_i && !clear_i && load_valid_i && !load_invalid_o) begin
      for (int b=0;b<BYTES;b++) begin
        if (load_mask_i[b]) begin
          byte_address=load_address_i+ADDR_W'(b);
          index=INDEX_W'(byte_address>>OFFSET_W)&INDEX_W'(WORDS-1);
          offset=int'(byte_address)&(BYTES-1);
          if (tag_q[index]==(byte_address>>OFFSET_W) && context_q[index]==context_i && valid_q[index][offset]) begin
            if (poison_q[index][offset]) poison_mask_o[b]=1;
            else begin forward_mask_o[b]=1; load_data_o[b*8+:8]=data_q[index][offset*8+:8]; end
          end else miss_mask_o[b]=1;
        end
      end
    end
    load_complete_o=rst_n && active_i && !clear_i && load_valid_i && !load_invalid_o &&
                    forward_mask_o==load_mask_i;
  end
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int w=0;w<WORDS;w++) begin
        valid_q[w]<='0; poison_q[w]<='0; data_q[w]<='0; tag_q[w]<='0; context_q[w]<='0;
      end
    end else if (clear_i) begin
      for (int w=0;w<WORDS;w++) begin
        valid_q[w]<='0; poison_q[w]<='0; data_q[w]<='0; tag_q[w]<='0; context_q[w]<='0;
      end
    end else begin
      for (int w=0;w<WORDS;w++) begin
        valid_q[w]<=valid_d[w]; poison_q[w]<=poison_d[w]; data_q[w]<=data_d[w];
        tag_q[w]<=tag_d[w]; context_q[w]<=context_d[w];
      end
    end
  end
endmodule
`default_nettype wire
