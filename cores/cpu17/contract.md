# CPU17 Wave 1 implementation contract

The supported configuration is one physical core, two statically partitioned contexts, four-wide dispatch and retirement per hart, eight ROB entries per hart, VLEN 256 and two private vector lanes per hart. Hart IDs are 0 and 1. Each hart starts at 0x80000000 in M mode. The program provider can select a different instruction image by hart. This is a functional simulation profile. No timing, area or two-hart speedup target has been established.

## Ownership and arbitration

| Resource | Ownership | Release and service |
|---|---|---|
| PC, FTQ, predictor, op cache and instruction words | Private | One globally admitted fetch service per cycle. Only locally eligible requests contend. |
| Rename, PRFs, ROB, issue queues, LSQ, DTLB, MSHRs, vector context and retirement | Private | Independent commit readiness, interrupts and recovery. No sibling can borrow the partition. |
| Two ALUs, one MDU and one FP unit | Shared | Four independent round-robin schedulers. The default first ALU choice differs by hart. Either hart may use either ALU. |
| Completion storage | One slot per hart and port | Issue reserves the slot until its backend takes the result. A blocked slot prevents new requests to that port by its owner only. |
| Physical memory | Shared request and return interfaces | One credit per hart covers the held offer, external transaction and buffered response. The credit returns on local response acceptance. |

The shared arithmetic cluster retains a routing bit per busy unit. The reserved destination records the hart, boot epoch, local 64-bit lifetime token, PC, destination register and file. Only one operation can be in flight in a physical unit. The unit returns its token and cannot be reassigned before its result reaches the reserved bank. A local squash leaves that reservation intact. The private backend consumes late results and discards dead tokens. Local lifetime tokens must remain unique until all older references are gone. The vector service is private and serializes at the ROB head. There is no shared vector lane scheduler in this wave.

The round-robin state changes only at acceptance. If both requesters remain eligible, winning assigns the next preference to the other hart. A continuous eligible requester loses at most one available opportunity, including across gaps in availability. An assertion remembers a missed turn until a grant or withdrawal. This bound assumes finite unit execution, eventual credit release, returning memory and finite downstream holds. It places no finite clock bound on a permanently blocked consumer. Private commit paths have no common arbiter.

## Memory and reset protocol

The outer request carries the original CPU05 payload plus a hart, 32-bit boot epoch, global 64-bit ticket and inner 16-bit ID. The provider echoes the complete owner and the payload ID. Tickets advance at admission, remain stable across external stalls and cannot wrap. At exhaustion new offers stop and the tile must restart with a fresh epoch. The inner transport can recycle independently after draining. A response may arrive on request transfer or later, in either hart order. A response without a matching launched owner is consumed with `stale_o` and cannot release a credit. A response already buffered for a hart rejects duplicates.

Whole-tile synchronous reset cancels internal ownership. Supply a fresh epoch before the last reset edge and never reuse one while previous responses can arrive. Reset does not undo external stores. The caller must drain or separately fence prior external side effects when changing domains. The tile samples SMT enable during reset. Disabling SMT holds hart 1 in reset. Live domain changes, partial reset and warm reset are outside the interface. Interrupt levels are independent and must be driven by the platform.

Code images are separate and writable data regions disjoint. This configuration does not support general coherent shared writable lines, cross-hart atomics or Linux SMP. Value prediction, runahead, fusion, predictive scheduling and branch prediction are disabled for the static profile. The CPU16-derived components are local sources in this directory. Their earlier verification does not count as CPU17 regression evidence.
