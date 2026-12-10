# CPU4 PMP boundary interaction evidence

The canonical unit bench instantiates a second copy of the production
`cpu04_pmp` module for an independent finite boundary campaign. It compares
every decision against explicitly specified, unencoded byte intervals. The
oracle visits each byte in an access; it does not call the RTL's address
decoder or copy its interval-intersection test.

The mandatory CPU04-V004 interaction is expanded into:

| Dimension | Values |
| --- | --- |
| Address mode | TOR, NA4, NAPOT |
| Permission bits | none, R, RW, X, RX, RWX |
| Lock | clear, set |
| Origin privilege | U, M |
| Access | read, write, execute |
| Width | 1, 2, 4 bytes; 16-byte whole-cache-line permission |
| Boundary start | immediately before, low-edge straddle, at low, ending at high, high-edge straddle, immediately after |

Every legal cell is exercised at three range placements. The first is near
0x1000, the second near 0x80000000, and the last ends at the physical-address
limit. TOR lengths are 64/256/4096 bytes, NA4 is 4 bytes, and NAPOT lengths
are 8/16/64 bytes. The final TOR upper limit is 0xfffffffc, respecting the
30-bit implemented PMP-address CSR field. A width larger than the region
still exercises the defined start and must fail full containment.

There are **4,752 legal cells and 13,680 actual RTL comparisons**. Byte-wide
accesses cannot straddle byte boundaries. Start address 2^32 is
unrepresentable, so the last NA4/NAPOT `after` start has only two placements.
No other cell is omitted. Four additional checks require rejection of empty
and wrapping accesses and verify the OFF/no-match M/U defaults.

Permission encodings with W=1,R=0 are rejected by the implemented CSR WARL
rules; that behavior is retained in the original unit baseline.

## Overlap priority and persistent locks

CPU04-V005 adds **3,264 independently checked first-owner cells**: every
first matching entry from 0 through 15, every legal overlapping match count
from one through the remaining entries, locked/unlocked, M/U origin,
R/W/X access and a permitting/denying first entry. Later overlapping entries
are permissive. Their presence must not rescue a denied access. These cases
use identical NAPOT ranges so that the first owner and exact multiplicity
are defined without copying the DUT's range decoder. Nonmatching lower
entries remain OFF. A zero-match access has no first owner; the separate
OFF/no-match M/U guards cover that case outside the overlap-cell product.

A separate **96-cell CSR campaign** writes all 16 actual PMP-address fields
and every byte of their configuration CSRs in TOR/NA4/NAPOT modes, with and
without locks. It verifies that locked writes are ignored, unlocked writes
take effect, a locked TOR successor protects its predecessor address, other
modes do not create that predecessor lock, and cold reset releases the locks.
Assignments to the direct PMP fixture cannot establish these stateful rules;
this campaign drives the production CSR module's write interface.

Both original requirement rows can close only after these products and the
protected instruction-driven campaigns validate. Other graduation gates,
multiregion boundary-by-priority products and formal proof remain separate.

```sh
make regress CPU=4 JOBS=1
python3 cores/cpu04/verification/report-pmp-matrix.py --close-requirements
python3 cores/cpu04/verification/test-pmp-matrix.py
```

The extractor requires the exact per-cell counts, the complete original
unit baseline, all four protected-core timing runs, and both seeds of the
PMP and CSR UVM programs. Those instruction-driven runs independently check
trap precision, denied-store side effects and full CSR state. The resulting
`verification/evidence/pmp-matrix.json` binds the sources, binaries, raw logs
and run manifests. It is finite simulation evidence, not a formal proof over
all address values or full processor graduation.
