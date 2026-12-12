# CPU15 exploratory-fill behavior at the cache boundary

This directed test instantiates the actual CPU15 data-cache RTL with four
banks, eight words and one or two demand ports. It drives only published
interfaces. A separate demand/response checker verifies returned data, IDs,
lower-memory traffic, and lack of duplicate completions.

- Prime one word through normal memory, then compare a demand-only hit
  with the extra physical demand miss caused by a conflicting speculative fill.
- Check that a normal refill beats a same-bank speculative fill while
  different banks accept both writes on the same edge.
- Inject a matching-version exploratory fill while the lower demand for
  that address is already outstanding; the original demand owner must
  still finish exactly once through the lower response.
- Check that an unrelated write offer suppresses the speculative fill,
  while the ordinary write and its lower response remain valid.

The test compiles two distinct control versions of the actual RTL: one
omits the same-bank refill exclusion and one omits the write-offer
exclusion. Each must trip its exact independent checker, with no passing
marker. The production sources are unchanged.

This is a cache-interface witness, not evidence that the current CPU15
run-ahead controller and adapter naturally present all of these collisions.
In particular the local outstanding-demand case does not certify the full
core's late-fill metric.

Run with Verilator 5.054 and GCC 14.2:

    bash run.sh /path/to/exact-candidate /path/to/fresh-output
