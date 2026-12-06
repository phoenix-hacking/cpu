`timescale 1ns/1ps
// Harvard caches and a halfword-aware instruction assembler around the real
// CPU2-derived five-stage pipeline. No instruction bytes are guessed on a split.
module cpu03_system #(
  parameter logic [31:0] RESET_PC = 0,
  parameter bit ENABLE_PRIV = 1'b0,
  parameter int unsigned ICACHE_LINES = 64,
  parameter int unsigned DCACHE_LINES = 64
) (
  input  logic clk_i,
  input  logic rst_ni,
  output logic imem_req_valid_o,
  input  logic imem_req_ready_i,
  output logic [31:0] imem_req_addr_o,
  input  logic imem_rsp_valid_i,
  output logic imem_rsp_ready_o,
  input  logic [31:0] imem_rsp_rdata_i,
  input  logic imem_rsp_error_i,
  output logic dmem_req_valid_o,
  input  logic dmem_req_ready_i,
  output logic [31:0] dmem_req_addr_o,
  output logic dmem_req_write_o,
  output logic [31:0] dmem_req_wdata_o,
  output logic [3:0] dmem_req_wstrb_o,
  input  logic dmem_rsp_valid_i,
  output logic dmem_rsp_ready_o,
  input  logic [31:0] dmem_rsp_rdata_i,
  input  logic dmem_rsp_error_i,
  output logic halted_o,
  output logic [31:0] trap_pc_o,
  output logic [31:0] trap_cause_o,
  output logic [31:0] trap_value_o,
  output logic [63:0] cycle_o,
  output logic [63:0] instret_o,
  output cpu01_pkg::cpu01_retire_t retire_o,
  output cpu03_pkg::cpu03_debug_t debug_o,
  input cpu03_pkg::priv_rsp_t priv_i,
  output cpu03_pkg::priv_req_t priv_o,
  output cpu03_pkg::access_t ifetch_access_o, data_access_o, iline_access_o, dline_access_o,
  input cpu03_pkg::access_result_t ifetch_access_i, data_access_i, iline_access_i, dline_access_i
);
  typedef enum logic [2:0] {F_IDLE,F_FIRST_REQ,F_FIRST_RSP,F_CHECK32,F_SECOND_REQ,F_SECOND_RSP,F_RESPONSE} fetch_state_e;
  typedef enum logic [2:0] {M_IDLE,M_D_REQ,M_D_RSP,M_I_WAIT,M_I_REQ,M_I_RSP,M_RESPONSE} maintenance_state_e;
  fetch_state_e fetch_q;
  maintenance_state_e maintenance_q;
  logic p_ireq_valid, p_ireq_ready, p_irsp_valid, p_irsp_ready, p_irsp_error;
  logic [31:0] p_ireq_addr, p_irsp_data, p_irsp_tval;
  logic p_dreq_valid, p_dreq_ready, p_dreq_write, p_drsp_valid, p_drsp_ready, p_drsp_error;
  logic [31:0] p_dreq_addr, p_dreq_wdata, p_drsp_data;
  logic [3:0] p_dreq_wstrb;
  logic [4:0] p_dreq_size;
  logic p_maint_valid, p_maint_ready, p_maint_rsp_valid, p_maint_rsp_ready;
  logic maintenance_error_q;
  logic [31:0] maintenance_error_addr_q;
  logic [31:0] fetch_pc_q, first_word_q, instruction_q, fetch_tval_q;
  logic [15:0] first_half_q, selected_half;
  logic fetch_error_q;
  logic ic_req_valid, ic_req_ready, ic_rsp_valid, ic_rsp_ready, ic_rsp_error;
  logic [31:0] ic_req_addr, ic_rsp_data;
  logic dc_req_ready, dc_rsp_valid, dc_rsp_error, denied_data_q;
  logic [31:0] dc_rsp_data;
  logic ic_maint_ready, ic_maint_rsp, ic_maint_error;
  logic dc_maint_ready, dc_maint_rsp, dc_maint_error;
  logic [31:0] ic_maint_addr, dc_maint_addr;
  logic unused_iwrite;
  logic [31:0] unused_iwdata;
  logic [3:0] unused_iwstrb;
  cpu02_pkg::cpu02_debug_t pipeline_debug;
  cpu03_pkg::cache_debug_t ic_debug, dc_debug;
  logic m_busy, m_done;
  logic [63:0] m_wait_cycles, fences;

  cpu03_pipeline #(.RESET_PC(RESET_PC), .ENABLE_PRIV(ENABLE_PRIV)) pipeline (
    .clk_i, .rst_ni,
    .imem_req_valid_o(p_ireq_valid), .imem_req_ready_i(p_ireq_ready), .imem_req_addr_o(p_ireq_addr),
    .imem_rsp_valid_i(p_irsp_valid), .imem_rsp_ready_o(p_irsp_ready),
    .imem_rsp_rdata_i(p_irsp_data), .imem_rsp_error_i(p_irsp_error), .imem_rsp_tval_i(p_irsp_tval),
    .dmem_req_valid_o(p_dreq_valid), .dmem_req_ready_i(p_dreq_ready), .dmem_req_addr_o(p_dreq_addr),
    .dmem_req_write_o(p_dreq_write), .dmem_req_wdata_o(p_dreq_wdata), .dmem_req_wstrb_o(p_dreq_wstrb),
    .dmem_req_size_o(p_dreq_size), .dmem_rsp_valid_i(p_drsp_valid), .dmem_rsp_ready_o(p_drsp_ready),
    .dmem_rsp_rdata_i(p_drsp_data), .dmem_rsp_error_i(p_drsp_error),
    .halted_o, .trap_pc_o, .trap_cause_o, .trap_value_o, .cycle_o, .instret_o, .retire_o,
    .debug_o(pipeline_debug), .maint_req_valid_o(p_maint_valid), .maint_req_ready_i(p_maint_ready),
    .maint_rsp_valid_i(p_maint_rsp_valid), .maint_rsp_ready_o(p_maint_rsp_ready),
    .maint_rsp_error_i(maintenance_error_q), .maint_rsp_error_addr_i(maintenance_error_addr_q),
    .priv_i, .priv_o, .m_busy_o(m_busy), .m_done_o(m_done), .m_wait_cycles_o(m_wait_cycles), .fences_o(fences)
  );
  assign p_ireq_ready = rst_ni && fetch_q == F_IDLE &&
    maintenance_q != M_I_REQ && maintenance_q != M_I_RSP && maintenance_q != M_RESPONSE;
  assign p_irsp_valid = fetch_q == F_RESPONSE;
  assign p_irsp_data = fetch_error_q ? 32'b0 : instruction_q;
  assign p_irsp_error = fetch_error_q;
  assign p_irsp_tval = fetch_tval_q;
  assign ic_req_addr = fetch_q == F_SECOND_REQ || fetch_q == F_SECOND_RSP ?
                       {fetch_pc_q[31:2],2'b0} + 32'd4 : {fetch_pc_q[31:2],2'b0};
  assign ic_req_valid = rst_ni && (fetch_q == F_FIRST_REQ || fetch_q == F_SECOND_REQ) && ifetch_access_i.allow;
  assign ic_rsp_ready = fetch_q == F_FIRST_RSP || fetch_q == F_SECOND_RSP;
  assign selected_half = fetch_pc_q[1] ? ic_rsp_data[31:16] : ic_rsp_data[15:0];
  always_comb begin
    ifetch_access_o = '0;
    ifetch_access_o.valid = fetch_q == F_FIRST_REQ || fetch_q == F_CHECK32 || fetch_q == F_SECOND_REQ;
    ifetch_access_o.addr = fetch_pc_q;
    ifetch_access_o.size = fetch_q == F_FIRST_REQ ? 5'd2 : 5'd4;
    ifetch_access_o.execute = 1;
    iline_access_o = ifetch_access_o;
    iline_access_o.addr = {ic_req_addr[31:4],4'b0}; iline_access_o.size = 5'd16;
    data_access_o = '0; data_access_o.valid = p_dreq_valid;
    data_access_o.addr = p_dreq_addr; data_access_o.size = p_dreq_size;
    data_access_o.write = p_dreq_write;
    dline_access_o = data_access_o;
    dline_access_o.addr = {p_dreq_addr[31:4],4'b0}; dline_access_o.size = 5'd16;
    debug_o = '0;
    debug_o.pipe = pipeline_debug; debug_o.icache = ic_debug; debug_o.dcache = dc_debug;
    debug_o.m_busy = m_busy; debug_o.m_done = m_done;
    debug_o.m_wait_cycles = m_wait_cycles; debug_o.fences = fences;
    debug_o.maintenance = maintenance_q != M_IDLE;
    debug_o.maintenance_error = p_maint_rsp_valid && maintenance_error_q;
    debug_o.privilege = ENABLE_PRIV ? priv_i.privilege : 2'b11;
    debug_o.sleeping = priv_o.sleeping; debug_o.debug_halted = priv_o.debug_halted;
  end
  cpu03_cache #(.LINES(ICACHE_LINES), .READ_ONLY(1'b1)) icache (
    .clk_i, .rst_ni, .req_valid_i(ic_req_valid), .req_ready_o(ic_req_ready),
    .req_addr_i(ic_req_addr), .req_write_i(1'b0), .req_wdata_i(32'b0), .req_wstrb_i(4'b0),
    .req_cacheable_i(ifetch_access_i.cacheable && iline_access_i.allow && iline_access_i.cacheable),
    .rsp_valid_o(ic_rsp_valid), .rsp_ready_i(ic_rsp_ready), .rsp_rdata_o(ic_rsp_data), .rsp_error_o(ic_rsp_error),
    .maint_valid_i(maintenance_q == M_I_REQ), .maint_ready_o(ic_maint_ready), .maint_invalidate_i(1'b1),
    .maint_rsp_valid_o(ic_maint_rsp), .maint_rsp_ready_i(maintenance_q == M_I_RSP),
    .maint_rsp_error_o(ic_maint_error), .maint_error_addr_o(ic_maint_addr),
    .bus_req_valid_o(imem_req_valid_o), .bus_req_ready_i(imem_req_ready_i), .bus_req_addr_o(imem_req_addr_o),
    .bus_req_write_o(unused_iwrite), .bus_req_wdata_o(unused_iwdata), .bus_req_wstrb_o(unused_iwstrb),
    .bus_rsp_valid_i(imem_rsp_valid_i), .bus_rsp_ready_o(imem_rsp_ready_o),
    .bus_rsp_rdata_i(imem_rsp_rdata_i), .bus_rsp_error_i(imem_rsp_error_i), .debug_o(ic_debug)
  );
  assign p_dreq_ready = rst_ni && !denied_data_q && (data_access_i.allow ? dc_req_ready : 1'b1);
  assign p_drsp_valid = denied_data_q || dc_rsp_valid;
  assign p_drsp_data = denied_data_q ? 32'b0 : dc_rsp_data;
  assign p_drsp_error = denied_data_q || dc_rsp_error;
  cpu03_cache #(.LINES(DCACHE_LINES), .READ_ONLY(1'b0)) dcache (
    .clk_i, .rst_ni, .req_valid_i(p_dreq_valid && data_access_i.allow && !denied_data_q), .req_ready_o(dc_req_ready),
    .req_addr_i(p_dreq_addr), .req_write_i(p_dreq_write), .req_wdata_i(p_dreq_wdata), .req_wstrb_i(p_dreq_wstrb),
    .req_cacheable_i(data_access_i.cacheable && dline_access_i.allow && dline_access_i.cacheable),
    .rsp_valid_o(dc_rsp_valid), .rsp_ready_i(p_drsp_ready && !denied_data_q), .rsp_rdata_o(dc_rsp_data), .rsp_error_o(dc_rsp_error),
    .maint_valid_i(maintenance_q == M_D_REQ), .maint_ready_o(dc_maint_ready), .maint_invalidate_i(1'b1),
    .maint_rsp_valid_o(dc_maint_rsp), .maint_rsp_ready_i(maintenance_q == M_D_RSP),
    .maint_rsp_error_o(dc_maint_error), .maint_error_addr_o(dc_maint_addr),
    .bus_req_valid_o(dmem_req_valid_o), .bus_req_ready_i(dmem_req_ready_i), .bus_req_addr_o(dmem_req_addr_o),
    .bus_req_write_o(dmem_req_write_o), .bus_req_wdata_o(dmem_req_wdata_o), .bus_req_wstrb_o(dmem_req_wstrb_o),
    .bus_rsp_valid_i(dmem_rsp_valid_i), .bus_rsp_ready_o(dmem_rsp_ready_o),
    .bus_rsp_rdata_i(dmem_rsp_rdata_i), .bus_rsp_error_i(dmem_rsp_error_i), .debug_o(dc_debug)
  );
  assign p_maint_ready = rst_ni && maintenance_q == M_IDLE;
  assign p_maint_rsp_valid = maintenance_q == M_RESPONSE;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      fetch_q <= F_IDLE; maintenance_q <= M_IDLE; denied_data_q <= 0;
      fetch_pc_q <= 0; first_word_q <= 0; first_half_q <= 0;
      instruction_q <= 0; fetch_error_q <= 0; fetch_tval_q <= 0;
      maintenance_error_q <= 0; maintenance_error_addr_q <= 0;
    end else begin
      if (p_dreq_valid && p_dreq_ready && !data_access_i.allow) denied_data_q <= 1;
      if (denied_data_q && p_drsp_ready) denied_data_q <= 0;
      case (fetch_q)
        F_IDLE: if (p_ireq_valid && p_ireq_ready) begin
          fetch_pc_q <= p_ireq_addr; fetch_error_q <= 0; fetch_tval_q <= 0;
          instruction_q <= 0; fetch_q <= F_FIRST_REQ;
        end
        F_FIRST_REQ: begin
          if (!ifetch_access_i.allow) begin
            fetch_error_q <= 1; fetch_tval_q <= fetch_pc_q; fetch_q <= F_RESPONSE;
          end else if (ic_req_ready) fetch_q <= F_FIRST_RSP;
        end
        F_FIRST_RSP: if (ic_rsp_valid) begin
          if (ic_rsp_error) begin
            fetch_error_q <= 1; fetch_tval_q <= fetch_pc_q; fetch_q <= F_RESPONSE;
          end else begin
            first_word_q <= ic_rsp_data; first_half_q <= selected_half;
            if (selected_half[1:0] != 2'b11) begin
              instruction_q <= {16'b0,selected_half}; fetch_q <= F_RESPONSE;
            end else fetch_q <= F_CHECK32;
          end
        end
        F_CHECK32: begin
          if (!ifetch_access_i.allow) begin
            fetch_error_q <= 1; fetch_tval_q <= fetch_pc_q + 32'd2; fetch_q <= F_RESPONSE;
          end else if (!fetch_pc_q[1]) begin instruction_q <= first_word_q; fetch_q <= F_RESPONSE; end
          else fetch_q <= F_SECOND_REQ;
        end
        F_SECOND_REQ: begin
          if (!ifetch_access_i.allow) begin
            fetch_error_q <= 1; fetch_tval_q <= fetch_pc_q + 32'd2; fetch_q <= F_RESPONSE;
          end else if (ic_req_ready) fetch_q <= F_SECOND_RSP;
        end
        F_SECOND_RSP: if (ic_rsp_valid) begin
          if (ic_rsp_error) begin fetch_error_q <= 1; fetch_tval_q <= fetch_pc_q + 32'd2; end
          else instruction_q <= {ic_rsp_data[15:0],first_half_q};
          fetch_q <= F_RESPONSE;
        end
        F_RESPONSE: if (p_irsp_ready) fetch_q <= F_IDLE;
        default: fetch_q <= F_IDLE;
      endcase
      case (maintenance_q)
        M_IDLE: if (p_maint_valid) begin
          maintenance_error_q <= 0; maintenance_error_addr_q <= 0; maintenance_q <= M_D_REQ;
        end
        M_D_REQ: if (dc_maint_ready) maintenance_q <= M_D_RSP;
        M_D_RSP: if (dc_maint_rsp) begin
          maintenance_error_q <= dc_maint_error; maintenance_error_addr_q <= dc_maint_addr;
          maintenance_q <= M_I_WAIT;
        end
        M_I_WAIT: if (fetch_q == F_IDLE && !p_ireq_valid) maintenance_q <= M_I_REQ;
        M_I_REQ: if (ic_maint_ready) maintenance_q <= M_I_RSP;
        M_I_RSP: if (ic_maint_rsp) begin
          if (ic_maint_error) begin maintenance_error_q <= 1; maintenance_error_addr_q <= ic_maint_addr; end
          maintenance_q <= M_RESPONSE;
        end
        M_RESPONSE: if (p_maint_rsp_ready) maintenance_q <= M_IDLE;
        default: maintenance_q <= M_IDLE;
      endcase
    end
  end
endmodule
