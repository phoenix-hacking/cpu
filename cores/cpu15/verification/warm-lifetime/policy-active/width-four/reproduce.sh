#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../../.."
mkdir -p "$out"
if [[ -e "$out/seed-1.exit" || -e "$out/seed-42.exit" ]];then
  echo "Use a fresh directory; existing outcomes were left untouched." >&2;exit 2
fi
python3 "$here/../../generate.py" cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv "$out/cpu15_lifetime_guard.sv"
python3 "$here/../generate-policy-core.py" cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv "$out/cpu15_lifetime_policy_core.sv"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
v=json.loads((here/'receipt.json').read_text())
d=(here.parent/'receipt.json').read_bytes()
assert hashlib.sha256(d).hexdigest()==v['verified_source_manifest_sha256']
paths=[]
for kind,relative,want in json.loads(d)['ordered_inputs']:
    p={'base':Path.cwd(),'generated':out,'bench':here.parent}[kind]/relative
    assert hashlib.sha256(p.read_bytes()).hexdigest()==want,relative
    paths.append(str(p))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
"${VERILATOR:-verilator}" --binary --timing --assert --coverage-user \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
  -j "${JOBS:-3}" --top-module cpu15_lifetime_active_tb -GWIDTH=4 --Mdir "$out/sim" \
  -o cpu15_lifetime_active -f "$out/sources.f" >"$out/build.log" 2>&1
for seed in 1 42;do
  status=0
  (ulimit -c 0; timeout 60 "$out/sim/cpu15_lifetime_active" +SEED="$seed" \
    +verilator+coverage+file+"$out/seed-$seed.dat") >"$out/seed-$seed.log" 2>&1 || status=$?
  printf '%d\n' "$status" >"$out/seed-$seed.exit"
done
python3 "$here/verify.py" "$out"
