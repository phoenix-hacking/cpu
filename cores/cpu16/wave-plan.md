# CPU16 milestones

1. **Standalone integer execution** covers configuration, grouped registers,
   masking, integer lanes, reductions, slides, gathers, single-field memory,
   precise element restart and late-response rejection. See the
   [tested profile](contract.md) and [results](validation.md).
2. **Scalar and memory integration** must connect the local scalar pipeline,
   ROB, translation, coherence, vector CSRs and traps. Add fault-only-first,
   segment and mixed-width operations, forwarding and bank conflict handling.
   Verify reset and replay with scalar traffic.
3. **Architectural qualification** includes FP, the remaining selected V
   profile, independent ISA differential testing, cumulative suites, Linux
   context switching, interference and performance experiments. Require
   every [scenario](verification.md) and the original graduation gate.
