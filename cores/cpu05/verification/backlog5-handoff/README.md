# CPU5 boot handoff and memory/device interaction closure

This campaign addresses the unchanged CPU05-V018 title and mandatory cross,
**Boot milestone × wrong/valid handoff field × memory/device region**. It requires
both this actual-SoC finite interaction campaign and the separately archived
OpenSBI 1.6/Linux 6.12.60 execution through checked userspace. The external run
completed 174,611,448 cycles and retired 4,121 user instructions; a firmware
banner or a partial kernel boot cannot satisfy its validator.

## Complete finite cross

The 72 required cells are the Cartesian product of the following dimensions.
All are reached and checked; there are no exclusions.

| Dimension | Enumerated values |
|---|---|
| Actual boot milestone | Supervisor entry, supervisor after Sv39 activation, translated user payload |
| Incoming handoff field | Hart ID (`a0`), DTB pointer/header (`a1`), initial `satp` |
| Field validity | Exact configured contract, deliberately wrong value |
| Physical data region | RAM, UART, timer, PLIC |

The incoming tuple is captured by real supervisor instructions into registers
`x20`–`x24` and preserved through later milestones. Thus the later observations
check the original handoff, while a separate check verifies the current
privilege and `satp` after each transition. This avoids confusing the initial
`satp=0` contract with the deliberately enabled Sv39 state required by the user
payload.

The configured good tuple is hart 0, DTB at `0x80010000` with the FDT magic, and
initial `satp=0`. The bad stimuli are hart 1, DTB at `0x80010008`, Bare mode with
nonzero `satp=1`, and Sv39 already enabled at handoff. The two bad `satp` values
exercise both a nonzero Bare encoding and an incorrectly enabled translation
mode. Explicit valid mappings let the latter remain observable at every
milestone. These are finite representative invalid values, not an exhaustive
enumeration of all 64-bit erroneous firmware inputs.

The firmware performs one checked architectural read per region and milestone:

| Region | Physical address | Width | Independent expected value |
|---|---|---|---|
| RAM | `0x8000d000` | 64 bits | `0x1122334455667788` |
| UART line status | `0x10000005` | 8 bits | `0x60` with the empty, idle console |
| Timer compare | `0x02004000` | 64 bits | Reset value `0xffffffffffffffff` |
| PLIC source 1 priority | `0x0c000004` | 32 bits | Reset value 0 |

The supervisor-entry read uses the physical address as its virtual operand.
After Sv39 is enabled, the supervisor and user read an explicitly mapped user
page at `0x40001000` plus the device offset. Supervisor SUM is enabled for that
data page. Supervisor code and user code use distinct permissions. Page-table
A/D bits are preset, consistently with the stage's software-managed A/D policy.

## Independent observations and negative controls

The testbench instantiates the unchanged `cpu05_soc` and all production CPU5
core, CSR, MMU, L2 and device RTL. It supplies byte memory and finite delayed
responses; it never deposits a register/CSR value or bypasses execution. The
firmware reads its configured handoff inputs from RAM, writes the CSRs through
real instructions, executes MRET and SRET, and reaches each milestone in order.

A retirement-driven architectural register shadow supplies the saved incoming
ABI and the virtual address operand. The checker independently compares the
physical retirement address, read data, access width, current privilege and
current `satp`. A second observer sees the actual device-side accepted bus
request and requires exactly three device reads for device cases and zero for
RAM cases. Every completed run must show all M/S/U privileges, real page-table
reads, cache hits and misses, and request backpressure. A trap, skipped marker,
wrong register result or missing device operation fails the run.

There are 72 retained executions:

- Twenty diagnostic executions run the five configurations across four
  regions. The unchanged contract checker accepts the valid tuple and reports
  the exact invalid field mask at every milestone. Diagnostic mode continues
  after an observed refusal so all later interaction cells are measured.
- Forty-eight strict executions repeat every bad configuration, region and
  selected milestone. The identical checker must terminate with the exact
  `CPU05_HANDOFF_REJECT` diagnostic and unsuccessful exit status. These failed
  executions contribute no positive coverage.
- Four repaired executions restore the good tuple, use a longer response delay,
  and must complete the same checks across all regions.

The archived record reconstructs the cross only from complete raw observations,
checks the exact run inventory, and binds production sources, harness, compiled
firmware, compiler/linker commands, simulator commands, binary fingerprint,
build logs and each execution log. The external boot validator runs transitively
and binds its own source, guest images, kernel configuration and completed
console. Removing the Linux userspace result therefore invalidates V018 even
when every tiny-payload interaction passes.

## Commands

```sh
# Re-execute with the documented CPU5 toolchain in PATH.
python3 tools/cpu05-backlog5-handoff.py run --jobs 2

# Portable archived checks; Python and committed files are sufficient.
python3 tools/cpu05-backlog5-handoff.py check
python3 tools/cpu05-backlog5-handoff.py self-test
```

The archive self-test rejects eleven damaged manifest/provenance variants and
six damaged raw-observation variants. `proposed-rows.json` contains only the
unchanged original V018 requirement with its measured interaction evidence;
aggregate graduation gates must still validate every other original prerequisite.
This finite platform campaign does not claim a general firmware/ISA proof,
physical timing signoff, or every possible operating-system configuration.
