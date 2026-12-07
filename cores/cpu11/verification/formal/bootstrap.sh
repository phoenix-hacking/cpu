#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
cd "$repo"
python3 -m pip install --no-deps --only-binary=:all: --require-hashes \
  --target .tools/formal -r cores/cpu11/verification/formal/requirements-linux-x86_64.txt
PYTHONPATH="$repo/.tools/formal" "$repo/.tools/formal/bin/yowasp-yosys" --version
PYTHONPATH="$repo/.tools/formal" "$repo/cores/cpu11/verification/formal/bitwuzla" --version
