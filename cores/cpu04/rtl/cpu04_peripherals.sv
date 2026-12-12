`timescale 1ns/1ps
// One-clock MMIO slave, FIFO-console transport, timer, GPIO and noncoherent DMA.
// A bus request changes a device exactly once: only at valid && ready. The
// response is then held independently until consumed. Console pins deliberately
// transport bytes; this is not a UART baud-rate/serial-line implementation.
module cpu04_peripherals (
  input logic clk_i, rst_ni,
  input cpu04_pkg::bus_req_t req_i,
  output logic req_ready_o,
  output cpu04_pkg::bus_rsp_t rsp_o,
  input logic rsp_ready_i,
  output cpu04_pkg::bus_req_t dma_req_o,
  input logic dma_req_ready_i,
  input cpu04_pkg::bus_rsp_t dma_rsp_i,
  output logic dma_rsp_ready_o,
  input logic uart_rx_valid_i,
  output logic uart_rx_ready_o,
  input logic [7:0] uart_rx_data_i,
  output logic uart_tx_valid_o,
  input logic uart_tx_ready_i,
  output logic [7:0] uart_tx_data_o,
  input logic [31:0] gpio_i,
  output logic [31:0] gpio_o,
  output logic [63:0] time_o,
  output logic irq_software_o, irq_timer_o, irq_external_o,
  output logic dma_busy_o,
  output logic [31:0] dma_bytes_o,
  output logic mmio_accept_o
);
  import cpu04_pkg::*;
  typedef enum logic [2:0] {DMA_IDLE, DMA_READ, DMA_READ_WAIT,
    DMA_WRITE, DMA_WRITE_WAIT} dma_state_e;
  bus_rsp_t response_q;
  logic [63:0] mtime_q, mtimecmp_q;
  logic timer_enable_q, msip_q;
  logic [7:0] tx_fifo_q[4], rx_fifo_q[4];
  logic [1:0] tx_head_q,tx_tail_q,rx_head_q,rx_tail_q;
  logic [2:0] tx_count_q,rx_count_q;
  logic [1:0] uart_irq_enable_q;
  logic tx_push,tx_pop,rx_push,rx_pop;
  logic [31:0] gpio_out_q,gpio_meta_q,gpio_sync_q,gpio_last_q;
  logic [31:0] gpio_enable_q,gpio_pending_q,gpio_clear,gpio_rising;
  logic [31:0] dma_src_q,dma_dst_q,dma_len_q;
  logic [31:0] dma_read_addr_q,dma_write_addr_q,dma_remaining_q,dma_bytes_q;
  logic [7:0] dma_byte_q,dma_error_code_q;
  logic dma_done_q,dma_error_q,dma_irq_enable_q;
  dma_state_e dma_state_q;
  logic [31:0] read_data, merged;
  logic access_error, fire, uart_selected,timer_selected,gpio_selected,dma_selected;
  logic [11:0] offset;
  logic [32:0] source_limit,destination_limit;
  logic descriptor_valid,descriptor_overlap;

  assign uart_selected = req_i.addr[31:12] == UART_BASE[31:12];
  assign timer_selected = req_i.addr[31:12] == TIMER_BASE[31:12];
  assign gpio_selected = req_i.addr[31:12] == GPIO_BASE[31:12];
  assign dma_selected = req_i.addr[31:12] == DMA_BASE[31:12];
  assign offset = req_i.addr[11:0];
  assign req_ready_o = !response_q.valid &&
    !(uart_selected && offset == 12'h000 && req_i.write && req_i.wstrb[0] && tx_count_q == 4);
  assign fire = req_i.valid && req_ready_o;
  assign mmio_accept_o = fire;
  assign rsp_o = response_q;
  assign uart_tx_valid_o = tx_count_q != 0;
  assign uart_tx_data_o = tx_fifo_q[tx_head_q];
  assign uart_rx_ready_o = rx_count_q < 4;
  assign tx_push = fire && !access_error && uart_selected && offset == 0 && req_i.write && req_i.wstrb[0];
  assign tx_pop = uart_tx_valid_o && uart_tx_ready_i;
  assign rx_push = uart_rx_valid_i && uart_rx_ready_o;
  assign rx_pop = fire && !access_error && uart_selected && offset == 4 && !req_i.write && rx_count_q != 0;
  assign gpio_o = gpio_out_q;
  assign gpio_rising = gpio_sync_q & ~gpio_last_q;
  assign gpio_clear = fire && !access_error && gpio_selected && offset == 12'h00c && req_i.write ?
                      byte_merge(32'b0,req_i.wdata,req_i.wstrb) : 32'b0;
  assign time_o = mtime_q;
  assign irq_software_o = msip_q;
  assign irq_timer_o = mtime_q >= mtimecmp_q;
  assign irq_external_o = (uart_irq_enable_q[0] && rx_count_q != 0) ||
                          (uart_irq_enable_q[1] && tx_count_q == 0) ||
                          (|(gpio_pending_q & gpio_enable_q)) ||
                          (dma_irq_enable_q && dma_done_q);
  assign dma_busy_o = dma_state_q != DMA_IDLE;
  assign dma_bytes_o = dma_bytes_q;
  assign source_limit = {1'b0,dma_src_q} + {1'b0,dma_len_q};
  assign destination_limit = {1'b0,dma_dst_q} + {1'b0,dma_len_q};
  assign descriptor_valid = in_shared(dma_src_q) && in_shared(dma_dst_q) &&
     source_limit <= {1'b0,SHARED_BASE+SHARED_BYTES} &&
     destination_limit <= {1'b0,SHARED_BASE+SHARED_BYTES};
  assign descriptor_overlap = {1'b0,dma_src_q} < destination_limit &&
                              {1'b0,dma_dst_q} < source_limit;

  always_comb begin
    read_data = '0;
    access_error = |req_i.addr[1:0];
    merged = '0;
    if (uart_selected) begin
      case (offset)
        12'h000: read_data = 0;
        12'h004: begin
          read_data = rx_count_q != 0 ? {1'b1,23'b0,rx_fifo_q[rx_head_q]} : 32'b0;
          if (req_i.write) access_error = 1'b1;
        end
        12'h008: begin
          read_data = {14'b0,(rx_count_q != 0),(tx_count_q == 4),5'b0,rx_count_q,5'b0,tx_count_q};
          if (req_i.write) access_error = 1'b1;
        end
        12'h00c: read_data = {30'b0,uart_irq_enable_q};
        default: access_error = 1'b1;
      endcase
    end else if (timer_selected) begin
      case (offset)
        12'h000: read_data = mtime_q[31:0];
        12'h004: read_data = mtime_q[63:32];
        12'h008: read_data = mtimecmp_q[31:0];
        12'h00c: read_data = mtimecmp_q[63:32];
        12'h010: read_data = {31'b0,msip_q};
        12'h014: read_data = {31'b0,timer_enable_q};
        default: access_error = 1'b1;
      endcase
    end else if (gpio_selected) begin
      case (offset)
        12'h000: read_data = gpio_out_q;
        12'h004: begin read_data = gpio_sync_q; if (req_i.write) access_error = 1'b1; end
        12'h008: read_data = gpio_enable_q;
        12'h00c: read_data = gpio_pending_q;
        default: access_error = 1'b1;
      endcase
    end else if (dma_selected) begin
      case (offset)
        12'h000: read_data = dma_src_q;
        12'h004: read_data = dma_dst_q;
        12'h008: read_data = dma_len_q;
        12'h00c: read_data = 0;
        12'h010: read_data = {16'b0,dma_error_code_q,5'b0,dma_error_q,dma_done_q,dma_busy_o};
        12'h014: read_data = {31'b0,dma_irq_enable_q};
        12'h018: begin read_data = dma_bytes_q; if (req_i.write) access_error = 1'b1; end
        default: access_error = 1'b1;
      endcase
      if (req_i.write && dma_busy_o && offset <= 12'h00c) access_error = 1'b1;
    end else access_error = 1'b1;
    merged = byte_merge(read_data,req_i.wdata,req_i.wstrb);

    dma_req_o = '0;
    dma_rsp_ready_o = dma_state_q == DMA_READ_WAIT || dma_state_q == DMA_WRITE_WAIT;
    if (dma_state_q == DMA_READ) begin
      dma_req_o.valid = 1'b1;
      dma_req_o.addr = {dma_read_addr_q[31:2],2'b00};
    end else if (dma_state_q == DMA_WRITE) begin
      dma_req_o.valid = 1'b1;
      dma_req_o.addr = {dma_write_addr_q[31:2],2'b00};
      dma_req_o.write = 1'b1;
      dma_req_o.wdata = {24'b0,dma_byte_q} << (8*dma_write_addr_q[1:0]);
      dma_req_o.wstrb = 4'b0001 << dma_write_addr_q[1:0];
    end
  end

  always_ff @(posedge clk_i) begin
    if (!rst_ni) begin
      response_q <= '0;
      mtime_q <= 0;
      mtimecmp_q <= '1;
      timer_enable_q <= 1'b1;
      msip_q <= 0;
      tx_head_q <= 0; tx_tail_q <= 0; tx_count_q <= 0;
      rx_head_q <= 0; rx_tail_q <= 0; rx_count_q <= 0;
      uart_irq_enable_q <= 0;
      for (int i=0; i<4; i++) begin tx_fifo_q[i] <= 0; rx_fifo_q[i] <= 0; end
      gpio_meta_q <= 0; gpio_sync_q <= 0; gpio_last_q <= 0;
      gpio_out_q <= 0; gpio_enable_q <= 0; gpio_pending_q <= 0;
      dma_src_q <= 0; dma_dst_q <= 0; dma_len_q <= 0;
      dma_read_addr_q <= 0; dma_write_addr_q <= 0; dma_remaining_q <= 0;
      dma_bytes_q <= 0; dma_byte_q <= 0;
      dma_done_q <= 0; dma_error_q <= 0; dma_error_code_q <= 0;
      dma_irq_enable_q <= 0; dma_state_q <= DMA_IDLE;
    end else begin
      gpio_meta_q <= gpio_i;
      gpio_sync_q <= gpio_meta_q;
      gpio_last_q <= gpio_sync_q;
      gpio_pending_q <= (gpio_pending_q & ~gpio_clear) | gpio_rising;
      if (timer_enable_q) mtime_q <= mtime_q + 64'd1;
      if (response_q.valid && rsp_ready_i) response_q.valid <= 1'b0;
      if (fire) begin
        response_q.valid <= 1'b1;
        response_q.rdata <= read_data;
        response_q.error <= access_error;
      end

      case ({tx_push,tx_pop})
        2'b10: tx_count_q <= tx_count_q+3'd1;
        2'b01: tx_count_q <= tx_count_q-3'd1;
        default: ;
      endcase
      if (tx_push) begin tx_fifo_q[tx_tail_q] <= req_i.wdata[7:0]; tx_tail_q <= tx_tail_q+2'd1; end
      if (tx_pop) tx_head_q <= tx_head_q+2'd1;
      case ({rx_push,rx_pop})
        2'b10: rx_count_q <= rx_count_q+3'd1;
        2'b01: rx_count_q <= rx_count_q-3'd1;
        default: ;
      endcase
      if (rx_push) begin rx_fifo_q[rx_tail_q] <= uart_rx_data_i; rx_tail_q <= rx_tail_q+2'd1; end
      if (rx_pop) rx_head_q <= rx_head_q+2'd1;

      if (fire && req_i.write && !access_error) begin
        if (uart_selected && offset == 12'h00c) uart_irq_enable_q <= merged[1:0];
        if (timer_selected) begin
          case (offset)
            // Writes suppress that edge's autonomous increment in both halves.
            12'h000: mtime_q <= {mtime_q[63:32],merged};
            12'h004: mtime_q <= {merged,mtime_q[31:0]};
            12'h008: mtimecmp_q[31:0] <= merged;
            12'h00c: mtimecmp_q[63:32] <= merged;
            12'h010: msip_q <= merged[0];
            12'h014: timer_enable_q <= merged[0];
            default: ;
          endcase
        end
        if (gpio_selected) begin
          if (offset == 0) gpio_out_q <= merged;
          if (offset == 8) gpio_enable_q <= merged;
        end
        if (dma_selected) begin
          case (offset)
            12'h000: dma_src_q <= merged;
            12'h004: dma_dst_q <= merged;
            12'h008: dma_len_q <= merged;
            12'h00c: if (req_i.wstrb[0] && req_i.wdata[0]) begin
              dma_done_q <= 1'b0; dma_error_q <= 1'b0; dma_error_code_q <= 0; dma_bytes_q <= 0;
              if (dma_len_q == 0) dma_done_q <= 1'b1;
              else if (!descriptor_valid) begin
                dma_done_q <= 1'b1; dma_error_q <= 1'b1; dma_error_code_q <= 8'd1;
              end else if (dma_src_q == dma_dst_q) begin
                dma_done_q <= 1'b1; dma_bytes_q <= dma_len_q;
              end else if (descriptor_overlap) begin
                dma_done_q <= 1'b1; dma_error_q <= 1'b1; dma_error_code_q <= 8'd2;
              end else begin
                dma_read_addr_q <= dma_src_q; dma_write_addr_q <= dma_dst_q;
                dma_remaining_q <= dma_len_q; dma_state_q <= DMA_READ;
              end
            end
            12'h010: if (req_i.wstrb[0]) begin
              if (req_i.wdata[1]) dma_done_q <= 1'b0;
              if (req_i.wdata[2]) begin dma_error_q <= 1'b0; dma_error_code_q <= 0; end
            end
            12'h014: dma_irq_enable_q <= merged[0];
            default: ;
          endcase
        end
      end

      case (dma_state_q)
        DMA_READ: if (dma_req_o.valid && dma_req_ready_i) dma_state_q <= DMA_READ_WAIT;
        DMA_READ_WAIT: if (dma_rsp_i.valid && dma_rsp_ready_o) begin
          if (dma_rsp_i.error) begin
            dma_state_q <= DMA_IDLE; dma_done_q <= 1'b1; dma_error_q <= 1'b1; dma_error_code_q <= 8'd3;
          end else begin
            dma_byte_q <= 8'(dma_rsp_i.rdata >> (8*dma_read_addr_q[1:0]));
            dma_state_q <= DMA_WRITE;
          end
        end
        DMA_WRITE: if (dma_req_o.valid && dma_req_ready_i) dma_state_q <= DMA_WRITE_WAIT;
        DMA_WRITE_WAIT: if (dma_rsp_i.valid && dma_rsp_ready_o) begin
          if (dma_rsp_i.error) begin
            dma_state_q <= DMA_IDLE; dma_done_q <= 1'b1; dma_error_q <= 1'b1; dma_error_code_q <= 8'd3;
          end else begin
            dma_bytes_q <= dma_bytes_q+32'd1;
            dma_remaining_q <= dma_remaining_q-32'd1;
            dma_read_addr_q <= dma_read_addr_q+32'd1;
            dma_write_addr_q <= dma_write_addr_q+32'd1;
            if (dma_remaining_q == 1) begin dma_state_q <= DMA_IDLE; dma_done_q <= 1'b1; end
            else dma_state_q <= DMA_READ;
          end
        end
        default: ;
      endcase
    end
  end

`ifndef SYNTHESIS
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    rsp_o.valid && !rsp_ready_i |=> rsp_o.valid && $stable(rsp_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    dma_req_o.valid && !dma_req_ready_i |=> dma_req_o.valid && $stable(dma_req_o));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    dma_req_o.valid |-> in_shared(dma_req_o.addr));
  assert property (@(posedge clk_i) disable iff (!rst_ni)
    tx_count_q <= 4 && rx_count_q <= 4);
`endif
endmodule
