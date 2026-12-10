`timescale 1ns/1ps
package cpu15_trigger_cov_pkg;
  localparam int CASES=16,MECHANISMS=24,TRANSPORTS=18,PREDICTIONS=4;
  localparam int REQUIRED_POINTS=CASES+MECHANISMS+TRANSPORTS+PREDICTIONS;
  class cpu15_trigger_coverage;
    bit case_hit[CASES],mechanism_hit[MECHANISMS],transport_hit[TRANSPORTS],prediction_hit[PREDICTIONS];
    covergroup cases_cg with function sample(int kind);
      completed_case: coverpoint kind {
        bins baseline={0};bins prediction_only={1};bins runahead_only={2};bins combined={3};
        bins trigger_in_entry={4};bins restore_before_trigger={5};bins coherent_stale_fill={6};
        bins trigger_on_restore={7};
        bins entry_short={8};bins explore_short={9};bins drain_short={10};bins restore_short={11};
        bins entry_delayed={12};bins explore_delayed={13};bins drain_delayed={14};bins restore_delayed={15};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup mechanisms_cg with function sample(int kind);
      checked_mechanism: coverpoint kind {
        bins head_entry={0};bins actual_checkpoint={1};bins tagged_acknowledgement={2};
        bins poison_depth_one={3};bins poison_depth_two={4};bins poison_depth_many={5};
        bins poisoned_branch={6};bins poisoned_address={7};
        bins independent_prefetch_a={8};bins independent_prefetch_b={9};
        bins partial_forward={10};bins full_forward={11};bins signed_byte={12};bins unsigned_byte={13};
        bins poisoned_overwrite={14};bins temporary_eviction={15};bins evicted_fallback_blocked={16};
        bins known_branch={17};bins jump={18};bins zero_exploratory_stores={19};
        bins actual_restore={20};bins architectural_retry={21};bins actual_cache_fill={22};
        bins stale_fill_rejected={23};illegal_bins invalid=default;
      }
    endgroup
    covergroup transport_cg with function sample(int kind);
      checked_transport: coverpoint kind {
        bins fetch_while_trigger_waits={0};bins prefetch_while_trigger_waits={1};
        bins two_exploration_owners={2};bins genuine_response_reordered={3};
        bins stable_held_request={4};bins drain_waits_for_real_response={5};
        bins late_trigger_after_restore={6};bins entry_return_prevents_exploration={7};
        bins coherent_peer_write={8};bins trigger_restore_coincidence={9};
        bins physical_entry={10};bins physical_explore={11};bins physical_drain={12};bins physical_restore={13};
        bins notified_entry={14};bins notified_explore={15};bins notified_drain={16};bins restore_notification_suppressed={17};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup prediction_cg with function sample(int kind);
      checked_prediction: coverpoint kind {
        bins real_prediction={0};bins early_consumer={1};bins precise_replay={2};bins actual_retry={3};
        illegal_bins invalid=default;
      }
    endgroup
    function new();cases_cg=new();mechanisms_cg=new();transport_cg=new();prediction_cg=new();endfunction
    function void note_case(int n);case_hit[n]=1;cases_cg.sample(n);endfunction
    function void note_mechanism(int n);mechanism_hit[n]=1;mechanisms_cg.sample(n);endfunction
    function void note_transport(int n);transport_hit[n]=1;transport_cg.sample(n);endfunction
    function void note_prediction(int n);prediction_hit[n]=1;prediction_cg.sample(n);endfunction
    function int hits();
      int count=0;
      foreach(case_hit[n])count+=int'(case_hit[n]);
      foreach(mechanism_hit[n])count+=int'(mechanism_hit[n]);
      foreach(transport_hit[n])count+=int'(transport_hit[n]);
      foreach(prediction_hit[n])count+=int'(prediction_hit[n]);
      return count;
    endfunction
  endclass
endpackage
