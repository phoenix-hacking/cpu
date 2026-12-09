`timescale 1ns/1ps
package cpu15_reset_cov_pkg;
  localparam int RESET_POINTS=24;
  class cpu15_reset_coverage;
    bit hit[RESET_POINTS];
    covergroup reset_cg with function sample(int kind);
      checked_reset: coverpoint kind {
        bins actual_head_entry={0};bins committed_integer_checkpoint={1};
        bins committed_fp_checkpoint={2};bins checkpoint_acknowledged={3};
        bins temporary_store_executed={4};bins independent_prefetch_owned={5};
        bins genuine_prefetch_buffered={6};bins reset_during_explore={7};
        bins live_response_blocks_reset={8};bins canceled_prefetch_drained={9};
        bins canceled_fill_suppressed={10};bins actual_checkpoint_restored={11};
        bins trigger_outlives_restore={12};bins local_reset_after_complete_drain={13};
        bins warm_epoch_advanced={14};bins committed_memory_preserved={15};
        bins integer_state_cleared={16};bins fp_state_cleared={17};
        bins instruction_count_cleared={18};bins post_reset_architecture={19};
        bins post_reset_fp_execution={20};bins post_reset_coherent_stores={21};
        bins full_owner_changes_epoch={22};bins post_reset_quiescence={23};
        illegal_bins invalid=default;
      }
    endgroup
    function new();reset_cg=new();endfunction
    function void note(int kind);hit[kind]=1;reset_cg.sample(kind);endfunction
    function int hits();int count=0;foreach(hit[n])count+=int'(hit[n]);return count;endfunction
  endclass
endpackage
