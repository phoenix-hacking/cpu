# CPU15 inherited allocation-width supplement

This supplement maps the original CPU14 wide-straddle UVM harness to the
actual six-wide CPU15 policy core, with CPU15 value prediction and runahead
disabled. The original independent checks are unchanged. The harness controls
commit readiness and single-step inputs; it does not alter instructions or
coverage data. Each positive run checks two 98-record architectural traces.

The [validated ledger](width-ledger.json) records eight positive and eight
exact negative outcomes across all four delivery profiles. The positive
coverage records preserve the entire lossless Verilator databases. No
positive database hits an illegal bin.

The union with the completed centralized, banked, clustered and steered canonical UVM
archives reaches 144/144 ordinary bins in each of those profiles. The
supplement's coverage stays separately identified. This closes the previously
unhit compressed allocation-lane bins in all four unions, not final selective-replay qualification or CPU15
stage graduation.

```sh
python3 tools/cpu15-inherited-uvm-width-evidence.py validate --archive width-evidence.zip \
  --profile-ledger cores/cpu15/verification/inherited-uvm/profile-0-ledger.json \
  --profile-ledger cores/cpu15/verification/inherited-uvm/profile-1-ledger.json \
  --profile-ledger cores/cpu15/verification/inherited-uvm/profile-2-ledger.json \
  --profile-ledger cores/cpu15/verification/inherited-uvm/profile-3-ledger.json
```
