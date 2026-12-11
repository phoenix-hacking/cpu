# Seeded 64-bit complement

This companion to the [naturally reached 1/2-bit limit](../README.md) resets
the otherwise identical 64-bit test derivative to `2^64 - 2` so that the exact
full-width arithmetic boundary is reachable in a short run. One warm reset
advances to `2^64 - 1`. The next warm reset drains the real outstanding
transport owner and locks without acknowledging or wrapping. The exact
compiled control that permits wrap advances to zero and fails the same
assertion. A cold reset returns to the seeded test starting value, not zero.
This accepts only the seeded component boundary and does not establish
long-run behavior or change the default guard.

```sh
bash cores/cpu15/verification/warm-lifetime/near-max/reproduce.sh /tmp/cpu15-warm-lifetime-near-max
```
