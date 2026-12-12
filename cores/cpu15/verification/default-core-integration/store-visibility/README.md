# CPU15 replayed-store visibility control

The release-candidate family is exercised in a separate, named verification
fixture. The wrong load prediction is discarded, the real retry retires with
value 9, and its dependent value 12 must be placed on the actual accepted
store transaction. Both healthy seeds pass the store comparison and 272
independent retirement checks. Ownership and physical request-byte checks
stay enabled.

The separately compiled control substitutes the stale dependent value 10
for the correct data 12 *before* the real transport adapter captures the
store owner. It preserves transport-byte conservation, reaches the external
accepted store port, and fails the independent architectural store oracle
on that precise transfer. Neither the reference model nor retirement trace
was mutated.

This adds a concrete store-boundary negative to V012. It does not establish
all late-fill, eviction, pollution, or rejection bins. Production RTL is
unmodified by the fault injection.

```sh
bash cores/cpu15/verification/default-core-integration/store-visibility/reproduce.sh /tmp/cpu15-store-visibility
```
