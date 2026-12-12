#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
test "$#" -ge 2 || { echo 'usage: reproduce.sh EXACT_CANDIDATE OUTPUT_DIR [GEOMETRY...]' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"; shift 2
versioned="$root/cores/cpu15/verification/confidence/sources.json"
v="$(command -v verilator)"
cd "$root"
top=$(jq -er '.top' "$versioned")
exec 9>"$d/matrix.lock"
flock -n 9
mapfile -t matrix < <(jq -r '.configurations[].name' "$versioned")
matrix+=(wrap-negative)
if (($#)); then matrix=("$@"); fi
for name in "${matrix[@]}"; do
 b="$d/$name"; mkdir -p "$b"
 case "$name" in
  e1-t[123]|e4-t[123]|e16-t[123]) e="${name%%-*}"; e="${e#e}"; t="${name##*-t}"; seeds=(1 42);;
  wrap-negative) e=16;t=2;seeds=(1);;
  *) echo "unexpected geometry $name" >&2; exit 2;;
 esac
 jq -er '.sources[]' "$versioned" > "$b/sources.f"
 if [ "$name" = wrap-negative ];then
  python3 - "$versioned" "$b" <<'PY'
import json,sys
from pathlib import Path
m=json.loads(Path(sys.argv[1]).read_text())['mutation']; d=Path(sys.argv[2])
src=Path(m['source']);text=src.read_text();assert text.count(m['old'])==1
r=d/src.name;r.write_text(text.replace(m['old'],m['new'],1))
f=d/'sources.f';c=f.read_text();assert c.splitlines().count(str(src))==1
f.write_text(c.replace(str(src)+'\n',str(r)+'\n',1))
PY
 fi
 inputs="$b/source.sha256"
 while IFS= read -r src; do sha256sum "$src"; done < "$b/sources.f" > "$inputs.new"
 if test -x "$b/cpu15_confidence" && test -s "$b/validated.json" && cmp -s "$inputs" "$inputs.new" && (cd "$b" && sha256sum -c --status binary.sha256) && PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$root" "$d" "$name" > "$b/recheck.json" && cmp -s "$b/recheck.json" "$b/validated.json"; then
  echo "CPU15_CONFIDENCE_WIDTH4_REUSED $name"; rm -- "$inputs.new"; continue
 fi
 if test -f "$b/seed-1.exit"; then
  echo "Existing unqualified result for $name; inspect before replacing" >&2; exit 3
 fi
 mv "$inputs.new" "$inputs"; mkdir -p "$b/sim"
 echo "CPU15_CONFIDENCE_WIDTH4_BUILD $name"
 "$v" --cc --exe --main --timing --assert --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=4 -GPRED_ENTRIES="$e" -GPRED_THRESHOLD="$t" -f "$b/sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_confidence >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 cp -- "$b/sim/cpu15_confidence" "$b/cpu15_confidence"
 (cd "$b" && sha256sum cpu15_confidence > binary.sha256)
 sha256sum -c --status "$inputs"
 ulimit -c 0
 for s in "${seeds[@]}"; do
  rc=0
  timeout 300 stdbuf -oL "$b/cpu15_confidence" +SEED="$s" > "$b/seed-$s.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" > "$b/seed-$s.exit"
 done
 PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$root" "$d" "$name" > "$b/validated.json"
 grep -E '^CPU15_CONF_PASS |%Fatal:.*CPU15_CONF_CONFIDENCE' "$b"/seed-*.log
 rm -rf -- "$b/sim" # disposable generated compiler products; validated executable is retained
 echo "CPU15_CONFIDENCE_WIDTH4_VERIFIED $name"
done
