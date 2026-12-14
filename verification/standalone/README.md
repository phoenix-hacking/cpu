# CPU1–14 independent RTL verification

The December 12, 2026 campaign recorded **2,450 positive UVM runs** and **150 intentional checker rejections**. Every expected outcome matched. Only positive tests contribute coverage. The three CPU14 rows exercise different scopes.

| CPU | Positive | Expected rejection | Ordinary bins hit / defined | Open requirements at this campaign snapshot |
|---|---:|---:|---:|---:|
| [1](../../cores/cpu01/verification/requirements.json) | 10 | 2 | 121 / 121 | 14 |
| [2](../../cores/cpu02/verification/requirements.json) | 14 | 2 | 70 / 70 | 18 |
| [3](../../cores/cpu03/verification/requirements.json) | 18 | 2 | 80 / 80 | 18 |
| [4](../../cores/cpu04/verification/requirements.json) | 12 | 3 | 102 / 102 | 19 |
| [5](../../cores/cpu05/verification/requirements.json) | 18 | 2 | 30 / 30 | 27 |
| [6](../../cores/cpu06/verification/requirements.json) | 10 | 3 | 57 / 57 | 20 |
| [7](../../cores/cpu07/verification/requirements.json) | 12 | 2 | 95 / 95 | 20 |
| [8](../../cores/cpu08/verification/requirements.json) | 32 | 2 | 57 / 57 | 19 |
| [9](../../cores/cpu09/verification/requirements.json) | 32 | 2 | 57 / 57 | 20 |
| [10](../../cores/cpu10/verification/requirements.json) | 32 | 2 | 57 / 57 | 20 |
| [11](../../cores/cpu11/verification/requirements.json) | 102 | 4 | 95 / 95 | 0 |
| [12](../../cores/cpu12/verification/requirements.json) | 102 | 5 | 126 / 126 | 0 |
| [13](../../cores/cpu13/verification/requirements.json) | 408 | 20 | 134 / 134 | 0 |
| [14 backend](../../cores/cpu14/verification/requirements.json) | 8 | 3 | 2,434 / 2,434 | 0 |
| 14 architectural | 1,632 | 88 | 143 / 144 per profile | — |
| 14 width supplement | 8 | 8 | 144 / 144 per profile combined | — |

The native environments hit **3,515 / 3,515** ordinary bins counted across stages. Some stages intentionally reuse definitions. The CPU14 architectural campaign missed compressed retirement in lane six. The separate [width harness](../../cores/cpu14/verification/inherited/width/README.md) exercised this case **16 times in each** of the centralized, banked, clustered and steered profiles. It varies external commit readiness and single stepping. No DUT state is forced. The checker compares bin names and combines hits within each profile only.

**195 requirements were open** across CPU1–10 at this campaign snapshot. The [first December 13 backlog batch](../backlog/README.md) subsequently closed 17 of those rows, the [second batch](../backlog2/README.md) closed another 50, the [third batch](../backlog3/README.md) closed another 50, and the [fourth, December 14 batch](../backlog4/README.md) closed another 50. The [ten-item publication](../backlog5-ten/README.md) closes **10 more**. The [following nine-item CPU2/5/6/7 publication](../backlog6-nine/README.md) leaves **9 open in CPU1–10**. The [CPU8 completion publication](../cpu08-completion/README.md) then closes its remaining G007, G008 and G009 requirements, leaving **6 open in CPU1–10** and CPU8 at **21 checked, zero open**. Another 17 open requirements on CPU15, CPU16 and CPU28 bring the **repository-wide remaining count to 23**. CPU24–26's current synchronization ledgers supersede their preserved parallel-stage graduation records, as specified by the canonical audit. The last column above preserves the original stage-plan inventory; `make coverage-audit` reports the current ledgers. That inventory includes detailed interactions, formal proofs and platform obligations beyond ordinary UVM covergroups. The zero entries for CPU11–14 reflect previously recorded requirement status. Their full qualification, code coverage and archived formal proofs were not reissued for this RTL revision. The table makes no claim of exhaustive correctness, timing closure or physical signoff.

## Specific regressions outside those totals

* **CPU1** passed [65 extension cases, 13 load faults and 182 store/reload cases](../../cores/cpu01/verification/evidence/byte-memory.json) on two delay schedules. The independent inventory includes LB, LBU, LH, LHU and LW at every natural lane. Each lane sees zero, one, largest positive, the sign bit alone and all ones. Stores cross seven legal byte masks with all 13 load forms and lanes, using either a distinct data register or the base register itself. The scoreboard checks the full bus payload and retirement record, surrounding bytes and unchanged fault destination. Read corruption and a changed neighboring byte each caused the required rejection.
* **CPU1 control transfers** passed [32 jump combinations](../../cores/cpu01/verification/evidence/control-matrix.json), taken and untaken tests for all six branch predicates, six exception cases and a misaligned reset PC. JAL has no source register and encodes an even displacement. Its eight cases combine two destination roles, both offset signs and two alignments. JALR covers three destination roles, both signs and all four low-bit patterns before clearing bit zero. The checker compares the original source, link and precise fault record.
* **CPU1–4** exercised RV32 address wrap, split fetch and second-half fault on CPU3, and 1,928,448 PMP boundary cases plus 48 lock cases on CPU4.
* **CPU5–14** exercised fetched CSR instructions and interrupt behavior. The two distinct direct CSR implementations each passed 1,205,601 checks. The checker rejected lost hidden pending state, external interrupt latching and reversed destination priority separately on each implementation.
* **CPU10–14** passed all 11,968 head and advance pairs at depths 1 to 32 in each of seven queue-index functions. This finite calculation checks the arithmetic independently of the controller.
* **CPU11–14** passed the hardware-view boundary tests with randomized initial storage. The store-order regression failed at cycle 2,872 on the earlier CPU11 cache. The corrected cache passed one-cycle and eight-cycle response holds on seeds 1, 42 and 257. CPU14 uses the earlier cache only in its legacy configuration. Its qualified banked cache already enforced this order.

## CPU1 RTL points

The canonical UVM build also collected RTL code coverage. The [review](../../cores/cpu01/verification/evidence/control-matrix.json) matches design points by relative RTL file, line, column, kind and Verilator point label. The added runs use the control test with reset PCs 0 and 2. No point was waived.

| Point type | Canonical UVM | With control tests |
|---|---:|---:|
| Branch | 60 / 62 | 62 / 62 |
| Line | 85 / 95 | 90 / 95 |
| Expression | 71 / 78 | 75 / 78 |
| Toggle | 1,580 / 2,056 | 1,674 / 2,056 |

Five default cases remain unhit in the controller, ALU and decoder. Unreachability has not been proved. These counts apply to CPU1 only.

## Evidence and reproduction

[Run ledger](runs.csv) · [Ordinary bin counts](bins.csv) · [Source, contract, executable and result digests](results.json) · [Build instructions](../../docs/standalone.md)

```sh
python3 tools/check-standalone-results.py
make flat-check
make byte-memory control-check CPU=1
make hardware-boundary CPU=12 JOBS=1
make isolated-uvm CPU=13 JOBS=2 UVM_WORKERS=2
make isolated-fullcore-uvm CPU=14 JOBS=2 UVM_WORKERS=2
```

The ledger audit recomputes input and test-plan hashes, checks row and bin totals, and reconstructs the four CPU14 coverage unions. It does not rerun the simulators. The CSV files retain per-run SHA-256 digests and measured hit counts. Raw logs and coverage databases are local build products. A negative UVM outcome can return exit code zero because the UVM fatal handler finishes simulation. Acceptance also requires the intended checker diagnostic.

The [RTL revision](https://github.com/phoenix-hacking/cpu/commit/ef13cab4b060c8052b01fc3d5b3c23747030db29) and [verification runner](https://github.com/phoenix-hacking/cpu/commit/e101c04a7f53ccd1c5c787356f5ecc0556e42dc9) identify the inputs used for review. CPU3–7 and CPU14 backend runs preceded the hardware-only assertion guards. Their preprocessed simulation tokens matched the current UVM inputs. The CPU14 architectural build preceded the local legacy cache fix. Regenerating that model from the updated sources matched all 5,018 generated files byte for byte. CPU11–13 were rebuilt with the corrected active cache. Input differences and the generated-file digest are recorded explicitly in the results.
