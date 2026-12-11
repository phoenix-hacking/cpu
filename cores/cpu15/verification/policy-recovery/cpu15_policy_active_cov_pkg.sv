`timescale 1ns/1ps
package cpu15_policy_active_cov_pkg;
  localparam int ACTIVE_POINTS=26;
  class cpu15_policy_active_coverage;
    bit hit[ACTIVE_POINTS];
    covergroup active_cg with function sample(int event_id);
      checked_event: coverpoint event_id {
        bins prediction_admitted={0};bins real_consumer={1};bins nonzero_policy={2};
        bins held_response_blocks_reset={3};bins matching_validation_during_warm={4};
        bins mismatch_validation_during_warm={5};bins value_replay_during_warm={6};
        bins younger_branch_recovery_while_prediction={7};bins prediction_owner_changes_epoch={8};
        bins actual_storage_reset={9};bins complete_owner_drain={10};bins software_policy_reset={11};
        bins old_duplicate_while_prediction_live={12};bins exact_stale_increment={13};
        bins duplicate_delayed_two_warm_epochs={14};bins fresh_owner_survives_duplicate={15};
        bins final_architectural_oracle={16};bins coherent_store_authorized={17};
        bins matching_profile={18};bins mismatching_profile={19};bins warm_epoch_one={20};
        bins warm_epoch_two={21};bins final_epoch_two={22};bins full_profile_product={23};
        bins wrong_path_never_retires={24};bins prediction_runahead_exclusion={25};
        illegal_bins invalid=default;
      }
    endgroup
    function new();active_cg=new();endfunction
    function void note(int event_id);hit[event_id]=1;active_cg.sample(event_id);endfunction
    function int hits();int count=0;foreach(hit[n])count+=int'(hit[n]);return count;endfunction
  endclass
endpackage
