`timescale 1ns/1ps
// The oracle stores architectural bytes independently of the DUT's
// physical arrays. Queued hints are tracked by physical line, not slot.
module cpu20_monitor(
  input bit clk,rst_n,flush,service,input cpu20_pkg::config_t cfg,
  input logic [2:0] valid,grant,input cpu20_pkg::req_t [2:0] requests,
  input cpu20_pkg::hint_t hint,input cpu20_pkg::event_t ev,input cpu20_pkg::pmu_t pmu,
  input cpu20_pkg::ages_t ages,input cpu20_pkg::meta_t [3:0] meta,
  input logic [15:0][1:0] counters,input logic [1:0] pending
);
  import cpu20_pkg::*;
  bit [127:0] image[16];
  meta_t lines[4];
  int priority_value[4],confidence[16];
  bit [15:0] waiting,group_id,ghost;
  int kind[16],issued_at[16];
  bit [7:0] version[16];
  pmu_t count;
  int turn,checks,cycles,engines[4],writes,atomics,invalidations;
  int training_cells[32],access_cells[48],cold[2];
  bit [15:0] trained,previous_msb;
  function automatic int key(meta_t line);
    return int'({line.domain,line.signature[2:0]});
  endfunction
  always @(posedge clk) begin : model
    req_t q;
    meta_t victim;
    bit [3:0] legal;
    bit found,install,remove,train_now,late,useful,unused,pollution;
    int w,id,source,n,limit,idx,level,occupancy,cancel,selected,peers,mode;
    if(!rst_n) begin
      waiting=0;count='0;turn=0;ghost=0;trained=0;
      for(int j=0;j<16;j++) begin image[j]=0;confidence[j]=1; end
      for(int j=0;j<4;j++) begin lines[j]='0;priority_value[j]=0;end
    end else begin
      cycles++;
      if(count!=pmu) $fatal(1,"A20_PMU cycle=%0d expected=%h got=%h",cycles,count,pmu);
      if($countones(waiting)!=$countones(pending)) $fatal(1,"A20_PENDING");
      for(int j=0;j<16;j++) if(confidence[j]!=int'(counters[j])) $fatal(1,"A20_SHIP");
      for(int j=0;j<4;j++) begin
        if(meta[j]!=lines[j]) $fatal(1,"A20_METADATA cycle=%d way=%d",cycles,j);
        if(priority_value[j]!=int'(ages[j])) $fatal(1,"A20_AGE");
      end
      selected=-1;
      for(int j=0;j<3;j++) if(selected<0 && valid[(turn+j)%3]) selected=(turn+j)%3;
      q='0;
      if(selected>=0) begin
        if(grant!=(3'd1<<selected) || !ev.valid || ev.prefetch) $fatal(1,"A20_RESERVATION");
        turn=(selected+1)%3;
        q=requests[selected];
      end else if(grant!=0) $fatal(1,"A20_PHANTOM");
      cancel=0;late=0;
      for(int j=0;j<16;j++) if(waiting[j]) begin
        if(flush || cfg.version!=version[j] || !cfg.engines[kind[j]] ||
           !cfg.normal[group_id[j]][j] || !cfg.readable[group_id[j]][j] ||
           (cfg.partitioned && cfg.quota0==(group_id[j] ? 4 : 0))) begin
          waiting[j]=0;cancel++;
        end else if(selected>=0 && int'(q.tag)==j) begin
          waiting[j]=0;
          if(selected==0 && !q.invalidate) late=1; else cancel++;
        end
      end
      if(late!=ev.late || int'(ev.canceled)!=cancel) $fatal(1,"A20_FEEDBACK");
      count.late+=int'(late);
      count.canceled+=cancel;
      if(selected<0) begin
        if(ev.valid!=(service && waiting!=0) || ev.prefetch!=ev.valid) $fatal(1,"A20_FILL");
        if(ev.valid) begin
          if(!waiting[ev.tag] || cycles<=issued_at[ev.tag]) $fatal(1,"A20_STALE_FILL");
          q.tag=ev.tag;q.domain=group_id[ev.tag];
          waiting[ev.tag]=0;
          count.installed++;
        end
      end
      if(ev.issued) begin
        if(waiting[ev.candidate] || $countones(waiting)>=2 || flush || !cfg.engines[ev.producer])
          $fatal(1,"A20_ISSUE");
        if(ev.producer==3) begin
          // External candidate ownership is checked in the driver.
          group_id[ev.candidate]=hint.domain;
        end else group_id[ev.candidate]=q.domain;
        if(!cfg.normal[group_id[ev.candidate]][ev.candidate] ||
           !cfg.readable[group_id[ev.candidate]][ev.candidate]) $fatal(1,"A20_PERMISSIONS");
        waiting[ev.candidate]=1;
        version[ev.candidate]=cfg.version;
        issued_at[ev.candidate]=cycles;
        kind[ev.candidate]=int'(ev.producer);
        engines[ev.producer]++;
        count.issued++;
      end
      if(ev.duplicate) count.duplicates++;
      if(ev.blocked) count.throttled++;
      if(ev.unsafe_hint) count.unsafe_hints++;
      if(ev.valid) begin
        id=int'(q.tag);w=-1;n=0;occupancy=0;
        if(ev.tag!=q.tag || image[id]!=ev.old_data) $fatal(1,"A20_DATA cycle=%0d tag=%0d",cycles,id);
        for(int j=0;j<4;j++) if(lines[j].valid) begin
          occupancy++;
          if(lines[j].domain==q.domain) n++;
          if(lines[j].tag==q.tag) w=j;
        end
        found=w>=0;
        if(ev.prefetch && found) $fatal(1,"A20_DUPLICATE_FILL");
        if(!ev.prefetch) begin
          mode=q.invalidate ? 2 : found ? 0 : 1;
          if(occupancy==0) cold[int'(q.invalidate)]++;
          // Hits and invalidations sample only the addressed resident.
          // On a miss, every resident participates in the pre-aging set.
          for(int j=0;j<4;j++) if(lines[j].valid && (mode==1 || j==w)) begin
            peers=0;
            for(int k=0;k<4;k++) if(lines[k].valid && priority_value[k]==priority_value[j]) peers++;
            access_cells[12*priority_value[j]+4*mode+2*int'(peers>1)+int'(occupancy==4)]++;
          end
        end
        limit=q.domain ? 4-int'(cfg.quota0) : int'(cfg.quota0);
        install=!found && !q.invalidate && (!cfg.partitioned || limit>0);
        if(install) begin
          for(int j=0;j<4;j++) begin
            legal[j]=!cfg.partitioned || (n>=limit ? lines[j].valid && lines[j].domain==q.domain :
                                                     !lines[j].valid || lines[j].domain!=q.domain);
            if(legal[j] && !lines[j].valid && w<0) w=j;
          end
          for(int r=0;r<4 && w<0;r++) begin
            for(int j=0;j<4;j++) if(legal[j] && priority_value[j]==3 && w<0) w=j;
            if(w<0) for(int j=0;j<4;j++) if(legal[j]) priority_value[j]++;
          end
          if(w<0) $fatal(1,"A20_NO_WAY");
        end
        if(ev.hit!=found || ev.allocate!=install || (w>=0 && w!=int'(ev.way))) $fatal(1,"A20_VICTIM");
        victim='0;
        if(w>=0) victim=lines[w];
        remove=victim.valid && (q.invalidate || install);
        train_now=remove && install && cfg.ship && victim.train;
        if(ev.evict!=remove || ev.writeback!=(remove && victim.dirty) ||
           (remove && victim.tag!=ev.victim) || ev.training!=train_now) $fatal(1,"A20_REMOVAL");
        if(remove && victim.dirty) count.writebacks++;
        if(train_now) begin
          idx=key(victim);
          level=confidence[idx];
          training_cells[8*level+4*int'(victim.reused)+2*int'(trained[idx] &&
                         previous_msb[idx]!=victim.signature[3])+int'(victim.domain)]++;
          trained[idx]=1;
          previous_msb[idx]=victim.signature[3];
          count.trained++;
        end
        useful=found && !q.invalidate && victim.prefetched;
        unused=remove && victim.prefetched;
        pollution=!ev.prefetch && !q.invalidate && !found && ghost[id];
        if({ev.useful,ev.unused,ev.pollution}!={useful,unused,pollution}) $fatal(1,"A20_ATTRIBUTION");
        if(useful) count.useful++;
        if(unused) count.unused++;
        if(pollution) count.pollution++;
        if(ev.prefetch && remove && !victim.prefetched) ghost[victim.tag]=1;
        ghost[id]=0;
        if(q.invalidate) begin
          invalidations++;
          if(found) begin lines[w]='0;priority_value[w]=0;end
        end else begin
          if(!ev.prefetch) begin
            count.accesses++;
            if(found) count.hits++;
            if(!found && !install) count.bypasses++;
          end
          if(q.add) begin
            atomics++;
            if(q.upper) image[id][127:64]+=q.data[127:64];
            else image[id][63:0]+=q.data[63:0];
          end else begin
            if(|q.mask) writes++;
            for(int b=0;b<16;b++) if(q.mask[b]) image[id][8*b+:8]=q.data[8*b+:8];
          end
          if(install) begin
            lines[w]='0;
            lines[w].valid=1;lines[w].dirty=q.mask!=0;lines[w].domain=q.domain;
            lines[w].tag=q.tag;lines[w].signature=q.signature;lines[w].train=cfg.ship && !ev.prefetch;
            lines[w].prefetched=ev.prefetch;
            priority_value[w]=(ev.prefetch || (cfg.ship && confidence[key(lines[w])]==0)) ? 3 : 2;
          end else if(found) begin
            lines[w].reused=1;lines[w].prefetched=0;priority_value[w]=0;
            if(q.mask!=0) lines[w].dirty=1;
          end
        end
        if(train_now) begin
          if(victim.reused) confidence[idx]=level<3 ? level+1 : 3;
          else confidence[idx]=level>0 ? level-1 : 0;
        end
        checks++;
      end
      if(count.issued!=count.installed+count.late+count.canceled+$countones(waiting))
        $fatal(1,"A20_CONSERVATION");
    end
  end
endmodule
