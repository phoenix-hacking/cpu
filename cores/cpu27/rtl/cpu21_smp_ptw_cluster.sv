`timescale 1ns/1ps
// One physical PTE channel per SMT context. Each channel has at most
// one outstanding read. A joined waiter keeps its own access and VA.
module cpu21_smp_ptw_cluster(
  input logic clk_i,rst_ni,warm_i,input logic [1:0] cancel_i,
  input cpu21_smp_vm_pkg::port_in_t [1:0] in_i,output cpu21_smp_vm_pkg::port_out_t [1:0] out_o,
  output logic [1:0] canceled_o,output logic idle_o
);
  import cpu21_smp_vm_pkg::*;
  typedef enum logic [2:0] {FREE,OFFER,WAIT_PTE,JOINED,RESULT} state_t;
  state_t state[2];
  query_t [1:0] req,lookup;
  entry_t [1:0] leaf,prefix,fill;
  result_t [1:0] result;
  counts_t [1:0] pmu;
  logic [1:0] global_seen,abandoned,wrapped;
  logic [1:0] level[2];
  logic [63:0] address[2];
  logic [31:0] generation,snapshot[2];
  logic [1:0] hit,pwc_hit,put,remember,can_join,grant;
  logic [1:0] sample,retry,physical,bad,terminal,nonleaf,live;
  logic turn;
  wire flush=warm_i || in_i[0].fence || in_i[1].fence;
  wire [1:0] kill=cancel_i | {2{warm_i}};
  assign idle_o=state[0]==FREE && state[1]==FREE;
  cpu21_smp_l2_tlb l2(.clk_i,.rst_ni,.flush_i(flush),.query_i(lookup),.hit_o(hit),
    .selected_o(leaf),.put_i(put),.entry_i(fill));
  cpu21_smp_l2_tlb #(.PREFIX(1)) pwc(.clk_i,.rst_ni,.flush_i(flush),.query_i(lookup),
    .hit_o(pwc_hit),.selected_o(prefix),.put_i(remember),.entry_i(fill));
  // Single admission prevents simultaneous misses from starting two
  // reads of the same PTE. Two unrelated walks can advance together.
  always_comb begin
    grant=0;
    for(int h=0;h<2;h++) begin
      lookup[h]=in_i[h].q;
      if(in_i[h].valid && state[h]==FREE && !kill[h] && !flush && rst_ni) grant[h]=1;
    end
    if(&grant) grant[!turn]=0;
  end
  for(genvar h=0;h<2;h++) begin: walker
    localparam int P=1-h;
    wire [63:0] pte=in_i[h].pte;
    wire [7:0] flags=pte[7:0] | {2'b0,global_seen[h],5'b0};
    wire other_joined=state[P]==JOINED && !kill[P];
    wire stale=snapshot[h]!=generation || wrapped[h];
    assign live[h]=!abandoned[h] && !kill[h];
    assign can_join[h]=(state[P]==OFFER || state[P]==WAIT_PTE) &&
      !sample[P] && live[P] && snapshot[P]==generation && !wrapped[P] &&
      req[P].domain==lookup[h].domain && req[P].satp==lookup[h].satp &&
      req[P].va[38:12]==lookup[h].va[38:12];
    assign out_o[h].ready=grant[h];
    assign out_o[h].valid=state[h]==RESULT && !kill[h] && !flush;
    assign out_o[h].result=result[h];
    assign out_o[h].issue=state[h]==OFFER;
    assign out_o[h].address=address[h];
    assign out_o[h].receive=state[h]==WAIT_PTE;
    assign out_o[h].counts=pmu[h];
    assign canceled_o[h]=kill[h] && state[h]!=FREE && !abandoned[h];
    assign physical[h]=state[h]==OFFER ? in_i[h].denied : in_i[h].error;
    assign sample[h]=(state[h]==OFFER && in_i[h].denied) ||
                     (state[h]==WAIT_PTE && in_i[h].returned);
    assign retry[h]=flush || stale;
    assign nonleaf[h]=!(pte[1] || pte[3]);
    assign bad[h]=!pte[0] || (pte[2] && !pte[1]) || |pte[63:54] ||
      (nonleaf[h] && (level[h]==0 || |(pte[7:0] & 8'hd0))) ||
      (!nonleaf[h] && ((level[h]==2 && |pte[27:10]) || (level[h]==1 && |pte[18:10])));
    assign fill[h]='{req[h].satp[43:0],pte[53:10],req[h].satp[59:44],
                     req[h].domain,req[h].va[38:12],flags,level[h]};
    wire record=sample[h] && !retry[h] && (live[h] || other_joined) && !physical[h] && !bad[h];
    assign put[h]=record && !nonleaf[h];
    assign remember[h]=record && nonleaf[h];
    assign terminal[h]=sample[h] && !retry[h] && (physical[h] || bad[h] || !nonleaf[h]);
  end

  function automatic result_t complete(query_t q,entry_t e,logic error,invalid);
    if(error || invalid) return reject(q,error);
    return resolve(q,e,0);
  endfunction

  always_ff @(posedge clk_i) begin
    if(!rst_ni) begin
      turn<=0;generation<=0;abandoned<=0;wrapped<=0;global_seen<=0;
      pmu<='0;result<='0;req<='0;
      for(int h=0;h<2;h++) begin state[h]<=FREE;level[h]<=0;snapshot[h]<=0;address[h]<=0;end
    end else begin
      if(flush) generation<=generation+1;
      if(|grant) turn<=grant[0];
      for(int h=0;h<2;h++) begin
        if(flush && &generation) wrapped[h]<=1;
        if(kill[h] && state[h]!=FREE) abandoned[h]<=1;
        case(state[h])
          FREE: if(grant[h]) begin
            req[h]<=lookup[h];abandoned[h]<=0;wrapped[h]<=0;
            snapshot[h]<=generation;
            state[h]<=RESULT;
            if(lookup[h].priv==3 || lookup[h].satp[63:60]==0)
              result[h]<=resolve(lookup[h],'0,1);
            else if(lookup[h].va[63:39]!={25{lookup[h].va[38]}} || lookup[h].satp[63:60]!=8)
              result[h]<=reject(lookup[h],0);
            else if(hit[h]) begin
              result[h]<=resolve(lookup[h],leaf[h],0);
              pmu[h].hits<=pmu[h].hits+1;
            end else if(lookup[h].hint) begin
              result[h]<=reject(lookup[h],0);
              pmu[h].blocked<=pmu[h].blocked+1;
            end else if(can_join[h]) begin
              state[h]<=JOINED;
              pmu[h].merged<=pmu[h].merged+1;
            end else begin
              state[h]<=OFFER;
              pmu[h].starts<=pmu[h].starts+1;
              if(pwc_hit[h]) begin
                pmu[h].prefixes<=pmu[h].prefixes+1;
                level[h]<=prefix[h].level-1'b1;
                global_seen[h]<=prefix[h].flags[5];
                address[h]<=pte_address(prefix[h].ppn,prefix[h].level==2 ?
                                      lookup[h].va[29:21] : lookup[h].va[20:12]);
              end else begin
                level[h]<=2;global_seen[h]<=0;
                address[h]<=pte_address(lookup[h].satp[43:0],lookup[h].va[38:30]);
              end
            end
          end
          OFFER,WAIT_PTE: begin
            if(state[h]==OFFER && in_i[h].accepted && !in_i[h].denied) begin
              state[h]<=WAIT_PTE;
              pmu[h].reads<=pmu[h].reads+1;
            end
            if(sample[h]) begin
              if(!live[h] && (state[1-h]!=JOINED || kill[1-h])) state[h]<=FREE;
              else if(retry[h]) begin
                state[h]<=OFFER;level[h]<=2;global_seen[h]<=0;wrapped[h]<=0;
                address[h]<=pte_address(req[h].satp[43:0],req[h].va[38:30]);
                snapshot[h]<=generation+32'(flush);
                pmu[h].restarts<=pmu[h].restarts+1;
              end else if(terminal[h]) begin
                state[h]<=live[h] ? RESULT : FREE;
                result[h]<=complete(req[h],fill[h],physical[h],bad[h]);
                if(put[h] && level[h]!=0) pmu[h].large_pages<=pmu[h].large_pages+1;
              end else begin
                state[h]<=OFFER;level[h]<=level[h]-1'b1;global_seen[h]<=fill[h].flags[5];
                address[h]<=pte_address(fill[h].ppn,level[h]==2 ? req[h].va[29:21] : req[h].va[20:12]);
              end
            end
          end
          JOINED: begin
            if(kill[h]) state[h]<=FREE;
            else if(terminal[1-h]) begin
              state[h]<=RESULT;
              result[h]<=complete(req[h],fill[1-h],physical[1-h],bad[1-h]);
            end
          end
          RESULT: begin
            if(kill[h]) state[h]<=FREE;
            else if(flush && req[h].priv!=3 && req[h].satp[63:60]==8 &&
                    req[h].va[63:39]=={25{req[h].va[38]}}) begin
              if(req[h].hint) result[h]<=reject(req[h],0);
              else begin
                state[h]<=OFFER;level[h]<=2;global_seen[h]<=0;wrapped[h]<=0;
                address[h]<=pte_address(req[h].satp[43:0],req[h].va[38:30]);
                snapshot[h]<=generation+1;pmu[h].restarts<=pmu[h].restarts+1;
              end
            end else if(!flush && in_i[h].take) state[h]<=FREE;
          end
          default:state[h]<=FREE;
        endcase
      end
    end
  end
endmodule
