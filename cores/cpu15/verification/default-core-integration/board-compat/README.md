# Default-name candidate: CPU15 OpenSBI compatibility

The exact candidate tested in the default-source fixtures completed the
two-hart OpenSBI handoff in 2,669,591 cycles with normal 65,536 transport
tags. Hart 0 and hart 1 retired 1,317 and 56,994 supervisor instructions.
The candidate matched all 40 archived progress and terminal observations,
including the first provider-certified tag recycle. The static profile
audit separately checks the unchanged public policy-core interface and
the board's speculation/reset configuration.

This is a native CPU15 firmware compatibility witness. It is not a Linux
userspace verdict, a proof of arbitrary board equivalence, or a change to
the baseline Linux checkpoint. Both RTL sources and boot image/DTB identities
are bound in the receipt.

```sh
bash cores/cpu15/verification/default-core-integration/board-compat/reproduce.sh \
  /path/to/opensbi-1.6.tar.gz /tmp/cpu15-default-hsm
```
