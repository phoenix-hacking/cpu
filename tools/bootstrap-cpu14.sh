#!/bin/sh
# CPU14 waves 1 and 2 use SystemVerilog testbenches, not the UVM library.
# Install the identical pinned compiler/solver without a needless UVM download.
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"
case "$(uname -s):$(uname -m)" in
  Linux:x86_64) ;;
  *) echo 'CPU14 prebuilt bootstrap requires Linux x86_64.' >&2; exit 2;;
esac
python3 -c 'import sys; assert sys.version_info >= (3,12), "Python 3.12+ required for prebuilt tools"'
if [ ! -x .tools/python/verilator/bin/verilator ] || [ ! -x .tools/python/bin/z3 ]; then
  python3 -m pip install --upgrade --no-deps --only-binary=:all: --require-hashes \
    --target .tools/python -r tools/requirements-linux-x86_64.txt
fi
.tools/python/verilator/bin/verilator --version
.tools/python/bin/z3 --version
