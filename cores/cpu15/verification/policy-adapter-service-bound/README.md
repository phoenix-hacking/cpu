# CPU15 ordinary-request service boundary

This separate conditional proof projects the holder and priority logic from
the exact production policy adapter. An admitted ordinary request can be
preceded by the old held transfer and by at most one competing instruction
fetch. A continuously eligible fetch cannot take the second critical turn.
No new prefetch is selected while the ordinary owner waits. Two holder
selection steps and at most three physical-ready windows give a send bound
of **3R + 2 cycles** when every already-visible transfer encounters ready
within R cycles.

The executable state exploration checks seven ready windows, unconstrained
competing admission, and 21 response envelopes. A deliberately unfair fetch
priority variant leaves the ordinary case unfinished in the same bound.
The source-linked result applies unchanged to the current baseline and the
default-integration branch.

A completed logical operation also needs the provider to present the
ordinary owner's stable matching response within D cycles of acceptance
(including return arbitration and head-of-line delay) and its selected
consumer to accept it within C cycles. Under those explicit assumptions the
composed bound is 3R + 2 + D + C; queued ordinary re-admission needs one
additional slot-release cycle. Cancellation does not remove accepted
ownership obligations. This is an adapter projection, not a proof of
external provider service, universal core progress, or two simultaneously
live ordinary owners. CPU15-V007 remains open for those composition gates.

```sh
python3 cores/cpu15/verification/policy-adapter-service-bound/check.py \
  --adapter cores/cpu15/rtl/policy_integrated/cpu15_policy_adapter.sv \
  --out /tmp/cpu15-adapter-service-bound
```
