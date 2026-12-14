# CPU7 fourth backlog: remaining finite verification interactions

This archive retains the original requirement IDs, titles and interaction
sentences. It combines new actual-core executions with previously executed
pairing/predictor matrices and the complete inherited regression campaign.
It does not claim formal proof, OS qualification or unrestricted verification.
The per-CPU ledger keeps G007, G008 and G009 open.

## Candidate positions and physical retirement lanes

The existing supported CPU7 contract is a serialized group scheduler. Only two
simple integer ALU operations can execute as a pair. Loads, stores, branches,
jumps, FP, multiply/divide, CSR, fences, atomics and faults execute individually.
A second instruction in a fetched candidate word is therefore not necessarily
physical execution/retirement lane one. Every following use of “position” means
an address position in the candidate word. The new test records both the
candidate mask and the actual accepted/retired prefix.

The reachability review in `review.json` binds the original production sources
and contract. A physical lane-one branch, fault or memory/FP request cannot be
created at the supported integrated boundary. Such combinations have no
positive coverage claim. The serial behavior that replaces these rejected
pairs is actually executed and independently checked. The public pairing unit
also has a wider input contract: its fault and resource inputs are tested even
though the wrapper ties fault inputs low and resource readiness high.

## New actual-core matrices

`cpu07_backlog4_core_tb.sv` executes production CPU7, MMU and L2 RTL. Its ISA,
register, memory, trap and CSR oracle is `cpu05_ref_pkg`, which does not call the
DUT's arithmetic/decoder helpers. It checks every retirement in program order,
including both physical lanes when a simple pair is accepted. Actual external
memory requests/responses retain owners, and byte writes are compared with
independently retired memory. The core matrix emits 304 positive cells:

| Original requirement | Executed product | Cells |
|---|---|---:|
| V004 | Conditional/JAL/JALR first control instruction; ALU/conditional/JAL/JALR second candidate; every legal first and second outcome; positions zero/four; target alignment zero/two | 80 |
| V005 | Fault in candidate position zero/one; illegal 32-bit/illegal compressed/misaligned load/misaligned store/EBREAK; other instruction ALU/load/store/FP/divide; IRQ absent/present during execution | 100 |
| V011 | Ordered ALU/load/store/FP/divide request classes; complete candidate word or straddle; no delay or held request/response schedule | 100 |
| V012 | Initial fetch/data/predictor-owned fetch response; two layouts and response phases; reset immediately before/after COMMIT recovery and TRAP cancellation; allocated pair response/commit phases | 24 |

V004 checks that an older taken control transfer suppresses the second
candidate's retirement; a surviving second instruction executes with its own
correct outcome. Its measured records require the real recovery event where
the prescribed control flow differs from predicted fallthrough. No fabricated
untaken JAL/JALR cell exists. The first-target and second-target programs end at
different addresses, making wrong target selection visible to the ISA oracle.

V005 observes a synchronous fault while the external IRQ pin is asserted after
the instruction's boundary check. The synchronous fault wins, the faulting
destination stays unchanged, and the other candidate has retired exactly when
it precedes the fault. Physical partial-completion masks for two mixed units
are impossible because no such pair is admitted. Both successful ALU lanes
retire together; the existing pairing-unit fault-mask product verifies all
public rejection inputs separately.

V006 uses the 451,584 executed pairing-policy subcells retained in backlog2,
including all valid masks, all fault masks, resource availability, class and
register relationships. The new core records additionally bind each accepted
prefix to the actual candidate class/mask, and record actual physical request
holds, response waits and control recovery. The no-delay and held schedules
execute the same independent semantic checks. A physical lane-one-only accepted or retirement mask is impossible because
allocation and retirement are prefixes. A candidate-valid mask of binary 10
is reachable: an illegal compressed first instruction can be followed by a
legal second candidate. The added compressed-fault cells observe this exact
mask, reject pairing and verify the older precise fault with no younger effect.
Integer/FP write-port arbitration among mixed pairs is absent from this
contract; rejecting those candidates and executing their serial semantics is
the underlying behavior. The previously archived wrong-predictor RTL experiment
covers recoveries of actually paired simple groups, with identical complete
architectural streams and coherent-byte snapshots.

V011's actual prefix is two only for a complete independent ALU/ALU candidate;
all single-port and straddling combinations execute one at a time. Every
ordered class combination executes both instructions exactly once. FP copies
write writable f0 and are checked as real ISA instructions. No synthetic FP
completion substitutes for these core executions.

V012 records historical candidate mask, current candidate mask and actual
allocated group prefix separately. An initial fetch has no prior candidate and
no allocated group. Data and predictor-owned fetch cases have prior candidate
masks one or three, current candidate mask zero outside DECODE, and actual
allocated prefix one because the load is serialized. Both response presentation
phases are tested. Eight further cells reset immediately before or immediately
after the real COMMIT/predictor-recovery or TRAP/predictor-cancel edge. They
observe the asserted recovery/cancel signal, no pending external response,
and the appropriate absent/present retirement before reset and slot reuse.
Four additional cells admit a real independent ALU pair (allocated mask three),
reset with its predictor-owned fetch response withheld/presented, and reset
immediately before/after its two-instruction COMMIT. The post-COMMIT case must
have exactly two independently checked retirements before the cold reset. Joint cold reset includes the
endpoint and cache, clears predictor ownership and permits no old retirement.
A new program then uses the slots and independently checks its first order,
architectural value and final CSR state. Reset is not a warm-cache retention
protocol. A pending external response coincident with COMMIT recovery or TRAP cancel
is unreachable in the blocking engine: its response is accepted before EXECUTE
and COMMIT/TRAP. The new boundary cells explicitly observe zero pending
responses. Overlapping redirected groups and late pre-reset external responses
are outside the existing single-owner/joint-reset interface contract. Delayed
and stale predictor token responses after repeated cancel/reuse are exercised
by the retained 768-cell saved-history matrix and native UVM observers.

## Inherited, failure/repair and mechanism evidence

The regression archive reruns every declared non-UVM CPU7 run: all four fast
configurations, the unit campaign, seven inherited configurations/controls and
six coherent-platform configurations. The complete earlier native UVM archive
is revalidated: twelve positive runs, two exact checker rejections and all 95
ordinary bins. Successful historical executions are reused through their raw
logs and source-bound receipts.

G005 retains the actual compiled saved-index RTL mutation and its exact
`CPU07_PREDICTOR_STATE` failure. The current original unit RTL is rebuilt and
replayed with the negative run's timing argument. All previously recorded unit
cells must reappear. The new actual-core observer corruption independently
fails at `CPU05_DIFF` and contributes no positive coverage.

G006 compares retained complete architectural traces for the same 140-event
program with single and dual issue. Independent work takes 1,792 versus 1,532
cycles and executes 65 pairs. The RAW-dependent program takes 1,792 versus
1,788 cycles and executes only one setup pair: its dependency prohibition is
actually reached. The checker compares every event, final GPR/CSR state and
coherent memory byte after normalizing only the case number. Only mcycle was
excluded by the original trace producer; minstret remains compared. The public
policy matrix independently checks the RAW condition that limits pairing.

## Reproduction

```sh
python3 tools/cpu07-10-backlog4-regression.py run --cpu 7 --jobs 1
python3 tools/cpu07-backlog4-core.py run --jobs 1
python3 tools/cpu07-backlog4-graduation.py run --jobs 1
python3 tools/cpu07-10-backlog4-closures.py check --cpu 7
```

The final check needs only the repository and Python. It reconstructs canonical
compiler and simulation commands, re-parses retained raw output, checks source
and artifact digests, verifies exact deliberate failures, and validates all
original V-row evidence before accepting G004. Negative and damaged archive
checks are exposed by the wrapper's `self-test` command.
