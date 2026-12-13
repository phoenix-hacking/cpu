  // Bit m of a mask is bit b of the Hamming position for payload m.
  // Reduction XOR lets synthesis build a balanced tree per check.
  function automatic logic [6:0] parallel_checks(input logic [63:0] d);
    begin
      parallel_checks[0]=^(d & 64'hab55555556aaad5b);
      parallel_checks[1]=^(d & 64'hcd9999999b33366d);
      parallel_checks[2]=^(d & 64'hf1e1e1e1e3c3c78e);
      parallel_checks[3]=^(d & 64'h01fe01fe03fc07f0);
      parallel_checks[4]=^(d & 64'h01fffe0003fff800);
      parallel_checks[5]=^(d & 64'h01fffffffc000000);
      parallel_checks[6]=^(d & 64'hfe00000000000000);
    end
  endfunction
