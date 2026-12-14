# CPU1 mandatory scenario gate

G004 closes only after all twelve original V001–V012 rows are checked with
source-bound executable evidence and complete measured interaction products.
The original titles and interaction wording are compared with the prior main
commit. No scenario can be replaced with a documentary row, omitted, waived or
left open. The inherited control, byte-memory and UVM reset records are refreshed
in `../inherited/`; that refresh contributes no additional closures.

The gate reruns the portable raw-evidence validators for all three backlog
campaigns and the inherited campaign, then independently audits every mandatory
row. It binds those rows through a canonical digest and binds their referenced
reports and sources. G004 itself is excluded from that digest to avoid a
circular report/ledger reference. All separate stage gates keep their own status.

```sh
python3 tools/cpu01-03-backlog3-mandatory.py check --cpu 1
python3 tools/cpu01-03-backlog3-mandatory.py self-test --cpu 1
```

`record` can refresh this gate only when every constituent validator passes.
There are no unobserved mandatory cells under the finite supported domains
documented by those campaigns. Impossible combinations and reset/fairness
assumptions remain explicit in their original evidence. Passing this gate is
not full ISA certification, complete stage graduation or physical signoff.
