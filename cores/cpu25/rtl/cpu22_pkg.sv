`timescale 1ns/1ps
package cpu22_pkg;
  typedef logic [127:0] line_t;
  typedef logic [19:0] line_id_t;
  typedef struct packed {
    logic [5:0] tile;
    logic [1:0] src,home,mc;
    logic [15:0] generation;
    logic denied;
    cpu17_pkg::request_t req;
  } packet_t;
  typedef struct packed {
    logic valid;
    logic [11:0] page;
    logic [1:0] dest;
    logic readonly;
  } mapping_t;
  typedef struct packed {
    logic [1:0] dest;
    logic write;
    line_id_t line;
    line_t data;
  } transfer_t;
  typedef struct packed {
    logic [31:0] nearby,remote,forwarded,writebacks,recalls,misses,bytes_sent;
    logic [31:0] busy_cycles,atomic_ops,probes;
  } counters_t;
  typedef struct packed {
    logic valid,write,failed,evict;
    packet_t pkt;
    line_t before_data,after_data;
    logic [63:0] holders;
    logic [3:0] domains;
  } event_t;
  function automatic logic [1:0] home_of(line_id_t line,logic hashed);
    return line[19:18] ^ (hashed ? line[1:0] : 2'b0);
  endfunction
  function automatic mapping_t placement(logic [11:0] page,mapping_t [15:0] map);
    mapping_t result;
    result='{1'b0,page,page[11:10],1'b0};
    for(int i=0;i<16;i++) if(map[i].valid && map[i].page==page) result=map[i];
    return result;
  endfunction
  function automatic logic writes(cpu05_pkg::mem_req_t op);
    return op.kind inside {cpu05_pkg::MEM_WRITE,cpu05_pkg::MEM_SC,cpu05_pkg::MEM_AMO};
  endfunction
  function automatic line_t update_line(line_t old,cpu05_pkg::mem_req_t op);
    line_t x;
    logic [63:0] a,b,r;
    logic [31:0] left,right;
    x=old;
    a=old[64*op.addr[3]+:64]; b=op.wdata;
    left=a[32*op.addr[2]+:32];right=b[32*op.addr[2]+:32];
    r=b;
    if(op.kind==cpu05_pkg::MEM_AMO) begin
      if(op.wstrb!=8'hff) begin a={{32{left[31]}},left}; b={{32{right[31]}},right}; end
      case(op.amo)
        0:r=a+b;
        1:r=b;
        4:r=a^b;
        8:r=a|b;
        12:r=a&b;
        16:r=$signed(a)<$signed(b) ? a : b;
        20:r=$signed(a)>$signed(b) ? a : b;
        24:r=a<b ? a : b;
        28:r=a>b ? a : b;
        default:r=a;
      endcase
      if(op.addr[2]) r=r<<32;
    end
    for(int i=0;i<8;i++) if(op.wstrb[i]) x[64*op.addr[3]+8*i+:8]=r[8*i+:8];
    return x;
  endfunction
endpackage
