# CPU15 finite parameter comparison

Derived from accepted `measurements.json` with SHA-256 `dcd15902a52da7142e2781e7251463989487fb9711cce24ae25f87ec3c9e3a97`. This report averages the two published seeds. The exact per-seed values and architectural traces remain in the accepted campaign.

Ratios below are measured cycles divided by the baseline-mechanism cycles at the same parameter point. A ratio below 1 means fewer cycles on that specific synthetic program. These four programs are controls and mechanism exercises, not an application benchmark suite.

## Dependent pointer

| Actual parameter point | Baseline cycles | VP cycles / ratio | Runahead cycles / ratio | Both cycles / ratio |
|---|---:|---:|---:|---:|
| baseline | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6707.5 / 1.195 |
| table4 | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6707.5 / 1.195 |
| confidence1 | 5612.0 | 6453.5 / 1.150 | 6065.5 / 1.081 | 6619.0 / 1.179 |
| confidence3 | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6794.5 / 1.211 |
| entry64 | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6707.5 / 1.195 |
| exploration1 | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6707.5 / 1.195 |
| pseudo8 | 5612.0 | 6448.0 / 1.149 | 6065.5 / 1.081 | 6707.5 / 1.195 |

## Independent misses

| Actual parameter point | Baseline cycles | VP cycles / ratio | Runahead cycles / ratio | Both cycles / ratio |
|---|---:|---:|---:|---:|
| baseline | 8297.5 | 9032.5 / 1.089 | 7994.5 / 0.963 | 8709.5 / 1.050 |
| table4 | 8297.5 | 8297.5 / 1.000 | 7994.5 / 0.963 | 7994.5 / 0.963 |
| confidence1 | 8297.5 | 9032.5 / 1.089 | 7994.5 / 0.963 | 8698.0 / 1.048 |
| confidence3 | 8297.5 | 9032.5 / 1.089 | 7994.5 / 0.963 | 8733.0 / 1.052 |
| entry64 | 8297.5 | 9032.5 / 1.089 | 7993.0 / 0.963 | 8709.5 / 1.050 |
| exploration1 | 8297.5 | 9032.5 / 1.089 | 7994.5 / 0.963 | 8709.5 / 1.050 |
| pseudo8 | 8297.5 | 9032.5 / 1.089 | 8120.5 / 0.979 | 8801.0 / 1.061 |

## Streaming

| Actual parameter point | Baseline cycles | VP cycles / ratio | Runahead cycles / ratio | Both cycles / ratio |
|---|---:|---:|---:|---:|
| baseline | 8383.0 | 9113.0 / 1.087 | 7982.0 / 0.952 | 8697.5 / 1.038 |
| table4 | 8383.0 | 8383.0 / 1.000 | 7982.0 / 0.952 | 7982.0 / 0.952 |
| confidence1 | 8383.0 | 9113.0 / 1.087 | 7982.0 / 0.952 | 8725.0 / 1.041 |
| confidence3 | 8383.0 | 9113.0 / 1.087 | 7982.0 / 0.952 | 8667.5 / 1.034 |
| entry64 | 8383.0 | 9113.0 / 1.087 | 7946.0 / 0.948 | 8713.0 / 1.039 |
| exploration1 | 8383.0 | 9113.0 / 1.087 | 7982.0 / 0.952 | 8697.5 / 1.038 |
| pseudo8 | 8383.0 | 9113.0 / 1.087 | 8247.5 / 0.984 | 8883.0 / 1.060 |

## Compute

| Actual parameter point | Baseline cycles | VP cycles / ratio | Runahead cycles / ratio | Both cycles / ratio |
|---|---:|---:|---:|---:|
| baseline | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| table4 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| confidence1 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| confidence3 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| entry64 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| exploration1 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |
| pseudo8 | 2820.0 | 2820.0 / 1.000 | 2820.0 / 1.000 | 2820.0 / 1.000 |

## Prediction observations at the default parameter point

Coverage here means prediction admissions per architectural load record. It is not normalized to the smaller set of cycles in which the microarchitecture offered an eligible prediction candidate. Accuracy is correct actual validations divided by all actual validations. All admitted predictions in these executions receive a real validation. Lead cycles are summed over predictions within a run, then averaged across seeds; they are not the mean lead per prediction. A dash means the denominator is zero.

| Program | Mechanisms | Admissions per 100 loads | Accuracy | Correct / wrong predictions | Replays | Sum of correct first-use lead cycles |
|---|---|---:|---:|---:|---:|---:|
| dependent_pointer | baseline | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| dependent_pointer | value_prediction | 50.0 | 66.7% | 4.0 / 2.0 | 2.0 | 1375.0 |
| dependent_pointer | runahead | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| dependent_pointer | both | 50.0 | 66.7% | 4.0 / 2.0 | 2.0 | 1378.5 |
| independent_misses | baseline | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| independent_misses | value_prediction | 48.1 | 96.2% | 25.0 / 1.0 | 1.0 | 2291.0 |
| independent_misses | runahead | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| independent_misses | both | 48.1 | 96.2% | 25.0 / 1.0 | 1.0 | 2122.0 |
| streaming | baseline | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| streaming | value_prediction | 5.6 | 66.7% | 2.0 / 1.0 | 1.0 | 1276.5 |
| streaming | runahead | 0.0 | - | 0.0 / 0.0 | 0.0 | 0.0 |
| streaming | both | 5.6 | 66.7% | 2.0 / 1.0 | 1.0 | 1269.5 |
| compute | baseline | - | - | 0.0 / 0.0 | 0.0 | 0.0 |
| compute | value_prediction | - | - | 0.0 / 0.0 | 0.0 | 0.0 |
| compute | runahead | - | - | 0.0 / 0.0 | 0.0 | 0.0 |
| compute | both | - | - | 0.0 / 0.0 | 0.0 | 0.0 |

## Memory and activity observations at the default parameter point

| Program | Mechanisms | Useful / late / useless fills | Physical reads | Interface bit transitions |
|---|---|---:|---:|---:|
| dependent_pointer | baseline | 0.0 / 0.0 / 0.0 | 56.0 | 4204.5 |
| dependent_pointer | value_prediction | 0.0 / 0.0 / 0.0 | 67.0 | 4896.0 |
| dependent_pointer | runahead | 0.0 / 0.0 / 0.0 | 97.0 | 5900.0 |
| dependent_pointer | both | 0.0 / 0.0 / 0.0 | 92.0 | 5875.0 |
| independent_misses | baseline | 0.0 / 0.0 / 0.0 | 152.0 | 8623.0 |
| independent_misses | value_prediction | 0.0 / 0.0 / 0.0 | 158.0 | 9023.5 |
| independent_misses | runahead | 27.5 / 0.0 / 6.0 | 250.5 | 11373.0 |
| independent_misses | both | 18.0 / 0.0 / 4.0 | 220.0 | 10750.0 |
| streaming | baseline | 0.0 / 0.0 / 0.0 | 157.0 | 9022.5 |
| streaming | value_prediction | 0.0 / 0.0 / 0.0 | 162.5 | 9406.5 |
| streaming | runahead | 30.0 / 0.0 / 6.0 | 261.0 | 12028.0 |
| streaming | both | 19.5 / 0.0 / 4.0 | 228.5 | 11311.0 |
| compute | baseline | 0.0 / 0.0 / 0.0 | 104.0 | 4441.0 |
| compute | value_prediction | 0.0 / 0.0 / 0.0 | 104.0 | 4441.0 |
| compute | runahead | 0.0 / 0.0 / 0.0 | 104.0 | 4441.0 |
| compute | both | 0.0 / 0.0 / 0.0 | 104.0 | 4441.0 |

## Event-category limits

Across the complete 224-cell product, the observed totals are listed below. A zero is an observed absence, not evidence that a forced instance of that event was exercised. In particular, this campaign does not qualify nonzero late-fill, eviction, pollution or fill-rejection scenarios.

| Event | Observed total | Cells with a nonzero count |
|---|---:|---:|
| accepted_fills | 1632 | 56 |
| useful_fills | 1344 | 56 |
| late_fills | 0 | 0 |
| useless_fills | 288 | 56 |
| fill_evictions | 0 | 0 |
| pollution_misses | 0 | 0 |
| rejected_fills | 0 | 0 |

## How to interpret the comparison

The root-word memory service is deliberately long, and architectural stores force its cache word to be revisited. Value accuracy, usable operand lead and cycle reduction are separate measurements. A correct prediction can still cost cycles if its lookup, replay or ordering machinery does not shorten the critical path.

Runahead usefulness depends on independent addresses and retained cache residency. The pointer workload requires the missing value before it can form the next address; a correctly poisoned runahead engine may discover no useful data reads there. Independent and streaming accesses offer a different opportunity. The extra instruction-fetch traffic remains part of the measured physical reads.

A table or budget sweep that leaves a particular result unchanged is a measured zero effect for this program and provider. It is not a general statement that the parameter never matters. The low pseudo budget is deliberately eight, which can terminate the longer explorer bodies before their natural end.

Read `README.md` and `RESULTS.md` for the exact accepted-fill classification, replacement-only pollution proxy, retired-load residence definition and interface-activity boundary. Physical bit transitions are not joules or watts. No claim is made about silicon frequency, area, Linux performance, unrestricted memory-service guarantees or full CPU15 graduation.
