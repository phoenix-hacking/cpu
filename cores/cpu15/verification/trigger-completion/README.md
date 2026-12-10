# CPU15 integrated trigger-return state matrix

This additive campaign targets the unchanged production `cpu15_runahead_core`
at widths four and six. It retains the wave-three program and independent
retirement, coherent-store, checkpoint, poison, temporary-byte and full-owner
transport oracles through a checked source transformation.

Each executable runs the eight original architectural cases followed by eight
new cases: physical trigger return in ENTRY, EXPLORE, DRAIN and RESTORE, each
under short and delayed finite provider holds. Seeds 1 and 42 vary actual
provider request backpressure and coherent response latency. The trigger
response is produced by a genuine accepted coherent read; the test never
forces DUT state or invents an internal completion.

| Target | Required observation |
|---|---|
| ENTRY | Physical return and its next-cycle controller notification occur during checkpoint initialization; no exploration is accepted. |
| EXPLORE | Independent exploratory reads have been accepted before physical return; the next-cycle notification stops exploration. |
| DRAIN | Real prefetches retain outstanding ownership while the original trigger physically returns and notifies the controller. |
| RESTORE | Physical return coincides with accepted restoration; its later controller notification is suppressed. |

Delayed cases retain the genuine buffered response for at least eight cycles.
RESTORE has a one-cycle acceptance boundary; its delayed case holds exploratory
responses in DRAIN before presenting the trigger on RESTORE. Accepted explorer
requests must drain in every case.

All sixteen cases retire the same independently checked 61-record program and
11 architectural stores. Each positive run checks exactly 976 architectural
records and 176 physical/coherent stores, matching architectural traces across
mechanisms and response schedules. The manifest declares 62 ordinary native
coverage identities and four illegal identities. A production backend mutation
corrupting restored x20 must fail exactly `CPU15_TRIGGER_RESTORE_IMAGE`.

```sh
python3 cores/cpu15/verification/trigger-completion/test_runner.py
python3 cores/cpu15/verification/trigger-completion/run.py run --jobs 1
python3 cores/cpu15/verification/trigger-completion/test_archive.py
python3 cores/cpu15/verification/trigger-completion/run.py validate
```

This finite integration expansion addresses CPU15-V004. Full CPU15 graduation,
provider fairness, other recovery coincidences, privileged domain controls and
physical implementation remain separate obligations. Passing results are
claimed only when the source-bound certificate and archive exist and validate.
