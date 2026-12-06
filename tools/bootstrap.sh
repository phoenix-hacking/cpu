#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"
case "$(uname -s):$(uname -m)" in
  Linux:x86_64) ;;
  *) echo 'This optional bootstrap is for Linux x86_64. Supply VERILATOR, UVM_HOME and VERILATOR_SOLVER as documented in docs/uvm.md.' >&2; exit 2;;
esac
mkdir -p .tools/downloads
python3 -c 'import sys; assert sys.version_info >= (3,12), "Python 3.12+ is needed only for this prebuilt tool installer"'
if [ ! -x .tools/python/verilator/bin/verilator ] || [ ! -x .tools/python/bin/z3 ]; then
  python3 -m pip install --upgrade --no-deps --only-binary=:all: --require-hashes \
    --target .tools/python -r tools/requirements-linux-x86_64.txt
fi
uvm_tar=.tools/downloads/uvm-2020.3.2.tar.gz
uvm_sha=4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb
if [ -f "$uvm_tar" ] && ! printf '%s  %s\n' "$uvm_sha" "$uvm_tar" | sha256sum -c - >/dev/null 2>&1; then
  rm -f "$uvm_tar"
fi
if [ ! -f "$uvm_tar" ]; then
  trap 'rm -f "$uvm_tar.partial"' EXIT HUP INT TERM
  uvm_attempt=1
  uvm_attempts=4
  while [ "$uvm_attempt" -le "$uvm_attempts" ]; do
    rm -f "$uvm_tar.partial"
    # A temporary HTML/error page can arrive with HTTP 200. Retry the whole
    # download plus checksum, never promote an unverified body to the cache.
    if curl --fail --location --connect-timeout 20 --max-time 120 --retry 2 \
        'https://accellera.org/images/downloads/standards/uvm/1800.2-2020.3.2%20Release.gz' \
        --output "$uvm_tar.partial" &&
        printf '%s  %s\n' "$uvm_sha" "$uvm_tar.partial" | sha256sum -c -; then
      mv "$uvm_tar.partial" "$uvm_tar"
      break
    fi
    rm -f "$uvm_tar.partial"
    if [ "$uvm_attempt" -eq "$uvm_attempts" ]; then
      echo "UVM download failed pinned checksum validation after $uvm_attempts attempts; no archive accepted." >&2
      exit 1
    fi
    echo "UVM download attempt $uvm_attempt/$uvm_attempts failed or returned an unverified body; retrying the same pinned release." >&2
    sleep "$((uvm_attempt * 2))"
    uvm_attempt=$((uvm_attempt + 1))
  done
fi
printf '%s  %s\n' "$uvm_sha" "$uvm_tar" | sha256sum -c -
if [ ! -f .tools/uvm/src/uvm_pkg.sv ]; then
  mkdir -p .tools/uvm
  tar -xzf "$uvm_tar" -C .tools/uvm --strip-components=1
fi
.tools/python/verilator/bin/verilator --version
.tools/python/bin/z3 --version
printf '%s\n' 'Tools ready. Run make test and make uvm.'
