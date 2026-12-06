# CPU1 executable verification map

CPU1 owns its multicycle RV32I RTL, standalone bench, independent reference and UVM environment in this folder's parent CPU directory. The [contract](contract.md) specifies the terminal execution environment. The [graduation plan](../verification.md) remains broader than the current executed cases; the [validation record](../validation.md) and [machine-readable evidence](evidence/summary.json) identify measured results and open work.

| Layer | Source | Checked behavior |
|---|---|---|
| Architectural reference | [cpu01_ref_pkg.sv](../tb/cpu01_ref_pkg.sv) | Independently decoded RV32I instructions, architectural registers, byte memory and precise terminal faults |
| Standalone suite | [cpu01_tb.sv](../tb/cpu01_tb.sv) | All 40 base-operation categories, 13 illegal cases, operand/immediate corners, control flow, lane masks, misalignment, access errors and pending-fetch reset |
| UVM | [cpu01_uvm_pkg.sv](uvm/cpu01_uvm_pkg.sv) | Constrained operands and independent memory timing, passive bus/retirement monitoring, architectural and memory scoreboards, transaction conservation and reset cancellation |
| Assertions | [cpu01_uvm_if.sv](uvm/cpu01_uvm_if.sv) | Request/response stability, transport ownership and architectural invariants |
| Checker negative | `cpu01_mutation_test` | A corrupted observed load result must fail at `CPU01_DIFF`; a duplicated genuine retirement must fail at `CPU01_DUPLICATE_RETIRE`; both are excluded from positive coverage |

The paths in the first two rows are relative to the CPU directory: the reference and bench live in `cores/cpu01/tb/`. CPU2 reuses the independent RV32I reference; CPU3 introduces its own byte-fetch/M/C reference instead of changing CPU1's established contract.

## Requirement mapping

| Scenario IDs | Current executable checks |
|---|---|
| V001–V004 | Register/immediate ALU matrices, upper-immediate/PC-relative results, all branch conditions, jumps, call/return behavior and misaligned targets |
| V005–V006 | Little-endian signed/unsigned loads, masked stores, surrounding-byte preservation and final-memory comparison |
| V007 | Destination-zero operations, `x0` invariants and required accesses/faults even when register writeback is suppressed |
| V008 | Illegal/unsupported encodings and ECALL/EBREAK terminal events |
| V009 | Independent acceptance/response stalls, long waits, stable payloads and accepted/completed/canceled transaction accounting |
| V010 | Fetch, load and store access failures and configured alignment faults |
| V011 | Legal FENCE behavior in the one-in-flight machine |
| V012 | Seventeen public-interface reset phases crossed with one- and four-cycle reset duration; canceled-response accounting and a fresh independently checked architectural/memory epoch |

This mapping describes executable checks. The current source-bound validation record determines which version ran. The reset sequence requires all 34 phase/duration observations; it does not claim every planned interaction cross or any formal proof.

## Run from this CPU's folder

```sh
make -C cores/cpu01 test SEED=42
make -C cores/cpu01 uvm TEST=cpu01_random_test SEED=42
make -C cores/cpu01 regress
make -C cores/cpu01 coverage
make -C cores/cpu01 report
```

The regression requires four standalone timing/seed configurations, five positive UVM classes at two seeds, and both intentional checker rejections. Generated files stay under the root `build/` tree; the maintained evidence stays alongside this document.

## Reset phase matrix

The reset driver chooses boundaries from public requests, responses and retirement, without reading the DUT controller. Every row runs with reset held for one and four clock cycles. It refuses to complete the reset test unless all 34 cells were observed.

| Phase | Observation immediately before reset |
|---:|---|
| 0 | Instruction request held before acceptance |
| 1 | Accepted instruction request awaiting its response |
| 2 | Instruction response offered while the core is ready |
| 3 | Completed instruction fetch, before its execute edge |
| 4 / 5 | Unaccepted data read / write held under backpressure |
| 6 / 7 | Accepted data read / write awaiting its response |
| 8 / 9 | Data read / write response offered while the core is ready |
| 10 | Successful instruction retirement observed |
| 11 | Terminal trap has halted the core |
| 12 / 13 / 14 | Instruction / data-read / data-write request offered with ready asserted at reset |
| 15 / 16 | Data-read / data-write response completed and its retirement is visible |

For request collisions, ready remains asserted across the reset edge; reset takes priority and the offered request does not become an accepted owner. For response collisions, the response remains visible across the first reset edge and is withdrawn before reset release. The bus monitor must cancel the old accepted owner exactly once; no canceled response may become a new-epoch architectural effect. Both endpoints reset together and the image is reloaded, so this does not claim support for an independently reset core attached to an unreset fabric.

Every reset-case image starts with 31 `ADDI xr,xr,0` instructions that expose the reset values of x1 through x31 to the independent ISA checker, then 31 `ADDI xr,x0,r` instructions that dirty every register with a distinct nonzero value. Reset targeting is armed only after all 62 instructions retire. The restarted epoch executes that same prefix again, so stale GPR values cannot be hidden by overwriting them before checking. Each epoch records complete zero-read and dirty-write masks. The new epoch also checks cleared retirement/halt/counter state and executes the full program through the independent ISA and byte-memory scoreboards. The normal retirement checker additionally rejects repeated or decreasing order numbers before consuming another fetch. The duplicate-retirement negative republishes one real observed retirement through that same analysis connection.

The [measured reset matrix](evidence/reset-matrix.json) is regenerated from
both canonical seeds by the [extractor](report-reset-matrix.py). It validates
the current binary, source, log and run provenance; requires all 34 named
phase/duration cells; verifies each phase's request/response ownership and
at least 62 retirements before reset; and requires all 68 architectural epochs
to check zero and dirty values for every nonzero register. Reproduce it after
the canonical UVM regression with
`python3 cores/cpu01/verification/report-reset-matrix.py` from the repository
root. The extractor rejects historical evidence after any relevant source
change.

### Legal reset interactions

This one-credit controller admits the following public-interface states for
each instruction fetch, data read and data write: request held before
acceptance, offered acceptance at reset, accepted request awaiting its response,
offered response at reset, and completed response. The three transaction kinds
therefore contribute fifteen boundaries. Successful nonmemory retirement and
terminal halt contribute the remaining two. Every boundary is crossed with
one- and four-cycle reset duration.

Pending ownership is one only for the accepted-wait and offered-response
boundaries. Response coincidence is one only for an offered response; request
coincidence is one only for offered acceptance. These are legal state mappings,
not independent Cartesian choices: an unaccepted request cannot already own a
response, and the one-credit interface cannot accept a second request while
awaiting the first. Instruction-fetch completion reaches the execute boundary;
data-response completion also commits that memory instruction. Both are
observed explicitly. A response from before reset arriving after reset release
is forbidden by the joint endpoint-reset contract; this suite tests its
cancellation during reset and does not silently assume an independently reset
core can accept such a response.

The [requirements ledger](requirements.json) retains every original mandatory cross and graduation obligation separately from the defined covergroup total.

## Executed checker-negative graduation gate

The exact required checker experiments are recorded in [checker-negatives.json](evidence/checker-negatives.json). Each is paired with a passing unmutated run of the same source-bound binary. The extractor rejects multiple actual fatal records even if the UVM summary says one, unrelated failures, positive completion markers, and retained negative-run coverage. Regenerate the record with `python3 tools/report-checker-negatives.py --cpu 1` from the repository root after the canonical regression. This closes only the specific checker-sensitivity obligation; the [requirements ledger](requirements.json) separately retains every mandatory scenario, interaction cross and formal/graduation obligation.
