# CPU15 warm reset at RESTORE with no retained physical memory owner

This variant separates the earlier RESTORE case with a retained ordinary
trigger from a case without any accepted physical memory left. The real
ordinary trigger drains in DRAIN while exploration still owns a prefetch.
A bounded wait lets remaining traffic finish before the final prefetch is
released. The warm reset and timer are offered on the genuine RESTORE
state, only after independently checking provider outstanding is zero,
provider-accepted and returned counts agree, and adapter and exploration
occupancies are zero. The same checks are asserted at the actual edge.

The independent model checks restoration, memory retention, fresh
execution, rejection of a genuine saved old response injected after restart,
and exactly one later machine timer trap and MRET following software rearm.
"Zero outstanding" here refers to accepted physical memory ownership, not
an assertion that every private microarchitectural bit is idle.

Use the exact candidate 6468285166334f80b05d4eead917baf05ac46f52 with
Verilator 5.054 and GCC 14.2. The sibling fixtures supply source text only.
This is a bounded schedule, not complete CPU15 stage sign-off.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
