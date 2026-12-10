# CPU15 architectural control-boundary qualification

This campaign executes the unchanged `cpu15_runahead_core` at six-wide issue with runahead disabled. It checks seven actual architectural boundary operations, each with value prediction disabled and enabled: plain FENCE, FENCE.I, SFENCE.VMA, a SATP write, MRET from machine to user mode, ECALL to the machine trap handler, and SRET from machine to supervisor mode.

Each case first retires three same-PC load observations, forces a real coherent miss, and executes a fourth call. Enabled cases must admit a prediction and supply a real dependent operand capture. Physical data responses are held for 64 cycles; this campaign checks the context boundary and does not add a separate consumer-completion timing cross. Another real store and FENCE establish a post-boundary miss. Plain FENCE must retain the learned value. Every invalidating operation must produce a cold lookup at that same load PC. The first post-boundary load trains only at its real retirement. Lower-privilege entry uses executed PMP and return-state CSR instructions; the testbench does not modify DUT state.

An independent RV64 interpreter checks every retirement record. Every enabled run must also exactly match its disabled architectural trace. A coherent byte oracle and independent next-instruction preview authorize each physical store. Provider response stalls are finite and seeded. Public admission, capture, training and cumulative counter observations must agree. Native functional coverage has 14 completed-case bins, ten independently checked mechanism bins and two illegal default bins.

The negative build changes exactly the production core's table-flush expression to omit context invalidation. It must fail the independent `CPU15_CTL_CONTEXT_LOOKUP` checker; unrelated assertion failures or positive completion cannot qualify it.

## Reproduce

```sh
python3 cores/cpu15/verification/control-completion/run.py run --jobs 1
python3 cores/cpu15/verification/control-completion/run.py validate
python3 cores/cpu15/verification/control-completion/test_runner.py
```

The campaign uses the repository's pinned Verilator and host compiler. Its certificate binds actual compiled source bytes, compiler recipe, native ELF binaries, execution logs and native functional coverage. Two seeds execute the positive core; one executes the real RTL mutant.

## Remaining scope

This is partial evidence for CPU15-V002 and CPU15-V010. It does **not** implement privileged prediction-disable CSRs, simultaneous trust-domain tags, arbitrary same-PC domain collisions, or a whole-stage qualification. The production integration still uses fixed predictor domain zero and external enable pins stable per run. These tests establish isolation by architectural invalidation at actual privilege/context boundaries and retention across plain FENCE. Dynamic enable changes, full domain policy, broader speculative access classification, runahead domain transitions and CPU15 graduation remain open.
