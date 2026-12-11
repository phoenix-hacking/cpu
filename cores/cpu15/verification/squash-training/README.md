# CPU15 predictor training at wrong-value recovery

In the healthy six-wide fixture, a real wrong-value load prediction is
validated and discarded. That discarded owner does not train the value
predictor. A different load token subsequently returns the correct value,
retires, and trains on that exact edge. Both seeds observed token 105
discarded and token 111 training with value 9, with 272 independently
checked retirements and checked stores.

The separately compiled control lets the actual predictor accept the old
load's resolved value during the inclusive replay edge, without retirement.
The checker identifies that exact wrong-owner training event. The control
is restricted to this verification target. Neither the healthy named
derivative nor the control changes the default CPU15 core.

```sh
bash cores/cpu15/verification/squash-training/reproduce.sh /tmp/cpu15-squash-training
```
