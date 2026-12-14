# CPU2 recovery and transaction ownership

This batch closes CPU02-V005, V006, V008, V009, V011 and G006. It adds 444
complete-core scenario cells, three controlled issue-capacity experiments, and
checker/RTL negative controls. Production RTL is unchanged. It does not close
the separate complete valid/stall-mask, reset-mask or sequential formal gates.

## Executed interactions

| Requirement | Product | Cells |
|---|---|---:|
| V005 | Six taken conditions × younger register write/store/illegal/fetch-fault × ID/IF/accepted-response/held-request position × no older memory/held load request/delayed load response | 288 |
| V006 | Access versus misaligned load fault × reachable older-WB coincidence × five younger classes × applicable short/long response timing | 20 |
| V008 | Held versus accepted old fetch × good/error old response × same-edge replacement enabled/blocked × two response delays; three visits to each recycled PC/buffer | 16 |
| V009 | Load/store MEM owner × five contending EX classes × independent I/D request pressure × older WB drain present/absent | 80 |
| V011 | Four instruction mixes × two seeds × five independent I/D timing schedules, comparing complete identical-image retirement streams | 40 |
| G006 | Independent arithmetic, dependent arithmetic and saturated memory; production pipeline versus isolated serialized-fetch RTL | 3 paired experiments |

Every program uses the complete production core and the independent sequential
RV32I model. The memory endpoint has a separately planned permitted-access
sequence; unauthorized requests fail before their effects. Every retirement,
terminal state, accepted transaction count and final byte memory is compared.
The recovery product has 12,590 retirement comparisons, and its repair replay
repeats the same matrix. Each performance profile adds 300 comparisons and its
entire 300-event architectural retirement stream is retained and compared across
profiles.

### Reachability

A redirecting branch is in EX. Its younger instructions can occupy ID, IF, an
accepted fetch, or a presented unaccepted fetch. Younger EX/MEM/WB entries are
excluded by in-order age ownership, not treated as unhit passing cells. All four
reachable younger representations are observed by identity at the redirect
edge. Independent load stalls retain the branch while younger traffic fills
its allowed positions. A redirect requires EX transfer and an available older
MEM boundary; the tested redirect-edge stall vector is therefore zero. The
separate V007 obligation to enumerate all reachable valid/stall vectors remains
open.

An access-error load response cannot coincide with an older WB retirement on
this interface: the older WB drains on the load's first MEM edge, the load
request then handshakes, and the response can be accepted only afterward.
Misalignment is detected in EX and can coincide with older WB. Both reachable
misalignment/WB combinations and both access-response delay classes are run.
The observer records the first fault event; sticky fault propagation is not
counted as another injected fault. Five younger classes include a branch and
faulting fetch as well as arithmetic, store and illegal words.

V008 deliberately disables only the endpoint's same-edge replacement capability
in one profile. The pending old response is still consumed once and the new
request obtains ownership on its own acceptance. Distinct PC/sequence and live
instruction checking detect a stale response attached to a reused buffer.

The V011 dense-redirect mix (mix 2) empties younger slots at each taken branch
and never reaches simultaneous occupancy of all five stages in these programs.
Its observed full-mask count is zero at every timing schedule. Full occupancy is
required and observed in the fast schedule for mixes 0, 1 and 3; every mix must
also observe an empty pipeline and an identical retirement stream across timing
schedules. The zero full-mask observation is retained, rather than counted as an
executed full-pipeline case.

### Controlled experiment

`serial_issue_core.sv` differs mechanically from production only in new-fetch
admission: it waits until the previous fetch and all five pipeline slots are
empty. An already presented held request retains its original contract. Both
profiles use the same program bytes, zero-latency endpoint setting, and the
same 13-cycle data delay in the memory workload. This is a serial-issue
microarchitectural baseline, not a change to memory speed.

Both arithmetic workloads commit 99 instructions in 107 cycles with the
production pipeline versus 701 serialized cycles. The memory workload commits
the same 99 instructions in 587 versus 1,181 cycles. Both profiles observe the
same 480 MEM-stall cycles in that workload. Full architectural traces and final
register/memory checks agree. These are simulator cycle measurements for the
specified teaching interface, not physical clock or silicon performance claims.

`missing_id_kill.sv` is a deliberate isolated RTL negative. Retaining the younger
ID owner across a redirect must fail the independent retirement oracle. A
corrupted kill observation and corrupted retirement are additional checker
controls. The final unmodified run must restore all 444 passing cells; compile
failures or unrelated assertions earn no rejection credit.

## Reproduce

```sh
python3 cores/cpu02/verification/backlog3/run.py run --verilator /path/to/verilator
python3 cores/cpu02/verification/backlog3/run.py check
python3 cores/cpu02/verification/backlog3/test_archive.py
```

Check mode needs Python and committed files only. It reconstructs the generated
bench and each controlled RTL delta, validates source/build/binary bindings,
reparses every raw log, and compares exact architectural experiment traces.
The archive corruption controls remove cells, alter observations and provenance,
and substitute unrelated errors. No current simulator build tree is needed.
