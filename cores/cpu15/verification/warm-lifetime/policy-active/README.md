# Warm-epoch exhaustion with an active CPU15 prediction

This independent fixture uses a named six-wide CPU15 policy core with the
verified guard, elaborated for a naturally reachable one-bit warm-epoch limit.
Each seed runs one matching and one wrong load prediction profile. Per profile:
the first warm reset succeeds; the second begins while a real predicted load
still owns an outstanding response; an older response is rejected; the
provider drains; and the core stays reset without acknowledging a second warm
reset or retiring more instructions. The architecture and store oracle checks
212 retirement records across all four profiles. The original CPU15 core,
Linux configuration, and retained archives are unchanged.

```sh
bash cores/cpu15/verification/warm-lifetime/policy-active/reproduce.sh /tmp/cpu15-warm-lifetime-policy
```
