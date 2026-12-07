# CPU12 finite interaction campaigns

`matrix-domains.json` declares the finite products. A declaration is not a
passing result: `tools/stage-qualification.py` recomputes the Cartesian products,
checks every explicit causal exclusion, validates the normal build and run
provenance, and requires each canonical positive run to witness every legal
cell. It does not combine incomplete seeds into coverage. The existing 146-run
baseline remains separately recorded in `canonical-baseline.json`.

## Natural execution and local transition checks

The campaigns use two complementary forms of stimulus. The original frontend,
architectural, UVM, coherence, privilege and predictor campaigns drive their
normal public interfaces. They check the composition of the implementation.
The additional finite products isolate selected transitions when exhaustively
reaching every legal metadata combination through a complete program would
obscure the property being checked.

Such a local product may prepare legal controller or checkpoint metadata at an
inactive clock edge. Its source explicitly identifies those writes. It may
also drive the aligner-to-arbitration request boundary while checking the
arbiter as a component. These preparations are **not reported as naturally
reached processor states**. The following state must still come from real DUT
execution:

- FTQ allocation and accepted predictor lookup identities;
- decoded FIFO references and accepted backend owners;
- accepted fetch requests, their returned bytes, and response ownership;
- raw commitments and registered retirement observations;
- the clocked request decision or recovery result being checked.

Expected answers come from separate SystemVerilog byte, PC, ownership, integer
policy, RAS/history and architectural models. A witness is printed only after
the relevant actual execution and independent checks have succeeded. The
source-bound reports distinguish the local products from natural execution;
no local product replaces the inherited full-core suite.

## Four-lane layout and omitted controls

The layout product contains 6,144 legal tuples: all sixteen length patterns,
all sixteen branch-position masks, eight halfword starts, and no taken branch
or each actual first-taken position. Line crossing is independently derived
from the encoded byte intervals. A taken position absent from the branch mask
is excluded explicitly.

Fifteen compressed warmup instructions and a real jump fill the sixteen-entry
FIFO. The jump targets the requested candidate offset. While dispatch remains
backpressured, the checker waits for all four actual aligner outputs and checks
every PC, raw instruction and length. Each tuple then runs a conditional-control
variant and a direct-control variant, checking the exact retired prefix and
the first target instruction before producing one witness.

The omitted-control product checks conditional branches, direct jumps, calls,
returns and other indirect jumps with zero through four younger prefetched
regions. Response ordering is defined over the entire accepted owner set.
The driver selects the oldest or newest token first and then waits for that
owner's original due time. Selecting only already-mature responses would not
establish the requested order, so the checker independently compares each
returned token with all accepted eligible owners.

## Request classification and lookahead policy

The arbitration product has twelve legal combinations of candidate class,
prefetch capacity, demand arrival and winner. Resident bytes must have an
actual refill; an outstanding candidate must name an actual accepted token;
a new candidate must have neither. Full optional capacity means three
accepted requests, leaving the fourth slot available for a new demand.
Impossible winners are explicitly excluded by those ownership and reservation
rules. A winning request is held for three cycles, checked for stability and
then actually accepted by the transport.

Only legal candidate/controller inputs are prepared for this component check.
The RTL emits `FRONT_PROBE` observations even at full capacity; request
creation, scanning and policy-counter mutations retain their capacity gates.
The ordinary port-driven campaigns independently check duplicate suppression,
pending permission, accepted transport stability and later demand progress.

The lookahead product contains all 240 combinations of degree 0–4, external
pressure 2/3, accepted flights 2/3, confidence 0–3 and selected-prefetch outcome.
Degree and confidence metadata are prepared at the inactive edge; accepted
flights and the selected prefetch owner are never fabricated. A separate
integer model predicts the next policy update. The same accepted token is
then followed through timely refill and use, demand coalescing before late
refill and use, or obsolete response drain without use.

## Recovery and synchronization

The checkpoint mapping products put distinct legal saved snapshots on real
accepted owners, apply actual exclusive, inclusive or committed-checkpoint
recovery, and compare the complete public predictor history and RAS. They
check all RAS depths, all hint actions, retained-owner age, update stage and
history wrap. A resolution redirect before resolution, a redirect after the
selected control commits, and an inclusive replay of a committed owner are
causally excluded. Natural training and retirement campaigns remain the
independent evidence for snapshot creation.

Synchronization is composed at the actual service invalidation boundary.
The frontend product covers held requests, accepted requests, mature responses,
refilled bytes, decoded references, backend references and committed references
with response timing before, on or after invalidation. Separate overlap cases
check a new raw commit and an already committed owner's registered retirement
on the invalidation edge.

The shared service product executes and retires real FENCE.I, SFENCE.VMA and
SATP instructions. It varies response phase, mapping/code context and lower
response delay. In particular, a valid old walker response coincident with a
retiring synchronization instruction must be stalled, drained and restarted
without granting stale prefetch permission. The independent physical memory
model checks the root, final physical address and returned instruction bytes.

Permission cases separately cover bare and Sv39 demand/prefetch behavior,
execute denial, invalid mappings, physical errors, PMP denial and partial
execute authorization. The partial case uses a real four-byte PMP boundary:
a halfword demand at offset two succeeds, while the next halfword faults.
The checker verifies exact token/epoch/address, cause/tval, eventual demand
behavior and the absence of direct speculative updates to architectural trap
CSRs.

## Reset and simulator ownership

The primary reset product uses an actual eight-stage backing pipeline. It
records a real accepted lookup and its exact age, identifies current or
obsolete ordinary-redirect epochs, and varies the active consumers and reset
duration. Every backing response must match an accepted token, epoch, PC and
exact compiled due cycle.

Cold reset jointly cancels transport ownership and predictor pipeline state.
Cleared old responses are not re-injected and are not counted as returned
responses. After reset, numeric identifiers are reused with a changed
instruction image. Fresh accepted lookups and requests must explain all
subsequent observations, bytes and retirements.

The frontend BFM has one clocked worker. `tick()` performs a request/done
handshake with that worker; the worker preserves the original negedge drive,
settled sampling, posedge ownership checks and post-edge checks. This avoids
replicating the entire timed driver into every generated C++ coroutine. It
changes neither the stimulus contract nor the verification requirements.

## Measurements and checker sensitivity

The ablation fixture runs the actual CPU12 core with FTQ depths 2/8 and
prefetch disabled/enabled. Each configuration runs the same eight programs,
prediction disabled/enabled, and fixed external response delays 0/7/31, with
both canonical seeds. Every retirement is checked by the independent SV ISA
model. Complete emitted CSR, integer/FP register and architectural byte states
are compared across timing and frontend configurations; only `mcycle` is
normalized.

`report-frontend-experiments.py` keeps these actual-core observations separate
from eight predictor-only traces and their exact outcome denominators. It
calculates ratios from observed counters and does not infer IPC from predictor
accuracy or queue existence. Its sensitivity tests use clearly marked synthetic
parser fixtures, which are never accepted as processor execution evidence.

Additional negative runs corrupt only sampled observations for aligned bytes,
controller results, checkpoint mapping, arbitration offers and backing lookup
identity. They must fail their exact named checker with the corresponding
same-binary canonical positive control.
