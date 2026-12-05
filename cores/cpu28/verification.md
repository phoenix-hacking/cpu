# CPU28 verification plan

**Status: planned requirements and scenarios. No CPU28 DUT, executable stage suite, coverage result, or proof is claimed by this document.** Inherit every applicable CPU01–CPU27 suite; a changed implementation must re-establish the same contract. Unsupported configuration features are excluded explicitly in the manifest, never silently counted as passes.

## Environment and observation

Compose persistent-metadata, code/domain lifecycle, helper, content/DMA, profile and snapshot agents with the full CPU27 system. Virtual sequences coordinate code replacement, CPU/device writers, guest reuse and complete workload phases.

Independent code-object/version and permission models validate every persistent entry and helper access. Content engines use independent semantic references; profile counters reconcile to observed events, and snapshots compare against a versioned byte model at declared consistency points.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU28-V001 | Replace code at the same virtual/physical address while old metadata fills are delayed. | Code-version/decode oracle rejects old entries and late fills after required instruction/translation synchronization. | Same/different address × version wrap × fill stage × decode-configuration change. |
| CPU28-V002 | Destroy and reuse process/VM/domain identities with persistent predictor and metadata state. | Domain-generation model prevents cross-domain reuse and enforces declared structural/history sharing policy. | Identity reuse × same code hash/PC × private/shared metadata × delayed helper result. |
| CPU28-V003 | Seal regions with writable CPU aliases, device mappings and in-flight writes. | Permission/lifecycle oracle allows immutable optimization only after all required revocation/drain conditions complete. | Writer type × alias count × seal phase × permission/translation cache state. |
| CPU28-V004 | Revoke immutability while untracked/shared copies and DMA readers/writers exist. | Revocation ledger reaches every dependent copy, waits for acknowledgements, then advances version before mutation. | Copy location × revocation phase × late access/fill × notification backpressure. |
| CPU28-V005 | Request lifetime-based dirty discard for valid, invalid and ambiguously owned ranges. | Ownership/disposability model rejects unproven discard and preserves all live committed data. | Dirty/clean × explicit contract present/absent × shared mapping × crash/reuse. |
| CPU28-V006 | Run helper slices with cycles, invalid pointers, revoked mappings and exhausted budgets. | Bounded helper oracle checks permission/context/version and prohibits architectural retirement or speculative visible stores. | Depth/request/cycle limit ±1 × pointer cycle × fault kind × demand-pressure reservation. |
| CPU28-V007 | Exercise hash/copy/compression descriptors with overlap, boundary sizes and malformed formats. | Independent content reference checks exact output or declared error, byte bounds and exactly one completion. | Operation × zero/tiny/max length × overlap class × page/stride/alignment boundary. |
| CPU28-V008 | Overflow profile counters and queues while sampling, filtering and context switches occur. | Event-accounting model checks declared exact/approximate behavior, lost-event reporting and domain attribution. | Counter width boundary × sample rate × overflow mode × context reuse. |
| CPU28-V009 | Write every tracked granule immediately before/during/after a snapshot epoch swap. | Versioned byte/dirty model proves no write omitted from all required snapshots; duplicates follow the declared contract. | Epoch boundary × CPU/DMA writer × partial granule × concurrent clear/scan. |
| CPU28-V010 | Run bounded near-memory traversals with cycles, remote faults and protection changes. | Traversal reference enforces node/work limit, visibility, permission and defined partial-result/error behavior. | Graph shape × bound edge × fault depth × NUMA/tier location. |
| CPU28-V011 | Run cold/warm complete workflows and crash/reset during each persistent-state phase. | Semantic artifact/result oracle compares enabled/disabled builds; restart model rejects stale state and resolves accepted offloads. | Workflow phase × warmness × crash point × VM/process reuse × mechanism combination. |
| CPU28-V012 | Mutate version/domain checks, alias revocation, helper bounds and dirty-epoch handoff. | Lifecycle, permission, bounded-progress and snapshot checkers independently detect the targeted mutants. | All mutations detected; every individual and combined ablation preserves semantic outputs. |

## Closure and evidence

Close persistent identity/version/domain lifecycle, all writable-alias classes, helper bounds, content semantics and snapshot epoch races. Require complete inherited regression and held-out whole-workflow evidence. Proposal estimates and favorable microbenchmarks do not establish production readiness or end-to-end speedup.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
