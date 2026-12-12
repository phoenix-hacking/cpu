# Revalidated CPU15 release-candidate CI receipts

For the [exact release candidate](https://github.com/phoenix-hacking/cpu/commit/6468285166334f80b05d4eead917baf05ac46f52), all eleven native jobs and the formal job passed in [run 48915284234](https://github.com/phoenix-hacking/cpu/actions/runs/48915284234). The original workflow remains red because the aggregate job stopped at the pre-existing inherited inventory's stale core/backend source digests.

The isolated audit checked the twelve outer ZIP digests against the original Actions job log, installed the same expected files as the aggregate step, and reproduced the stale-inventory rejection. Regenerating the inherited inventory changed exactly the two expected source digests and no outcome, classification, count or RTL bytes. The [candidate inventory correction](https://github.com/phoenix-hacking/cpu/commit/8ddb73226cedc50bab08d0a85b3ae67ddfb72004) is on a separate branch so it does not replace the baseline inventory on main.

After this metadata correction, the exact archive-based `report` and `validate` targets and the repository's `curriculum-check` all passed. No native test or solver campaign was rerun. The saved index is the product of that audit; its certificate/ZIP paths refer to the source-bound CI artifacts installed in the isolated checkout. It is not an index of the baseline tree on main.

These receipts protect the twelve finite products, not stage graduation or a Linux-userspace claim.
