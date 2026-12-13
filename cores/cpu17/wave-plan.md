# CPU17 implementation waves

1. **Static sharing, completed for the bounded profile.** Two private architectural streams, one fetch admission, one physical arithmetic cluster, independent retire paths, tagged memory, static return credits and cold mode selection. Verify colliding identities, sibling progress, tile resets and checker mutations. See [the results](validation.md).
2. **Recovery, capacity and vector contention, completed for the bounded profile.** Simultaneous privileged events, one-sided recovery with late writeback, six admission budgets, occupancy-aware fetch, shared vector execution and quiescent mode changes cover V002, V003, V004, V006 and V008. Physical private queues retain fixed sizes.
3. **Shared data and workloads, active until graduation.** V007 checks atomic updates, message passing, reservation invalidation and cache replay. V010 fills both harts' memory credits while the real runahead engines execute, then independently saturates the home and return tables. V011 compares five kernels across four policies with matched solo baselines. See the [measurements](verification/workloads.csv).

**Graduation G001 remains open.** The Wave 3 experiments pass for the declared profile. The curriculum counts Waves 1 and 2 as complete until the final graduation gate passes. The shared RAM is a bounded coherent target. Extending sharing to the system memory map, testing supervisor and kernel operation with two harts, independently checking architectural and memory-model outcomes and completing cumulative inherited regression remain separate work. Full user space is deferred.

The three waves describe scope. Their number does not estimate remaining engineering effort.
