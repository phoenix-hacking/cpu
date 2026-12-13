# CPU7 predictor interaction evidence

The predictor unit is exercised through its public lookup, resolution, flush and
invalidation interfaces. Its independent oracle uses integer counter tables and
queues, not the RTL's packed predictor arrays or RAS helper function. Test setup
trains predictor state through ordinary transactions; no DUT storage is forced.

## Measured products

| Campaign | Measured cells | Axes |
|---|---:|---|
| Bimodal | 1,152 | 16 table indices × 4 counter values × 2 outcomes × 3 BTB alias states × 3 delay classes |
| Saved history and cancellation | 576 | 16 histories × 2 predicted directions × 2 outcomes × 3 delay classes × 3 cancellation choices |
| Existing pairing matrix | 262,144 | 32 older templates × 32 younger templates × 8 alias relations × 4 valid masks × 4 fault masks × 2 resource states |

The BTB states are a matching tag, invalidated entry, and colliding index with a
different full-PC tag. Delays are zero, one and seven cycles. Cancellation is
none, flush or invalidation. In canceled cases a new context is accepted before
the old token returns, so stale resolution must preserve the replacement owner.
Every cell is emitted only after the independent oracle checks the prediction
and the complete next predictor state.

The full unit campaign retained its existing biased, alternating, correlated,
colliding-PC, RAS and reset traffic. It completed 381,452 pairing comparisons,
92,771 predictor-state checks, 14,994 lookups and 14,607 resolutions. An isolated
RTL variant uses current speculative history in place of the saved lookup
index; the unchanged oracle rejects it at exactly `CPU07_PREDICTOR_STATE`.

The companion `uvm/` report supplies full-core architectural branch-resolution
and predictor-context evidence for CPU07-V007. All twelve positive UVM runs
passed, with 95/95 defined ordinary bins hit by positive runs only. The two
checker controls were rejected exclusively at `CPU07_DIFF` and
`CPU07_PREDICTOR_CONTEXT`; their logs are retained and their coverage is excluded. The other saved-history and
pairing products are partial evidence for their broader requirements.
CPU07-V008 remains open: this implementation has one live predictor context,
and these finite unit products do not establish all the original nested and
integrated obligations. CPU07-G003 also remains open until its specifically
required whole-core wrong-predictor RTL experiment is qualified.

```sh
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
python3 tools/cpu04-07-backlog.py run --cpu 7
python3 tools/cpu07-backlog-uvm.py run
python3 tools/cpu04-07-backlog.py check --cpu 7
python3 tools/cpu07-backlog-uvm.py check
```

The check commands revalidate retained observations and source hashes without
running simulation. Production RTL is unchanged by the negative experiment.
