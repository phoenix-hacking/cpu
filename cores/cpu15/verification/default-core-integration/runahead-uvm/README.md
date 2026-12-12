# Architectural UVM runahead, poison and warm-reset witness

The production-named six-wide release candidate runs six warm-reset placements under each of two seeds. An actual poisoned trigger propagates through an ALU and dependent pointer to a load; the fixture suppresses external traffic for the poisoned address and checks that a known independent prefetch is accepted. Temporary store effects remain local to runahead. On restart, the checked architectural load sees the original coherent value. A passive Accellera UVM monitor/scoreboard observes the live execution, paired with the independent retirement and physical-ownership oracles in the fixture.

The archived logs preserve result lines while redacting build paths and stripping trailing whitespace. Replay is optional: use the pinned release candidate, copy this evidence directory to its repository-relative location, and run its reproduce script with the same UVM source and compatible Verilator. Run verify.py on the archived logs to check result shape without repeating a simulation.

This is a six-wide finite witness for V005/V006, not all poison byte histories, every configuration, or stage sign-off.
