#!/usr/bin/env bash
set -euo pipefail
if (($# < 2)); then echo "usage: $0 {native|board|ordinary|guard} OUTPUT_DIRECTORY [OPENSBI_V1_6_TAR_GZ]" >&2;exit 2;fi
kind=$1
out=$(realpath -m "$2")
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
base=cff5b805c35a4a320019368900a22170920d6351
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git -C "$repo" archive "$base" cores tools |tar -xf - -C "$tmp"
dest="$tmp/cores/cpu15/verification/default-core-integration"
mkdir -p "$dest"
cp -a "$here/." "$dest/"
case "$kind" in
 native) bash "$dest/reproduce.sh" "$out";;
 guard) bash "$dest/guard-miter/reproduce.sh" "$out";;
 ordinary) bash "$dest/ordinary-fallback/reproduce.sh" "$out";;
 board) if (($# != 3));then echo 'Pass the pinned OpenSBI archive.' >&2;exit 2;fi
        bash "$dest/board-compat/reproduce.sh" "$(realpath "$3")" "$out";;
 *) echo "Unknown profile: $kind" >&2;exit 2;;
esac
