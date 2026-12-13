# CPU5 integer, reservation and translation products

This archive closes the existing CPU05-V001, V002, V003, V010 and V011 rows.
There is no production RTL change and no new production RTL defect claim.
The tests retain the original stage contract and bounded operand-class nature
of simulation; unrestricted numerical FP verification remains open.

| Existing row | Executed evidence | Checked cells |
|---|---|---:|
| V001 | XLEN/W × ADD/SUB/SLL/SRL/SRA × implemented register/immediate form × five high-half patterns × seven low-half boundaries × six raw shift/operand values | 3,780 |
| V002 | Four memory widths and implemented signed/unsigned load forms × eight M operand/corner classes × eight RV64 compressed families, through the complete core | 448 |
| V003 | Three W-low/W-high/D modes × valid/invalid reservation × ten interference/clear/address/size/cache classes, at two memory timings; actual ECALL/EBREAK/illegal trap and MRET in each lane/width | 120 + 9 |
| V010 | Three walk levels × eight PTE classes × positive/negative/noncanonical VA × none/bus/PMP fault × load/store/fetch | 648 |
| V011 | All R/W/X/U tuples × four A/D states × SUM × MXR × S/U × load/store/fetch × each reachable hit/miss | 1,952 |

The integer unit uses a separately written bit-serial shift model and explicit
width truncation/sign restoration. The complete-core product executes all eight
RV64 M functions and the five legal W M functions in every cell. Cases include
signed high products, divide by zero, both XLEN and word signed overflow,
unsigned boundaries, high-half contamination and negative remainder operands.
The compressed families include ADDIW, ADDW/SUBW, six-bit shifts, LD/SD,
LDSP/SDSP, FLD/FSD and their stack forms. Loads and stores execute at every
implemented width; there is no nonexistent unsigned-doubleword load bin.
An independent architectural model checks all retirement fields, bytes and
transaction ownership. The core products compare 11,783 retiring events.
The runtime FP corpus loaded by that model is also source-fingerprinted; these
load/store cases do not assert full FP arithmetic closure.

The L2 reservation ledger tracks exact byte address, width and the 16-byte
invalidation granule. It tests same-address stores, another word in the same
granule, a disjoint granule, an AMO, architectural clear, SC address/width
mismatch, flush and same-index eviction, both with and without an initial LR.
No arbitrary spurious failures are injected: this implementation deterministically
accepts an exactly matching valid reservation. Each cell stops interference and
checks a fresh LR/SC succeeds with finite fair service. The complete-core trap
product executes each of ECALL, EBREAK and illegal instruction, returns through
an actual handler/MRET, checks the old SC fails, and checks a new LR/SC succeeds.
This closes the required trap-clear connection as well as the unit clear pin.

The MMU fixture independently derives every expected PTE bus address from VPN
fields and checks the exact request count. PTE classes are legal leaf, V clear,
W without R, reserved high bit, pointer, forbidden pointer U, forbidden pointer
A/D, and malformed superpage alignment. Bus-error and PMP-denied walk reads are
checked at every level; denied and noncanonical cases cannot issue forbidden
walk requests. The independent expected physical address uses page sizes rather
than the DUT's compose helper.

Permission tests first perform a real successful translation when a hit is
reachable, then change the tested privilege/SUM/MXR/access inputs. Entries with
A clear, invalid W-without-R, or no readable/executable leaf cannot be installed.
An instruction TLB hit with X clear also cannot be installed. Those hit cells
are unreachable under the actual fill policy; their miss/fault paths are still
executed. D-clear entries can be installed by reads and then reject stores on
hits. Every purported hit is verified by zero new memory requests and one
actual hit-counter increment. Software-managed A/D behavior is preserved.

Compiled negative RTL copies independently remove W sign extension, bypass the
user permission check, and ignore architectural reservation clearing. They
must fail at the exact arithmetic, translation and SC diagnostics. They are
checker controls, not production bug repairs.

```sh
python3 tools/cpu04-07-backlog2.py run --cpu 5 --jobs 2
python3 tools/cpu04-07-backlog2.py check --cpu 5
```

The Python-only archive check validates exact inventories, pre-build source
receipts, actual build/run binary identities, complete commands, raw logs,
current RTL/bench/runtime-vector hashes and the saved mutants. The other
21 CPU5 requirement rows remain open; neither ISA certification, weak-memory
closure nor full-stage graduation follows from these finite products.
