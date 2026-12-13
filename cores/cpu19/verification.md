# CPU19 verification plan

**All 12 stage scenarios and G001 have finite evidence.** See the [measurements](validation.md), [requirements](verification/requirements.json), [declared profile](contract.md) and [wave map](wave-plan.md). The [graduation checker](verification/wave3/audit.py) reconstructs measured cells from the original event rows. The proof is bounded and the Linux endpoint is an instrumented early supervisor probe.

## Environment and observation

Use UVM injection/ejection agents at every router endpoint and passive monitors at every link. Run topology-only tests before connecting the real coherence controllers, then run both environments cumulatively.

An independent route checker validates XY turns and boundaries. A packet ledger compares accepted endpoint messages with reassembled deliveries by full identity and payload; separate monitors count flits, buffer reservations, credit return, and virtual-channel ownership.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU19-V001 | Send packets between every ordered source/destination pair, including self and boundary ports. | Independent coordinate routing model rejects illegal turns, off-mesh outputs, and incorrect delivery. | All 256 source/destination pairs × each message class × every legal turn/hop distance. |
| CPU19-V002 | Mix one-flit and maximum-length packets; stall between every adjacent pair of flits. | Framing checker enforces one header/tail sequence and exact reconstructed payload; body flits retain the header route/identity. | Length × stall position × interleaved VC × malformed header/tail negative cases. |
| CPU19-V003 | Randomize link pipeline and credit-return delay with nearly full input buffers. | Capacity conservation includes occupied, reserved, in-flight and available resources; no underflow/overflow or double credit. | Every credit count boundary × send/return simultaneous × all link directions. |
| CPU19-V004 | Compete for virtual channels and release a tail on the same cycle as a new allocation. | Ownership model checks unique allocation, no premature release, and stable packet route until tail acceptance. | Allocate/free coincidence × packet length × blocked output × VC reuse. |
| CPU19-V005 | Drive persistent contenders toward one output while periodically releasing the sink. | Bounded-service property uses accepted service opportunities and declared fairness assumptions, not unconditional cycle progress. | All input priority rotations × eligible contender count × long/short packet mix. |
| CPU19-V006 | Place a blocked packet ahead of traffic to a free destination, with one and multiple VCs. | Scoreboard checks correctness and independent counters quantify head-of-line blocking; no bypass violates packet ordering. | Blocked/free destination pair × VC partition × buffer depth × packet length. |
| CPU19-V007 | Saturate requests while dirty-owner data, invalidation acks, and writebacks must return. | Protocol/network dependency obligations plus bounded-delivery watchdog establish reserved progress paths. | Every coherence class × full request buffers × pending home transaction × response backpressure. |
| CPU19-V008 | Apply endpoint backpressure and inject invalid destination/type combinations. | Acceptance/terminal-outcome ledger ensures no dropped message; malformed inputs follow declared error behavior. | Endpoint full × error type × valid traffic adjacent to rejected packet. |
| CPU19-V009 | Reset or retrain at every link/VC state and delay old flits and credits past restart. | Epoch/reset model prevents stale packet delivery and reinitializes matching credit capacity at both ends. | Reset scope × flit phase × outstanding credits × asymmetric readiness. |
| CPU19-V010 | Wrap network and coherence transaction IDs under out-of-order packet completion. | End-to-end full-identity scoreboard prevents reuse collisions; coherence IDs survive serialization and reassembly. | ID wrap × same payload/address × different source/domain × delayed completion. |
| CPU19-V011 | Sweep load through saturation on synthetic patterns and actual coherent SMP traffic. | Accepted-minus-completed accounting equals live work; all bounded tests drain, and metric counters match passive monitors. | Uniform/hotspot/transpose/local × below/near/above saturation × all links occupied. |
| CPU19-V012 | Mutate credit return, tail release, route computation, and response-class separation. | Credit, framing, route, and progress checkers must each reject their assigned mutation. | Every mutant caught with bounded run, preserved traffic trace, and named failing checker. |

## Closure and evidence

Close all source/destination routes, credit boundaries, simultaneous allocation/release events, and end-to-end coherence under saturation. Publish the network and protocol dependency graphs plus assumptions; simulation without a hang is not a general deadlock proof.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
