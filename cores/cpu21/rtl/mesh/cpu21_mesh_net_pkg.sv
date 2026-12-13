`timescale 1ns/1ps
package cpu21_mesh_net_pkg;
  localparam int N=32, V=4, P=5, DEPTH=4;
  localparam int WEST=0,EAST=1,NORTH=2,SOUTH=3,LOCAL=4;
  localparam logic [3:0] READ=0,WRITE=1,PROBE=2,ACK=3,DIRTY=4,GRANT=5,IRQ=6,WALK=7;
  // Full transport and coherence generations travel with every fragment.
  typedef struct packed {
    logic [4:0] src;
    logic [5:0] dst;
    logic [3:0] kind;
    logic [1:0] domain;
    logic hart;
    logic [15:0] epoch,generation;
    logic [3:0] tid;
    logic [15:0] coh_gen;
    logic [1:0] coh_id;
    logic [2:0] words;
  } header_t;
  typedef struct packed {header_t hdr; logic [3:0][63:0] data;} msg_t;
  typedef struct packed {
    header_t hdr;
    logic [1:0] vc,idx;
    logic first,last;
    logic [63:0] data;
  } flit_t;
  typedef struct packed {logic valid; flit_t item;} lane_t;
  typedef logic [V-1:0] mask_t;
  typedef logic [V-1:0][2:0] counts_t;
  typedef struct packed {
    lane_t launch;
    logic [2:0] port;
    logic [V-1:0] lock,replace_lock;
    counts_t credits,returning;
    mask_t refund;
  } tap_t;
  typedef struct packed {logic [3:0] advance; logic [3:0][V-1:0] refund;} enable_t;
  function automatic logic [1:0] channel(logic [3:0] kind);
    case(kind)
      READ,WRITE,WALK: return 0;
      PROBE: return 1;
      ACK,DIRTY: return 2;
      default: return 3;
    endcase
  endfunction
  function automatic logic [2:0] route(logic [4:0] here,logic [4:0] dest);
    if(dest[1:0]!=here[1:0]) return dest[1:0]<here[1:0] ? 0 : 1;
    if(dest[4:2]!=here[4:2]) return dest[4:2]<here[4:2] ? 2 : 3;
    return 4;
  endfunction
  function automatic bit legal(msg_t m,logic [4:0] here,logic [1:0] vc);
    bit ok;
    ok=m.hdr.src==here && !m.hdr.dst[5] && !m.hdr.kind[3] && m.hdr.words>=1 &&
       m.hdr.words<=4 && channel(m.hdr.kind)==vc;
    for(int i=0;i<4;i++) if(i>=int'(m.hdr.words) && m.data[i]!=0) ok=0;
    return ok;
  endfunction
endpackage
