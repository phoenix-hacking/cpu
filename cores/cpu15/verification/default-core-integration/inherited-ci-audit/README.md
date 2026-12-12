# Inherited CPU13 and CPU14 receipt audit for the CPU15 candidate

This is a read-only audit of Actions archives for exact CPU15 candidate
6468285166334f80b05d4eead917baf05ac46f52. No tests were rerun.

In CPU13 workflow 48915284140, the ten component jobs passed. Its aggregate
validation step was **cancelled** at 05:15:06 UTC. The authenticated job
log had already emitted the finite CPU13 graduation PASS at 04:46:14 UTC
(751 outcomes, 694 positives, 57 checker negatives). The always-run
upload preserved archive 16598579670 and the same finite graduation
certificate. This is evidence of the logged finite gate, not a green
final Actions job. In the ZIP, 751 independent
result logs match their run-receipt hashes (694 positive and 57 declared
checker controls). 139 certificate input digests match the candidate tree;
two derived reports match the generated copies within the same archive.
The 408 coverage logs and merged native coverage hash match, but the
individual native coverage databases are not contained in this aggregate
ZIP. This does not substitute for the cancelled final validation step.

CPU14 workflow 48915284170 completed all 30 jobs successfully. Its separate
publication manifest (artifact 16600787404) names this exact checkout and
lists 6,735 outputs. Against the separate full archive (16601001949), this
audit checks all 6,735 payload digests, 269 candidate source digests, and
6,706 artifact identities in the checked finite graduation certificate.
These are archived evidence checks, not repetitions of the jobs.

Both are inherited evidence, not CPU15 architecture graduation.

    python3 verify.py /path/to/exact-candidate /path/to/cpu13-zip /path/to/cpu14-manifest-zip /path/to/output.json /path/to/cpu14-full-zip
