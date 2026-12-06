# CPU8 implemented architecture contract

CPU8 is a distinct scoreboard backend, with one outstanding writer per architectural register, completion forwarding, and ordered architectural retirement. It shares the RV64 decoder, privilege/translation machinery, FP execution, predictor and coherent fabric documented by earlier stages. It does not instantiate CPU7's serialized execution core.

## State and scheduling

The default eight-entry circular completion queue holds instruction metadata, captured source identities, readiness, operands and results. The backend supports 2–32 entries. Each accepted instruction receives a nonzero monotonically increasing 64-bit token. Exhaustion is asserted; silent wraparound is unsupported.

Dual dispatch accepts a contiguous prefix. An integer/FP destination remains reserved until retirement or squash, even after completion. Dispatch of another writer to the same architectural destination waits. Integer x0 never reserves storage; FP f0 is an ordinary writable register. For each source, dispatch captures either the committed value or the exact pending older writer's token. Completion forwards to matching captured tokens. A younger writer cannot change an older captured operand.

The scheduler reserves the oldest ready instruction compatible with each available port. Two interchangeable ALU ports, one iterative multiply/divide port, one FP port and one serial-service port are exposed. New offers prefer currently idle ports over busy or just-fired ports; an existing blocked offer stays on its original port with unchanged payload. Sources are not reread from the current architectural map at issue.

A fair round-robin common result bus accepts at most one response per cycle. Losing producers retain the entire response. A live token may complete only once and only after an accepted request. A killed token is drained without updating another entry, even if its former queue slot has been reused. In-order retirement accepts at most two completed ordinary instructions; faults and serial operations retire alone. `commit_ready_i` can stall architectural commitment.

## Precise state and irreversible service

Only retirement updates integer/FP architectural state and committed FP flags. A fault reaches the queue head before it raises a trap, preserves all older committed effects and suppresses its own register/memory effects. An early control redirect retains its branch and every older entry, invalidates younger entries and reconstructs destination reservations. Older outstanding units continue to own their tokens; younger late responses remain harmless.

Loads, stores, atomics, CSR operations and MMIO use the serial port only when their instruction is at the actual queue head. A head store or atomic may become externally visible after service authorization and before its later retirement observation. It cannot pass older instructions, and it is not subsequently discarded by a younger branch. This is the irreversible boundary checked by the ownership ledger; it is not a claim that memory responses and retirement occur on the same clock edge. There is no speculative load-store queue in CPU8–10.

A standalone `flush_i` is valid only when no accepted, unretired serial transaction can have external effects. Integrated cores tie it low and use ordinary backend recovery. Reset is joint cold reset of backend, execution units, caches and external memory ownership. It is not a warm-reset protocol for retaining dirty cache contents.

## Frontend and platform

The four-entry decoded buffer feeds dual dispatch independently of execution. It assembles compressed instructions across fetch words, drains accepted stale fetches after redirects, and carries the correct PC/privilege/FP context. Context-changing CSR, system and fence instructions block subsequent dispatch until commitment. Predictor ownership uses a dynamic instruction identity, so repeated visits to one branch PC cannot train or recover the wrong instance.

`cpu08_core` is the single-hart processor; `cpu08_smp` joins two actual CPU8 harts to the inherited MSI fabric. The executable ISA contract is RV64IMAFDC, M/S/U and Sv39, with the bounded FP/reference and platform qualifications from CPU5/6. The inherited two-hart firmware executes atomics, page-table walks, IPI, user traps, SFENCE.VMA and FENCE.I. Full Linux userspace/SMP boot remains a separate graduation obligation.

See the [exact backend interface](backend-interface.md), [shared frontend contract](frontend-contract.md), [executable test mapping](tests.md), [source manifest](sources.json), and [recorded validation](../validation.md).

## Observation and reference boundaries

Backend unit tests supply synthetic independent FU payloads to isolate scheduling, ownership and recovery. They do not claim to verify FP numerical semantics. Full-core tests execute actual instruction bytes and use the independent CPU5 SystemVerilog interpreter and byte memory. The UVM dependency ledger independently reconstructs the youngest live older producer from accepted operation descriptors; it checks version identity, readiness and captured operand values. The architectural interpreter independently decodes program bytes at retirement, providing a separate check of those descriptors' architectural meaning.

The authored CPU, memory/reference/checker and UVM code is SystemVerilog. Python/Make launch tools, check logs, bind evidence to source hashes and summarize coverage; they do not implement processor semantics. Verilator's generated C++ is the simulator's implementation artifact.
