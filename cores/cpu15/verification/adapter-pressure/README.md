# Actual adapter reservations and bounded finite service

This campaign exercises the unchanged production `cpu15_runahead_adapter` and
its real credit ledger at **one, two and four data-prefetch slots**. It supplies
new finite evidence toward CPU15-V007; it does not graduate CPU15 or prove
unbounded memory fairness.

## What the reservations mean

Slot 0 owns one ordinary core-service request, which can be the original
runahead trigger. Slot 1 owns an explorer instruction fetch. Slots 2 onward own
data prefetches. The credit ledger's historical `demand` name refers to the
instruction-fetch reservation at this adapter boundary. It must not be
interpreted as a second independently outstanding architectural demand slot.

The fixture first fills a selected number of exploration slots, then presents
independent ordinary and instruction-fetch requests. Both must be admitted while
all data-prefetch slots are occupied. It then presents a new ordinary demand
with a different caller ID while the first ordinary request remains live. That
new demand must wait, retain its identity, be admitted after the original
response, and complete under the explicitly bounded provider used here.

Every slot count executes three pressure targets (0, E−1, E), two cancellation
choices, and two provider envelopes: **12 cases per execution**, at seeds 1 and
42. At E=1, the empty and near-full targets both mean zero data prefetches; these
are distinct named executions of the same initial occupancy, not extra unique
physical states. There are six positive executions and one exact RTL negative.

## Provider contract and service limit

Initial backpressure is deliberate while the test establishes its owner set.
The service clock begins only after that preparation. No new exploratory traffic
is injected during the service phase. The provider returns only an accepted
physical owner, exactly once, in FIFO order, with stable data while stalled.

| Envelope | Physical ready gap R | Response eligibility delay D | Consumer ready gap C |
|---|---:|---:|---:|
| Fast | 1 cycle | 1 cycle | 1 cycle |
| Delayed | 3 cycles | 5 cycles | 3 cycles |

The finite experiment contains at most E+3 requests: E initial data prefetches,
one instruction fetch, the original ordinary request, and the queued ordinary
demand. The conservative completion limit from service start is
`4 + (E+3)*(R+2+C) + D` cycles. The two extra cycles per physical transfer cover
the adapter's registered holder selection/turnover. The acceptance rule checks
this limit against actual second ordinary-response acceptance, not an internal
ready bit or an empty queue.

This bound applies to this finite offered workload and stated provider. It is
not an arbitrary sustained-traffic guarantee, proof of external provider
fairness, or evidence that a trigger and a second ordinary demand coexist in
different live adapter slots.

## Independent checks

The public-interface scoreboard stores each accepted request, complete 344-bit
owner, coherence version, reservation class and cancellation state. It compares
physical sends and responses with that independent history, checks the restored
ordinary caller ID, and rejects slot reuse, dropped or duplicate ownership,
changed held requests, wrong response classes and unauthorized fills.
Cancellation retains accepted obligations until drainage; canceled explorer
requests may finish but cannot offer data fills. The provider also holds
responses under actual destination backpressure. All production assertions
remain enabled; the fixture uses no hierarchical forcing or internal DUT state.

The negative removes the production selection of an ordinary request when it is
the only unsent critical request. The accepted local demand then starves despite
the bounded provider. The run must fail exactly `CPU15_AP_DEMAND_PROGRESS` in
the first four-slot case; a compile failure, generic timeout, unrelated assertion
or successful run is rejected.

Source-bound `evidence.json` and `evidence-run.zip` retain native logs, raw
coverage, binaries, actual mutated bytes and reproduction commands. Twelve
ordinary coverage bins must be hit and the illegal bin must remain zero in each
positive database. The validator independently enumerates each product and its
request/fill/cancellation counts. This is component simulation, complementary to
the existing one-slot bounded adapter safety proof and full-core runahead tests.
There is no new architectural retirement, coherence-system, reset or identity
rollover proof in this campaign.

```sh
sh tools/bootstrap-cpu14-wave3.sh
python3 cores/cpu15/verification/adapter-pressure/run.py run --jobs 1
python3 cores/cpu15/verification/adapter-pressure/run.py validate
python3 cores/cpu15/verification/adapter-pressure/test_validator.py
```
