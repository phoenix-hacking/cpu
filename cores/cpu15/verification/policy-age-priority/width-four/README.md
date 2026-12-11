# CPU15 replay-before-branch: four-wide delta

The separately elaborated four-wide centralized policy core passed all six
same-cycle cases: two seeds by three epochs. In every case the genuine younger
mispredict offered recovery on the same edge as an older load replay, and the
older inclusive replay won without a younger durable write. The independent
oracle checked 168 retirement records. This adds four-wide evidence to the
previous six-wide result, not a replay of the retained six-wide archives.

[Receipt](receipt.json) references the original fixture and source manifest
and identifies the actual four-wide executable and outputs. The log validator
requires an observed width of four and rejects the existing six-wide logs.
This is still the centralized policy profile and inclusive producer replay;
other recovery populations and selective replay remain open.

From repository root, after installing the pinned Verilator:

    bash cores/cpu15/verification/policy-age-priority/width-four/reproduce-width-four.sh /path/to/output

To recheck the recorded logs without another simulator run:

    python3 cores/cpu15/verification/policy-age-priority/width-four/verify-width-four.py cores/cpu15/verification/policy-age-priority/width-four
