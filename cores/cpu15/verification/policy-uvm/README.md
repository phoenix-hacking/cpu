# CPU15 policy-core architectural UVM and inherited programs

This campaign executes the actual `cpu15_policy_core` with native Accellera
UVM 2020.3.2 and independently checked RISC-V programs. It qualifies the final
software-policy derivative directly; receipts for an older core do not qualify
this top. `evidence.json` and `evidence-run.zip`, accepted by `run.py validate`,
are the execution authority. A build or a planned test inventory is not a pass.

## Architectural UVM

The UVM sequence sends ten real program profiles through a sequencer and driver.
The driver commands a testbench-only control interface; fetched instructions
travel through the production frontend, decode, rename, execution, memory,
serialized service, and retirement paths. The fixture is an explicit adapter of
the prior policy-control testbench. All its original mechanism checks remain.

A passive UVM monitor publishes initial program images, clock observations,
accepted physical stores, and all actual retirement lanes. A separate UVM
scoreboard clones only the initial byte image into its own sequential SV ISA
model. It independently checks every retired instruction, authorizes physical
stores against the next architectural store, checks retirement-gated policy
writes, and compares retired CSR state. It never obtains the fixture oracle's
register state or expected results. A coverage subscriber separately observes
completed profiles, instruction classes, privilege modes, and all six CSR forms.

Both four- and six-wide cores run seeds 1 and 42. The ten profiles include
real privilege transitions and denied U/S accesses, WARL/suppression behavior,
delayed CSR retirement, repeated same-PC software domain changes, MPRV effective
data privilege, software disable/reenable, and an external speculation cap.
All 24 UVM ordinary bins must be hit, and the four illegal defaults must stay
zero. The initial-image handle is read only by the scoreboard, which creates a
separate mutable reference memory before execution begins.

The UVM campaign admits and observes real value-predicted consumers. Its
runahead cap is deliberately disabled because this is the original policy
control program product. Separate CPU15 policy-runahead and recovery campaigns
qualify that mechanism. This campaign does not relabel those native fixtures as
UVM coverage.

## Preserved inherited and prediction products

The generated adapters are rederived byte for byte from recorded origin hashes.
The processor module name changes to `cpu15_policy_core`, its additional policy
output is explicitly connected, and markers distinguish these new executions.
The inherited checks, programs, seeds, negative flags, and acceptance conditions
are retained. The reset diagnostic's formerly fixed width is corrected to print
the actual parameter. The two prediction fixtures independently expect domain
`0x3000`, the documented machine-mode/label-zero identity, instead of the older
top's constant-zero domain. They do not consult a DUT domain value as an oracle.

| Product | Executed configurations and retained checks |
|---|---|
| Inherited ordinary architecture | Widths 4 and 6, seeds 1 and 42; 36 workload × delivery × steering × stall cells per execution; 248 exact architectural records per cell; independent register, CSR, byte-memory, producer ownership, operand-route, split-store, full-width pressure, fusion, decoded-cache and FP namespace checks. |
| Inherited reset/quiesce | The same two widths and seeds; 38 cases per execution, comprising 19 warm resets and 19 quiesce/resume cases, accepted-owner drainage, rejected stale responses, and interrupt/admission checks. |
| Prediction consumer timing | Width 6, seeds 1 and 42; 24 programs per execution, including eight disabled baselines and all 16 correct/wrong × ALU/branch/address/store × validation-before/after-consumer cells. Full owner histories, actual routes, exact replay, and coherent stores retain the prior independent checks. |
| Coherence and delayed consumers | Width 6, seeds 1 and 42; ten inherited programs per execution with correct/wrong predictions, equal-value probe revocation, early branches, dependent addresses, physical child completion after cancellation, and exact architectural ablations. |

The inherited native database contains two separate products: 46 architecture
bins and 38 reset/quiesce bins. Every ordinary run must hit all 46 architecture
bins and leave the reset bins zero; every reset run must hit all 38 reset bins
and leave the architecture bins zero. All five illegal defaults must remain
zero. Reset case identities and cumulative observations are also checked against
the declared 38-cell product. The consumer timing and coherence products require
all 16 and 42 of their respective native ordinary bins, with no illegal hits.

This finite inherited product is not the complete CPU14 2,451-outcome inherited
campaign. It does not replace that campaign's remaining full UVM, SMP/SoC,
software boot, virtual-memory, or isolated-component obligations on the new top.
Neither a Linux boot nor ISA certification is claimed here.

## Negative controls and evidence

One negative corrupts a copied retired value in the passive UVM monitor after
the real DUT event has passed through the ordinary fixture. The independent UVM
architectural checker must reject it at `CPU15_UVM_ARCH_MISMATCH`. This is an
observation/checker negative, not an RTL mutation.

A separate compiled production mutation writes the actual custom CSR state at
offer instead of retirement. The original independent policy-state checker must
reject that real faulty design at `CPU15_POLICY_STATE_AFTER_RETIREMENT`. A
native build of the original policy-control fixture supplies this second check;
the observation negative uses the UVM build. A negative earns no functional
coverage or positive instruction count. The complete inventory is 16 positive
executions and these two distinct negative controls.

The runner fingerprints the pinned compiler, solver, UVM sources, compiled RTL,
testbench, included files, binary, exact build commands, execution command,
exit status and raw logs. It retains the entire native coverage database with
lossless gzip compression. Archive validation rederives all observations and
coverage from the retained artifacts against current source hashes, without
requiring compiler tools or generated build files. The proof of execution is a
reproducibility receipt, not an external attestation.

Compiler intermediates use a temporary directory whose name includes the
workspace identity and build name. The exact directory and compiler commands
remain in the build receipt. Successful builds copy the bound ELF into the
campaign artifact directory and remove the temporary compilation tree. This
keeps simultaneous independent workspaces from sharing generated headers or
object files.

```sh
python3 cores/cpu15/verification/policy-uvm/prepare.py --check
python3 cores/cpu15/verification/policy-uvm/run.py run --jobs 1
python3 cores/cpu15/verification/policy-uvm/run.py validate
python3 cores/cpu15/verification/policy-uvm/test_validator.py
```

`--select` may name a build or a run for debugging. Selected execution never
publishes an incomplete accepted certificate. `report` requires every declared
build and outcome, revalidates their raw artifacts, then publishes the complete
finite campaign. Full CPU15 curriculum graduation remains open.
