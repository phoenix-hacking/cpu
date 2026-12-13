`timescale 1ns/1ps
module cpu20_policy_tb;
  import cpu20_pkg::*;
  logic [3:0] valid,owners,eligible;
  logic domain;
  logic [2:0] quota;
  logic [1:0] victim;
  ages_t ages,aged;
  logic [63:0] base,result;
  logic signed [64:0] delta;
  logic normal,allow,current,safe;
  cpu20_partition partition(.partitioned_i(1'b1),.domain_i(domain),.quota0_i(quota),
    .valid_i(valid),.owners_i(owners),.eligible_o(eligible));
  cpu20_rrip rrip(.valid_i(valid),.eligible_i(eligible),.ages_i(ages),.victim_o(victim),.aged_o(aged));
  cpu20_guard guard(.address_i(base),.delta_i(delta),.readable_i(allow),.normal_i(normal),
    .current_i(current),.address_o(result),.safe_o(safe));
  int guard_bins[56];
  initial begin
    int ways,limit,n,checks,edges,region;
    logic [3:0] legal;
    ages_t ref_age;
    for(int state_id=0;state_id<512;state_id++) begin
      {domain,owners,valid}=9'(state_id);
      ways=0;
      for(int i=0;i<4;i++) if(valid[i] && owners[i]==domain) ways++;
      for(int split=0;split<=4;split++) begin
        quota=3'(split);
        limit=domain ? 4-split : split;
        for(int i=0;i<4;i++) begin
          if(limit==0) legal[i]=0;
          else if(ways<limit) legal[i]=!valid[i] || owners[i]!=domain;
          else legal[i]=valid[i] && owners[i]==domain;
        end
        for(int code=0;code<256;code++) begin
          ages=ages_t'(code);
          #1;
          if(eligible!=legal) $fatal(1,"A20_PARTITION");
          ref_age=ages;n=-1;
          for(int i=0;i<4;i++) if(legal[i] && !valid[i] && n<0) n=i;
          for(int round=0;round<4 && n<0 && |legal;round++) begin
            for(int i=0;i<4;i++) if(legal[i] && n<0 && ref_age[i]==3) n=i;
            if(n<0) for(int i=0;i<4;i++) if(legal[i]) ref_age[i]++;
          end
          if(aged!=ref_age || (n>=0 && int'(victim)!=n)) $fatal(1,"A20_RRIP");
          checks++;
        end
      end
    end
    for(int page=0;page<3;page++) for(int t=0;t<16;t++) begin
      base=(page==0 ? 64'b0 : page==1 ? 64'h80001000 : 64'hfffffffffffff000)+64'(t)*256;
      for(int step=-16;step<=16;step++) for(int flags=0;flags<8;flags++) begin
        delta=65'(step)*256;
        {current,normal,allow}=3'(flags);
        #1;
        if(safe!=(flags==7 && step!=0 && t+step>=0 && t+step<16) ||
           (safe && result!=base+64'(step)*256)) $fatal(1,"A20_GUARD");
        // Seven reachable cases. Overflow necessarily crosses a page,
        // and zero stride cannot change either address or page.
        region=0;
        if(step>0) region=t+step<16 ? 1 : page==2 ? 3 : 2;
        if(step<0) region=t+step>=0 ? 4 : page==0 ? 6 : 5;
        guard_bins[8*region+flags]++;
        edges++;
      end
    end
    for(int i=0;i<56;i++) begin
      if(guard_bins[i]==0) $fatal(1,"A20_EMPTY_GUARD");
      if($test$plusargs("CELLS")) $display("A20_CELL guard_%0d %0d",i,guard_bins[i]);
    end
    $display("A20_POLICY states=%0d guard=%0d",checks,edges);
    $finish;
  end
endmodule
