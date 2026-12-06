# CPU1 executable verification map

CPU1 owns its multicycle RV32I RTL, standalone bench, independent reference and UVM environment in this folder's parent CPU directory. The [contract](contract.md) specifies the terminal execution environment. The [graduation plan](../verification.md) remains broader than the current executed cases; the [validation record](../validation.md) and [machine-readable evidence](evidence/summary.json) identify measured results and open work.

| Layer | Source | Checked behavior |
|---|---|---|
| Architectural reference | [cpu01_ref_pkg.sv](../tb/cpu01_ref_pkg.sv) | Independently decoded RV32I instructions, architectural registers, byte memory and precise terminal faults |
| Standalone suite | [cpu01_tb.sv](../tb/cpu01_tb.sv) | All 40 base-operation categories, 13 illegal cases, operand/immediate corners, control flow, lane masks, misalignment, access errors and pending-fetch reset |
| UVM | [cpu01_uvm_pkg.sv](uvm/cpu01_uvm_pkg.sv) | Constrained operands and independent memory timing, passive bus/retirement monitoring, architectural and memory scoreboards, transaction conservation and reset cancellation |
| Assertions | [cpu01_uvm_if.sv](uvm/cpu01_uvm_if.sv) | Request/response stability, transport ownership and architectural invariants |
| Checker negative | `cpu01_mutation_test` | A corrupted observed destination value must fail at `CPU01_DIFF`; its coverage is excluded from positive results |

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
| V012 | Pending-fetch reset and a new architectural/memory epoch |

This mapping records tested observations. It does not claim every reset phase, every illegal 32-bit word, every planned functional cross or any formal proof.

## Run from this CPU's folder

```sh
make -C cores/cpu01 test SEED=42
make -C cores/cpu01 uvm TEST=cpu01_random_test SEED=42
make -C cores/cpu01 regress
make -C cores/cpu01 coverage
make -C cores/cpu01 report
```

The regression requires four standalone timing/seed configurations, five positive UVM classes at two seeds, and the intentional checker rejection. Generated files stay under the root `build/` tree; the maintained evidence stays alongside this document.
