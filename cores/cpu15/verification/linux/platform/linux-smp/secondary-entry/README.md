# Secondary-hart Linux entry on baseline CPU15

On the actual CPU15 compatibility simulator, hart 0 left the OpenSBI wait loop after Linux began secondary bring-up. The reference checkpoint observer first saw a software interrupt and hart 0 executing OpenSBI's PMU initialization. At subsequent saved boundaries, both physical harts were in supervisor mode with Sv39 active. Hart 0 retired Linux instructions and reached the kernel routine identified in the receipt.

This is the baseline CPU15 revision and the same pinned Linux run as the [prior boot-hart Sv39 evidence](../vm-receipt.json), not the separately staged release candidate. No user-mode instructions were observed and the full checked SMP init/shared-workload marker is not claimed. Neither the guest RAM nor the seed-bearing board file is included.
