# CPU26 verification plan

**The CPU22-based branch has executed all 12 scenarios under the [finite contract](contract.md).** See the [measured cases](validation.md), [replay targets](wave-plan.md) and [requirement ledger](verification/requirements.json). G001 stays open for the cumulative CPU23–25 platform and inherited suites. The original scenario rows below remain normative for that integration.

## Environment and observation

Add a deterministic UVM fault-injection service, memory-codeword agents, scrub control, error/poison monitors, debug/test agents and RAL models. Coordinate fault timing with coherence, retirement, DMA, guest transitions and link recovery.

Use independent coding arithmetic, a committed-data/version model, and a containment ledger. Scoreboards classify observed outcomes rather than counting every detected error as successful recovery; paired security runs explicitly define public/secret state and allowed observations.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU26-V001 | Inject every single-bit and every double-bit pattern for each selected finite SECDED codeword layout. | Independent algebraic decoder checks single correction and double detection; assert corrected data equals original for promised cases. | Data/check bit × codeword type × read/write/partial-write path × syndrome class. |
| CPU26-V002 | Inject odd/even-weight errors into parity-protected tags/control fields. | Parity oracle checks its declared detection limits and verifies the specified fail-stop/retry path without claiming correction. | Protected field × odd/even weight × active/inactive entry × error response. |
| CPU26-V003 | Corrupt clean and dirty cache lines beyond correction, including dirty remote owners. | Latest-data/poison ledger forbids stale refills and ordinary success with poisoned data; containment reaches defined software boundary. | Clean/dirty × owner/home/requester location × poison transfer × consumer kind. |
| CPU26-V004 | Race scrub reads/writes with stores, evictions, probes and another correction. | Versioned byte model prevents stale scrub overwrite and duplicate/missed reporting; arbitration preserves coherence. | Scrub phase × concurrent event × same/different codeword × corrected-data reuse. |
| CPU26-V005 | Corrupt ROB, rename, PRF and recovery metadata at allocation, completion and commit. | Architectural oracle checks no wrong destination/value commits; each protected field follows documented recovery or fail-stop policy. | Structure × field type × pipeline phase × older exception/branch recovery. |
| CPU26-V006 | Corrupt directory owner/sharer/transaction metadata during remote transfers. | Permission/data-conservation oracle detects conflicting ownership or lost dirty data; errors cannot be converted to successful grants. | Metadata field × stable/transient state × interdomain transaction × ack phase. |
| CPU26-V007 | Combine packet corruption/retry with poisoned memory and DMA completion. | End-to-end error identity survives transport and IOMMU contexts; exactly one correct terminal error or recovery is reported. | Link/memory fault pair × retry count × guest/device identity × error backpressure. |
| CPU26-V008 | Generate repeated errors while reading/clearing logs and filling report queues. | RAL/telemetry predictor checks defined first/multiple-error, overflow, clear and interrupt semantics without dropping required attribution. | Error severity × overflow boundary × read/clear coincidence × guest visibility. |
| CPU26-V009 | Attempt unauthorized debug/test operations before and after boot/authentication transitions. | Authorization-before-effect assertion prevents halt/register/memory side effects; permitted access matches declared policy. | Operation × authorization state × reset/lock transition × domain target. |
| CPU26-V010 | Run paired domain-switch/SMT/speculation scenarios with controlled secret changes. | Information-flow checker compares declared public observations under explicit assumptions; unexpected cross-domain state exposure fails. | Sharing policy × predictor/cache/scratchpad state × domain reuse × observer class. |
| CPU26-V011 | Reset during correction, poison reporting, MBIST and debug state changes. | Reset/test-mode model resolves outstanding errors and prevents test state or old-epoch transactions leaking into normal operation. | Reset scope × test phase × error queue full × retained/nonretained state. |
| CPU26-V012 | Mutate ECC decode, scrub version check, poison propagation and debug authorization. | Coding, latest-data, containment and authorization checkers must each catch their target mutation. | Every mutant detected; injected faults have reproducible site/mask/event and classified outcomes. |

## Closure and evidence

Close the stated code guarantees, selected protected-structure fault matrix, scrub races, poison containment and debug negatives. Publish fault and threat models separately. Code coverage or a random fault count is not FIT, availability, cryptographic or whole-system noninterference proof.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
