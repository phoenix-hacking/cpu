# CPU7 actual-engine reduced formal proof

This harness instantiates the unchanged production `cpu05_engine`, CPU7 pairing policy, integer ALUs and compressed-instruction decoders. The package types and all instruction/data widths remain unchanged. The FP result function, CSR bank, PMP functions and translation unit are abstracted by replacing only their outputs with unconstrained values at every clock. Yosys `cutpoint -blackbox` materializes those values as 18 SMT any-sequence sources. Ten explicit top input ports retain instruction/data responses, memory service, pair admission, prediction and interrupt inputs. The archived SMT model checks those sources explicitly. The abstraction enlarges the behavior set; safety does not assume their values or their service timing.

## Safety and correspondence

A reset base and temporal induction prove the independent observer on the production transition relation. Assertions establish pair admission as a contiguous prefix, joint retirement with consecutive order/PC, distinct integer destinations, absence of FP/memory effects in admitted pairs, exact transfer of held retirement records, architectural PC selection from actual executed next PCs, and precise trap suppression of younger effects. A fully symbolic register-index input universally selects each register; assertions prove both integer retirement writes and the FP retirement write reach the committed bank with the stated port priority. During speculative prefetch, every older instruction field and all architectural registers remain unchanged. Arbitrary prediction addresses and validity have no accuracy assumption.

This CPU deliberately rejects RAW/WAW pairs and supports only simple integer ALU pairs. The separate all-input production pairing proof establishes that exclusion. Consequently an admitted pair has no intra-group RAW forwarding conflict; the register-update theorem proves prior groups deliver their architectural values before the serialized next group executes. Mixed-unit dual grants, younger branch lanes and younger fault lanes are not implemented and are not claimed. The inherited actual-core matrices check the fallback serialization and architectural semantics.

Reachability invariants are assertions within the same inductive theorem, never assumptions: pair-state restrictions, policy legality, event validity, and clean control flags in fetch/decode/execute phases. This prevents arbitrary induction states from inventing malformed held pairs or completed data records.

## Separate progress contract

Safety has zero assumptions. The `FAIR=1` theorem assumes a translation request, translation result, memory request, memory response, or sleeping-hart wake is serviced by its fourth waiting opportunity. This bounded fairness is explicit and includes the necessary wake condition for WFI. It does not assume predictor accuracy, valid instructions, successful translation, or successful memory accesses. A lexicographic phase/wait-age ranking, encoded as an integer, strictly decreases on every cycle without retirement or trap. A companion inductive watchdog invariant proves fewer than 80 clocks between architectural retire/trap events. The theorem is unbounded in execution length; eight reset steps establish the induction base, not a simulation-only liveness claim.

Thirteen cover goals reach dual/single retirement, traps, wrong accepted predictions, wrong resolutions, cancellation, RAW/WAW exclusions, and the fourth opportunity of all five service classes. Cover VCDs retain the observer bits, and the portable checker verifies their union as well as every solver cover report.

## Negative and repaired controls

Three generated copies of actual engine RTL alter exactly one production assignment or condition: lane-one retirement order, suppression of the older retirement on a prediction error, and lane-one committed data. Each must fail a real observer assertion from reset and retain a counterexample VCD. The original source is then elaborated and proved again. No production RTL is modified.

Run with Yosys 0.71+40 (pyosys 0.71.post40), the Yosys SMTBMC driver and Yices 2.6.5:

```
python tools/cpu07-backlog5-engine.py run --yosys-pythonpath /path/to/formal-tools --smtbmc /path/to/yosys-smtbmc
python tools/cpu07-backlog5-engine.py check
python tools/cpu07-backlog5-engine.py self-test
```

`check` and `self-test` require only standard Python. They verify exact source/script/model/log/witness hashes, symbolic-source metadata, reset-base and induction outcomes, every cover, actual mutation correspondence and repaired proof. This engine archive is a component of G008 and does not independently claim whole-stage ISA, MMU, numeric, SMP, OS, or graduation closure.
