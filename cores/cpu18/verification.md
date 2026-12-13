# CPU18 verification plan

**Waves 1 and 2 have executable evidence for ten scenarios.** See the [validation report](validation.md) for the coverage definitions, [requirements](verification/requirements.json) for interaction mappings and [wave plan](wave-plan.md) for V008, V009 and G001. The [system contract](contract.md) defines the finite configuration. The complete obligations below remain in force, including all applicable inherited suites.

## Environment and observation

Build cache-agent, home-agent, LLC/memory, and backpressure agents around the declared abstract coherence messages. Scale fast regressions from three agents to the eight-core reference configuration; preserve two harts per physical core when SMT is enabled.

Use an independent per-line permission/data model plus a transaction ledger. Observe home decisions, cache permissions, dirty-data transfers, accepted acknowledgements, and architectural memory events through passive monitors. Protocol state names must not be copied wholesale into the oracle.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU18-V001 | Read and then write the same initially uncached line from every tile, including partial stores. | Permission oracle checks single-writer/multiple-reader ownership and exact byte contents; assertions prevent grant before required data/acks. | Initial clean/dirty state × requester/home relation × byte mask × all eight agents. |
| CPU18-V002 | Send competing GetM requests while a GetS transition is incomplete. | Home serialization scoreboard assigns an order and checks every grant against it; at most one incompatible writable copy exists. | Two/three requesters × data-before-ack/ack-before-data × queued/retried conflict. |
| CPU18-V003 | Forward a dirty owner line directly and through the home under independent delays. | Versioned byte model requires latest data; memory is intentionally stale to catch wrong-source reads. | Owner/requester/home distinct/coincident × dirty bytes × forwarding route. |
| CPU18-V004 | Race PutM or PutS with probes and replacement of the same line. | Dirty-data conservation checks exactly one responsible copy or transfer; duplicate responses cannot create duplicate completion. | Eviction/probe arrival order × clean/dirty × local transaction occupancy. |
| CPU18-V005 | Reorder, delay, and duplicate stale acknowledgements at the protocol boundary. | Acknowledgement-set scoreboard counts unique expected sources for the current transaction generation only. | Last ack early/late × duplicate source × stale generation × missing required source. |
| CPU18-V006 | Fill directory MSHRs and endpoint buffers while probes and writebacks need service. | Conservation assertions and a progress watchdog under bounded external delivery detect cyclic resource blocking. | Each buffer full × message class × same/different line × reserved-response capacity. |
| CPU18-V007 | Wrap transaction IDs and reuse entries while old responses are delayed. | Full-identity scoreboard rejects stale data/acks and proves no live ID alias; bound assumptions on epoch reuse explicitly. | ID wrap × slot reuse × delayed message type × home index collision. |
| CPU18-V008 | Run RVWMO litmus families, AMOs, and LR/SC across tiles and sibling harts. | Allowed-outcome oracle separates coherence order from architectural order; AMOs have one linearization and SC follows reservation rules. | Acquire/release/fence × shared line × false sharing × interrupt/replay. |
| CPU18-V009 | Reset the system at each transient phase and exercise any supported tile-reset handshake. | Reset contract requires quiescence, completion, or declared error for every accepted operation; no dirty line disappears silently. | Reset scope × dirty owner × pending probe/ack/data × late old response. |
| CPU18-V010 | Sweep physical addresses across slice and home-map boundaries. | Independent address decoder checks unique home selection and no aliasing; all copies of one line use the same authority. | Every home × boundary address × interleave/hash collision × cache-set conflict. |
| CPU18-V011 | Evict LLC data and directory metadata separately with private copies present. | Inclusion-policy oracle checks preserved tracking or completed recall; mutation dropping the sharer record must fail. | Data-only/metadata eviction × clean/dirty private state × recall backpressure. |
| CPU18-V012 | Delete an ack dependency, corrupt an owner field, and inject a duplicate dirty completion in mutation builds. | SWMR, current-data, and exactly-one-terminal-outcome checkers each reject the corresponding fault. | Each mutant detected at three-agent and reference scale with deterministic seeds. |

## Closure and evidence

Close stable-to-transient and transient-to-stable transitions, all defined racing message pairs, dirty-data conservation, and the stated progress assumptions. Record coherence litmus outcomes and eight-core/sixteen-hart topology evidence. Unsupported hot removal is not simulated as a successful reset.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
