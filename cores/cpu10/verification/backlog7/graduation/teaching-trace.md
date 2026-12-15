# CPU10 annotated physical-register witness

This is the accepted `cover-08-source-after-producer-retirement` reset-reachable source witness, showing `x1`. It retains two ROB entries and 34 locations per namespace. The complete source VCD and digest are recorded in `formal-teaching-trace.json`. Values come from the actual reduced backend and its opaque FU response contract; they are not claimed RISC-V instruction results.

The committed locations, physical values, free/busy masks and live ROB entries are observed directly in the VCD. The speculative location is derived by replaying the recorded live destinations over the committed map, taking the youngest owner for this name. The reachability model optimizes away the unused speculative-map flop; no value for that unrecorded signal is invented. Packed entry fields are derived from the unchanged production type declarations.

Reset step 0 precedes the table. Step 1 must be the empty reset state with initial identity maps, token 1 and retirement order 0. Every shown state preserves permanently reserved integer zero. The selected architectural name must exhibit both distinct speculative/committed locations and an actual committed-map change. Neither mapped location may be free.

| Formal step | Occupancy | Sent / retired | Replayed speculative location | Ready speculative value | Committed location | Committed value | Free locations |
| ---: | ---: | ---: | ---: | --- | ---: | --- | --- |
| 1 | 0 | 0 / 0 | p1 | 0x0000000000000000 | p1 | 0x0000000000000000 | p32, p33 |
| 2 | 1 | 1 / 0 | p32 | busy | p1 | 0x0000000000000000 | p33 |
| 3 | 1 | 1 / 0 | p32 | busy | p1 | 0x0000000000000000 | p33 |
| 4 | 2 | 2 / 0 | p32 | busy | p1 | 0x0000000000000000 | none |
| 5 | 2 | 2 / 0 | p32 | 0x00000000000000a4 | p1 | 0x0000000000000000 | none |
| 6 | 2 | 3 / 1 | p1 | busy | p32 | 0x00000000000000a4 | none |
| 7 | 2 | 3 / 1 | p1 | busy | p32 | 0x00000000000000a4 | none |

The speculative and committed maps diverge at formal steps 2, 3, 4, 5, 6, 7. Both locations stay out of the free set. A newer speculative name therefore does not make the older committed value reclaimable. A busy new location has no consumable value yet; the table deliberately reports it as busy.

The committed map changes at formal steps 6. The old location becomes eligible for release only after the actual ownership transition, subject to surviving uses. The independent induction and lifetime properties cover all stated reduced transitions; this one witness demonstrates reachability and supplies a reproducible teaching example.

These are formal transition steps. No unrecorded dispatch, completion or broadcast timestamp is inferred from the table, and this witness does not replace inherited ISA/memory execution.

At formal step 6, live consumer token 2 still captures producer token 1 in physical location p32, although that producer is no longer in the live ROB. The recorded owner and free mask confirm that this physical generation remains protected. The same observation is present at steps 6, 7. This is the specific old-source lifetime case demonstrated by this accepted cover.
