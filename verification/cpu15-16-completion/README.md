# CPU15 and CPU16 kernel-only graduation

The [CPU15 ledger](../../cores/cpu15/verification/requirements.json) and
[CPU16 ledger](../../cores/cpu16/verification/requirements.json) each check
12 scenarios and one graduation requirement. The accepted OS checkpoint
is supervisor execution inside Linux 6.12.60 with Sv39 active. The
[broader OS backlog](OS-follow-up.md) remains separate. CPU16 implements
the [declared vector subset](../../cores/cpu16/contract.md).

| Release | Build from inside the stage directory | Archived results |
|---|---|---|
| CPU15 | `verilator --lint-only --timing -DSYNTHESIS -f rtl/release.f --top-module cpu15_guarded_core` | [Obligations](../../cores/cpu15/verification/graduation.json) and [observations](cpu15.json.gz) |
| CPU16 | `verilator --lint-only --timing -DSYNTHESIS -f rtl/release.f --top-module cpu16_guarded_core` | [Obligations](../../cores/cpu16/verification/graduation.json) and [observations](cpu16.json.gz) |

## What changed

The two stage-local wrappers instantiate the original scalar and vector
hosts. They enforce a lifetime limit on dispatch tokens and prevent
admission while an architectural read retained across runahead restore
is outstanding. The old unit and wave lists still select the exact inputs
of their archived campaigns. Use the release lists for integration.

**V009.** The guard counts accepted allocations, including instructions
later squashed. It stops dispatch if the remaining namespace cannot fit
a full bundle. The limit is the maximum next counter value. The last
issued token is strictly smaller. Exhaustion asserts `token_exhausted_o`
and requests quiescence. A system supervisor must request a warm reset
or jointly reset the core and provider to resume. This does not silently
restart a running program. Warm reset uses the existing drain, provider
and epoch rules. The system must service outstanding transactions and
honor transport recycle acknowledgments. Token exhaustion and physical
tag exhaustion are separate events.

At a test limit of 61, four-wide hosts stopped after 57 allocations
and six-wide hosts after 55. Each drained, held quiet, reset and restarted
three times. The full-width bit-vector step checks arbitrary accepted
counts up to the issue width, including zero, and proves the new counter
cannot wrap or issue an earlier token. The [transport archive](../../cores/cpu15/verification/transport/results.json)
covers the 65,536 external tags and the last warm epoch.

**V008.** Events are measured where they can request precise recovery.
A pending interrupt wire is distinct from an interrupt taken at retirement.
Both CPU15 widths executed a program with a failed prediction on load
token 44 and a taken, mispredicted branch on token 45. Both requested
recovery in cycle 1,688. The inclusive load restart won, the branch
completion was rejected, and the independent interpreter and baseline
matched all 33 retirement events. The two retained-return programs per
host blocked younger admission for 679 and 687 cycles, then validated
a fresh wrong prediction and recovered.

| Coincidence | Disposition |
|---|---|
| Branch with failed prediction | Executed with older load. The active prediction belongs to the ROB head, so an older branch cannot coexist. |
| Branch with synchronous trap or taken IRQ | Retiring flush suppresses provisional branch acceptance. |
| Failed prediction with synchronous trap or taken IRQ | The unvalidated head blocks retirement. |
| Synchronous trap with taken IRQ | A single precise retirement lane selects one cause. |
| Matching physical return with any of the four events | Entry flushes the ROB. Active runahead prevents allocation. A retained owner keeps the admission fence asserted through its matching reply. |
| Registered trigger with any of the four events | Trigger consumption requires active runahead. |
| All events, either age order | Excluded at the qualified boundary for both physical and registered trigger interpretations. |

[proof.py](proof.py) checks 43 reduced SMT queries including 14 satisfiable
witnesses or controls. The reduction uses the ordered live-prefix and
head-owner invariants, a single class-0 slot, a jointly reset adapter,
and the controller's entry and restore handshake. It treats memory delay
and dispatch demand as arbitrary. It checks selected RTL bindings and
source identities. It does not establish whole-core equivalence or
unconditional progress. The [earlier arbitration test](../../cores/cpu15/verification/final/priority.py)
additionally checks 983,040 input combinations at the decision and kill
logic. Those include combinations excluded in the integrated design.

## Linux and inherited tests

| Run | Four-wide | Six-wide |
|---|---:|---:|
| CPU15 and CPU16 scalar Linux cycles to `start_kernel` | 343,719 | 343,734 |
| CPU16 Linux vector probe cycles to completion | 749,212 | 749,238 |
| Vector context checks per run | 18 | 18 |
| Vector bytes checked per run | 24,576 | 24,576 |

The scalar guest is an unmodified Linux Image with a 16-instruction
machine-mode handoff. Every run checked the physical entry, exactly one
relocation trap, high virtual execution and supervisor privilege. Each
retired 32,171 supervisor instructions. The second CPU16 guest uses the
[V009 probe](../../cores/cpu16/verification/kernel/README.md). Both new
traces match the archived independently checked trace byte for byte,
including all register images, trap returns and memory transfers.

Each six-wide release also ran 36 inherited execution cases and 38 reset
or pause cases at each of seeds 1 and 42. Each stage has 12 positive runs
and five expected rejections covering premature kernel entry, wrong
token identity and corrupted architectural retirement. The checker
also rejects ten damaged archive variants per stage.

## Reproduction

Run these checks from the repository root. The first three use the archives.

```sh
make graduation CPU=15
make graduation CPU=16
make backlog-check
make bootstrap
make qualification CPU=15
make qualification CPU=16
make kernel-replay CPU=16
```

The [build manifest](builds.json) records every RTL, reference and
testbench input in Verilator's source records across 16 configurations.
Generated benches carry the hashes of the exact elaborated files.
The publication check reconstructs the CPU10 merge tree from its original
inventory and [the pinned delta](prior.json.gz), then invokes the unchanged
CPU10 validator there. It checks the current CPU15 and CPU16 release
evidence separately. The earlier gate reports its historical count.

Fresh runs require the Linux 6.12.60 source archive, GNU RISC-V cross tools
(GCC 14.2, binutils 2.44), dtc 1.7.2, normal kernel build dependencies,
Verilator 5.054 and Z3 4.15.4. Use an empty work directory.

```sh
export PATH="$PWD/.tools/python/verilator/bin:$PWD/.tools/python/bin:$PATH"
d=verification/cpu15-16-completion
work=$(mktemp -d)
bash "$d/build.sh" "$LINUX_TAR" "$work/scalar"
bash cores/cpu16/verification/kernel/build.sh "$LINUX_TAR" "$work/vector"
python3 "$d/campaign.py" --build "$work/scalar/build" "$work/vector/build" --output "$work/results"
python3 "$d/builds.py" "$work/builds.json"
diff "$d/builds.json" "$work/builds.json"
for n in 15 16; do
  diff <(gzip -dc "$d/cpu$n.json.gz") <(gzip -dc "$work/results/cpu$n.json.gz")
done
```

The receipts cover the finite curriculum configuration. Broader ISA
coverage, physical design, timing closure and silicon signoff are outside
these checks.
