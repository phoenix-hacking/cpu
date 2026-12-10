`timescale 1ns/1ps
package cpu15_control_cov_pkg;
  localparam int REQUIRED_POINTS=24;
  class cpu15_control_coverage;
    bit case_hit[14],mechanism_hit[10];
    covergroup cases_cg with function sample(int kind);
      completed: coverpoint kind {
        bins fence_disabled={0};bins fence_enabled={1};bins fencei_disabled={2};bins fencei_enabled={3};
        bins sfence_disabled={4};bins sfence_enabled={5};bins satp_disabled={6};bins satp_enabled={7};
        bins mret_disabled={8};bins mret_enabled={9};bins trap_disabled={10};bins trap_enabled={11};
        bins sret_disabled={12};bins sret_enabled={13};illegal_bins invalid=default;
      }
    endgroup
    covergroup mechanisms_cg with function sample(int kind);
      checked: coverpoint kind {
        bins committed_prediction={0};bins real_consumer={1};bins plain_fence_retains={2};bins boundary_flush={3};
        bins first_lookup_cold={4};bins postboundary_training={5};bins m_to_u={6};bins m_to_s={7};
        bins ecall_trap={8};bins disabled_no_activity={9};illegal_bins invalid=default;
      }
    endgroup
    function new();cases_cg=new();mechanisms_cg=new();endfunction
    function void note_case(int k);case_hit[k]=1;cases_cg.sample(k);endfunction
    function void note_mechanism(int k);mechanism_hit[k]=1;mechanisms_cg.sample(k);endfunction
    function int hits();int n=0;foreach(case_hit[k])n+=int'(case_hit[k]);foreach(mechanism_hit[k])n+=int'(mechanism_hit[k]);return n;endfunction
  endclass
endpackage
