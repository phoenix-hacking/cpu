# CPU2 original formal and graduation gates

This archive completes CPU02-G008 and the dependent CPU02-G007 graduation
gate without changing either original title or interaction text, including
the original physical timing requirement. All twelve V
rows and G001–G006 remain prerequisites, including the exact prior stall/reset
matrix, complete inherited/native-UVM regression, checker mutations and
same-work pipeline measurement.

## What is proved

The observer is appended to a source-derived copy of the actual five-stage
`cpu02_core`. No production RTL is edited. Native Yosys `read_slang` handles the
original packages, structs and expressions. Six reset-reachable temporal
induction theorems establish:

| Theorem | Meaning |
|---|---|
| Request ownership | Instruction response/credit ownership; no second data request after acceptance; data completion requires an accepted request; `x0` remains zero |
| Fault and kill priority | Kill overrides front-end stalls/transfers; older faults suppress younger stage effects and store authorization; stopped/terminal states cannot restart work |
| Forward priority | The youngest matching MEM producer wins over WB for both operands; an unavailable MEM load blocks instead of taking an older WB value |
| Stalled-state preservation | IF/ID instruction identity and EX identity/decoded controls persist; forwarded operands are retained while stalled; an unfinished MEM owner retains its trace |
| Held requests | Valid and complete I/D request payloads remain stable under backpressure |
| Retirement conservation | Every WB handshake emits exactly one matching retirement; a terminal trap cannot retire twice; accepted fetches equal live tokens plus named retirement/discard/kill outcomes |

A separate progress theorem uses a strictly descending integer rank for the
oldest live instruction. Its maximum rank is 17. Requests must be accepted by
their fourth sampled opportunity, and ready owned responses must arrive by
their fourth opportunity. A live interval cannot continue indefinitely without
retirement or a named discarded response. An endpoint that stalls forever is
not assumed to make progress. The stable-request/retirement/progress proofs use
the independently proved fault and ownership invariants as explicit lemmas;
the archive validator rejects an unproved or reordered dependency.

## Formal abstraction and nonvacuity

The control proofs quantify over arbitrary ID operands, ALU results, branch
decisions and loaded values. Yosys `cutpoint` replaces only those five numerical
signals with actual `$anyseq` cells after elaboration. This is an
overapproximation: it does not constrain a difficult arithmetic result to the
expected value. The worker checks that all five cells exist. All external
stimuli are explicit top-level inputs, whose names and widths are retained in
every log. Numerical ISA correctness continues to be checked by the unchanged
independent architectural suites.

Fourteen separate reset-reachable SAT witnesses cover reset exit, held I/D
requests, competing MEM/WB producers, blocked loads, WB forwarding, kill versus
stall, older faults with younger work, redirects, terminal and successful
retirement, pipeline backpressure and both four-opportunity fairness premises.
These are finite reachability queries; the safety/progress claims above are
temporal induction.

Two isolated mutations change actual production logic: MEM no longer overrides
an older WB producer, and kill incorrectly depends on absence of a load-use
stall. Both produce counterexamples at their intended independent observers.
The unmodified production source then passes the retirement/conservation proof
again. The archive therefore contains 24 executed proof/cover/mutation/repair
records, not 24 simulated seeds.

## Reproduction and scope

```sh
python3 tools/cpu01-04-backlog5-formal.py run --cpu 2 --yosys-pythonpath /path/to/pyosys
python3 tools/cpu01-04-backlog5-formal.py check --cpu 2
python3 tools/cpu01-04-backlog5-formal.py self-test --cpu 2
python3 tools/cpu02-backlog6-physical.py check
python3 tools/cpu02-backlog6-physical.py self-test
python3 tools/cpu02-backlog6-qualification.py check
python3 tools/cpu02-backlog6-qualification.py self-test
```

Execution uses `pyosys==0.71.post40` (native Yosys 0.71+40 with `read_slang`). The
check/self-test commands use Python and committed files only. They regenerate
derived RTL byte-for-byte, bind raw solver logs/commands to source hashes,
require exact proof outcomes and nonvacuity witnesses, and validate the proof
dependency order.

## Physical timing evidence

The separate [physical archive](physical/README.md) executes actual synthesis
of the complete production `cpu02_core`, followed by legal detailed placement,
cell sizing/buffering, placement-based wire-parasitic estimation and OpenSTA
setup/hold analysis. It retains every architectural and trace/debug interface;
the numerical cutpoints described above are used only in the formal harness,
never in the physical design. The pinned Nangate45 research library, actual
tool builds, 20 ns clock, I/O delays/loads, path inventory and constant-output
exclusions are recorded. Deliberately tightening the clock or removing I/O
constraints must fail qualification; a wire-RC perturbation and a restored
constraint replay establish sensitivity and repair.

This supplies the original physical timing evidence requirement under the
explicitly declared experiment. Nangate45 is non-manufacturable research
technology. Single-corner, pre-CTS placement timing is not routed extraction,
multicorner/OCV timing, reset-release timing, fabrication signoff or full formal
ISA compliance. `cpu02-backlog6-qualification.py` requires both this physical
evidence and the unchanged earlier prerequisite/formal evidence; the earlier
RTL-only `cpu01-04-backlog5.py` binding is not used to close CPU2.
