# CPU16 verification plan

**Partial suite.** See the [measured results](validation.md) and [execution contract](contract.md). The following table defines the full graduation requirements, including inherited suites. All twelve stage scenarios are checked within the [implemented profile](contract.md).
The [decoder census](verification/configuration-results.json) covers V001.
The [mask sweep](verification/masks/results.json) covers V002 and the
[FP differential tests](verification/fp/results.json) cover V006.
The [translated restart sweep](verification/programs/restart.json) covers V004.
The [memory and peer sweep](verification/memory/traffic.json) covers V005.
The [integer permutations](verification/permute/results.json) and
[FP reductions, slides, gather and host workload](verification/reductions/results.json)
jointly cover V007.
The [window sweep](verification/window/results.json) covers V003 and V008
at the [optional issue boundary](contract.md#optional-issue-window).
The existing host continues to issue serially.
The [reset record](verification/reset/results.json) covers V010.
The [two-hart runs](verification/memory/pressure.json) cover the bounded
progress witnesses for V011 under the [shared-port assumptions](validation.md#two-hart-contention).
The [mutation and trace record](verification/standalone-results.json)
covers V012. [Kernel-only Linux results](verification/kernel/results.json)
cover V009 at the [early supervisor boundary](validation.md#early-linux-vector-switches).
The cumulative graduation gate remains open.
Use `make report CPU=16` to verify the evidence and list the remaining count.

## Environment and observation

The integrated target uses the scalar backend in this directory. The standalone benches observe command acceptance, memory transfers and completions. Further integration needs lane and vector-register monitors alongside scalar retirement. The SV reference operates on architectural elements and prescribed numeric semantics, independently of DUT lane scheduling or banking.

A legality model derives register groups, EEW/EMUL, SEW/LMUL and mask/tail rules from the pinned V specification. Maintain per-instruction and per-element identities; compare only defined results and validate agnostic results against the legal outcome set.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU16-V001 | Generate supported and unsupported vtype/AVL settings including zero and boundary lengths. | Independent configuration model checks vl selection constraints, vill handling, and legal register-group alignment. | AVL 0,1,VLMAX-1,VLMAX,VLMAX+1,2VLMAX × SEW × LMUL × supported/illegal. |
| CPU16-V002 | Execute arithmetic with all, none, alternating, and random mask bits under both mask/tail policies. | Element model checks active results and undisturbed preservation; agnostic elements are checked only against permitted choices. | Mask pattern × vl tail length × policy × destination/source overlap. |
| CPU16-V003 | Randomize VRF bank conflicts while varying lane count at a fixed architectural VLEN. | Result scoreboard and bank exclusivity assertions detect dropped/duplicated writes; physical scheduling must not alter semantics. | One/two/all lane conflicts × read/write × widening operation × backpressure. |
| CPU16-V004 | Fault each active element of a page-crossing vector load and restart with nonzero vstart. | Partial-progress model checks fault PC/cause and restart index; younger retirement remains blocked as required. | Fault index first/middle/last × permission/page/access fault × mask enabled/disabled × restart. |
| CPU16-V005 | Exercise unit-stride, strided, indexed ordered/unordered, and segment memory operations. | Byte-level memory and element-identity models check accesses, overlap order where specified, and fault-only-first rules. | Access class × positive/negative/zero stride × cache/page crossing × aliasing × legal mask. |
| CPU16-V006 | Drive FP specials, rounding ties, cancellation, subnormals, infinities, and signaling/quiet NaNs. | Independent bit-accurate SV arithmetic model checks results, canonical NaN policy, accrued flags, and single-rounding FMA. | Operand class × rounding mode × opcode × masked/unmasked; explicit cases distinguish FMA from mul+add. |
| CPU16-V007 | Run ordered/unordered reductions, slides, gathers, compress, and cross-lane permutations. | Architectural reference checks specified reduction order and legal nondeterminism; multiset equality alone is insufficient. | Lane-boundary crossing × vl short/full × destination overlap × all-zero mask. |
| CPU16-V008 | Enable chaining; squash a producer after some consumers have executed. | Prediction/epoch ancestry monitor rejects writes and flags from canceled vector descendants. | Producer beat first/middle/last × branch/value/memory replay × scalar/vector consumer. |
| CPU16-V009 | Context-switch two Linux-style vector contexts with different vl, vtype, vstart and register patterns. | Saved-state reference and privilege model check complete restoration and absence of previous-context observations. | Clean/dirty/off state × interrupt/trap/yield × nonzero vstart × different configuration. |
| CPU16-V010 | Backpressure memory and completion ports; reset with partial vector stores and outstanding loads. | Visibility model follows the declared reset boundary; stale responses cannot write new vector context or complete a new instruction. | Reset at every sequencer state × outstanding element count × response after reset. |
| CPU16-V011 | Saturate scalar, vector, translation and coherence resources concurrently. | No-deadlock obligations require fair downstream service; reservations protect demand/probe progress. | Queue empty/full × scalar/vector request × probe/PTW arbitration; bounded progress witnesses. |
| CPU16-V012 | Mutate mask suppression, element index, vstart update, and an FP flag gate. | Each seeded mutation must fail a named independent element, exception, or flag checker. | All mutation classes detected; cross-configuration architectural traces agree for shared supported programs. |

## Closure and evidence

Close legal SEW/LMUL/EEW combinations, all instruction classes in the advertised profile, element fault/restart crosses, and OS context isolation. Subset bring-up may be labeled a subset but cannot advertise full V until its complete profile is verified.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
