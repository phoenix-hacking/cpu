# CPU2 measured occupancy and stall supplement

The original V011 campaign compared identical programs under independent timing
schedules but tabulated occupancy separately from stall location. This supplement
adds **actual pre-edge occupancy crossed with actual blocked endpoint or pipeline
state**. Its 88 required cells are four program mixes × two data seeds × eleven
reachable occupancy/location pairs. Schedule names alone cannot satisfy a cell.

Each program image runs once without extra wait injection and six more times
with a targeted instruction-request, instruction-response, data-request or
data-response wait. Every delayed run must reproduce its baseline's complete
architectural retirement stream and length. The unchanged CPU2 reference model
also independently checks every retirement; the independent permitted-transaction
queue and byte-memory checker remain enabled. The four mixes emphasize arithmetic,
loads/stores, control flow and mixed operations. All contain an explicit common
load/store/dependency section and sufficient consecutive arithmetic to make full
occupancy reachable before the selected waits. This supplements, and does not
remove, the previous randomized bubble/stall experiments.

| Occupancy | Required observed locations |
|---|---|
| Empty, all five valid bits clear | No stall; blocked instruction acceptance; accepted instruction awaiting response |
| Full, all five valid bits set | No stall; blocked instruction acceptance; instruction awaiting response; blocked data acceptance; stalled ID; stalled EX; stalled MEM |
| Partial, at least one but fewer than five valid bits | Accepted data awaiting response |

Empty plus a data wait or an ID/EX/MEM stall is structurally impossible: those
signals require a valid owning pipeline stage. Full plus a delayed accepted data
response is also impossible in this implementation. MEM first owns the request,
then waits for response; during the request edge the older WB drains
unconditionally, and blocked MEM cannot refill it. Consequently any owned data
response wait has WB invalid. The bench asserts these exclusions dynamically.
The independent review of these restrictions uses `cpu02_core.sv`'s `wb_fire`,
`mem_fire`, `mem_complete`, and data request/response ownership equations; it does
not treat missing random hits as proof of impossibility.

A deliberately erased observed witness must fail at `CPU02_TIMING_WITNESS`.
A corrupted retirement must fail at `Architectural retirement mismatch`.
The unmodified campaign then repeats all 56 programs. Neither negative run earns
functional coverage. The report binds its original V011 row as additional
interaction evidence; deleting that binding is an explicit negative test. This
work contributes **zero additional requirement IDs** to the existing fifty.

```sh
python3 cores/cpu02/verification/backlog3/timing/run.py run --verilator /path/to/verilator
python3 cores/cpu02/verification/backlog3/timing/run.py check
python3 cores/cpu02/verification/backlog3/timing/run.py self-test
```

Compiler and execution logs live one directory above this README with
`build-timing.log` and `timing-` names. Portable check mode validates their exact
commands, original compiled inputs, binary identity, measured witnesses,
architectural comparison results and expected negative outcomes. It requires
only Python and the committed source/evidence archive, not the old build tree.
Each observed group must follow its own independent comparison receipt and
precede its matching run summary. All 56 groups precede the campaign summary,
which precedes the unique normal simulator finish. Prefixed UVM errors/fatals,
foreign markers, observations moved to another run, and markers moved after
completion are rejected even when their content still matches the cell inventory.
