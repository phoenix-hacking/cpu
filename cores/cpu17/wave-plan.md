# CPU17 implementation waves

1. **Static sharing, completed for the bounded profile.** Two private architectural streams, one fetch admission, one physical arithmetic cluster, independent retire paths, tagged memory, static return credits and cold mode selection. Verify colliding identities, sibling progress, tile resets and checker mutations. See [the results](validation.md).
2. **Recovery, capacity and vector contention.** Exercise simultaneous privileged events and one-sided recovery with younger stale work. Add reservation accounting and occupancy-aware arbitration for shared queues. Check partial vector faults and restart while the sibling continues. Exercise quiescent domain changes and predictor policy. Target V002, V003, V004, V006 and V008.
3. **Coherence and workload qualification.** Connect coherent communication and probe progress, re-enable speculation under pressure, verify LR/SC and AMOs and run the solo/pair matrix with matched resources. Target V007, V010 and V011. Complete inherited regression, two-hart supervisor and kernel work, independent architectural models and remaining graduation evidence before closing G001.

The planned waves describe scope. Their number does not estimate remaining engineering effort.
