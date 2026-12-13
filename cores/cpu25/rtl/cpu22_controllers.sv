`timescale 1ns/1ps
// Four independent timed controllers. Each home has one outstanding
// transfer. The fifth port is reserved for the page copy engine. A
// controller admits one producer per edge and returns by the saved key.
module cpu22_controllers import cpu22_pkg::*; (
  input logic clk,rst_n,
  input logic [4:0] valid_i,output logic [4:0] ready_o,
  input transfer_t req_i[5],output logic [4:0] reply_o,output line_t data_o[5],
  output cpu21_pkg::cmd_t cmd_o[4][2],input logic [63:0] rd_i[4][2],
  output logic fault_o,output logic idle_o
);
  cpu21_pkg::req_t send[4];
  cpu21_pkg::rsp_t recv[4];
  cpu21_pkg::status_t status[4];
  logic [3:0] offer,accept,response,errors;
  logic [2:0] turn[4],select_port[4];
  logic [4:0] active;
  logic [1:0] dest[5];
  logic [23:0] serial[5];
  logic bad;
  assign fault_o=bad || |errors;
  assign idle_o=active==0;
  for(genvar d=0;d<4;d++) begin: node
    /* verilator lint_off PINCONNECTEMPTY */
    cpu21_core mc(.clk,.rst_n,.cfg_i('{1,1,0,1,0,4,128,8}),.cfg_error_o(errors[d]),
      .restart_i(1'b0),.restart_ready_o(),.restarted_o(),.epoch_o(),
      .req_valid_i(offer[d]),.req_ready_o(accept[d]),.req_i(send[d]),
      .rsp_valid_o(response[d]),.rsp_ready_i(1'b1),.rsp_o(recv[d]),
      .cmd_o(cmd_o[d]),.rd_data_i(rd_i[d]),.status_o(status[d]));
    /* verilator lint_on PINCONNECTEMPTY */
    always_comb begin
      select_port[d]=0;offer[d]=0;
      for(int j=4;j>=0;j--) begin
        int k;
        k=(int'(turn[d])+j)%5;
        if(valid_i[k] && req_i[k].dest==2'(d)) begin select_port[d]=3'(k); offer[d]=1;end
      end
      send[d]='0;
      send[d].key='{2'(d),6'(select_port[d]),16'd0,serial[select_port[d]][23:8],serial[select_port[d]][7:0]};
      send[d].addr={8'h80,req_i[select_port[d]].line,4'b0};
      send[d].len=16;send[d].mask='1;
      send[d].write=req_i[select_port[d]].write;
      send[d].data=req_i[select_port[d]].data;
    end
  end
  always_comb begin
    ready_o=0;reply_o=0;
    for(int k=0;k<5;k++) begin
      data_o[k]=0;
      for(int d=0;d<4;d++) begin
        if(offer[d] && accept[d] && select_port[d]==3'(k)) ready_o[k]=1;
        if(response[d] && recv[d].key.hart==6'(k)) begin
          reply_o[k]=1;data_o[k]=recv[d].data;
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      bad<=0;active<=0;
      for(int d=0;d<4;d++) turn[d]<=0;
      for(int k=0;k<5;k++) begin serial[k]<=0;dest[k]<=0;end
    end else begin
      for(int d=0;d<4;d++) begin
        if(offer[d] && accept[d]) turn[d]<=select_port[d]==4 ? 0 : select_port[d]+1'b1;
        if(response[d]) begin
          if(recv[d].error || recv[d].key.hart>4) bad<=1;
          for(int k=0;k<5;k++) if(recv[d].key.hart==6'(k)) begin
            if(!active[k] || dest[k]!=2'(d) || recv[d].key.domain!=2'(d) ||
              recv[d].key.epoch!=0 || {recv[d].key.generation,recv[d].key.tid}!=serial[k]) bad<=1;
            active[k]<=0;serial[k]<=serial[k]+1'b1;
          end
        end
      end
      for(int k=0;k<5;k++) if(ready_o[k]) begin
        if(active[k]) bad<=1;
        active[k]<=1;dest[k]<=req_i[k].dest;
      end
    end
  end
endmodule
