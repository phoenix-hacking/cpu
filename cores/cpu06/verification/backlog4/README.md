# CPU06 fourth verification requirement batch

This campaign adds executed evidence for the original CPU06 V007, V008, V009,
V012, G002 and G004 obligations. It preserves their titles and interaction
requirements. G007, G008 and G009 remain open. This directory records finite
verification campaigns for the implemented stage; it is not an ISA certification,
an unbounded liveness proof, or physical implementation signoff.

The production RTL is unchanged. Every new execution uses the production CPU06
modules, independent reference models, and assertions. The deliberately damaged
MMU copy is used only by an expected-failure control.

## V007: actual two-hart litmus programs

`cpu06_backlog4_litmus_tb.sv` boots both production harts and executes each of
these programs through instruction fetch, decoding, the coherent fabric and
retirement:

| Program | Hart 0 | Hart 1 |
|---|---|---|
| Message passing | W(X,1); W(Y,1) | R(Y); R(X) |
| Store buffering | W(X,1); R(Y) | W(Y,1); R(X) |
| Load buffering | R(Y); W(X,1) | R(X); W(Y,1) |
| Coherence read order | W(X,1); W(X,2) | R(X); R(X) |

The finite input product is 4 programs × 5 ordering encodings × 6 initial cache
states for X × 6 initial cache states for Y × 6 legal interleavings = **4,320
executed programs per memory timing**, or **12,960 programs** across the three
timings. Each location is initialized to zero through independent memory models.

The five encodings are ordinary LD/SD, LD/SD with explicit fences, atomic accesses
with aq, with rl, and with aq+rl. Atomic writes use AMOSWAP.D; atomic reads use
AMOADD.D with zero. The retired instructions must contain the requested ordering
bits and the exact expected number of fences. The six stable MSI pairs are II,
SI, IS, SS, MI and IM. Ordinary software loads/stores create those states; the
bench checks the actual private cache state before starting the litmus.

An uncached software rendezvous device grants each next operation in one of the
six two-hart, program-order-preserving interleavings. It returns only rendezvous
tokens. Tested X/Y values come from the production memory hierarchy. The SV
checker derives expected operation values from a separate program description;
the portable Python checker independently enumerates the same six schedules from
its own read/write tables and validates every raw observation and final value.
The per-hart architectural model also compares every retirement, and an
independent coherence ledger checks byte values, transaction identity and MSI
permissions. A copied-observation corruption must fail exactly at
`CPU06_B4_LITMUS_RESULT`.

**Outcome reachability:** CPU06's blocking harts and globally serialized fabric
provide a sequentially consistent implementation. A hart cannot issue its next
memory operation before the prior one retires; the fabric cannot accept another
transaction before its response is consumed. Consequently the six enumerated
total orders exhaust the implemented two-operation/two-hart litmus domain.
Outcomes forbidden by all six orders are excluded from this implementation's
reachable outcome bins. This does not claim that all outcomes permitted by the
weaker RISC-V memory model must be produced, nor that these exclusions apply to
later out-of-order stages. MM, MS and SM stable pairs are impossible under the
single-writer MSI invariant and remain checked as forbidden permissions.

## V008 and V009: full-core platform programs

`cpu06_backlog4_platform_tb.sv` executes **432 complete programs per timing**:

| Dimension | Executed values |
|---|---|
| Target/executor hart | 0, 1; the other hart writes PTEs and code |
| Remote SFENCE.VMA operands | all/all, page/all, all/ASID, page/ASID |
| Global translation | nonglobal, G on leaf, G inherited from ancestor |
| ASID | 0, 37 |
| Old executable representation | aligned 32-bit, compressed 16-bit, 32-bit spanning a cache-line boundary |
| Local fence/IPI ordering | local fences before IPI, after remote acknowledgment, before IPI with an additional delay |

Both harts really boot through M and S mode and execute U-mode code. The target
first executes code returning 7 and reads the old mapped data value 11. The
writer then updates the leaf PTE and modifies the shared code to return 9.
The bench observes a real old executable copy in the target's unified private
cache at writer acceptance. The target continues its software polling/fetch
path. A real MSIP interrupt reaches the selected target, which executes the
requested SFENCE.VMA form, FENCE.I, and acknowledgment store. After acknowledgment,
both harts execute the new code and obtain the new data value 99.

Each program independently checks every retirement and coherent transaction;
exactly one old-code and two new-code retirements; the IPI target and cause;
the actual SFENCE operands; the ASID and observed privilege modes; PTE/code write
ordering; and the acknowledgment after both remote fences. The split 32-bit code
variant uses two aligned halfword stores, exercising both cache lines. Three
external memory timing profiles produce **1,296 complete programs**. Separate
copied-observation negatives must fail at `CPU06_B4_CODE_VERSION` and
`CPU06_B4_ACK_ORDER` (inside the platform checker's diagnostic prefix).

**Implementation boundaries:** CPU06 conservatively invalidates both TLBs for
every decoded SFENCE.VMA operand form. Selective page/ASID forms are legal inputs
and are executed; selective retention is not promised by this implementation.
The engine also has a persistent fetched-word buffer (`word_valid`, `word_va`,
`word_data`), current raw/decoded instruction state, and a saved low half while a
32-bit instruction straddles the fetch-word boundary. These are real old-code
representations in addition to the unified private cache and require checking.

`cpu06-backlog4-code.py` derives a focused observer fixture from the same platform
program. It executes both writer/executor assignments × three old instruction
representations × three fence/IPI timings, or **18 programs per memory timing**
and **54 executions**. It observes the actual production engine's old fetched
word and decoded instruction returning 7. For straddled instructions it checks
the saved low half and the returned high half separately before verifying their
assembled raw instruction. It then observes both new decoded instructions
returning 9. The target must have a live word buffer before its real FENCE.I
commit; afterward the word and speculative valid bits must be clear. The real
IPI trap must also clear both valid bits. Copied-observation negatives reject a
missing word invalidation and a stale new decode at their exact assertions.

Data bits may remain in an invalid word register. Correctness depends on its
valid bit and control state, not on clearing those bits to zero. Current raw
decode state is not an independently replayable queue: COMMIT/TRAP returns the
engine to BOUNDARY, which needs a valid matching word or a new fetch before the
next DECODE. The observer checks the resulting new raw value, decoded value and
instruction length. Pairing is disabled by the hart wrapper, so the second raw
slot cannot independently retire. There is no separate instruction cache or
decoded-operation cache. The wrapper also ties predictive input `pred_valid_i`
to zero; its speculative buffer and predictive transaction are continuously
checked invalid in the observer. These source-based exclusions do not exclude
the ordinary fetched-word buffer that is actually present and measured.

## V008: pending-walk boundary qualification

`cpu06_backlog4_mmu_tb.sv` directly instantiates two production CPU06 MMUs. It
complements the actual software/IPI program with controlled boundary timing:

- target hart 0/1;
- the four decoded SFENCE scope classes (all reduce to the same single flush
  pulse at this implementation boundary);
- nonglobal, leaf-global and ancestor-global mappings;
- ASID 0/37 and virtual page 1/7;
- eight observed phases: idle with an old cached translation; SEND and WAIT for
  each of three walk levels; and a completed old result held at DONE;
- ordered PTE update followed by IPI-service delays of 0, 3 and 11 cycles.

This is **2,304 labeled boundary cases per memory timing**, repeated under all
three timings (**6,912 executions**). The four scope labels repeat the same MMU
input pulse; their distinct instruction decoding is established by the full-core
campaign, not by pretending that the MMU has four different flush ports.

The endpoint captures every accepted PTE read before changing the root PTE from
an old subtree to a new subtree. Delayed old responses retain their old snapshot.
The target is held at the stated SEND/WAIT phase until the ordered update and
flush. A pending old walk must restart exactly once and resolve the new physical
page. An already completed pre-flush result belongs to its old request; it is
drained before acknowledgment/reuse, then every new request must use the new
mapping. A later ASID change must miss for a nonglobal translation and hit for
either global form. The unused peer must remain idle.

The new physical page and old physical page are specified independently by the
environment. `CORRUPT_TRANSLATION` must fail at `CPU06_B4_MMU_NEW_MAPPING`. A second
control compiles an exact copy of the production MMU with its old-epoch response
guard disabled; it must fail at `CPU06_B4_MMU_OLD_WALK_RESTARTED`. Production RTL
is not edited by this control.

**Integrated concurrency exclusion:** a CPU06 engine remains in XREQ/XWAIT during
its own translation. SFENCE.VMA produces `mmu_flush` only when that same engine
reaches COMMIT. Thus a software SFENCE or IPI-handler SFENCE cannot retire while
its own walk is pending; an interrupt is serviced at an instruction boundary.
The full-core campaign checks the reachable software ordering. The direct MMU
campaign checks the pending-walk pulse contract independently and is explicitly
identified as an interface test, not an impossible full-core instruction trace.
The exclusion and its RTL anchors are recorded for independent review.

## V012: pressure, boot and sharing

Two complementary executed products qualify the resource and integration
boundaries. The original boot/pressure interaction is measured in the real-engine
fixture; it is not inferred simply because the fabric has no boot-stage port.

`cpu06-backlog4-stress.py` exhausts the production fabric's reachable finite
pressure product. It covers 7 nonempty offered-master masks × 3 round-robin
starting positions × 6 held phases × 4 sharing patterns, minus 56 impossible
DMA-winner dirty-writeback cells, giving **448 cases**. The six held phases are
the accepted transaction's private-cache lookup (or external request for DMA),
client response, dirty-writeback request, accepted writeback waiting for its
response, refill/read request, and accepted refill/read waiting for its response.
Real transactions prepare dirty conflicting victims in the four-line private
caches and eight-line shared cache. The checker requires the selected live phase,
stable held payloads, exactly one accepted owner, zero younger grants while full,
the independently predicted round-robin winner, eventual completion after bounded
release, and independent byte/permission/transaction checks. The dirty cases must
produce an actual downstream writeback. Three exact negatives corrupt the
observed winner, owner count and held response.

`cpu06-backlog4-stress-boot.py` executes **160 complete two-hart programs**, covering
the following actual boot-stage × offered mask × blocked mask × eligible grant ×
sharing product:

| Observed software milestone | Actually waiting raw masters | Nonempty offered masks | Eligible mask/winner pairs |
|---|---|---:|---:|
| Secondary held in reset; primary executing its M-mode data loop | Hart 0 and DMA | 3 | 4 |
| Both harts executing M-mode data loops | Harts 0/1 and DMA | 7 | 12 |
| Both harts executing S-mode shared work | Harts 0/1 and DMA | 7 | 12 |
| Both harts executing S-mode work after the real IPI acknowledgment | Harts 0/1 and DMA | 7 | 12 |

The 40 eligible stage/mask/winner combinations are each executed with private
lines, false-shared words, a truly shared atomic counter, and producer/consumer
accesses. `blocked` is independently checked as `raw & ~offered`, rather than
being a synthetic label. The hart requests at each probe are real pattern-data
operations at the stated software milestone, not injected replacement requests
or unrelated instruction fetches. The reference PC, DUT privilege/reset state,
request address and post-IPI acknowledgment identify the stage.

The verification adapter is reconstructed exactly from `cpu06_core.sv`, adding
only explicit symmetric request/response delivery gates. It instantiates the
unchanged production harts, fabric and caches. A delivered request is accepted
on both sides of its interface; a held response is withheld consistently from
the engine and from the fabric's response-ready input. Actual traffic primes the
round-robin pointer. All eligible raw masters are visibly waiting before the
chosen offered mask is released. The selected response is held for seven cycles;
other real requesters must remain blocked with the one accepted owner and stable
response. Bounded release then lets both harts finish the full M/S/U boot,
sharing, remapping, code-update and real IPI program. Every retirement and coherent
transaction is checked, as are old/new signatures and the exact sharing totals.
Three exact negatives corrupt the observed grant, observed software stage and
held response identity.

**Resource exclusions:** the fabric has one accepted transaction globally, and
cannot accept a successor before the current response drains. It has no separate
multi-entry request, response or writeback FIFOs whose occupancies could fill
independently. The tested states and offered/blocked masks are the actual
implemented resource-full combinations. A hart held in reset cannot issue a
request or win arbitration. DMA is restricted to an uncached aperture and cannot
own a dirty cache line, so DMA-winner dirty writebacks are impossible. The
machine-software interrupt is a level-sensitive pending bit, not an interrupt
FIFO; actual assertion, trap service, clear and acknowledgment are checked by the
complete platform programs. These boundaries do not exclude the measured
secondary boot, shared ownership or response pressure interactions.

The umbrella requires both complete products and their separate controls. The
ordinary UVM bin totals cannot replace either interaction campaign.

## G002: complete original regression

`cpu06-backlog4-regression.py` archives **all 24 original declared executions**:
4 fast, 3 unit, 13 UVM (10 positive and 3 exact checker negatives), and 4 inherited.
The inherited tier executes the 23-case CPU05 corpus independently on each of
the two production harts (46 epochs per execution), including integer, compressed,
floating-point/rounding, translation/fault and atomic behavior. The peer is held
in reset during each single-hart inherited epoch. The adapted coherent fabric,
per-hart retirement identity, cache bytes, writebacks and final bytes are checked
in addition to the original architectural model.

Complete build/input manifests, compiler output, every raw run log, original run
receipt and every positive UVM coverage database are compressed without changing
their content. Portable validation recomputes current authoritative source
hashes, input/build/run fingerprints, exact commands, checker totals and all
environment covergroup counts from those raw databases. It requires no local
simulator installation or executable. Original runner receipts are retained
unaltered; compiler commands are explicitly identified as reconstruction from
the source-bound canonical builder and its recorded `--jobs 1` invocation.

## G004: complete scenario inventory

The umbrella result requires all V001–V012 rows, their original interaction
strings, exact required/hit cell sets and independently validated referenced
archives. It re-runs the historical CPU06 backlog, backlog2, backlog3, retry and
response-boundary archive checks. The existing historical archives are unchanged.
The new scope review records reasons for structurally unreachable cells and an
independent reviewer, rather than silently removing those dimensions.

## Reproduce and audit

```sh
python3 tools/cpu06-backlog4.py run-litmus --jobs 1
python3 tools/cpu06-backlog4.py run-platform --jobs 1
python3 tools/cpu06-backlog4.py run-mmu --jobs 1
python3 tools/cpu06-backlog4.py run-mutant --jobs 1
python3 tools/cpu06-backlog4-code.py run --jobs 1
python3 tools/advanced.py regress --cpu 6 --jobs 1
python3 tools/cpu06-backlog4-regression.py capture
python3 tools/cpu06-backlog4-stress.py run --jobs 1
python3 tools/cpu06-backlog4-stress-boot.py run --jobs 1
python3 tools/cpu06-backlog4.py check
python3 tools/cpu06-backlog4.py self-test
```

The retained commands bind source, binary, timing arguments and raw logs. Every
positive log must contain the exact complete ordered cell set, checked aggregate
totals and normal simulator termination. Debug truncation markers cannot count
as closure. Expected failures must terminate exclusively at their intended
assertion and cannot contribute positive coverage. The damaged-evidence controls
exercise missing/duplicated cells, wrong values, incomplete termination, changed
source/command identities and unrelated errors appended to expected failures.
