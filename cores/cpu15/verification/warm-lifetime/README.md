# CPU15 warm-epoch limit: component experiment

The production policy core has an assertion against wrapping its 64-bit warm
epoch to zero. This separately named transport-guard experiment instead keeps
local reset asserted at exhaustion, stops admission, and does not acknowledge
another warm reset until a cold-domain reset establishes a new namespace. It
does not change the default core or renew the Linux evidence.

The one- and two-bit elaborations exercise the real terminal state without
accelerating the counter. Both drain one live request through a backpressured
response, reject a duplicate before the provider-idle certification, wait for
that certification, refuse new traffic at the epoch limit, and recover only
through cold reset. The exact two-bit wrapping control fails after reporting
epoch zero at the same checker. The cold reset still requires the provider's
whole-domain contract; this is not a proof for old responses after that reset,
the full default-width core, or arbitrary traffic and speculative windows.

```sh
bash cores/cpu15/verification/warm-lifetime/reproduce.sh /tmp/cpu15-warm-lifetime
```
