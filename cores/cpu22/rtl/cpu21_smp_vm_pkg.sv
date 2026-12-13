`timescale 1ns/1ps
package cpu21_smp_vm_pkg;
  typedef struct packed {
    logic [63:0] va,satp;
    logic [16:0] domain; logic [15:0] tag;
    logic [1:0] priv;
    logic store,execute,sum,mxr,hint;
  } query_t;
  typedef struct packed {
    logic [63:0] pa,tval;
    logic [15:0] tag;
    logic [3:0] cause;
    logic fault,drop;
  } result_t;
  typedef struct packed {
    logic [43:0] root,ppn;
    logic [15:0] asid; logic [16:0] domain;
    logic [26:0] vpn;
    logic [7:0] flags;
    logic [1:0] level;
  } entry_t;
  typedef struct packed {
    logic [31:0] hits,starts,prefixes,merged,reads,restarts,large_pages,blocked;
  } counts_t;
  typedef struct packed {
    query_t q;
    logic valid,take,fence,accepted,returned,error,denied;
    logic [63:0] pte;
  } port_in_t;
  typedef struct packed {
    result_t result;
    logic ready,valid,issue,receive;
    logic [63:0] address;
    counts_t counts;
  } port_out_t;

  function automatic logic page_match(entry_t e,query_t q);
    logic same;
    case(e.level)
      2:same=e.vpn[26:18]==q.va[38:30];
      1:same=e.vpn[26:9]==q.va[38:21];
      default:same=e.vpn==q.va[38:12];
    endcase
    return same && e.domain==q.domain && e.root==q.satp[43:0] &&
           (e.asid==q.satp[59:44] || e.flags[5]);
  endfunction
  function automatic logic [63:0] pte_address(logic [43:0] base,logic [8:0] index);
    return {8'b0,base,index,3'b0};
  endfunction
  function automatic result_t reject(query_t q,logic physical);
    result_t r;
    r='0;r.tag=q.tag;r.tval=q.va;r.fault=!q.hint;r.drop=q.hint;
    if(!q.hint) r.cause=physical ? (q.execute ? 4'd1 : q.store ? 4'd7 : 4'd5) :
                                  (q.execute ? 4'd12 : q.store ? 4'd15 : 4'd13);
    return r;
  endfunction
  function automatic result_t resolve(query_t q,entry_t e,logic bare);
    result_t r;
    logic access_ok,mode_ok;
    logic [43:0] ppn;
    ppn=e.ppn;
    if(e.level==2) ppn[17:0]=q.va[29:12];
    if(e.level==1) ppn[8:0]=q.va[20:12];
    access_ok=q.execute ? e.flags[3] : q.store ? e.flags[2] : e.flags[1] || (e.flags[3] && q.mxr);
    mode_ok=q.priv==0 ? e.flags[4] : !e.flags[4] || (!q.execute && q.sum);
    if(!bare && !(access_ok && mode_ok && e.flags[6] && (!q.store || e.flags[7]))) return reject(q,0);
    r='0;r.tag=q.tag;r.tval=q.va;r.pa=bare ? q.va : {8'b0,ppn,q.va[11:0]};
    // A speculative hint can only name normal RAM in the lab aperture.
    if(q.hint && (r.pa[63:24]!=40'h80 || q.store)) return reject(q,1);
    return r;
  endfunction
endpackage
