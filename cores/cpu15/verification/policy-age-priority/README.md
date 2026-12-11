# CPU15 same-cycle recovery age priority

The actual six-wide centralized policy core passed six cases across seeds 1
and 42, each with three warm epochs. A real dependent branch consumed the
predicted value and arrived as an eligible younger mispredict candidate on
the same edge as an older, registered load replay request. The physical
load's wrong value was independently validated one cycle earlier. The
older replay won inclusively at the producer PC in all six cases, and the
younger branch and other younger results could not make durable writes.

The test holds public writeback closed while the actual branch completion
and true-load response reach the completion buffer. It releases the hold
when replay is requested, with the runtime write-port limit kept constant.
The fixture observes provisional arbitration and durable acceptance
without driving either signal. The architectural oracle and coherent-store
guard then validate the restarted execution (168 retirement records
across both seeds). Four real warm reset boundaries and six rejected old
responses are also observed in this scoped fixture.

From repository root, with the pinned Verilator available:

    bash cores/cpu15/verification/policy-age-priority/reproduce.sh /path/to/output

To recheck the existing logs without executing RTL again:

    python3 cores/cpu15/verification/policy-age-priority/verify-branch-validation.py cores/cpu15/verification/policy-age-priority

[Receipt](receipt.json) binds source order, the observed binary, logs and
native coverage file hashes. Coverage totals are not treated as completion
of other recovery scenarios. This is the inclusive producer-replay path,
not selective replay, and does not close trap/IRQ/trigger co-occurrence,
identity rollover, wider configuration products or CPU15 graduation.
