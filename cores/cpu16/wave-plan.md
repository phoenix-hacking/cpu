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
   Remaining work includes active scalar replay, snoops,
   competing translations, read-port limits and safe
   producer-to-consumer forwarding.
3. **Architectural qualification is in progress.** The arithmetic
   [tests](validation.md) exercise mask policy, destination aliasing,
   binary32 and binary64 results, single rounding and sticky flags. The
   checker controls include masked exceptions and loss of flags at the
   scalar boundary. The [workload runs](validation.md#executable-workloads)
   compare scalar and vector checksums, exercise memory addressing and
   check FP and compaction loops. The [supervisor test](tb/cpu16_context_tb.sv)
   saves and restores two vector contexts on one hart. The Wave 2 work
   above remains open. Graduation also
   requires the remaining V profile, broader independent ISA comparisons,
   inherited suites, Linux context switches, interference and performance
   experiments. The [requirements register](verification/requirements.json)
   tracks each obligation.
