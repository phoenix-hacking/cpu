# CPU14: reading an actual recovery edge

This trace is extracted from the passing [recovery composition report](verification/evidence/recovery-composition/report.json) and its [raw execution archive](verification/evidence/recovery-composition/wave3-run.zip). The [machine-readable selection](verification/evidence/qualification/recovery-trace.json) binds each row to its run and log hash.

The fixture connects the actual qualified backend, bounded memory path, DTLB, banked cache and coherent fabric. Its independent SystemVerilog age, byte and ownership ledgers check every selected edge and the final drain. Scalar and branch response services are explicit testbench boundary models; complete ISA programs are checked in the separate full-core campaigns.

## Reading the table

All rows use seed 1, clustered queue-balance placement, one-port quotas, remote latency 5, and occupied-queue pressure. Each row comes from a separate reset fixture. Cycle numbers are cumulative simulation edges, not a continuous instruction sequence across rows. The concurrent owners are the resolving store (S), returning load (L), newly accepted miss/merge request (M), and branch result (B). The completed older head has token 3, and commit-ready is asserted on every shown edge.

| Branch is older than the first load | First load already completed | Coherent probe | Cycle | Concurrent owners | Recovery cutoff | Cutoff is killed |
| --- | --- | --- | ---: | --- | ---: | --- |
| no | no | no | 24609 | S5 / L6 / M9 / B10 | 6 | yes |
| no | no | yes | 24806 | S5 / L6 / M9 / B10 | 6 | yes |
| no | yes | no | 25349 | S5 / L7 / M9 / B10 | 6 | yes |
| no | yes | yes | 25550 | S5 / L7 / M9 / B10 | 6 | yes |
| yes | no | no | 26040 | S5 / L7 / M10 / B6 | 6 | no |
| yes | no | yes | 26226 | S5 / L7 / M10 / B6 | 6 | no |
| yes | yes | no | 26737 | S5 / L8 / M10 / B6 | 6 | no |
| yes | yes | yes | 26929 | S5 / L8 / M10 / B6 | 6 | no |

## What the edge demonstrates

When the first speculative load is older than the branch, resolving the store selects an inclusive load replay: the load itself and younger owners are killed. When the branch is older, its exclusive recovery wins; the branch can become durable while the younger loads and miss requests are removed. A completed load remains subject to the same memory-order correction.

Commit-ready alone does not authorize retirement during redirect arbitration. The fixture checks that retirement is suppressed on this edge, the older head and store survive, all accepted transactions drain with their original identities, and exactly one authorized store eventually reaches memory. A coherent probe changes whether the concurrent request can merge with the previous miss generation; the checker requires the correct new miss or merge outcome.

After drainage, the independent ledger checks survivor registers, killed destinations, physical-register conservation, the exact final store bytes, and the absence of pending routes or abandoned unit responses. The displayed row is emitted only after the edge population and priority checks; its paired cell marker is emitted after these final obligations pass.

## Reproduce a failure and its repair

The campaign includes two reversible observer mutations. One changes the observed recovery cutoff and must fail at `CPU14_RECOVERY_PRIORITY_ORACLE`; the other changes an observed killed architectural destination and must fail at `CPU14_RECOVERY_ARCH_ORACLE`. Removing the mutation restores the ordinary checked run. An unrelated crash earns no negative-test credit.

```sh
make bootstrap14 CPU=14
python3 tools/cpu14-recovery-composition.py wave3 --jobs 1 --publish
python3 tools/cpu14-archive.py --driver tools/cpu14-recovery-composition.py
```

The [finite contract](verification/qualification-contract.md) distinguishes this actual-backend interaction evidence from complete architectural execution, bounded formal proofs and physical implementation measurements.
