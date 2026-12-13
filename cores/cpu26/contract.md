# CPU26 implementation contract

The [platform](rtl/cpu26_core.sv) packages the local [compute subsystem](rtl/cpu26_compute.sv) with an always-clocked [service controller](rtl/cpu26_ras_ctrl.sv). Compile [platform.f](platform.f) in order. The default has 64 SMT2 tiles and four NUMA domains. All clocks in this model are synchronous. This branch starts from CPU22 commit `6f9f5e03cb1907c19af8ea090d0b160dfca55e7e`. It contains its own RTL, firmware and checkers. Names retained from earlier lessons identify where a mechanism first appeared.

## Fault model

An injected upset changes selected storage bits between edges or changes a codeword at the consuming read port. A persistent service fault corrupts subsequent writes to that slot while the test gate stays enabled. The protection claim assumes working checkers, clocks, reset, encode inputs and event wiring. It covers the named fields and sampling edges only. Memory beyond the modeled ECC arrays, interconnect control outside the service CRC, and simultaneous corruption of all data replicas and their checks fall outside it.

| Protected state | Check and response |
|---|---|
| Global clean and local modified versions | Two independent 72-bit codewords per 128-bit line. At START use the home copy only with no modified owner. At RECALL use the acknowledging modified owner. Re-encode corrected bytes on install. |
| Home control | Parity over resident, tag and location, the participant bitmap, and the packet. Each local directory checks the selected sharers and modified flag plus outstanding snoop debt, active and invalidate state. |
| ROB and register lifetime | [Backend checks](rtl/scalar/cpu15_replay_backend.sv) cover entry validity, completion, token, destination and physical identifiers, metadata, current and committed integer and FP maps, and head, tail, occupancy, token and order. The register file compares replicated values and generations. |
| Service SRAM | Four 64-bit words per principal, indexed by domain and word. All 16 words use the same code as the directory. Decode before merging enabled store bytes. Ordinary writes cannot clear poison, even with a full mask. |
| Service transport | One outstanding transaction. CRC-8 with initial value 255 and polynomial 0x07 covers the packed request. Validate the assigned principal and DMA device before accessing memory. |

[Extended Hamming](rtl/cpu26_ecc_pkg.sv) places payload in bits 63–0, seven check bits in 70–64 and overall parity in bit 71. The data columns are non-powers of two in 3–71. A single corrupted bit is correctable. Two distinct corrupted bits in the same word always cause an uncorrectable indication and zero output. Higher weights may alias. Parity catches odd-weight changes within a group. Even changes may pass through with corrupt data.

An uncorrectable authoritative line or a parity mismatch stops that home before a grant or new memory command. A dirty owner retains its authority. A machine report and interrupt signal the stop. The home cannot convert the transaction to ordinary success by fetching stale backing bytes. Its pending operation stays blocked until cold reset. A backend error suppresses that hart's retirement and blocks new requests from the affected tile. A cold reset loses volatile state. Software must treat these events as machine failures. Neither W1C nor a page move is a recovery procedure.

A service error produces a terminal response, preserving the domain, hart, epoch, device and ticket. Rejection, poison and exhausted retries return zero data. A failed CRC retries **before** APPLY, up to the sampled limit of zero through three retries. Backpressure holds the result until accepted. A reset cancels delivery. A write already applied before a warm reset may persist. Software must reconcile it before retrying. No duplicate suppression across independently resubmitted requests is assumed.

### Scrubbing and diagnosis

The service [scrubber](rtl/cpu26_scrubber.sv) walks idle slots. Period zero disables new scans. A pending correction commits on the next unused port unless a write, poison mark or new upset to that slot invalidated the snapshot. Other-slot activity merely delays the repair. Delay can be unbounded under continuous traffic. Directory protection checks data on coherent handoff. There is no background directory sweep.

The service poison bit survives even a second upset that restores the encoded bytes. It clears on trusted whole-word maintenance, a destructive test initialization or cold reset. The error counter counts observations. A repeated observation of a poisoned word can create another report. The injector records the fired cycle and accepts an index, mask, delay and persistence flag. Platform test pins select a home and lower 72-bit lane mask, a metadata comparator, or a hart and backend comparison group. The [verification archive](verification/transcript.txt) also records the phase and cycle for direct pipeline deposits.

## Threat model

The ROM, identity adapter, test access controller and interrupt distributor are trusted. Software cannot choose its own authenticated principal, assigned device, log reader, ROM verification verdict or physical test enable. The board must validate the image and policy, including its version, before asserting `verified`. Compute stays reset until a successful verdict. The interface models that decision. It contains no signature verifier or key store.

[Debug policy](rtl/cpu26_secure_debug.sv) checks authentication, matching target, reset, lock and interface availability before effects. Only principal zero may halt or resume global retirement. A halt stalls commit while outstanding activity may drain. Service register and word accesses require a halt and matching principal. They do not expose general core registers or arbitrary physical RAM. Loss of authentication releases the halt. A lock request takes effect immediately and survives service warm reset. Test controls also require host privilege and test enable. Production integration should tie unused test pins low.

The preboot memory test takes 64 active cycles. It writes zeros, reads zero and writes ones ascending, reads ones and writes zeros descending, then verifies zero. Failure prevents boot until successful retest or reset. At the standalone controller, warm reset drops pending protocol state and boot authorization and preserves first-event logs and ordinary SRAM contents. Warm reset during destructive MBIST clears the array. The complete platform exports cold reset and the inherited coordinated compute restart. The latter is separate from service warm reset.

A domain owns a fixed partition while assigned. Before reassigning an ID to a new principal the platform must revoke the old issuer, fence external returns and cold-reset the partitioned service model. A warm reset alone retains data. The paired tests observe the assigned word, response, log and interrupt. The SMT comparison observes one sibling's retirement records and timestamps under fixed addresses, program and scheduling. Shared traffic, predictors under other schedules, power and physical leakage are outside those observations. These experiments establish no universal information-flow guarantee.

## Software interface

The board adapter translates aligned 64-bit accesses into `reader_i`, `bank_i` and a one-cycle clear on a write of bit zero. The service bank is partitioned by reader. Home logs and the stop bitmap are host-only. Each home has its own register so coincident errors in separate homes do not overwrite one another.

| Byte offset | Bank | Contents |
|---|---:|---|
| 0x00 | 0 | Assigned service first-event record |
| 0x08 through 0x20 | 1–4 | Four home records in increasing home order |
| 0x28 | 5 | Read-only stopped-tile bitmap |

| Bits | Meaning |
|---|---|
| 63–62, 4 | Reserved, zero |
| 61–60 | Domain |
| 59–44, 43–36 | Ticket and device |
| 35–16 | Word or physical line number. Treat the location as untrusted after a metadata failure. |
| 15–8 | Count saturating at 255 |
| 7–5 | First reason. Corrected is 1, poison is 2 and link failure is 3. |
| 3, 2, 1, 0 | Any uncorrected, overflow, multiple, valid |

An event wins over simultaneous clear and starts a fresh record. Later events retain the first identity and set summary flags. The 256th sets overflow. Interrupts are level sensitive. Acknowledging the log cannot release a machine stop. The [EDAC callback driver](firmware/ras.c) reads the assigned banks, notifies before acknowledgment and preserves evidence on a stop. It requests isolation for a single service failure. Implementing OS page retirement and a production interrupt handler remains a board and OS responsibility.

The [processor firmware bench](tb/cpu26_firmware_tb.sv) maps the live service bank at 0x10000000 and returns zero for unused machine banks. Two additional addresses capture the callback and action for checking. This adapter belongs to the bench. The early Linux probe uses the NUMA memory map and is a separate regression.
