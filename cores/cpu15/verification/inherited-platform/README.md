# Inherited coherent platform mapping on the CPU15 policy core

The adapter binds both original coherent harts to the actual
`cpu15_policy_core`. The original CPU14 service harness, independent firmware
and architectural models, durability/ownership monitor, feature switches and
exact negative gates remain unchanged. The old monitor boundary is preserved
at the accepted cache-side/lower request and response handshakes.

CPU15-specific prediction and runahead are disabled in this inherited
compatibility campaign. CPU14 operand promises and the delivery-mode selection
are retained. Both six-wide harts must announce their distinct IDs and the
selected profile. The original CPU14 fixtures still record the retired
architecture independently from the core.

The full inventory contains 192 positive executions (24 per profile in each of
SMP and coherent replay) and 24 exact monitor negatives across both tiers.
Passing this product requires a validated archive for both tiers; an inventory,
build or partial run does not establish that result. This corpus confirms
inherited coherent software behavior, not a Linux boot or active CPU15
speculation across both harts.

```sh
sh tools/bootstrap-cpu14.sh
python3 tools/cpu15-inherited-platform.py inventory
python3 tools/cpu15-inherited-platform.py run --tier smp --profile 0 --jobs 2
python3 tools/cpu15-inherited-evidence.py validate platform
```

## Accepted execution

Both source-bound archives are present and passed offline validation:
[SMP](smp-evidence.zip) and [coherent replay](soc-evidence.zip). Each contains
96 positive outcomes and 12 exact checker-negative outcomes. All four delivery
profiles completed. Healthy tests preserve the original two-hart software and
coherence checker expectations; the negative tests check that the existing
durable-result, owner and early-retirement checkers reject deliberate faults.
CPU15 stage graduation remains open.
