# CPU4 validation record

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

CPU4 adds an M/U protected platform to CPU3's cached RV32IMC engine. This record
separates protected-core programs, direct device/fabric tests, complete firmware
execution, current canonical evidence, and remaining graduation work. The
[contract](verification/contract.md), [test map](verification/tests.md),
[firmware guide](firmware/README.md), and [lesson](README.md) define the scope.

The maintained [machine-readable summary](verification/evidence/summary.json)
is the intended current-source result. It binds build inputs, binaries, runner
scripts, commands, logs, coverage, and firmware assets. Development executions
before the per-CPU folder migration are useful baselines; their binaries cannot
substitute for freshly stamped builds under the final paths.

## Canonical campaign

The [recorded campaign](verification/evidence/summary.json) passed after fresh
builds using the per-CPU source layout. The report validated all required
tiers, including the declared firmware assets. Its UVM results include the
user-mode PMP programs and corrected synthetic-event coverage sampling.

| Canonical metric | Recorded result |
| --- | --- |
| Observed tools | Verilator 5.054; Accellera UVM 2020.3.2; Z3 4.15.4 |
| Protected-core standalone | Four configurations; 168 program executions; 2,892 compared architectural events |
| Direct units | 454 checks |
| Complete SoC | Three configurations; 426 architectural events; 24,352 directed checks; nine expected traps; 24 copied DMA bytes; 12 console bytes |
| Positive UVM | 12 runs; 42 completed programs; 1,210 architectural events; 175,293 complete CSR-state comparisons |
| UVM event detail | 54 trap events, including eight interrupt events |
| Checker negatives | `CPU04_DIFF`, `CPU04_DENIED_STORE`, and `CPU04_MMIO_OWNER` all detected as intended |
| UVM functional goals | 53/102 ordinary bins hit: inherited cached-core 37/80 and privileged 16/22 |
| Verification closure | Not claimed |

Each standalone configuration executes the same 42-program suite and observes
all six CSR forms, 29 synchronous traps, five interrupt traps, and eight PMP
denials. Those categories are checked outcomes, not counts of uniquely
designed tests.

| Seed | Background stalls | Maximum delay | Architectural events |
| ---: | --- | ---: | ---: |
| 1 | Enabled | 5 | 723 |
| 42 | Enabled | 5 | 723 |
| 1 | Disabled | 5 | 723 |
| 20261205 | Enabled | 31 | 723 |

Each UVM class passed at seeds 1 and 42. Completed-program and event counts
are equal between those two seeds; clock-by-clock CSR comparison counts vary
with the randomized bus schedule. Reset tests include checked pre-reset work.

| Positive UVM class | Programs per seed | Events per seed | CSR comparisons, seed 1 / seed 42 |
| --- | ---: | ---: | ---: |
| `cpu04_smoke_test` | 2 | 58 | 7,662 / 7,152 |
| `cpu04_csr_test` | 4 | 116 | 13,922 / 14,888 |
| `cpu04_pmp_test` | 4 | 153 | 14,980 / 15,450 |
| `cpu04_interrupt_test` | 4 | 64 | 24,048 / 23,808 |
| `cpu04_debug_test` | 4 | 116 | 14,712 / 13,933 |
| `cpu04_reset_test` | 3 | 98 | 12,477 / 12,261 |
| **Total across both seeds** | **42** | **1,210** | **175,293** |

The record names Git revision `6cb2a2ecf2a54bab840a41c17d5ae76098366afd`
and explicitly records an uncommitted development tree. Source/firmware
hashes, build manifests, binary hashes, and run sidecars identify the actual
tested inputs; the revision alone is not their identity. The
[verification workflow](https://github.com/phoenix-hacking/cpu/actions/workflows/verify.yml)
regenerates evidence from a clean checkout for the published commit. This
local campaign does not by itself assert that a remote workflow passed.

## Reproduction and source ownership

The pinned tools are Verilator 5.054, official Accellera UVM 2020.3.2, and Z3
4.15.4. RTL, devices, bus models, architectural references, UVM, stimulus, and
assertions are SystemVerilog. Firmware assembly is an external workload; its
small Python construction utility emits the supplied fixed image. Python and
shell also orchestrate builds and record evidence. No software CPU model
replaces the RTL execution engine.

```sh
make bootstrap
make test CPU=4 SEED=1
make unit-test CPU=4
make soc-test CPU=4 SEED=1 MAX_DELAY=7
make soc-regress CPU=4
make uvm CPU=4 TEST=cpu04_pmp_test SEED=42
make regress CPU=4
make coverage CPU=4
make report CPU=4
```

The full regression runs four protected-core configurations, units, the SoC
campaign at `(seed, maximum delay)` values `(1,7)`, `(37,31)`, and `(257,0)`,
six positive UVM classes at seeds 1 and 42, three checker negatives, and
curriculum checks. The positive UVM classes are smoke, csr, pmp, interrupt,
debug, and reset. `report` validates existing prerequisites; it does not run
missing tests.

Logs and the working summary are in `build/cpu04/results/`, successful UVM
coverage is in `build/cpu04/coverage/`, and annotated sources are in
`build/cpu04/coverage-annotated/`. The canonical SoC runner fixes the declared
firmware image and rejects an unrelated `+FIRMWARE` override. A custom workload
requires its own provenance contract and result record.

## Observed development baseline

These protected-core runs completed **before source-folder migration** and are
kept as baseline observations. The required current-source campaign has four
configurations and belongs in the canonical section above.

| Baseline configuration | Programs | Architectural events | CSR forms | Synchronous traps | Interrupts | PMP denials |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Seed 1, no background stalls | 42 | 723 | 6/6 | 29 | 5 | 8 |
| Seed 1, maximum random delay 5 | 42 | 723 | 6/6 | 29 | 5 | 8 |
| Seed 37, maximum random delay 17 | 42 | 723 | 6/6 | 29 | 5 | 8 |

Each also observed 15 MRETs, all required protected-core scenario IDs, actual
halt/step/resume, and two active cold-reset recovery cases. The model compared
the complete CSR state every active clock, including cycles without retirement.
Those comparisons are separate from the 723 architectural-event count.

The standalone `+MUTATE_TRACE` baseline printed its trigger and failed with
`CPU04_DIFF`. It establishes sensitivity of the retirement comparison and is
separate from the UVM negative campaigns or an actual RTL mutation.

## Canonical unit and complete-SoC evidence

The canonical direct unit run reports **454 checks**.
It includes UART RX/TX fullness and held-peer backpressure, timer rollover,
PMP/CSR boundaries, GPIO W1C/strobes, DMA errors and descriptor restrictions,
an independent fabric firewall, reset with an owned response, and nine grants
under three saturated round-robin requesters. That directed check count does
not exhaust all device or arbitration schedules.

The three freshly rebuilt complete-SoC runs produced:

| Seed / maximum delay | Architectural events | Directed checks | Intended traps | DMA bytes | Console bytes | WFI sleep cycles |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 / 7 | 140 | 7,609 | 3 | 8 | 4 | 1,410 |
| 37 / 31 | 152 | 10,026 | 3 | 8 | 4 | 1,161 |
| 257 / 0 | 134 | 6,717 | 3 | 8 | 4 | 1,459 |

The instruction totals vary because the same firmware polls status under
different delays. The fixed results are one denied U store, one U ECALL, one
timer interrupt, the eight-byte copy, `BOK` plus newline, observed WFI sleep,
and completed debug halt/step/resume. The runs also observe 86, 64, and 69
external request-hold cycles respectively. They reproduce the earlier
development outcomes using fresh source-bound binaries.

## Protected-core architectural evidence

`cpu04_reference` extends the independent CPU3 byte-addressed ISA model with
its own CSR, WARL, PMP, trap, return, and interrupt semantics. It uses the
common state/retirement types as interfaces, not the DUT's implementation
functions. Every clock tick supplies the independently driven time and pending
levels. The model saves pre-edge counters, applies the implicit tick, then
applies the retiring instruction and any explicit counter write.

The core programs check all six CSR forms, encoded zero-source suppression,
read-only and unsupported addresses, source/destination aliasing, fixed/WARL
state, counter high/low halves, inhibition, rollover, and user counter gates.
An older store before each fault remains visible; a younger store after it
must not modify memory. Machine and user exceptions, compressed EBREAK, nested
software-managed M traps, MRET into user mode, and return through a handler are
checked through actual pipeline instructions.

The PMP oracle uses widened address ranges, first-intersection priority,
complete-access containment, TOR/NA4/NAPOT, locks, and the locked-TOR predecessor
rule. Programs exercise permitted access widths, a denied range boundary, an
instruction spanning protected ranges, cache priming before policy changes,
and a denied MMIO store that cannot issue an external request. CPU4's explicit
serializing maintenance on CSR/MRET/WFI changes is reflected in the tests;
they do not claim a cache line survived a transition that invalidates it.

Interrupt programs assert pending levels while DIV owns work, require older
arithmetic to retire, and independently select the eligible priority. Other
cases prove that an older synchronous fault wins, an older CSR can disable MIE
before entry, M WFI wakes without global interrupt eligibility, and U-mode
eligibility does not depend on machine global MIE. Debug checks require a
quiescent boundary, exactly one stepped architectural event, and correct
resumed execution. Trace order remains separate from software-writable and
inhibitable `minstret`.

## Cache, device, and DMA checking boundaries

Architectural memory and endpoint backing memory remain separate. Dirty RAM
writebacks require the correct older owner and data before their side effect.
The inherited cache scoreboard tracks successful refill beats and independent
invalidation generations. Whole-line PMP permission classifies cached stores
separately from legal uncached small-region demands.

The UVM protected-core fixture checks independent CSR state every clock,
architectural retirement, accepted side-effect permissions, transaction
identities, device-write counts, and final bytes. It does not replace actual
device verification with those fixture bytes. The unit and SoC executables
instantiate the real peripheral and fabric RTL.

The complete SoC uses independently predicted timer/MMIO responses and an
independent byte check of DMA source/destination effects. It accounts for
accepted device operations and console bytes while comparing instruction and
CSR state. CPU protection and the DMA firewall are separate obligations;
descriptor validation alone does not excuse a fabric that accepts an illegal
DMA master request.

CPU04-V001–V006, V011, and V012 have protected-core gates. V007–V010 have unit
and complete-SoC observations documented in the [test map](verification/tests.md).
An uncached DMA demonstration supplies evidence for the declared ownership
policy; it does not close every cached-buffer or concurrency experiment in
the complete V009 graduation specification.

## UVM negatives and coverage interpretation

| Negative test | Controlled observation | Required rejection |
| --- | --- | --- |
| `cpu04_mutation_test` | Misreport a compressed instruction's next PC | `CPU04_DIFF` |
| `cpu04_denied_store_mutation_test` | Misaddress an accepted allowed device write into a protected word | `CPU04_DENIED_STORE` |
| `cpu04_duplicate_mmio_mutation_test` | Publish a device request identity twice | `CPU04_MMIO_OWNER` |

Each expected failure must have its intended checker ID, no unrelated UVM
errors, no completed positive summary, and valid run provenance. The DIFF and
MMIO_OWNER runs each produce one fatal record. The denied-store run produces
four records of the same intended ID at the same simulation time because
Verilator defers `$finish` until the current checker procedure returns. The
runner records that as one distinct intended failure plus three explicitly
reported deferred-finish repeats; a different checker ID or time is rejected.
Negative coverage is excluded from the successful merge. These are
monitor/scoreboard tests, not claims that those defects occurred in production
RTL or that an automated CPU4 RTL-mutation campaign ran.

The 12 positive databases hit **53 of 102 ordinary functional bins**. The
report keeps the inherited cached-core covergroups (**37/80**) separate from
the privileged-state covergroups (**16/22**). The six open privileged bins
are `instruction_cg.trap_cp.sync[0]`, `[2]`, `[3]`, `[4]`, `[5]`, and `[8]`:
instruction access fault, breakpoint, load address misalignment, load access
fault, store address misalignment, and machine ECALL respectively.

The 43 open inherited bins are the data-cache hit/miss/install crosses; 25 of
26 compressed families; all eight M functions; byte lanes 1, 2, and 3; and
opcode bins `base[23]`, `[51]`, `[99]`, and `[103]` (AUIPC, register arithmetic,
conditional branch, and JALR). CPU4's UVM campaign concentrates on privilege
and side-effect control. Broader CPU3 instruction tests and CPU4 standalone
cases are separate evidence; they do not close unhit bins in this database.

The report retains 122 ignored serialized bins separately, five hit. Its one
illegal bin, `state_cg.mode_cp.unsupported`, is unhit. Ignored and illegal bins
are excluded from the functional-goal denominator; a hit illegal bin rejects
the report. The full hierarchical names and counts remain in the summary.

Synthetic fetch/interrupt events do not count as legal compressed
instructions. Actual CSR forms and mode transitions are sampled, while unhit
trap/operand/timing bins remain named gaps. A complete directed scenario count
does not imply every planned cross is closed. Library/model/testbench code in
the same coverage database must not be presented as a DUT code percentage.

## Platform and graduation limits

- **UART:** a synchronous four-byte RX/TX FIFO with ready/valid byte transport;
  no serializer, baud-rate clock, parity/framing logic, or asynchronous serial
  RX pin is implemented.
- **Boot:** the simulation endpoint preloads a writable RAM image at address
  zero. There is no immutable ROM or verified secure boot chain.
- **Firmware:** the manifest describes 126 fixed instructions in a 1,792-byte
  image and a fixed scratch-register trap convention. This is bare-metal
  demonstration code, not an RTOS port, general interrupt ABI, or validated
  GCC/LLVM firmware build.
- **DMA:** only the permanently uncached `0x20000000–0x20003fff` shared window
  is allowed. No cacheable alias, arbitrary cached-buffer maintenance, or
  hardware coherence is provided or experimentally qualified.
- **Debug and sleep:** synchronous boundary halt/resume/step and WFI stop CPU
  execution/fetch as specified. Timer and DMA continue; physical clock gating,
  DMI/JTAG, debug CSRs, and standard Debug Specification compliance are absent.
- **Reset:** only joint cold reset, asserted through an active edge and
  including the external transaction endpoint, is supported. Completed writes
  are not rolled back; endpoint-owned RAM may retain its image. Warm partial
  reset with surviving traffic needs a different contract.
- **Progress:** round robin bounds waiting by two other completed transactions
  only when targets and response consumers progress. A full UART TX FIFO whose
  peer never drains can block the shared fabric; no timeout or preemptive
  cancellation is claimed.

The normative ISA pin is 20250508. Full functional/code coverage, external ISA
certification, formal liveness/security proofs, four-state X-propagation,
CDC/RDC signoff, synthesis/PPA, FPGA, and silicon results need separate evidence.
The platform is implemented and has executable verification; full curriculum
graduation, including RTOS boot and the wider measurement experiments, remains
unclaimed.
