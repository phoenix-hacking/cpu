# CPU15 architecture sign-off scope

The normative [CPU15 verification plan](../../verification.md) and [requirement register](../requirements.json) are unchanged. The stage is about value prediction and runahead without changing architectural behavior. The acceptance package needs source-bound, reachable scenario crosses; independent retirement, memory-order and ownership checks; exact checker negatives; a bounded recovery/progress argument under stated memory fairness; measured ablations; and the inherited regressions and assessment workloads.

The plan calls for cumulative Linux/VM workloads appropriate to the stage. It does not specify a full Linux userspace boot on both harts as a condition of architectural graduation. Keep the inherited privilege, translation and coherent execution evidence in the architecture audit. Keep a separately verified full Linux boot as an integration result, if obtained, without letting it substitute for the scenario/proof evidence or prevent recording those architectural results.

The [progress ledger](remaining.json) retains all thirteen open requirements. Existing finite campaign passes, real two-hart kernel execution, and an exact source merge rehearsal do not by themselves close the stage. Physical implementation sign-off is out of scope.
