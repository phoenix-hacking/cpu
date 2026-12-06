`timescale 1ns/1ps
package cpu06_litmus_pkg;
  // Bounded, named two-location tests, not a general RVWMO execution solver.
  // Inputs are the two observed Boolean register results. Ordered variants
  // include the needed full fences (or equivalent acquire/release relations).
  typedef enum logic [1:0] {STORE_BUFFERING,MESSAGE_PASSING,LOAD_BUFFERING,
                            SAME_ADDRESS_READS} litmus_t;
  function automatic bit allowed(input litmus_t test_kind,input bit ordered,
                                  input bit first,input bit second);
    case(test_kind)
      STORE_BUFFERING: return !ordered || first || second;
      MESSAGE_PASSING: return !ordered || !first || second;
      LOAD_BUFFERING: return !ordered || !first || !second;
      SAME_ADDRESS_READS: return !first || second;
      default: return 0;
    endcase
  endfunction
endpackage
