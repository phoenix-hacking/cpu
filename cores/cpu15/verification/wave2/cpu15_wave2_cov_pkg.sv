`timescale 1ns/1ps
package cpu15_wave2_cov_pkg;
  // Finite native functional inventory. Callers sample only independently
  // checked public transfers or completed architectural scenarios.
  localparam int CASES=10,MECHANISMS=8,BARRIERS=4,COMPLETIONS=4,IDENTITIES=4,EXTENSIONS=12;
  localparam int REQUIRED_POINTS=CASES+MECHANISMS+BARRIERS+COMPLETIONS+IDENTITIES+EXTENSIONS;
  class cpu15_wave2_coverage;
    bit case_hit[CASES],mechanism_hit[MECHANISMS],barrier_hit[BARRIERS];
    bit completion_hit[COMPLETIONS],identity_hit[IDENTITIES],extension_hit[EXTENSIONS];
    covergroup cases_cg with function sample(int kind);
      completed_case: coverpoint kind {
        bins disabled_correct={0}; bins enabled_correct={1};
        bins disabled_changed={2}; bins enabled_mismatch={3}; bins equal_order_replay={4};
        bins disabled_branch={5}; bins enabled_branch={6};
        bins disabled_address={7}; bins enabled_address={8}; bins address_order_replay={9};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup extensions_cg with function sample(int kind);
      checked_extension: coverpoint kind {
        bins branch_issue_before_value={0}; bins branch_result_before_value={1};
        bins branch_redirect_preserves_parent={2}; bins branch_retry_true_path={3};
        bins address_agu_before_value={4}; bins address_cache_before_value={5};
        bins address_physical_before_retirement={6}; bins memory_completion_after_value={7};
        bins buffered_killed_response={8}; bins late_response_drained={9};
        bins address_retry_true_data={10}; bins child_blocked_on_revocation={11};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup mechanisms_cg with function sample(int kind);
      observed_mechanism: coverpoint kind {
        bins committed_warmup={0}; bins prediction_admitted={1};
        bins accepted_early_issue={2}; bins accepted_early_result={3};
        bins early_store_data={4}; bins validated_commit={5};
        bins mismatch_recovery={6}; bins equal_order_recovery={7};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup barriers_cg with function sample(int kind);
      checked_barrier: coverpoint kind {
        bins held_actual_after_use={0}; bins validated_commit_stall={1};
        bins wrong_store_data_not_visible={2}; bins order_commit_collision={3};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup completions_cg with function sample(int kind);
      checked_completion: coverpoint kind {
        bins correct_prediction_retired={0}; bins mismatch_retry_retired={1};
        bins order_retry_retired={2}; bins disabled_baseline={3};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup identities_cg with function sample(int kind);
      checked_identity: coverpoint kind {
        bins prediction_owner={0}; bins captured_source_owner={1};
        bins actual_value_owner={2}; bins inclusive_recovery_owners={3};
        illegal_bins invalid=default;
      }
    endgroup
    function new();
      cases_cg=new();mechanisms_cg=new();barriers_cg=new();
      completions_cg=new();identities_cg=new();extensions_cg=new();
    endfunction
    function void note_case(int kind);case_hit[kind]=1;cases_cg.sample(kind);endfunction
    function void note_mechanism(int kind);mechanism_hit[kind]=1;mechanisms_cg.sample(kind);endfunction
    function void note_barrier(int kind);barrier_hit[kind]=1;barriers_cg.sample(kind);endfunction
    function void note_completion(int kind);completion_hit[kind]=1;completions_cg.sample(kind);endfunction
    function void note_identity(int kind);identity_hit[kind]=1;identities_cg.sample(kind);endfunction
    function void note_extension(int kind);extension_hit[kind]=1;extensions_cg.sample(kind);endfunction
    function int hits();
      int total=0;
      foreach(case_hit[i])total+=int'(case_hit[i]);
      foreach(mechanism_hit[i])total+=int'(mechanism_hit[i]);
      foreach(barrier_hit[i])total+=int'(barrier_hit[i]);
      foreach(completion_hit[i])total+=int'(completion_hit[i]);
      foreach(identity_hit[i])total+=int'(identity_hit[i]);
      foreach(extension_hit[i])total+=int'(extension_hit[i]);
      return total;
    endfunction
  endclass
endpackage
