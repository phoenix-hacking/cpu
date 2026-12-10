# CPU15 actual runahead-adapter bounded safety

This additive campaign elaborates the **unchanged production**
`cpu15_runahead_adapter` and its actual `cpu15_runahead_credits`, with their
original SystemVerilog packages. It extends the scoped architectural-runahead
work with a formal check of the physical request queue and ownership boundary.
It does not change the qualified wave-one, wave-two or wave-three inputs.

## Scope and acceptance

The instance has one data-exploration slot, one reserved core-service slot and
one reserved instruction-fetch slot. All request, response and 344-bit owner
fields retain their actual widths. A symbolic 64-bit constant occupies high
owner fields, so the checker does not truncate identity to a queue index.
The finite workload uses one engine parent context, monotonically increasing
request serials, eight independently symbolic payload/address/version bits,
and arbitrary classes, instruction flags, write/read kinds, errors,
cancellation, consumer backpressure and physical request acceptance.

The declared campaign checks thirteen independent public-interface/history
properties plus ten assertions retained in the actual adapter through twelve
modeled states, starting with a quiescent cold reset. Eight cover goals require
real admissions, transmissions and responses. The negative case removes only
the production prefetch-fill cancellation guard; exactly `formal_fill_valid`
must fail within ten states with a concrete canceled-response witness.

These are declared goals. Accepted execution is recorded only by the current
`evidence.json` and `evidence-run.zip` after `run.py validate` succeeds. This is
bounded component safety; it is not a proof of the whole CPU, all adapter slot
counts, epoch wrap, cache-coherence correctness or unconditional memory progress.
The original CPU15 stage requirements remain open.

## Environment premises

The upstream transport guard returns only an ID that was physically accepted
and has not already completed. Same-edge physical acceptance and response are
allowed. A backpressured response stays valid with unchanged payload until its
consumer accepts it. These are the adapter's provider contract: the separate
cold-domain guard is responsible for rejecting stale/duplicate external IDs.
This harness does not assume that every offered request or accepted obligation
ever receives service, and it makes no bounded or unbounded fairness premise.

The initial reset is quiescent and is released after state zero. No midflight
cold reset, architectural warm reset or parent-context rollover is modeled.
Those require the enclosing drain and epoch contracts. Unaccepted producer
offers may change; only accepted offers create the stored obligations checked
here. Their data and owner remain fixed thereafter despite later input changes.

## Independent checkers and reachability

The harness observes public admission/send/response events, producer handshakes,
and memory ports. It reads no DUT internal queue, arbitration selection or
credit-ledger state. A separate accepted-obligation scoreboard records the
original producer payload, independently formed complete owner, class and
coherence version. Public transport IDs bind those records across the send and
return boundaries. It checks:

- Exact occupied population and reserved core-service observation.
- One legal admission with the complete independently formed owner.
- Immutable physical request payload and original send owner/class/version.
- Exact response owner, class and cancellation state.
- Original core request ID restoration, full engine context/sequence return,
  unchanged response data/error, and actual consumer backpressure.
- Cache-fill eligibility: only accepted, nonerror, uncanceled data-prefetch
  returns; address, data and captured version must match the accepted request.
- Core capacity independent of occupied data-exploration capacity, retained
  canceled obligations, and request stability across physical stalls.

The eight concrete cover witnesses require full data occupancy with both
reservations free; a core admission under that pressure; an instruction-fetch
admission under that pressure; a held canceled physical offer; a canceled
prefetch drainage; a response on its physical request-acceptance edge; an
uncanceled error return; and a core response while data exploration remains live.
A positive bounded safety result is accepted only together with all eight
reachable witnesses and the exact production-source negative.

## Reproduction and evidence

Use the existing pinned CPU14 formal bootstrap, then run:

```sh
python3 cores/cpu15/verification/formal-adapter/run.py run
python3 cores/cpu15/verification/formal-adapter/run.py validate
python3 cores/cpu15/verification/formal-adapter/test_archive.py
```

The self-contained runner derives from the existing formal-wave-two evidence
pipeline. It uses pinned Yosys/Slang, memory mapping, asynchronous-reset
conversion and Z3 bit-vector BMC, with satisfiability prechecks at every tested
state. Safety, reachability and the actual source mutation use separate solver
invocations. Timeouts, unknown outcomes, missing states, unreached covers or
unrelated negative failures reject the campaign.

The archive contains exact source snapshots, tool-file identities, solver
commands and return codes, generated SMT models, raw SMT queries/logs, concrete
VCD witnesses and case receipts. Validation binds this material to the current
source bytes and named property/cover inventories, checks every safety state,
decodes witness cycle/reset/goal histories, and requires the negative witness
to show accepted canceled data incorrectly filling. It executes no archived
binary and needs no installed solver. Exact source and tool hashes are
reproducibility evidence, not external execution attestation.

`test_archive.py` validates a relocated pair and verifies semantic rejection of
rehash-consistent alterations to command bounds, assertion names, cover evidence,
source mutation, and member inventory. These tests check the evidence validator
and earn no additional RTL safety or coverage credit.
