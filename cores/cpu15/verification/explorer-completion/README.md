# Actual explorer completion products

This additive campaign executes the unchanged production
`cpu15_runahead_engine`, operand map and temporary store. It addresses the
remaining **CPU15-V005/V006** explorer products without modifying the accepted
wave-one, wave-two, wave-three or recovery inputs. It does not graduate CPU15.

## Finite contract

Each of two native executions runs the following complete declared products:

| Product | Executed dimensions | Cells per execution |
|---|---|---:|
| Poison | dependency depth 1/2/5 × poisoned incoming operand 0/1 × ADD/XOR/BEQ/BNE/load address/store address/store data × independent load absent/present | 84 |
| Temporary bytes | SB/SH/SW/SD × LB/LH/LW/LD/LBU/LHU/LWU × store byte offset 0–7 × load displacement −8–8 × known/poisoned data × conflicting temporary eviction absent/present | 15,232 |
| Boundaries | XOR of the invalid value with itself; x0 destination; unknown overwrites known; known overwrites unknown; complete forwarding after eviction; region-end crossing; below-region access; prefetch return must not become an operand | 8 |
| **Total** | Independently enumerated cell identities, checked pseudo events and exact accepted request histories | **15,324** |

The two incoming-operand choices apply to every propagating link. Arithmetic
and branch targets also swap their poisoned source. Address-generation targets
necessarily use their ISA base operand; the second choice tests poison that
arrived through an earlier operand-one edge. A store-data target is followed by
a load, which must inherit the byte-level invalidity. A depth of five is the
declared finite representative of a longer chain, not an arbitrary-depth proof.

The temporary-byte product includes every engine-supported contiguous byte
enable, all eight starting byte positions, cross-word accesses, complete
forwarding, partial overlaps and disjoint accesses. Arbitrary noncontiguous
byte masks are a temporary-store component contract exercised by the preserved
wave-two tests; they are not encodings of these four RISC-V store instructions.

The provider uses accepted request queues, variable finite response delays, and
deterministic request/pseudo-retirement backpressure. Seed 1 delays responses;
seed 42 additionally permits responses on request acceptance. The source image
changes after the start handshake to check that initialization uses the captured
checkpoint. Every epoch is drained before clear. This provider contract is a
test condition, not a fairness proof for the integrated memory adapter.

## Independent checks and evidence

The existing independent SystemVerilog instruction/dependency interpreter is
reused as an oracle. It keeps its own register ancestry and a byte-address
dictionary; it does not inspect production internal state or invoke production
decode, poison or temporary-storage functions. Every accepted pseudo event is
checked against that oracle, including PC, fetched bytes, context and sequence,
source validity, result, branch decision, byte forwarding, poison, eviction and
prefetch permission. Accepted data requests are tracked separately, so an
incorrect extra request cannot pass by reporting an apparently correct pseudo
event. A cell is recorded only after the complete program, sentinel and all
accepted responses finish.

Six production mutations remove either operand poison edge, lose unknown
temporary bytes, allow fallback after eviction, zero-extend a signed byte, or
omit trigger poison. Each is accepted only when its specific independent
checker fails; an unrelated assertion, timeout, compilation error or successful
run is rejected. Negative executions receive no coverage credit.

`evidence.json` and `evidence-run.zip`, when present and validated, bind current
source hashes, original native logs, coverage databases, executed binaries,
compiler/runtime identities and the exact changed production expressions. The
archive validator re-enumerates every declared product and checks raw coverage
bin identities and counts. This is reproducible finite simulation evidence,
not externally attested execution, whole-core formal proof or ISA certification.

The engine exposes read requests and temporary storage, with no architectural
memory-write port. This campaign checks its actual data requests and temporary
state effects. Architectural store suppression, committed checkpoint restoration,
coherent cache-fill permission and retirement remain the responsibility of the
preserved full-core campaigns; they are not newly proved here. Adapter pressure,
privileged transitions, interrupt/recovery combinations and performance utility
are outside this campaign.

## Reproduction

```sh
sh tools/bootstrap-cpu14-wave3.sh
python3 cores/cpu15/verification/explorer-completion/run.py run --jobs 1
python3 cores/cpu15/verification/explorer-completion/run.py validate
python3 cores/cpu15/verification/explorer-completion/test_validator.py
```

The runner uses Verilator 5.054 and requires its pinned executable hashes. Native
coverage raises `--coverage-max-bins` to 20,000 so the tool retains all declared
15,324 ordinary cells rather than dropping a large array bin. Lint warnings are
fatal apart from unused declarations/signals in the shared fixture and models.
