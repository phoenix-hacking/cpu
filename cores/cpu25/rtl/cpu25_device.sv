`timescale 1ns/1ps
// Optional coherent device in one fabric slot. Firmware installs one
// translated 4 KiB page. The command stream has no control over the PPN,
// device identity, or permissions assigned by the trusted configuration.
module cpu25_device(
  input logic clk,rst_n,stop_i,shoot_i,input logic [15:0] generation_i,
  output logic shoot_ack_o,input logic bind_i,input logic [7:0] device_i,
  input logic [19:0] iova_page_i,input logic [11:0] page_i,input logic writable_i,
  input logic valid_i,output logic ready_o,input logic [7:0] requester_i,
  input logic [31:0] iova_i,input logic write_i,input logic [63:0] data_i,
  output logic valid_o,input logic ready_i,output logic [63:0] data_o,output logic denied_o,
  output logic send_o,input logic take_i,output cpu17_pkg::request_t request_o,
  input logic reply_i,output logic accept_o,input cpu17_pkg::response_t response_i,
  input cpu25_pkg::control_t irq_control_i,output cpu25_pkg::health_t irq_health_o,
  output logic irq_o,input logic irq_ready_i,output logic [39:0] irq_data_o,
  output logic mapping_o,fault_o
);
  logic [7:0] device;
  logic [19:0] vpn;
  logic [11:0] ppn;
  logic [15:0] version;
  logic writable,outstanding,notice,irq_ready;
  logic [31:0] ticket;
  logic [39:0] irq;
  wire busy=outstanding || valid_o || notice;
  wire allow=mapping_o && requester_i==device && version==generation_i &&
             iova_i[31:12]==vpn && iova_i[2:0]==0 && (!write_i || writable);
  wire enabled=rst_n && !busy && !bind_i && !stop_i && !shoot_i && !fault_o && !(&ticket);
  assign accept_o=outstanding && !fault_o;
  assign fault_o=irq_health_o.poison || (&ticket && !busy);
  assign ready_o=enabled && (!allow || take_i);
  assign send_o=valid_i && enabled && allow;
  always_comb begin
    request_o.owner='{1'b0,{8'b0,device,version},64'(ticket),ticket[15:0]};
    request_o.payload='{{40'h80,ppn,iova_i[11:0]},data_i,write_i ? 8'hff : 8'h00,
                         3'd3,write_i ? cpu05_pkg::MEM_WRITE : cpu05_pkg::MEM_READ,
                         5'd0,1'b0,ticket[15:0]};
  end
  // The completion interrupt is generated once at a successful fabric
  // reply, never at the request or transport-ACK boundary.
  cpu25_d2d_link #(.W(40)) interrupt_path(.clk,.rst_n,.control_i(irq_control_i),
    .valid_i(notice),.ready_o(irq_ready),.data_i(irq),.valid_o(irq_o),
    .ready_i(irq_ready_i),.data_o(irq_data_o),.health_o(irq_health_o));
  cpu17_pkg::memory_id_t owner;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      outstanding<=0;notice<=0;valid_o<=0;data_o<=0;denied_o<=0;mapping_o<=0;
      shoot_ack_o<=0;ticket<=0;device<=0;vpn<=0;ppn<=0;writable<=0;version<=0;
      irq<=0;owner<='0;
    end else begin
      shoot_ack_o<=shoot_i && !busy && !fault_o;
      if(shoot_i) mapping_o<=0;
      else if(bind_i && !busy && !stop_i) begin
        device<=device_i;vpn<=iova_page_i;ppn<=page_i;writable<=writable_i;
        version<=generation_i;mapping_o<=1;
      end
      if(valid_o && ready_i) valid_o<=0;
      if(notice && irq_ready) notice<=0;
      if(valid_i && ready_o && (!allow || take_i)) begin
        if(allow) begin outstanding<=1;owner<=request_o.owner;end
        else begin valid_o<=1;denied_o<=1;data_o<=0;end
        ticket<=ticket+1;
      end
      if(reply_i && accept_o) begin
        logic error;
        error=response_i.payload.error || response_i.owner!=owner ||
              response_i.payload.id!=owner.local_id;
        valid_o<=1;outstanding<=0;denied_o<=error;
        data_o<=error ? 0 : response_i.payload.rdata;
        if(!error) begin notice<=1;irq<={device,owner.ticket[31:0]};end
      end
    end
  end
endmodule
