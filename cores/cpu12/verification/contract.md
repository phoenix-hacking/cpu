# CPU12 verification contract

The implemented architectural, transport, ownership, predictor, prefetch and reset
contract is in [interface.md](interface.md). Public event semantics and monitor
ordering are in [events.md](events.md). The complete scenario obligations remain
in [verification.md](../verification.md), with per-requirement executed evidence
and explicit gaps in [requirements.json](requirements.json).

A successful unit marker proves its stated checks and closed cells. It does not
implicitly close a broader curriculum cross, substitute for inherited full-core
and coherent-platform suites, or establish an unexecuted formal property. The
shared UVM scoreboard checks the architectural trace independently of predictor
correctness; the standalone predictor/table reference and FTQ ownership ledger
check the unique microarchitectural behavior.
