`timescale 1ns/1ps
package cpu15_policy_cov_pkg;
  localparam int REQUIRED_POINTS=26;
  class cpu15_policy_coverage;
    bit case_hit[10],form_hit[8],mechanism_hit[10];
    covergroup cases_cg with function sample(int kind);
      completed: coverpoint kind {
        bins csr_forms={0};bins labels_collide={1};bins dynamic_value_control={2};
        bins u_read_denied={3};bins u_write_denied={4};bins s_read_denied={5};bins s_write_denied={6};
        bins effective_mprv={7};bins external_cap={8};bins max_label={9};illegal_bins invalid=default;
      }
    endgroup
    covergroup forms_cg with function sample(int kind);
      committed: coverpoint kind {
        bins csrrw={1};bins csrrs={2};bins csrrc={3};bins csrrwi={5};bins csrrsi={6};bins csrrci={7};
        illegal_bins invalid=default;
      }
    endgroup
    covergroup mechanisms_cg with function sample(int kind);
      checked: coverpoint kind {
        bins delayed_commit={0};bins denied_access={1};bins readonly_zero={2};bins write_x0={3};
        bins domain_training={4};bins mprv_user={5};bins retrain_after_enable={6};bins external_hardcap={7};
        bins admitted_prediction={8};bins colliding_domain_labels={9};illegal_bins invalid=default;
      }
    endgroup
    function new();cases_cg=new();forms_cg=new();mechanisms_cg=new();endfunction
    function void note_case(int k);case_hit[k]=1;cases_cg.sample(k);endfunction
    function void note_form(int k);form_hit[k]=1;forms_cg.sample(k);endfunction
    function void note_mechanism(int k);mechanism_hit[k]=1;mechanisms_cg.sample(k);endfunction
    function int hits();int n=0;foreach(case_hit[k])n+=int'(case_hit[k]);foreach(form_hit[k])n+=int'(form_hit[k]);
      foreach(mechanism_hit[k])n+=int'(mechanism_hit[k]);return n;endfunction
  endclass
endpackage
