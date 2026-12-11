# Four-wide active warm-epoch exhaustion

The [six-wide result](../README.md) is reproduced at `WIDTH=4` in two
fresh seeds across four matching or wrong-value prediction cases. The
ordered implementation and testbench inputs match the six-wide result
exactly. One warm reset succeeds; an older response is rejected when a
new load prediction is live; the accepted owner then drains; the next
warm reset locks the core without another acknowledgement. The independent
architecture and store oracle checks 212 retirement records. This is a
named, one-bit verification derivative, not the production reset boundary.

```sh
bash cores/cpu15/verification/warm-lifetime/policy-active/width-four/reproduce.sh /tmp/cpu15-warm-lifetime-policy-four
```
