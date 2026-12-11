# CPU15 durability boundary after wrong-value replay

This fixture checks the data that is actually written to the physical register
file on the fresh retry after a wrong load prediction. In both healthy six-wide
runs, the old value prediction was 7, the fresh load returned 9, and the
durable write stored 9. The architectural and store comparison checks 272
retirement records.

The separately compiled control bypasses the validated data selection for
that real durable register write: it writes the killed owner's prediction (7)
in place of the newly validated retry result (9). The same independent
architectural comparison rejects the wrong integer value at the retried load.
This is a particular validated-data selection fault, not a general proof of
CPU15's retirement, store-visibility, or evaluation coverage. No default
CPU15 RTL was changed.

```sh
bash cores/cpu15/verification/retry-value-validation/reproduce.sh /tmp/cpu15-retry-value
```
