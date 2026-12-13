# CPU16 milestones

1. **Standalone integer execution** introduced the scalar command channel,
   integer lanes, masks, selected permutations, precise element restart and
   stale-response rejection.
2. **Scalar and memory integration is in progress.** The
   [out-of-order build](ooo.f) runs a mixed program on the local four- and
   six-wide host. The shared translation, PMP, trap and CSR paths now handle
   vector operations. The [execution contract](contract.md) includes the
   memory modes, fractional groups and write-bank arbitration. The
   [reset tests](tb/cpu16_warm_tb.sv) now cover outstanding loads and stores.
   The [peer tests](tb/cpu16_peer_tb.sv) check scalar replay on snoops.
   The [shared-port workload](validation.md#two-hart-contention) checks
   forward progress with competing translations and DMA traffic under
   bounded arbitration. The [bank sweep](tb/cpu16_banks_tb.sv) checks
   write scheduling and measures simultaneous operand demand across
   nine configurations. The optional [issue window](rtl/cpu16_window.sv)
   adds bounded read and write ports, widening, element forwarding and
   cancellation of vector and scalar descendants. Speculative issue
   from the full scalar ROB remains future integration work.
3. **Architectural qualification is in progress.** The arithmetic
   [tests](validation.md) exercise mask policy, destination aliasing,
   binary32 and binary64 results, single rounding and sticky flags. The
   checker controls include masked exceptions and loss of flags at the
   scalar boundary. The [workload runs](validation.md#executable-workloads)
   compare scalar and vector checksums, exercise memory addressing and
   check FP and compaction loops. The [stencil](tb/cpu16_stencil_tb.sv)
   combines 16-bit gathers, scalar inserts and four FP reductions.
   The [supervisor test](tb/cpu16_context_tb.sv)
   saves and restores two vector contexts on one hart. Both host widths
   now also [boot to an early Linux vector test](validation.md#early-linux-vector-switches)
   with the upstream vector switch and restore helpers. V001 through V012
   are checked in their stated profiles. Graduation still requires the
   remaining V profile, broader independent ISA comparisons, inherited
   suites, full OS integration, interference and performance
   experiments. The [requirements register](verification/requirements.json)
   tracks each obligation.
