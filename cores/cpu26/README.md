# CPU26 — Integrated security, RAS and serviceability

**The [cumulative CPU26 system](sync/README.md) builds on CPU25.** Start with the [ordered local RTL](sync/rtl.f) and the [current requirement ledger](sync/requirements.json). Run `make report CPU=26` from the repository root to check both the original campaign and the integration evidence.

## Original development build

The [implementation contract](contract.md) describes the protected state, fault model, trust boundary and error registers. The [original results](validation.md) cover all 12 scenarios on the CPU22-based development build.

Run `make test CPU=26` for the local tests and `make report CPU=26` for the archived audit from the repository root. The [wave guide](wave-plan.md) lists the UVM, firmware, 128-hart and kernel runs. The [processor top](rtl/cpu26_core.sv) uses only the files in [platform.f](platform.f) under this directory.

## Why detection must lead to a defined outcome

CPU26 treats reliability, availability, serviceability, and security as system behavior. It adds selected SRAM ECC, parity for suitable metadata, scrubbing, poison propagation, machine-check reporting, fault containment, secure debug policy, and test/telemetry infrastructure. The purpose is not to attach a check bit everywhere. It is to explain what each detected error means, which state can be reconstructed, and how the machine avoids producing a false successful result.

[Hamming's 1950 paper](https://zoo.cs.yale.edu/classes/cs323/doc/Hamming.pdf) provides the coding foundation. For the chosen SECDED code, the intended guarantee is single-bit correction and double-bit detection within a protected codeword. Higher-weight errors are outside that guarantee and can alias. Simple parity detects odd-weight corruption in its protected group but does not locate or correct it. Neither protects an address, control signal, or identity field that was omitted from the protected boundary.

## Follow a corrected line and a poisoned owner

A read of an L2 codeword produces a single-bit syndrome. The decoder returns the corrected data, records an event, and schedules a scrub write. Before that write occurs, a core stores a new value to the same line. A scrubber that blindly writes its old corrected snapshot would erase the new store. Re-read/recheck or attach a version and arbitrate the scrub as a coherent update; the exact mechanism must preserve the newest bytes.

Now inject a detected uncorrectable error into a dirty line whose DRAM copy is stale. Refilling from memory is not recovery: it silently loses committed data. Mark the affected data poisoned, prevent ordinary successful consumption, and propagate the condition through coherent transfers and the specified software reporting path. The containment policy may stop a hart, fail a page, terminate a guest, or stop the modeled machine, but must identify the error and avoid fabricated data. A clean line may be reconstructible if the complete protocol establishes a trustworthy source.

Metadata errors can be more dangerous than data errors. Corrupting a directory owner, ROB destination, rename mapping, or transaction context can send otherwise valid bytes to the wrong place. Protect or validate these identities and define a fail-stop/recovery response for each structure. A retry is safe only when the operation is idempotent or duplicate suppression preserves exactly-once effects.

## Incremental SystemVerilog construction

Implement `ecc_pkg` with independent encoder/decoder tests and algebraic properties, then `ecc_sram_wrap` and `parity_wrap`. Define codeword layout, byte-write read/modify/write behavior, protected metadata, and error injection points. Add `scrubber`, `poison_tracker`, and `ras_ctrl`, coordinating cache, directory, transport and memory errors. `fault_inject` records deterministic site, bit mask, cycle/event, and persistence so a failure is reproducible.

Implement `telemetry` and the modeled error registers with a UVM RAL predictor. Specify first-error versus multiple-error behavior, overflow, write-one-to-clear semantics, interrupt generation, and guest-visible attribution. Firmware and an OS EDAC/RAS-style driver consume the declared interface. Logs must not expose another security domain's address or data merely because an error occurred there.

`secure_debug` checks authorization before halt, register access, or memory access takes effect. Secure boot is a documented trust-chain policy and modeled interface; cryptographic authenticity is not established by comparing a convenient test constant. MBIST/DFT hooks test selected memories and control paths under a stated mode. Debug, test, and reset transitions must preserve the boundary between authorized service and unintended bypass.

## Security and reliability need separate questions

Fault containment asks how corrupted state is prevented from becoming incorrect architectural output. Information-flow analysis asks what an observer can learn from another domain, including timing and persistent speculative state. CPU15 value prediction, CPU17 SMT, shared caches, CPU24 scratchpads, and CPU28 persistent metadata all need an explicit sharing/flush/partition policy. A successful two-program isolation test is evidence for that case, not a proof of whole-machine noninterference.

Use paired executions or formal properties under declared observability and scheduling assumptions for selected boundaries. Test reset and domain reuse with outstanding requests. Keep the threat model and fault model separate; a random single-bit campaign does not represent every deliberate attack.

## Experiment and exit gate

Classify injected faults as corrected, detected and contained, detected but uncontained, silently corrupting, or not activated. Report injection population and coverage, recovery latency, scrub traffic, storage/logic overhead, and workload slowdown. A FIT or availability estimate requires an explicit fault-rate model; simulation counts alone do not supply a physical failure rate.

Ablate parity versus SECDED by structure, retry versus poison policy, and scrub period. Exit only after exhaustive single-bit and selected/exhaustive double-bit codeword tests, dirty-data poison and scrub-race closure, protected-control-state scenarios, secure debug negatives, and software reporting checks. Demonstrate that disabling error detection or suppressing poison makes the independent checker fail. Retain full Linux, guest, accelerator and coherent-link regressions with fault injection disabled and enabled under defined recoverable cases.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
