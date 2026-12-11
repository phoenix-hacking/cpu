# CPU15 boot-board transport tag recycling

The inherited compatibility adapter deliberately never acknowledges
recycle. That is safe for its finite evidence, but the guard then
stops admitting transactions after allocating its last tag. The boot-only
adapter supplies a real provider epoch barrier without editing any inherited
fixture or guard. Its declared provider is the actual serialized CPU6
coherent fabric and the one-response-per-request boot backing interface.

The barrier records each accepted hart and backing request until its
corresponding response handshake. While a recycle request is present, it
gates new fabric admissions. It acknowledges only after all accepted
transfers drain and no held response remains. An unaccepted core offer
does not own a transport tag and may wait through the barrier.
The platform does not allow DMA, independent warm reset, or a backing
provider that can later replay an old response after the drained epoch.

## Verified scope

- An independent fixture drives the actual fabric and checks a held
  backing response, a held hart response, simultaneous recycle requests and
  normal transfer afterward. All **9 checks** passed. The mutation that
  wrongly acknowledges before the backing response arrived was rejected at
  the pending-response checker.
- A copy workload on the **actual integrated CPU15 RTL board** with a
  64-tag calibration limit verifies byte results and crosses **125**
  certified tag epochs on hart 0 in **131,970** cycles. The guard reports
  **zero stale responses**. Hart 1 parks during the workload. This proves the
  small-limit boot-board path, not Linux, default-limit OpenSBI HSM, or
  arbitrary provider facilities. Those results remain distinct.

See the [receipt](receipt.json) and retained logs. To reproduce the 64-tag
test from the repository root with Verilator 5.054, GNU make, RISC-V
GCC 14.2/Binutils 2.44 and DTC:

```sh
bash cores/cpu15/verification/linux/platform/epoch/run-64.sh /path/to/output
```

The generator verifies the three preceding source identities and writes the
specialized boot wrappers only to the output directory. It does not modify
production core RTL or the pre-existing, separately source-bound board tests.


## Default-limit OpenSBI progress

The same pinned OpenSBI firmware and board DTB advance beyond the
reproducible pre-recycle stall at the normal 65,536-tag limit. At
1,400,000 cycles the boot hart had drained one certified epoch, accepted
and completed 72,604 requests, and retired 106,763 events. Before the
barrier was connected, the same firmware stopped at 95,703 retirements
and was still stuck there when the five-million-cycle watchdog fired.

These [comparison records](normal-limit-progress.json) establish the
transport repair for this observed firmware prefix. They do not yet
establish successful secondary-hart startup or Linux userspace. Rebuild
the matched firmware and new board using `bash cores/cpu15/verification/linux/platform/epoch/run-hsm.sh` with
the pinned OpenSBI v1.6 archive and an output directory; the launcher
still returns failure unless the full HSM monitor accepts.
