# CPU15 minimum transport-tag capacity

The actual two-hart CPU15 board exchanged and verified 32 coherent data
signatures with only **one transport tag per hart**. Each hart recycled tag 0
only after the exactly-once board provider certified that the old transport
epoch had drained. The RTL monitor checked the request, drain, outstanding
ownership count, tag and acknowledgment at every observed barrier.

The positive run reached its checked result in 27,387 cycles with 1,178 and
911 reuse barriers, 3,451 and 5,499 retirement records, and zero stale
responses. A separate statically linked input changed one expected signature
and the same model rejected it at the intended data checker.

The [receipt](receipt.json) binds the actual model and workload identities,
unchanged lower-level sources, generated wrappers, logs, and executable
test materials. This adds coverage at the smallest supported allocation
limit. It does not change the physical 16-bit transport field, generalize
to providers that can send delayed duplicates after certification, or
qualify warm resets concurrent with recycling, DMA, Linux, or selective
replay.

From the repository root, with the pinned Verilator and RISC-V tools:

    bash cores/cpu15/verification/linux/platform/epoch/min-epoch/reproduce-min-epoch.sh /path/to/output

To check the existing logs without running RTL:

    python3 cores/cpu15/verification/linux/platform/epoch/min-epoch/verify-min-epoch.py cores/cpu15/verification/linux/platform/epoch/min-epoch
