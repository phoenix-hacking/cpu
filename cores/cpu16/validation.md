# CPU16 standalone results

The [record](verification/standalone-results.json) contains individual run
summaries, native covergroup counts, first failure messages for mutations
and SHA-256 digests of the inputs. Both seeds ran on Verilator 5.054.
Recheck with `make report CPU=16`. After `make bootstrap`, use
`make regress CPU=16` to rebuild the matrix, UVM and negative tests.

Each seed executes 6,330 commands. There are 6,322 completion handshakes,
including 415 illegal instructions and 196 precise memory faults. Eight more
commands are deliberately interrupted by reset with an outstanding request.
The reference stores architectural bytes independently of the DUT's word
layout and observes store traffic without reading internal DUT registers.
Each run includes 192 supported/unsupported configuration cases, 1,024
masked arithmetic cases and 192 unmasked fault/retry cases. Four additional
masked load faults exercise restart with skipped elements.

| VLEN | Lanes | Seed 1 cycles | Seed 42 cycles |
|---|---:|---:|---:|
| 128 | 1 | 219,165 | 219,490 |
| 128 | 2 | 210,646 | 210,971 |
| 128 | 4 | 206,278 | 206,603 |
| 256 | 1 | 397,189 | 397,298 |
| 256 | 2 | 379,895 | 380,004 |
| 256 | 4 | 371,120 | 371,229 |

The same-VLEN memory digests, commands, exceptions and checked activity
agree across lane counts. For VLEN 256 and seed 1, four lanes reduce total
test cycles by 6.56% compared with one lane. This includes stimulus, randomized
backpressure, readback and a serial LSU, so it measures the regression
schedule only. The two VLENs use different amounts of work.

At VLEN 256 with two lanes, Accellera UVM repeats each seed through a
sequencer, driver, passive interface monitor and analysis subscriber.
It shares the independent architectural model with the fast suite. Both
runs recorded zero UVM errors and fatals and hit all 102 specified native
bins, including 64 SEW × LMUL × policy combinations and 16 load/store ×
fault-position combinations. One startup cycle differs between harnesses.

Five separately compiled mutations disabled memory masking, changed request
element identity, cleared restart prematurely, replaced add with subtract,
or ignored the response epoch. Each failed its designated independent check.
Full V, mixed-width overlap, FP flags, OS state and inherited platform testing
are still open. [The requirements register](verification/requirements.json)
keeps these obligations explicit.
