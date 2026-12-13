# CPU1 immediate reconstruction and precise fault matrix

This campaign closes CPU01-V002 and CPU01-V010. It changes no RTL and makes no
claim about the still-open ALU, branch, transport formal or graduation gates.

V002 executes all I/S/B/U/J encoding layouts (U separately through LUI and
AUIPC), both encoded signs, two instruction PCs (0x100 and 0xfffffff0), and
explicit bit patterns. Each pattern family includes all four low/high
nonsign-boundary combinations, every walking one, and every walking zero in
the nonsign encoded bits. I/S have 26 patterns, B has 26, and U/J have 42.
B/J's implicit low zero and U's twelve implicit zeros are not invented encoded
bits. Each immediate is reconstructed directly from the supplied instruction
word in the test oracle; the oracle never calls the DUT decoder. The trace
checks sequential PC, effective address, data strobes, relative target, link,
AUIPC result, and any precise IALIGN=32 fault. The actual 33-bit PC+immediate
carry is logged, and both carry values must be present for AUIPC. Setup and
control transfer use public instructions, including full-address PC wraps.

V010 covers instruction access errors, load/store access errors, load/store
misalignment, and an explicitly taken misaligned jump. The memory-address and
instruction-PC anchors are 0x100, 0xffc, 0x7ffffffc, and 0xfffffffc. Every legal
byte/halfword/word data lane receives an access error; every illegal halfword
or word lane receives a misalignment trap. Byte accesses cannot misalign.
Fetch words are four bytes; normal fetch PCs are aligned, and JAL +2 exercises
the target-alignment fault at each anchor. Successful predecessor instructions
place distinguishable values in the destination and source registers. Every
fault preserves all 32 architectural registers, emits the exact PC/cause/value
record once, and prevents later bus requests. The joint endpoint contract is
that an error response has no write side effect. CPU1 cannot split a supported
aligned access across a word, page or address-wrap boundary.

Every cell is executed with independent acceptance and response loops under
zero and three added cycles. Negative controls corrupt only the observed
AUIPC result or precise-fault value, then must fail at `CPU01_B2_RETIRE` with
one fatal, one matching Verilog stop, and no success trailer. These controls
are sensitivity experiments, not discovered production defects.

```sh
python3 cores/cpu01/verification/backlog2/run.py run --verilator /path/to/verilator --jobs 2
python3 cores/cpu01/verification/backlog2/run.py check
python3 cores/cpu01/verification/backlog2/test_archive.py
```

The checker uses only Python and committed raw logs. It verifies the independent
exact cell inventory, per-run counts, carries, argument plan, source and log
hashes, and intended negative signatures. The archive is independent of ignored
build directories. Historical CPU1 backlog sources and evidence remain unchanged.
