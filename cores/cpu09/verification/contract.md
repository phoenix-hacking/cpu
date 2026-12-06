# CPU9 implemented architecture contract

CPU9 implements a distinct Tomasulo scheduler with values held in an ordered data-in-ROB structure. Repeated architectural writers receive distinct dynamic versions. Reservation entries capture their youngest older source producer, including same-bundle dependencies, and keep that identity after later map updates. The committed integer/FP register files update only at ordered retirement.

The detailed [backend contract and twelve-scenario mapping](backend.md) describe the producer maps, conditional map clearing, common result bus, completed-value forwarding, prefix dispatch and nested recovery. The default ROB has eight entries; canonical backend campaigns also use four. The implementation supports at most two dispatches and retirements per cycle, two ALU ports, one iterative MDU, one FP port and one serial-service port. A fair shared result bus accepts one response each cycle. An existing blocked issue offer is stable; new placement prefers an idle compatible port.

The shared [execution boundary](../../cpu08/verification/backend-interface.md) and [frontend contract](../../cpu08/verification/frontend-contract.md) apply. A recovering branch preserves its own result and all older work, removes younger ownership and replays surviving destinations into the speculative maps. Nonzero monotonic 64-bit lifetimes prevent a late response from becoming a new ROB-slot owner's value. Exhaustion is asserted rather than silently wrapped.

Memory, atomics, MMIO and CSR service remains oldest-only. A head store may become visible before its retirement trace; an older instruction cannot still be waiting ahead of that authorization. Standalone external flush requires no accepted, unretired serial effect; integrated cores tie it low. Reset jointly cancels core/FU/cache/external-memory ownership and is not a warm-reset persistence protocol.

`cpu09_core` and `cpu09_smp` contain actual CPU9 backends. The latter reuses the coherent CPU6 fabric around two CPU9 harts. RV64IMAFDC, M/S/U and Sv39 are checked through adapted inherited programs; the FP arithmetic reference remains bounded to its pinned golden corpus. Formal closure, a complete Linux userspace boot, speculative memory dependence and physical design performance remain separate obligations.

See [executable tests](tests.md), [source manifest](sources.json) and [validation](../validation.md). Shared code is an explicit dependency; each stage owns its core, backend, unit tests, UVM test classes, build manifest, lesson and evidence.
