`timescale 1ns/1ps
package cpu15_policy_runahead_cov_pkg;
  localparam int CASES=3,MECHANISMS=7,REQUIRED_POINTS=CASES+MECHANISMS;
  class cpu15_policy_runahead_coverage;
    bit case_hit[CASES],mechanism_hit[MECHANISMS];
    covergroup cases_cg with function sample(int kind);
      completed_case: coverpoint kind {
        bins software_disabled={0};bins software_enabled={1};bins external_hard_cap={2};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup mechanisms_cg with function sample(int kind);
      checked_mechanism: coverpoint kind {
        bins committed_software_write={0};bins committed_policy_matches_reference={1};
        bins software_disabled_zero_entry={2};bins external_cap_zero_entry={3};
        bins enabled_checkpoint_domain_owner={4};bins exact_restore_and_fresh_retry={5};
        bins complete_enabled_hardcap_trace_equal={6};illegal_bins invalid=default;
      }
    endgroup
    function new();cases_cg=new();mechanisms_cg=new();endfunction
    function void note_case(int n);case_hit[n]=1;cases_cg.sample(n);endfunction
    function void note_mechanism(int n);mechanism_hit[n]=1;mechanisms_cg.sample(n);endfunction
    function int hits();
      int count=0;
      foreach(case_hit[n])count+=int'(case_hit[n]);
      foreach(mechanism_hit[n])count+=int'(mechanism_hit[n]);
      return count;
    endfunction
  endclass
endpackage
