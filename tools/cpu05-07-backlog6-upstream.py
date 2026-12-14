#!/usr/bin/env python3
"""Verify reused Linux/OpenSBI source files against the pinned source archives."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import tarfile
from pathlib import Path

ARCHIVES = {
    "linux-6.12.60.tar.xz": "a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8",
    "opensbi-v1.6.tar.gz": "d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667",
}


def digest(stream):
    result = hashlib.sha256()
    while chunk := stream.read(1024 * 1024):
        result.update(chunk)
    return result.hexdigest()


def verify(archives, sources):
    results = {}
    for name, expected in ARCHIVES.items():
        archive = archives / name
        with archive.open("rb") as stream:
            if digest(stream) != expected:
                raise ValueError("Wrong upstream archive: " + name)
        entries = {}
        byte_count = 0
        with tarfile.open(archive, "r|*") as stream:
            for member in stream:
                path = Path(member.name)
                if path.is_absolute() or ".." in path.parts:
                    raise ValueError("Unsafe upstream path")
                target = sources / path
                if member.isfile() or member.islnk():
                    with stream.extractfile(member) as archived:
                        expected_file = digest(archived)
                    with target.open("rb") as actual:
                        if digest(actual) != expected_file:
                            raise ValueError("Modified upstream source: " + member.name)
                    entries[member.name] = {"kind": "file", "sha256": expected_file}
                    byte_count += member.size
                elif member.issym():
                    if not target.is_symlink() or os.readlink(target) != member.linkname:
                        raise ValueError("Changed upstream symlink: " + member.name)
                    entries[member.name] = {"kind": "symlink", "target": member.linkname}
                elif not member.isdir():
                    raise ValueError("Unsupported archive member: " + member.name)
        index = json.dumps(entries, sort_keys=True, separators=(",", ":")).encode()
        results[name] = {"archive_sha256": expected, "matched_files_and_symlinks": len(entries),
                         "matched_file_bytes": byte_count,
                         "matched_content_index_sha256": hashlib.sha256(index).hexdigest()}
        print("PASS unmodified upstream sources", name, len(entries), flush=True)
    return {"schema_version": 1, "status": "pass", "archives": results,
            "scope": "Every original file/symlink in both pinned archives matches the source tree. "
                     "Additional OpenSBI board-platform files are bound separately by the guest profile."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, required=True)
    parser.add_argument("--sources", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    record = verify(args.archives.resolve(), args.sources.resolve())
    record["verifier_sha256"] = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(record, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    main()
