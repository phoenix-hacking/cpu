`timescale 1ns/1ps
package cpu15_guard_cov_pkg;
  localparam int GUARD_POINTS=24;
  class cpu15_guard_coverage;
    bit hit[GUARD_POINTS];
    covergroup ownership_cg with function sample(int kind);
      checked_behavior: coverpoint kind {
        bins delayed_return={0}; bins immediate_return={1};
        bins immediate_return_held={2}; bins full_capacity={3};
        bins reverse_returns={4}; bins old_return_new_request={5};
        bins stale_while_consumer_blocked={6}; bins duplicate_return={7};
        bins held_request={8}; bins held_response={9};
        bins warm_reset_drain={10}; bins reset_waits_for_owners={11};
        bins warm_reset_complete={12}; bins quiesce_resume={13};
        bins tag_exhaustion={14}; bins provider_epoch_recycle={15};
        bins late_response_after_warm_reset={16}; bins concurrent_owners={17};
        bins reorder_stall_stress={18}; bins occupied_reset_barrier={19};
        bins coherent_reset_barrier={20}; bins held_recycle_ack={21};
        bins full_capacity_return_bubble={22}; bins unsolicited_fresh_tag={23};
        illegal_bins invalid=default;
      }
    endgroup
    function new();ownership_cg=new();endfunction
    function void note(int kind);hit[kind]=1;ownership_cg.sample(kind);endfunction
    function int hits();int n=0;foreach(hit[i])n+=int'(hit[i]);return n;endfunction
  endclass
endpackage
