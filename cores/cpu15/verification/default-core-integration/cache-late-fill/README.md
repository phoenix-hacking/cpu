# CPU15 full-core late runahead fill with an outstanding ordinary demand

This uses the actual CPU15 policy release candidate. Four mechanism
configurations execute the same program. The ordinary root response is
held for 600 cycles by a finite coherent provider, but its same-address
exploratory read has a separate accepted physical ID and can return.
Production RTL and coherence logic are not changed; only the test's
response scheduler uses the accepted ordinary root's ID to distinguish
the two responses.

The monitor independently matches both owners and requires the speculative
fill to be accepted while the earlier ordinary demand is physically
outstanding. A second, conflicting exploratory fill leaves that first
fill not useful later, so it contributes to the existing late-fill metric,
rather than merely to an overlap count. The architectural branch skips
both exploratory data loads. All four variants are compared against the
independent ISA checker, including final coherent memory.

This is one directed schedule under finite ownership-preserving
backpressure, not a frequency estimate, general provider qualification,
complete cache verification or CPU15 sign-off.

Use exact candidate 6468285166334f80b05d4eead917baf05ac46f52 with
Verilator 5.054 and GCC 14.2. The sibling generator only prepares source;
the original ablation suite is not rerun.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
