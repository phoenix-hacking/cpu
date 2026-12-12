# CPU16 milestones

1. **Standalone integer execution** introduced the scalar command channel,
   integer lanes, masks, selected permutations, precise element restart and
   stale-response rejection.
2. **Scalar and memory integration is in progress.** The
   [out-of-order build](ooo.f) runs a mixed program on the local four- and
   six-wide host. The shared translation, PMP, trap and CSR paths now handle
   vector operations. The [execution contract](contract.md) includes the
   memory modes, fractional groups and write-bank arbitration. The next
   integration work is to exercise active scalar replay, warm reset, snoops
   and competing translation traffic, then add read-port limits and safe
   producer-to-consumer forwarding.
3. **Architectural qualification** requires the remaining selected V
   instructions, FP results and accrued flags, independent ISA differential
   testing, inherited suites, Linux context switches and performance
   experiments. The [stage requirements](verification.md) remain the
   graduation gate. See [measured results](validation.md) for current scope.
