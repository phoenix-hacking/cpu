# Broader Linux qualification

These items remain open beyond the kernel-only graduation checkpoint.
They require separate evidence before expanding the release claims.

| Scope | Open work | Acceptance evidence |
|---|---|---|
| Both | Continue through normal kernel initialization, scheduling and userspace | Boot a reproducible userspace image and record S/U retirement, scheduler activity and process exit. |
| Both | Process address-space isolation and signal delivery | Test mapping changes, process switches, fault handling and signal return with independent memory and register checks. |
| CPU15 | Longer multicore Linux workloads | Run concurrent harts with real timer interrupts, coherent atomics and cross-hart translations on the guarded configuration. |
| CPU16 | Standard vector discovery | Qualify extension discovery and software-visible capabilities against the supported instruction set before advertising a full vector profile. |
| CPU16 | Scheduler-managed vector state and signal frames | Exercise unrelated processes with different vector state, preemption and nested signals. Verify saved registers, restart position and control state after each return. |
