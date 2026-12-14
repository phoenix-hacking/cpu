# CPU01 controlled controller reuse and saturation

The production controller is compared with an explicit pedagogical baseline:
the same RTL with one idle `COMPLETE_WAIT` state after every successful commit.
The baseline changes no architectural operation, decoder, ALU, memory endpoint,
memory image, request timing rule or response latency. It is an ablation of
immediate controller reuse, not a claim about an alternative commercial core.
The generator checks that the baseline is exactly this transformation of the
current production source; production RTL is not edited.

Six images use 64 and 256 iterations of arithmetic, load/add/store, and taken
branch/arithmetic work. Every retirement is independently interpreted and logged;
the checker requires byte-for-byte identical complete retirement traces, equal
request/write counts and final memory. The endpoint always accepts an unowned
request and responds using the same registered two-edge service in both builds.

The instruction ownership ledger must reach exactly one and never exceed it.
The bus ownership ledger also reaches one. Scaling work cannot increase either
capacity. The production cycle equation is independently checked from completed
instruction and memory-request counts; the baseline must cost exactly one extra
cycle per successful instruction. This identifies controller serialization and
does not attribute memory-delay changes to a processor speedup.

A deliberately corrupted resource witness must fail at its exact assertion.
An unmodified production repair repeats the full experiment. The canonical UVM
architectural-data and duplicate-retirement negatives are retained separately in
the inherited regression archive.
