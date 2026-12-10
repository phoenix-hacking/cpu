# CPU15 measured evaluation

The accepted certificate records actual native execution of the policy core. These are synthetic instruction programs with a deliberately bounded 600-cycle root-read service delay. The measurements are not application speedup claims.

All four mechanism variants execute identical instruction and memory images. Every retirement is checked by the independent SystemVerilog architectural model, and complete retirement traces are compared and archived.

## Baseline parameter point, seed 1

| Workload | Mechanisms | Cycles | Relative cycles | Predictions correct/wrong | Pseudo instructions | Useful/late/useless fills | Replacement pollution proxy |
|---|---|---:|---:|---:|---:|---:|---:|
| dependent_pointer | baseline | 5610 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| dependent_pointer | value_prediction | 6453 | 1.150 | 4/2 | 0 | 0/0/0 | 0 |
| dependent_pointer | runahead | 6063 | 1.081 | 0/0 | 12 | 0/0/0 | 0 |
| dependent_pointer | both | 6715 | 1.197 | 4/2 | 8 | 0/0/0 | 0 |
| independent_misses | baseline | 8318 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| independent_misses | value_prediction | 9045 | 1.087 | 25/1 | 0 | 0/0/0 | 0 |
| independent_misses | runahead | 7972 | 0.958 | 0/0 | 68 | 26/0/6 | 0 |
| independent_misses | both | 8722 | 1.049 | 25/1 | 46 | 18/0/4 | 0 |
| streaming | baseline | 8389 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| streaming | value_prediction | 9107 | 1.086 | 2/1 | 0 | 0/0/0 | 0 |
| streaming | runahead | 8013 | 0.955 | 0/0 | 74 | 29/0/6 | 0 |
| streaming | both | 8705 | 1.038 | 2/1 | 49 | 19/0/4 | 0 |
| compute | baseline | 2813 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| compute | value_prediction | 2813 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| compute | runahead | 2813 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |
| compute | both | 2813 | 1.000 | 0/0 | 0 | 0/0/0 | 0 |

## One-factor parameter sweeps

Each point changes exactly the named parameter from the baseline. All points execute all four workloads, all four mechanism variants and both seeds. Raw per-case counts, complete traces, build commands, tool hashes and the exact negative result are retained.

| Configuration | Changed actual RTL parameter |
|---|---|
| baseline | Defaults in sources.json |
| table4 | VP_ENTRIES=4 |
| confidence1 | VP_THRESHOLD=1 |
| confidence3 | VP_THRESHOLD=3 |
| entry64 | RA_THRESHOLD=64 |
| exploration1 | EXPLORATION_SLOTS=1 |
| pseudo8 | PSEUDO_BUDGET=8 |

## Measurement boundaries

- Prediction lead is the number of cycles from the first actual operand capture using an accepted prediction to its genuine actual-value validation. Correct lead excludes mismatches. Early capture is observable work; it is not guaranteed critical-path benefit.
- Useful fills are accepted exploratory fills later observed as the resident cache source of an accepted normal demand hit. Each fill is counted at most once. Remaining fills are late if an ordinary physical read to the same word was already outstanding at acceptance, otherwise useless within the measured program window. A previously demanded word alone does not make a fill late.
- Fill eviction counts valid different-address victims displaced by accepted prefetch fills. Pollution is a replacement-only proxy: actual demand misses whose address remains in a demand-only direct-mapped shadow cache over the same accepted demand stream. The shadow cache uses immediate replacement and does not model miss timing or a separate core execution.
- Data response latency includes physical normal and exploratory data reads. Retired-load residence measures allocation of the surviving dynamic load through retirement, and excludes time spent in canceled attempts. These are explicitly not unrestricted end-to-end architectural load latency. Cycles cover reset release through the terminal architectural breakpoint; all variants use the same bounded provider rule.
- Interface toggles count Hamming changes in observed external request/response payloads and their four valid/ready controls at clock boundaries. They exclude internal capacitance, clocks, physical implementation and idle-cycle gating. They are an activity proxy, not power in watts.
- Issued/completed normal execution and runahead pseudo instructions are measured separately. No result is presented as a formal proof, unrestricted ISA certification, software boot result or physical-design signoff.

The full CPU15 graduation register remains normative. Passing this finite evaluation does not replace remaining recovery, ownership, inherited-software or physical implementation obligations.
