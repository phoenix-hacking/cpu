# Default-name candidate with ordinary result prediction

Two six-wide native runs checked the exact integrated RTL with ordinary
result prediction enabled. The core did not selectively reissue; it
discarded load owner 105 and restarted inclusively. Fresh owner 111 retired
the correct load value 9. The two seeds passed 272 checked retirements and
the independent architectural store comparison. This fixture does not
close all unsupported configurations.

```sh
bash cores/cpu15/verification/default-core-integration/ordinary-fallback/reproduce.sh /tmp/cpu15-default-ordinary
```
