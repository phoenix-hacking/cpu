# CPU10 reduced backend proof

The [G008 result](../../cores/cpu10/verification/backlog7/formal/results.json) records 73 obligations. The current entry point is
[the completion checker](../../tools/cpu10-backlog7-formal-completion.py). The earlier formal directory README and stage drivers belong to the frozen model preparation. Their work-in-progress descriptions and single-solver entry points are historical.

## What was proved

The [source harness](../../cores/cpu10/verification/backlog7/formal/properties.sv) instantiates the unchanged CPU10 backend. It uses two circular ROB slots, 34 integer and 34 FP physical registers, all 32 mappings in each namespace and four active names per namespace. It allows up to six lifetimes, both dispatch and retirement lanes, and all five issue ports. Tokens and register data retain all 64 bits. Inactive mappings stay at reset. The proof excludes unrestricted sizes, wraparound, the rest of the ISA and physical implementation.

| Obligations | Evidence accepted by the checker |
| --- | --- |
| 1 reset base and 26 induction steps | Reset establishes the conjunction. Each next-state conjunct follows from the entire current invariant and the legal operation domain on an arbitrary state. |
| 16 transition consequences | The same transition handles retirement, completion, recovery, free-set reconstruction, issue and rename. Inputs can stall indefinitely. |
| 20 reset covers | Each named event is observed in the source VCD at the step reported by the solver. The six-owner drain uses the original schedule and a terminal check at step 18. |
| 3 defect witnesses and 3 repair obligations | Actual single-edit RTL variants expose premature free, snapshot leakage and partial-token matching. The original model proves protected generations, conservation and completion identity. |
| 4 recovery checks | For early redirects and full flushes, each antecedent is satisfiable and the negated implication is unsatisfiable. |

Physical ownership is the union of committed mappings and live destinations in each namespace. An older physical version can remain protected when a newer writer changes the speculative mapping. Integer zero remains reserved, FP zero is writable and aliases are disabled. CPU10 reconstructs allocation state by replaying surviving destinations over updated committed mappings. This policy has no separate speculative snapshot RAM to restore. The recovery proof checks survivor identity and conservation in the same step as release and dispatch arbitration.

## Conditional progress

After the last allocation, use rank zero for an empty ROB. Otherwise use four times occupancy plus a head phase of 3 for unreserved, 2 for reserved, 1 for issued and 0 for done. The proved rank cannot increase, and a service event at a nonempty head strictly decreases it. A full flush empties the ROB. Every early redirect completes a previously incomplete surviving branch. Stable identity and live-owner conservation bound these disruptions by the number of incomplete owners, at most two.

In a nonempty suffix without further redirects the oldest operands are ready. A blocked compatible port either opens or presents a persistent request that must eventually handshake. A reserved head has a unique live request with stable payload. An issued head must eventually receive a matching result. A retained pending result that loses arbitration strictly decreases its distance in the five-port round robin. A completed head must eventually receive retirement service. These cases rule out a positive rank remaining constant forever. Eventual drain follows under those service assumptions. No response deadline or fairness premise is used for safety.

## How the solver records compose

The checker pins the original source preparation, the initialization-only RTLIL transformation, the reset and arbitrary-state models, and the exact selectors. The original Yices 2.6.5 solver checks 34 safety obligations directly. Selector 10 has a separate equivalence theorem and ten groups covering all 192 conjuncts. Eight selectors use Bitwuzla 0.11.1 after inconclusive Yices attempts. Each has a SAT premise and an UNSAT violation on the original assertion. The archived [one-state expansion](../../cores/cpu10/verification/backlog7/formal/bitvectors/state.smt2.gz) comes from the pinned Yosys unroller. The source model's initial and hierarchy predicates are true, and the original assumption predicate is asserted. Only the selector is fixed.

Selector 19 also proves the identical live-old-value repair. Both selector files must match byte for byte. This reuse supplies one repair obligation without claiming a second independent execution. The nine inconclusive Yices attempts under `formal/attempts` supply no proof credit. The committed-value and strict-rank queries agree under both solvers. A separate equivalence query proves that the five valid-port payload implications compose to the complete selector-22 assertion, which also passed directly. Each port's valid antecedent is satisfiable. These redundant checks add no obligations to the original count.

## Revalidation and replay

From a clean checkout, run the following commands with Python 3. They verify archived results without invoking an HDL simulator or solver.

```sh
python3 tools/cpu10-backlog7-formal-completion.py check
python3 tools/cpu10-backlog7-formal-completion.py self-test
```

To reproduce the Bitwuzla checks, use a disposable checkout with CPython 3.12 on Linux x86-64. The pinned packages are pyosys 0.71.post40, bitwuzla 0.11.1, yices-solver 2.6.5.post24 and z3-solver 4.15.4.0. The new Yices runs used Yosys revision `83320dc1271c60947ae8aa6cf0b7b7c87952de3b`'s unmodified `backends/smt2/smtbmc.py` as `.tools/cpu10-formal/yosys-smtbmc` via Python. Its SHA-256 is `0c89c9e8ccadf84d0787e40342d7dab43ca97a947c7d1e31f82eaf26f846a851`. The original preparation receipt retains its own launcher fingerprint. The Yosys library, SMT unroller and solver binaries match the archived builds.

```sh
python3.12 -m venv .tools/cpu10-formal
.tools/cpu10-formal/bin/pip install pyosys==0.71.post40 bitwuzla==0.11.1 yices-solver==2.6.5.post24 z3-solver==4.15.4.0
python3 tools/cpu10-backlog7-formal-bv.py prepare
mv cores/cpu10/verification/backlog7/formal/bitvectors/{payload,payload.saved}
mkdir -p build/cpu10/bv-saved
mv cores/cpu10/verification/backlog7/formal/bitvectors/*-run.json build/cpu10/bv-saved/
python3 tools/cpu10-backlog7-formal-bv.py queries --select 17 18 19 22 27 28 30 31 32 37 --jobs 3
python3 tools/cpu10-backlog7-formal-payload.py queries --jobs 3
```

Moving the saved receipts in this disposable checkout forces new solver calls. Use the clean checkout for publication checks, which bind the full archive.
