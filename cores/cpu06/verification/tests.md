# CPU6 executable verification map

The machine-readable [source and run manifest](sources.json) is the build
authority. [Generated validation](../validation.md) records the accepted
source-bound campaign when `make report CPU=6` has completed. The checks below
describe executable mechanisms; they do not mark every row of the broader
[graduation plan](../verification.md) closed.

## Run the stage

From the repository root:

```sh
make lint CPU=6
make fast-regress CPU=6 JOBS=2
make unit-test CPU=6 JOBS=2
make uvm CPU=6 TEST=cpu06_coherence_test SEED=42 JOBS=2
make uvm-regress CPU=6 JOBS=2
make regress CPU=6 JOBS=2
make coverage CPU=6
make report CPU=6
```

The same targets work from this CPU's folder without `CPU=6`. For constrained
workspaces, `CPU_BUILD_TMPDIR=/dev/shm` places disposable generated build
files in that directory. The common runner preserves the executable, source
stamps, logs and coverage databases and removes reproducible build
intermediates by default. Simulator and solver versions come from the pinned
[toolchain](../../../docs/toolchain.md).

## Independent checking layers

| Layer | DUT and stimulus | Independent checks |
|---|---|---|
| Protocol unit | Real private MSI arrays, serial fabric and shared L2; SV transaction tasks with concurrent harts | Sparse authoritative byte memory, independently decoded AMOs, reservations, all private line values, incompatible permissions, IDs, bounded progress and named litmus outcomes |
| Actual core integration | `cpu06_core`, two CPU5 harts, SV-built M/S/U program, delayed physical memory | Per-hart architectural interpreters, coherent byte ledger, serialization-to-retirement tickets, user-code/mapping signatures and required IPI/fence milestones |
| UVM protocol | Three sequencers/drivers, constrained-random data/gaps/response holds, independent class memory BFM, passive TLM monitor | Accepted-request/response ownership, independent coherence model, private permission/value invariants, functional covergroups and expected bus-error checks |
| UVM core | Same UVM memory/monitor/scoreboard with two real cores controlling the ports | Every retirement, shared-memory ordering tickets, complete old/new signatures and per-program M/S/U/IPI/fence completion gates |
| Checker negatives | Factory-overridden passive observations; legal positive traffic and unmodified DUT | Ordinary checker must reject stale dirty response data (`CPU06_DIRTY_VALUE`) an incompatible retained sharer after ownership transfer (`CPU06_PERMISSION`), and a duplicated real response (`CPU06_PROTOCOL`) |

`cpu06_ref_pkg.sv` does not call the DUT's AMO, cache or permission helpers.
Expected old memory words and SC outcomes come from its own ledger. The
architectural checker receives those independent values at retirement;
copying the DUT's returned word into the expected model would conceal a
coherence data error and is deliberately avoided.

## Protocol unit scenarios

`cpu06_unit_tb` covers shared reads and upgrades, dirty interventions, private
and L2 replacement, subword masking, all nine AMOs at both widths, upper
AMO.W lanes, concurrent atomic increments, successful/failed LR/SC, explicit
reservation clears, exact LR/SC address matching, machine software interrupts,
DMA acceptance/firewall rejection, unsupported atomic addresses, second-beat
refill errors, dirty writeback failure/retry, held responses, bounded snoop
stalls, ID wrap and dirty quiesce. The unit uses a small four-line L1/eight-line
L2 configuration to force collisions.

The reservation campaign additionally enumerates **60 distinct checked cells**: both harts × lower LR.W/SC.W, upper LR.W/SC.W, and LR.D/SC.D reservation lanes × ten interference cases. The cases are no interference, peer same-address store, peer store to the other word of the reservation granule, peer store to a different granule, peer AMO, explicit architectural clear, changed SC address, changed SC size, quiescence, and peer read. Each SC outcome must match both the named case's independent expectation and the byte/reservation ledger. Each cell then performs a new LR/SC after interference stops and requires success, giving 60 bounded progress witnesses per timing configuration. The canonical unit runs use delay limits zero, seven and 31, and require exact cell/retry counts in their completion records.

These progress witnesses depend on the fixture's finite request, response and snoop delays, and on the peer ceasing reservation-destroying writes during the retry. They do not assert starvation freedom under unbounded adversarial interference. The wider ownership-transition/atomic cross in CPU06-V006 remains distinct from this explicitly enumerated reservation contract.

The named litmus checker executes store-buffering trials and a message-passing
case. Its table also defines additional named outcomes for later tests; a
definition is not an executed test. The present serial implementation admits
one global order. Each observed store-buffering outcome is checked against
both the ordered and unordered allowed-outcome table; the transaction-level
unit does not decode two separate fenced/unfenced instruction programs.
These bounded checks do not enumerate all RVWMO graphs or claim all allowed
outcomes have occurred.

The direct CPU5 L2 unit is inherited infrastructure. It independently checks
all nine AMO operations in a 1,350-cell operand/lane/hit-miss cross, exact reservations, uncached MMIO,
refill/writeback failures, full flush and flush failure/retry. It is run by
CPU5's `l2-test`/regression target and documented with that stage.

## UVM tests and completion requirements

| Test class | Scenario | Required observations |
|---|---|---|
| `cpu06_smoke_test` | Actual two-hart program with eight atomic iterations per hart | One completed architecture program, checked M/S/U retirements, acknowledged remote mapping/code update |
| `cpu06_coherence_test` | Shared/dirty ownership, same-index replacement, randomized values, byte/half/word/doubleword stores, uncached DMA, MSIP implemented/reserved bits and quiesce | Every accepted request completes, every coherence result and private line agrees with independent memory, delivered response matches its checked result, quiesced private cache empty |
| `cpu06_atomic_test` | All AMOs at both widths; reservation success, granule conflict, address mismatch and clear; simultaneous atomic streams | Independent old/new values and SC results; 48 contended increments with no lost update; noncacheable atomic rejected |
| `cpu06_latency_test` | Two actual program/reset epochs with long randomized memory latency and snoop pauses | Both independent architectural programs finish with their complete signatures; delay does not alter program results |
| `cpu06_reset_test` | Joint reset after an external request is accepted, then actual two-hart execution | Active driver reports one aborted transaction, old endpoint state is canceled, new epoch completes architecturally |
| `cpu06_dirty_data_mutation_test` | Corrupt one observed dirty-intervention word | Expected `CPU06_DIRTY_VALUE` fatal from the normal ledger |
| `cpu06_permission_mutation_test` | Retain an observed Shared copy after another hart becomes Modified | Expected `CPU06_PERMISSION` fatal from the normal permission checker |
| `cpu06_duplicate_response_mutation_test` | Republish a genuinely completed response without a second request or serialization event | Expected `CPU06_PROTOCOL` fatal from the normal accepted-owner checker |

The manifest runs every positive class with seeds 1 and 42 and each negative
once. The top module contains clock/configuration and DUT wiring; UVM class
sequences own stimulus, drivers own channel activity, a passive monitor emits
transactions, and an analysis-connected scoreboard owns checking. The tests
do not invoke a precompleted standalone `initial` test and label it UVM.

`CPU06_CORE_PASS`, `CPU06_UNIT_PASS` and UVM `[CPU06_CHECKED]` are nonempty
completion records, not unconditional banners. Protocol-only UVM tests report
zero architectural programs/retirements by design and must instead show
completed independently checked coherence transactions. Architecture tests
must complete their per-program signatures. Expected-failure runs contribute
no positive functional coverage.

## Coverage and limits

UVM covergroups include initiator, operation kind, access width, local/peer
cache hit, dirty intervention, invalidation, error, SC outcome, all nine AMOs
crossed with 32/64-bit widths, M/S/U mode, user ECALL and interrupt entry.
Byte/halfword AMO cross bins are explicitly ignored as unsupported ISA widths.
Report ordinary/ignored/illegal bins separately, and retain unhit ordinary
goals in the generated report.

A passing campaign establishes the stated bounded evidence. It does not
establish exhaustive transient-state coverage, duplicate-response negative
injection, all litmus relations, selective ASID shootdowns, formal fairness,
an SMP Linux boot or a physical timing target. The reset negative/positive
scope and DMA aperture are part of the [implementation contract](contract.md).

The duplicate-response test uses a factory override of the passive monitor. It first publishes the genuine observed completion, then emits a second completion with the same response identity and no new accepted owner. The ordinary scoreboard must reject it. This isolates response ownership sensitivity without changing the DUT or authorizing a fabricated request. The [requirements ledger](requirements.json) keeps late-response channels and the remaining coherence/litmus/reset crosses open until they have their own executed evidence.

## Supported individual-hart reset and restart

The full-core bench extends the original M/S/U multicore program with a reset/restart of hart 1 and then hart 0. Before each reset, a real interrupt wakes the target; after the handler returns, it increments and stores its finish-marker value before WFI, deliberately creating a dirty private owner whose bytes have changed. Placing that store after the handler's SFENCE and return-fetch translation prevents the page walk from evicting the intended dirty target. The bench requests quiescence and checks that every private entry becomes Invalid without an error before asserting that hart's reset. The shared fabric, L2, physical memory and independent global byte/serialization ledgers continue running.

While the selected hart remains reset, the peer takes a real machine software-interrupt handler and retires a load of the target's finish marker. The observed loaded value must equal the independently retained newest dirty value. A trap-entry record alone cannot satisfy peer progress. Required observations also include preserved coherent bytes and shared L2 counters, and reset architectural state only for the target. The target then reboots through the same real M/S/U software. Its independently modeled architectural epoch restarts while the shared model retains all prior data. Cumulative atomic work must rise by exactly one hart's configured iteration count on each restart.

Each canonical full-core run requires `warm_resets=2`, `dirty_quiesces=2`, `peer_progress=2`, and three completed boot/program epochs. This is the supported quiesce-then-reset sequence, not abrupt dirty-cache loss. Failed-quiesce retry, phase-targeted probe collisions and every reset/ownership cross remain explicit requirements until separately demonstrated.

The four canonical fast runs (seed 1, seed 42, no stalls, and long delays) passed this extended campaign with 741 architectural events, 64 atomic updates, both dirty quiesces, both individual resets and both peer-load checks per run. The exact current-source run sidecars are mapped in CPU06-V011; its remaining probe/reset interaction cross stays open.

## Actual CPU6 inherited ISA and floating-point corpus

`cpu06_inherited_tb` instantiates the complete `cpu06_core` wrapper. Every instruction passes through the real CPU6 private MSI caches, coherent serialization machinery and shared L2. The unchanged `cpu05_program_pkg::program_image` corpus runs first on hart 0 while hart 1 is held in reset from global reset, then on hart 1 with hart 0 held in reset. Each configuration completes **46 independently checked epochs: all 23 canonical cases on each hart**.

Per hart the corpus includes two integer/smoke, two extended-integer, two atomic, two compressed, five floating-point rounding, two CSR, two load/store and six terminal-fault cases. The frozen corpus includes the BEQ/JAL fixture and independently golden FP overflow/divide-by-zero/invalid cases. The architectural model resets with the actual active `HART_ID`, and explicit observed `mhartid` reads must return zero or one appropriately. The held hart must have no retirement, no private cache owner, machine privilege and zero retired-instruction count.

The checker has three separate byte memories. The ISA model updates architectural bytes at retirement. `coherent_model` updates globally serialized bytes and LR/SC reservations from each real fabric event, independently recomputing AMO values and SC success. A physical memory responder handles delayed external reads and dirty writebacks. A serialized data ticket binds each memory retirement to its actual global transaction, and both memory key sets are compared at the end of every epoch. Private cache bytes and MSI owner compatibility are checked on observed coherence/retirement transitions.

A noninclusive L2 may legally write an older word version while a private dirty owner holds a newer value. The lower writeback checker seeds both halves of each 16-byte line from independent coherent memory, including untouched zero-valued neighbors, then accepts only an established initial or serialized word version; it does not incorrectly require physical backing memory to be the newest coherent copy. Subsequent coherent reads still must return the exact current global value.

| Run | Stimulus |
|---|---|
| `inherited-seed-1` | Seed 1, independently randomized service delay up to 7 cycles |
| `inherited-seed-42` | Seed 42, service delay up to 7 cycles |
| `inherited-no-stalls` | Seed 1, immediate external acceptance/response policy |
| `inherited-long-delay` | Seed 20261206, service delay up to 31 cycles |

```sh
python3 tools/advanced.py inherited-test --cpu 6
```

The manifest gates exact epoch/profile/rounding/fault masks and terminal traps, plus nonzero actual FP, compressed, atomic, reservation, coherent cache, dirty writeback, held-hart and final-byte checks. Run logs and sidecars under `build/cpu06/results/inherited-*.log.run.json` bind the executable, RTL, canonical corpus, independent models and FP golden assets to the measured run.

This inherited campaign runs one active hart at a time. Simultaneous two-hart instruction execution, M/S/U translation, remote instruction/TLB synchronization and dirty-owner warm reset remain covered by the separate CPU6 core campaign; coherence/litmus protocol stress remains covered by its unit/UVM campaigns. The inherited corpus is a finite ISA/FP regression, not universal IEEE-754 proof, independent ISA certification, exhaustive RVWMO closure or SMP Linux boot evidence.
