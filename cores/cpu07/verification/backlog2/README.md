# CPU7 pairing, saved history and actual wrong prediction

This archive closes existing CPU07-V001, V002, V003, V008 and G003. Production
RTL is unchanged. Incorrect RTL copies below are deliberate experiment inputs,
not newly discovered production bugs.

## Pairing policy and actual architectural values

The expanded public pairing-unit product has 42 older and 42 younger templates,
eight register relations, four valid masks, four fault masks and two resource
states: 451,584 independently checked subcells. It covers every simple ALU
family plus serial loads, stores, branches, JAL/JALR, M, FP, CSR, fences,
atomics and FP memory. Existing exhaustive register-function legality tests
remain enabled. Each emitted 256-bit mask contains only comparisons that
actually passed the independent expected-policy checker.

The complete-core companion executes all 30 simple older and younger templates
with all eight alias relations: 7,200 real programs and 237,600 independently
checked retirements. It requires actual dual retirement exactly when the
independent class/RAW/WAW policy permits it. Separate register values distinguish
old and new source data; the sequential architectural oracle checks each lane in
order. WAR reads happen before writes, WAW is rejected, and x0 contributes no
false register dependency. Serial dependency cases additionally connect ALU,
load, multiply and CSR producers to load addresses, both branch source
positions, store addresses and store data, with both nonzero and x0 destinations
and distinct value classes. Those 80 programs bring the integrated total to
7,280 cells and 238,376 checked retirements. These check actual architectural values after pair
rejection rather than inferring correctness from a rejection reason alone.

The policy unit exposes fault and resource inputs. In the real wrapper its
fault inputs are tied low and resources-ready is tied high; engine validity,
serial classification and simple-operation checks prevent faulting or mixed-unit
pairs. The unit product tests those public policy inputs, while real instruction
programs test the supported integrated boundary. No overlapping mixed-unit
completion or speculative younger side effect is claimed. Current native UVM
and the full standalone campaign retain integrated traps, memory, compressed
instruction and architectural branch checks.

## Saved history and repeated cancellation

The independent predictor oracle observes full predictor state, queues and
integer counter tables. It never copies the DUT's packed predictor table or
RAS helper. The new history product has 16 histories × two predicted directions
× two actual outcomes × three delays × four cancellation paths = 768 cells.
It retains the 1,152-cell bimodal product and the original correlated branch,
RAS and reset traffic.

Cancellation paths are none, flush, invalidation, and two consecutive
cancel/reuse operations. In canceled paths a new owner is accepted before the
old token arrives; a stale resolution cannot consume or train that replacement.
The repeated path cancels the replacement again and checks another stale token
against a third owner. A saved-index RTL mutation is rejected by the same full
state oracle.

The root integration reviewer checked the single-context applicability argument
on December 13, 2026. `lookup_ready_o` is false while `pending_q` is set and the
predictor asserts against accepting a second live context. Thus multiple
simultaneously unresolved contexts and nested checkpoints cannot be created by
these supported interfaces. Serial repeated redirects, delay, incorrect
predictions, cancellation and stale-token reuse are reachable and exercised;
the original requirement text is preserved.

## The actual wrong-predictor RTL experiment

`prediction/` compiles two complete CPU7 standalone systems. Only the mutant's
predicted next PC is changed to `lookup_fallthrough_i + 64`. Both binaries run
the same 36-case campaign with per-case program seeds and no memory stalls.
The independent architectural, coherent-byte, ownership and recovery observers
remain unchanged.

Both variants pass 5,820 retirement comparisons. All 72 per-case/hart streams
and all 36 complete coherent-memory snapshots are byte-identical. They include
all meaningful retirement fields, all GPRs and exposed CSR state; only `mcycle`
is omitted, while `minstret` is retained. The dirty-cache-aware memory ledger
prevents equality being inferred merely from backing RAM. Baseline recoveries
are 386; the deliberately wrong predictor causes 3,740. Every one of the
32 prediction-enabled cases has additional actually observed recovery, and the
four disabled-prediction cases remain exact controls.

The companion current-source native UVM archive has 12 passing controls and
exact `CPU07_DIFF` and `CPU07_PREDICTOR_CONTEXT` rejections, with negative
coverage excluded. That passing binary and exact saved-history checker failure,
together with the real wrong-predictor experiment, discharge G003. Neither a
modified success counter nor a checker-only next-PC corruption substitutes for
the compiled RTL experiment.

```sh
python3 tools/cpu04-07-backlog2.py run --cpu 7 --jobs 2
python3 tools/cpu07-backlog2-prediction.py run --jobs 2
python3 tools/cpu04-07-backlog2.py check --cpu 7
python3 tools/cpu07-backlog2-prediction.py check
```

Both validators operate without build directories or simulation tools. Input
receipts, exact source/command/run/binary relationships, raw compiler logs,
actual saved RTL variants and compressed raw architectural transcripts are
retained. Generic and prediction-specific damaged-evidence controls reject
missing receipts, changed compiled sources/tops, substituted binary identities,
incomplete cells/traces and extra errors. The other fourteen CPU7 rows and full
stage/formal/overlap qualification remain open.

Each raw execution log records its full command and the executable SHA-256
captured before execution; the runner verifies that same executable afterward.
The saved experiment origin is used to validate original absolute command paths,
while source and evidence files are read relative to the current checkout. A
validation-only fingerprint history records the portability/parser update; it
cannot update a changed RTL, bench, manifest or executed runner dependency.
