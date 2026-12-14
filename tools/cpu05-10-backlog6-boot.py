#!/usr/bin/env python3
"""Run and retain source-bound, checkpointed external Linux qualification.

The existing SystemVerilog platform and clock-only driver are unchanged. A
checkpoint is a simulator implementation detail: the portable record requires
one cold reset, contiguous saved cycle counts, an unbroken checkpoint hash
chain, and the original ordered Linux/init/userspace observations. A partial
kernel boot, firmware handoff, or checkpoint alone cannot close a requirement.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
import re
import shutil
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
HEX = re.compile(r"[0-9a-f]{64}\Z")
# The clock-only driver may save between two UART characters. Its diagnostic
# can therefore interrupt a console line; the raw byte sequence is retained.
CHECKPOINT = re.compile(r"BOOT_CHECKPOINT cycles=(\d+)\n")
BOOT_INPUTS = re.compile(r"^BOOT_INPUTS cpu=(\d+) harts=(\d+) image_bytes=(\d+) dtb_bytes=(\d+)$", re.M)


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


original = module("backlog6_original_boot_archive", "tools/cpu05-10-backlog5-boot-archive.py")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + "\n")


def rel(path):
    return str(Path(path).relative_to(ROOT))


def location(cpu):
    return ROOT / f"cores/cpu{cpu:02}/verification/backlog6/boot"


def source_location(cpu):
    return ROOT / f"cores/cpu{cpu:02}/verification/backlog5-boot"


def build_sources(cpu):
    stage = ROOT / f"cores/cpu{cpu:02}"
    sources = [stage / s for s in (stage / "rtl.f").read_text().splitlines() if s.strip()]
    if cpu != 5:
        sources += [source_location(cpu) / f"backlog5_boot_{name}.sv"
                    for name in ("timer", "timer_route", "uart", "plic", "console_irq")]
    sources += [source_location(cpu) / name for name in ("board.sv", "tb.sv", "driver.cpp")]
    return sources


def check_build(cpu, build, binary=None):
    expected = build_sources(cpu) + [ROOT / "tools/cpu05-10-backlog5-boot.py"]
    require(build["cpu"] == cpu, "Different CPU simulator")
    require(build["source_hashes"] == {rel(p): sha(p) for p in expected}, "Changed actual simulator sources")
    require(HEX.fullmatch(build["binary_sha256"]), "Missing simulator binary identity")
    if binary is not None:
        require(sha(binary) == build["binary_sha256"], "Changed actual simulator binary")
    command = build["command"]
    fixed = ["--cc", "--exe", "--build", "--savable", "--assert", "-Wall", "-Wno-fatal",
             "-Wno-PINMISSING", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "--output-split", "20000",
             "--output-split-cfuncs", "500", "--output-groups", "16", "-j"]
    require(Path(command[0]).name == "verilator" and command[1:18] == fixed, "Changed simulator compiler flags")
    require(command[18].isdigit() and int(command[18]) > 0, "Invalid compiler parallelism")
    require(command[19:22] == ["--top-module", "backlog5_boot_tb", "--Mdir"] and
            command[23:25] == ["-o", "boot"], "Changed simulator top/output")
    require(len(command[25:]) == len(build_sources(cpu)), "Missing compiled source")
    require(all(name.endswith("/" + rel(p)) for name, p in zip(command[25:], build_sources(cpu))),
            "Compiler source identity differs from manifest")
    if "optimization" in build:
        optimization = build["optimization"]
        require(optimization["kind"] == "same-generated-cpp", "Unknown simulator optimization")
        old = optimization["original_build"]
        require("optimization" not in old, "Nested simulator recompilation")
        check_build(cpu, old)
        expected = {key: value for key, value in build.items() if key != "optimization"}
        expected["binary_sha256"] = old["binary_sha256"]
        require(expected == old, "Host optimization changed actual Verilator input/build")
        host_command = optimization["command"]
        if host_command[:2] == ["make", "-C"]:
            require(Path(host_command[2]).is_absolute(), "Host rebuild working directory is not explicit")
            host_command = [host_command[0], *host_command[3:]]
        require(host_command == ["make", "-f", "Vbacklog5_boot_tb.mk", "-j", "2",
                                 "OPT_FAST=-O3", "OPT_SLOW=-O3", "OPT_GLOBAL=-O3"],
                "Host rebuild changed compiler recipe")
        before = optimization["generated_source_hashes_before"]
        require(before == optimization["generated_source_hashes_after"] and bool(before),
                "Generated simulator code changed during host recompilation")
        require(all(Path(name).name == name and Path(name).suffix in (".cpp", ".h", ".mk", ".dat") and
                    HEX.fullmatch(digest) for name, digest in before.items()), "Invalid generated-code manifest")
        require("Vbacklog5_boot_tb.cpp" in before and "Vbacklog5_boot_tb.mk" in before,
                "Incomplete generated-code identity")
        require(HEX.fullmatch(optimization["log_sha256"]) and bool(optimization["compiler_version"]),
                "Missing host compilation provenance")
    return build


def profile_sources(cpu, profile):
    harts = 1 if cpu == 5 else 2
    require(re.fullmatch(rf"verification/backlog[56]/boot/guest{harts}", profile), "Unexpected configured guest profile")
    directory = ROOT / profile
    paths = {p for p in directory.rglob("*") if p.is_file()}
    paths.add(directory.parent / "build-guest.sh")
    if profile.startswith("verification/backlog6/"):
        paths.add(ROOT / "tools/cpu05-07-backlog6-upstream.py")
        paths.add(directory.parent / "upstream-source-audit.json")
    require(bool(paths) and (directory / "init.S").is_file(), "Missing configured guest sources")
    require(sha(directory / "init.S") == sha(ROOT / f"verification/backlog5/boot/guest{harts}/init.S"),
            "Configured profile changed the reviewed userspace workload")
    return {rel(p): sha(p) for p in sorted(paths)}


def check_upstream(record):
    expected = {"linux-6.12.60.tar.xz": "a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8",
                "opensbi-v1.6.tar.gz": "d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667"}
    require(record["schema_version"] == 1 and record["status"] == "pass" and set(record["archives"]) == set(expected),
            "Missing original upstream source audit")
    require(record["verifier_sha256"] == sha(ROOT / "tools/cpu05-07-backlog6-upstream.py"),
            "Changed upstream source verifier")
    for name, digest in expected.items():
        item = record["archives"][name]
        require(item["archive_sha256"] == digest and item["matched_files_and_symlinks"] > 0 and
                item["matched_file_bytes"] > 0 and HEX.fullmatch(item["matched_content_index_sha256"]),
                "Incomplete or different upstream archive audit")
    # These counts/indexes were measured by comparing every member of the
    # pinned archives, including raw symlink targets, before the guest build.
    counts = {"linux-6.12.60.tar.xz": (86748, 1478837148, "633daca1a919d46c721e4e18ce755ea62d910a8f4d2aa87790956650695d1b7a"),
              "opensbi-v1.6.tar.gz": (441, 1973222, "03b8eb49b9199946095f0610828530031c45bf61d63e837ce6aa8a5d3f824624")}
    for name, values in counts.items():
        item = record["archives"][name]
        require((item["matched_files_and_symlinks"], item["matched_file_bytes"],
                 item["matched_content_index_sha256"]) == values, "Upstream source audit is truncated or different")


def check_config(cpu, profile, text):
    config = set(text.splitlines())
    needed = {"CONFIG_MMU=y", "CONFIG_BINFMT_ELF=y", "CONFIG_BLK_DEV_INITRD=y", "CONFIG_RISCV_SBI=y"}
    if cpu != 5:
        needed |= {"CONFIG_SMP=y", "CONFIG_NR_CPUS=2"}
    require(needed <= config, "Not the configured Linux/SMP/userspace workload")
    if profile.startswith("verification/backlog6/"):
        minimal = {"CONFIG_EXPERT=y", "CONFIG_CRYPTO=y", "CONFIG_CRYPTO_MANAGER_DISABLE_TESTS=y",
                   "CONFIG_HZ_100=y", "CONFIG_HZ=100", "CONFIG_CMDLINE_FORCE=y",
                   "# CONFIG_SYSFS is not set", "# CONFIG_PROC_FS is not set"}
        require(minimal <= config, "Minimal profile did not configure the documented upstream options")
        command_line = [line for line in config if line.startswith("CONFIG_CMDLINE=")]
        require(len(command_line) == 1 and "mem=16M" in command_line[0].split(" "),
                "Minimal kernel did not select the documented memory bound")


def command_parameters(cpu, command):
    harts = 1 if cpu == 5 else 2
    require(len(command) == 7, "First segment must cold boot with exactly seven arguments")
    require(Path(command[0]).name == "boot", "Unexpected simulator executable")
    require(command[1].startswith("+IMAGE=") and
            command[1].endswith(f"/cpu_backlog5_{harts}/firmware/fw_payload.bin"), "Unexpected firmware")
    require(command[2].startswith("+IMAGE_BYTES=") and command[3].startswith("+DTB=") and
            command[4].startswith("+MAX_CYCLES=") and command[5].startswith("+CHECKPOINT=") and
            command[6].startswith("+SEGMENT_CYCLES="), "Changed run arguments")
    image_bytes = int(command[2].split("=", 1)[1])
    maximum = int(command[4].split("=", 1)[1])
    segment = int(command[6].split("=", 1)[1])
    require(0 < image_bytes < 128 * 1024 * 1024 and 0 < segment < maximum, "Invalid boot bounds")
    return image_bytes, maximum, segment


def normalized_console(text):
    """Rejoin UART characters around separately validated host-save records."""
    return CHECKPOINT.sub("", text.replace("\r", ""))


def check_execution(cpu, run, directory):
    require(run["cpu"] == cpu and run["status"] == "pass" and run["returncode"] == 0,
            "External Linux execution has not completed successfully")
    check_build(cpu, run["build"])
    require(run["profile_source_hashes"] == profile_sources(cpu, run["guest_profile"]),
            "Configured guest profile changed after execution")
    for key in ("firmware_sha256", "dtb_sha256", "kernel_sha256"):
        require(HEX.fullmatch(run[key]), "Missing external image identity")
    segments = run["segments"]
    require(bool(segments), "No executed segments")
    first = segments[0]["command"]
    image_bytes, maximum, quantum = command_parameters(cpu, first)
    index_base = segments[0]["index"]
    require(index_base in (0, 1), "Wrong first segment index")
    raw = b""
    for i, segment in enumerate(segments):
        require(segment["index"] == i + index_base, "Missing or reordered segment")
        require(segment["command"] == first + (["+RESUME"] if i else []),
                "Changed command, guest, bounds, executable, or duplicate reset")
        name = segment["log"]
        require(re.fullmatch(r"segment-\d+\.log", name), "Unsafe segment path")
        data = (directory / name).read_bytes()
        require(sha(directory / name) == segment["log_sha256"], "Changed raw segment output")
        text = data.decode().replace("\r", "")
        require("%Fatal:" not in text and "%Error:" not in text and "Aborting" not in text,
                "Failed positive segment")
        if i:
            require(segment["resume_checkpoint_sha256"] == segments[i - 1]["saved_checkpoint_sha256"],
                    "Broken checkpoint content chain")
        else:
            require(segment["resume_checkpoint_sha256"] is None, "First execution was not a cold boot")
        matches = CHECKPOINT.findall(text)
        require(text.count("BOOT_CHECKPOINT") == len(matches), "Malformed checkpoint diagnostic")
        if i != len(segments) - 1:
            require(segment["returncode"] == 75 and matches == [str((i + 1) * quantum)],
                    "Checkpoint gap, duplicate save, or bad intermediate exit")
            require(HEX.fullmatch(segment["saved_checkpoint_sha256"]), "Missing checkpoint identity")
            require("CHECKED BACKLOG5_LINUX" not in text and "$finish" not in text, "Premature completion")
        else:
            require(segment["returncode"] == 0 and not matches, "Final execution did not finish")
            require("saved_checkpoint_sha256" not in segment, "Final execution claims an unobserved save")
            require("$finish" in text, "Missing simulator normal termination")
        raw += data
    require(raw == (directory / "console.log").read_bytes(), "Concatenated console is not the exact segment sequence")
    require(hashlib.sha256(raw).hexdigest() == run["log_sha256"], "Changed complete execution output")
    # Remove only the already validated host-save diagnostic when reconstructing
    # the UART line it may have interrupted. The archive console stays verbatim.
    observed = original.parse(cpu, normalized_console(raw.decode()))
    # SV observes cycles before the nonblocking increment; the driver saves
    # elapsed after that edge. A finish on the first resumed edge equals lower.
    require((len(segments) - 1) * quantum <= observed["cycles"] < min(len(segments) * quantum, maximum),
            "Completion is outside contiguous elapsed cycle range")
    inputs = BOOT_INPUTS.findall(raw.decode().replace("\r", ""))
    require(len(inputs) == 1 and list(map(int, inputs[0][:3])) == [cpu, observed["harts"], image_bytes] and
            int(inputs[0][3]) >= 40, "Wrong or repeated cold-boot inputs")
    return observed


def negative(cpu, execution, guest):
    """Cold-run the unchanged bench with one corrupted DTB magic byte."""
    run = read(execution / "run.json")
    build = run["build"]
    # A running positive record is sufficient: the negative never counts as it.
    if run["segments"]:
        first = run["segments"][0]["command"]
    else:
        raise ValueError("Wait until the first positive segment has been recorded")
    check_build(cpu, build, first[0])
    original_dtb = guest / "board.dtb"
    data = bytearray(original_dtb.read_bytes())
    require(data[:4] == bytes.fromhex("d00dfeed"), "Original DTB is malformed")
    data[0] = 0
    fixture = execution / "negative-dtb.bin"
    fixture.write_bytes(data)
    command = first[:5]
    command[3] = "+DTB=" + str(fixture)
    command[4] = "+MAX_CYCLES=100"
    log = execution / "negative-dtb.log"
    with log.open("w") as stream:
        result = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT)
    record = {"cpu": cpu, "command": command, "returncode": result.returncode,
              "log_sha256": sha(log), "fixture_sha256": sha(fixture),
              "original_dtb_sha256": sha(original_dtb), "build": build}
    write(execution / "negative-dtb.json", record)
    check_negative(cpu, record, run, execution)
    print(f"PASS CPU{cpu} malformed-DTB control rejected at BOOT_DTB_MAGIC")


def check_negative(cpu, record, run, directory):
    require(record["cpu"] == cpu and record["returncode"] != 0 and record["build"] == run["build"],
            "Negative did not execute the same simulator or did not fail")
    require(record["original_dtb_sha256"] == run["dtb_sha256"] and HEX.fullmatch(record["fixture_sha256"]),
            "Malformed input is not bound to the original guest")
    first = run["segments"][0]["command"]
    argv = record["command"]
    require(len(argv) == 5 and argv[:3] == first[:3] and argv[3].endswith("/negative-dtb.bin") and
            argv[3].startswith("+DTB=") and argv[4] == "+MAX_CYCLES=100", "Changed negative command")
    log = directory / "negative-dtb.log"
    require(sha(log) == record["log_sha256"], "Changed negative raw output")
    text = log.read_text()
    fatal = [line for line in text.splitlines() if "%Fatal:" in line]
    errors = [line for line in text.splitlines() if "%Error:" in line]
    require(len(fatal) == 1 and "BOOT_DTB_MAGIC" in fatal[0] and len(errors) == 1 and
            "Verilog $stop" in errors[0], "Negative failed at an unrelated assertion")
    require(not any(token in text for token in ("BOOT_INPUTS", "BOOT_PROGRESS", "CHECKED BACKLOG5_LINUX",
                                                "Linux version", "CPU_BOOT_SMP_SHARED_OK", "CPU_BOOT_LINUX_USER_OK")),
            "Malformed DTB reached execution or claimed completion")


def inputs(cpu, profile):
    out = location(cpu)
    paths = {SELF, ROOT / "tools/cpu05-10-backlog5-boot.py", ROOT / "tools/cpu05-10-backlog5-boot-archive.py",
             ROOT / f"cores/cpu{cpu:02}/rtl.f"}
    paths.update(build_sources(cpu))
    paths.update(ROOT / path for path in profile_sources(cpu, profile))
    paths.update(out / name for name in ("console.log", "build-record.json", "build.log", "kernel.config",
                                         "guest-inputs.sha256", "guest-build.log", "guest-composition.json", "userspace.elf",
                                         "negative-dtb.json", "negative-dtb.log"))
    paths.update(out.glob("segment-*.log"))
    if (out / "optimization-build.log").is_file():
        paths.add(out / "optimization-build.log")
    if profile.startswith("verification/backlog6/"):
        paths.add(out / "upstream-source-audit.json")
    return {rel(p): sha(p) for p in sorted(paths)}


def check(cpu, record=None, quiet=False):
    out = location(cpu)
    result = read(out / "results.json") if record is None else record
    require(result["schema_version"] == 1 and result["cpu"] == cpu and result["status"] == "pass" and
            result["requirements_closed"] == [f"CPU{cpu:02}-G009"], "Wrong external qualification identity")
    require(result["source_hashes"] == inputs(cpu, result["guest_profile"]), "Stale external qualification source or artifact")
    run = result["execution"]
    require(run["guest_profile"] == result["guest_profile"], "Different guest profile claimed")
    require(run["build"] == read(out / "build-record.json"), "Changed retained build record")
    if "optimization" in run["build"]:
        require(sha(out / "optimization-build.log") == run["build"]["optimization"]["log_sha256"],
                "Changed host recompilation output")
    observed = check_execution(cpu, run, out)
    check_negative(cpu, read(out / "negative-dtb.json"), run, out)
    cells = original.cells(cpu) | {"execution/cold-reset-once": 1, "execution/checkpoint-chain": 1,
                                  "negative/malformed-dtb-magic": 1}
    require(result["observed"] == observed and result["cells"] == cells and result["defined"] == len(cells)
            and result["unhit"] == [], "Changed observations or missing obligations")
    check_config(cpu, result["guest_profile"], (out / "kernel.config").read_text())
    if result["guest_profile"].startswith("verification/backlog6/"):
        upstream_path = out / "upstream-source-audit.json"
        check_upstream(read(upstream_path))
        require(sha(upstream_path) == run["upstream_audit_sha256"] and
                sha(upstream_path) == sha((ROOT / result["guest_profile"]).parent / "upstream-source-audit.json"),
                "Actual guest upstream audit differs from reviewed sources")
    identities = {}
    for line in (out / "guest-inputs.sha256").read_text().splitlines():
        digest, name = line.split(maxsplit=1)
        require(HEX.fullmatch(digest), "Bad guest build input digest")
        identities[Path(name.strip()).name] = digest
    require(identities.get("fw_payload.bin") == run["firmware_sha256"] and identities.get("board.dtb") == run["dtb_sha256"] and
            identities.get("Image") == run["kernel_sha256"] and identities.get(".config") == sha(out / "kernel.config"),
            "Executed guest differs from retained guest build inputs")
    require(HEX.fullmatch(identities.get("init", "")), "Missing actual userspace image identity")
    require(identities["init"] == sha(out / "userspace.elf"), "Changed retained userspace executable")
    composition = read(out / "guest-composition.json")
    require(composition["init_sha256"] == identities["init"] and composition["kernel_sha256"] == run["kernel_sha256"] and
            composition["firmware_sha256"] == run["firmware_sha256"] and composition["init_offset_in_kernel"] > 0 and
            composition["kernel_offset_in_firmware"] == 0x200000, "Guest payload composition changed")
    if not quiet:
        print(f"PASS CPU{cpu} external Linux: {observed['cycles']} cycles, {len(run['segments'])} contiguous segments, "
              f"user retirements {observed['user_events']}; G009 only")
    return result


def archive(cpu, execution, guest, guest_build_log):
    out = location(cpu)
    run = read(execution / "run.json")
    require(run["status"] == "pass" and run["returncode"] == 0, "Cannot archive an incomplete Linux run")
    check_build(cpu, run["build"], run["segments"][0]["command"][0])
    # Verify actual external files now, before retaining their source-bound record.
    harts = 1 if cpu == 5 else 2
    for field, path in {"firmware_sha256": guest / f"opensbi/platform/cpu_backlog5_{harts}/firmware/fw_payload.bin",
                        "dtb_sha256": guest / "board.dtb", "kernel_sha256": guest / "kernel/arch/riscv/boot/Image"}.items():
        require(sha(path) == run[field], "External input changed after execution: " + field)
    # The uncompressed configured initramfs embeds this exact ELF, and OpenSBI
    # embeds this exact kernel. Preserve those observed identities and offsets.
    identities = {Path(name.strip()).name: digest for digest, name in
                  (line.split(maxsplit=1) for line in (guest / "inputs.sha256").read_text().splitlines())}
    actual_inputs = {"init": guest / "init", ".config": guest / "kernel/.config",
                     "Image": guest / "kernel/arch/riscv/boot/Image", "board.dtb": guest / "board.dtb",
                     "fw_payload.bin": guest / f"opensbi/platform/cpu_backlog5_{harts}/firmware/fw_payload.bin"}
    require(set(identities) == set(actual_inputs) and
            all(identities[name] == sha(path) for name, path in actual_inputs.items()), "Guest build input manifest is stale")
    init = actual_inputs["init"].read_bytes()
    kernel = actual_inputs["Image"].read_bytes()
    firmware = actual_inputs["fw_payload.bin"].read_bytes()
    composition = {"init_sha256": identities["init"], "kernel_sha256": identities["Image"],
                   "firmware_sha256": identities["fw_payload.bin"], "init_offset_in_kernel": kernel.find(init),
                   "kernel_offset_in_firmware": firmware.find(kernel)}
    require(init.startswith(b"\x7fELF") and composition["init_offset_in_kernel"] > 0 and
            composition["kernel_offset_in_firmware"] == 0x200000, "Executed images do not contain the exact guest payloads")
    out.mkdir(parents=True, exist_ok=True)
    for segment in run["segments"]:
        shutil.copy2(execution / segment["log"], out / segment["log"])
    shutil.copy2(execution / "run.log", out / "console.log")
    for name in ("negative-dtb.json", "negative-dtb.log"):
        shutil.copy2(execution / name, out / name)
    write(out / "build-record.json", run["build"])
    build_directory = Path(run["build"]["command"][22]).parent
    shutil.copy2(build_directory / "build.log", out / "build.log")
    if "optimization" in run["build"]:
        shutil.copy2(execution / "optimization-build.log", out / "optimization-build.log")
    shutil.copy2(guest / "kernel/.config", out / "kernel.config")
    shutil.copy2(guest / "inputs.sha256", out / "guest-inputs.sha256")
    shutil.copy2(guest / "init", out / "userspace.elf")
    write(out / "guest-composition.json", composition)
    shutil.copy2(guest_build_log, out / "guest-build.log")
    if run["guest_profile"].startswith("verification/backlog6/"):
        require(sha(guest / "upstream-source-audit.json") == run["upstream_audit_sha256"],
                "Guest upstream audit changed after boot")
        shutil.copy2(guest / "upstream-source-audit.json", out / "upstream-source-audit.json")
    observed = check_execution(cpu, run, out)
    check_negative(cpu, read(out / "negative-dtb.json"), run, out)
    cells = original.cells(cpu) | {"execution/cold-reset-once": 1, "execution/checkpoint-chain": 1,
                                  "negative/malformed-dtb-magic": 1}
    result = {"schema_version": 1, "cpu": cpu, "status": "pass", "requirements_closed": [f"CPU{cpu:02}-G009"],
              "guest_profile": run["guest_profile"], "source_hashes": inputs(cpu, run["guest_profile"]),
              "execution": run, "observed": observed, "cells": cells,
              "defined": len(cells), "unhit": [],
              "scope": "One cold boot of unchanged production RTL through OpenSBI 1.6 and Linux 6.12.60 to checked userspace. "
                       "The exact clock-only simulator resumes an unbroken checkpoint chain; no CPU model or warm guest is substituted. "
                       "SMP guests pin processes to both harts, independently check getcpu, and verify the shared atomic sum of 1024. "
                       "Per-hart S/U retirement, Sv39, traps, normal simulator exit and a named malformed-DTB input negative are required. "
                       "This is external integration evidence, separate from protocol/order coverage, formal proof, graduation and physical signoff."}
    write(out / "results.json", result)
    check(cpu)
    ledger = read(ROOT / f"cores/cpu{cpu:02}/verification/requirements.json")
    row = copy.deepcopy(next(r for r in ledger["requirements"] if r["id"] == f"CPU{cpu:02}-G009"))
    row.update(status="checked", open=[], evidence=[{"kind": "coverage", "path": rel(out / "results.json"), "detail": result["scope"]}],
               interaction_evidence=[{"interaction": text, "path": rel(out / "results.json"),
                                      "required_cells": sorted(cells), "hit_cells": sorted(cells)} for text in row["required_interactions"]])
    write(out / "proposed-rows.json", [row])


def self_test(cpu):
    result = check(cpu, quiet=True)
    variants = []
    for field, value in (("status", "incomplete"), ("requirements_closed", []), ("source_hashes", {}),
                         ("observed", {}), ("cells", {}), ("defined", 0), ("unhit", ["missing"])):
        changed = copy.deepcopy(result)
        changed[field] = value
        variants.append(changed)
    for field, value in (("status", "incomplete"), ("returncode", 1), ("log_sha256", "0" * 64),
                         ("firmware_sha256", "0" * 64), ("dtb_sha256", "0" * 64), ("kernel_sha256", "0" * 64)):
        changed = copy.deepcopy(result)
        changed["execution"][field] = value
        variants.append(changed)
    for field, value in (("guest_profile", "verification/changed/guest"), ("profile_source_hashes", {})):
        changed = copy.deepcopy(result)
        changed["execution"][field] = value
        variants.append(changed)
    if result["guest_profile"].startswith("verification/backlog6/"):
        changed = copy.deepcopy(result)
        changed["execution"]["upstream_audit_sha256"] = "0" * 64
        variants.append(changed)
    for action in ("gap", "resume", "command", "returncode", "source", "binary", "truncate", "save", "log"):
        changed = copy.deepcopy(result)
        run = changed["execution"]
        if action == "gap": run["segments"][0]["index"] = 9
        if action == "resume": run["segments"][0]["resume_checkpoint_sha256"] = "0" * 64
        if action == "command": run["segments"][-1]["command"] += ["+NEGATIVE_COMPLETION"]
        if action == "returncode": run["segments"][-1]["returncode"] = 75
        if action == "source": run["build"]["source_hashes"] = {}
        if action == "binary": run["build"]["binary_sha256"] = "0" * 64
        if action == "truncate": run["segments"] = run["segments"][:-1]
        if action == "save": run["segments"][0]["saved_checkpoint_sha256"] = "0" * 64
        if action == "log": run["segments"][0]["log_sha256"] = "0" * 64
        variants.append(changed)
    for changed in variants:
        try:
            check(cpu, changed, quiet=True)
        except (ValueError, KeyError, TypeError, IndexError):
            continue
        raise ValueError("Damaged external OS record accepted")
    text = normalized_console((location(cpu) / "console.log").read_text())
    require(original.parse(cpu, text) == result["observed"], "Console negative baseline does not pass")
    mark = "CPU_BOOT_LINUX_USER_OK" if cpu == 5 else "CPU_BOOT_SMP_SHARED_OK"
    require("Linux version 6.12.60" in text and "Run /init as init process" in text and mark in text,
            "Console negative targets are absent")
    # Regression: a save between UART characters must not make every later
    # negative appear to pass merely because its unmodified baseline fails.
    split_mark = mark[:len(mark) // 2] + "BOOT_CHECKPOINT cycles=25000000\n" + mark[len(mark) // 2:]
    split = text.replace(mark, split_mark, 1)
    require(split != text and original.parse(cpu, normalized_console(split)) == result["observed"],
            "Valid checkpoint-interrupted UART output was not reconstructed")
    try:
        original.parse(cpu, split)
    except ValueError:
        pass
    else:
        raise ValueError("Split-UART normalization regression was not armed")
    damaged = [text.replace("Linux version 6.12.60", "firmware banner"),
               text.replace("Run /init as init process", "firmware handoff"),
               text.replace("CPU_BOOT_LINUX_USER_OK", "CPU_BOOT_LINUX_USER_FAIL").replace("CPU_BOOT_SMP_SHARED_OK", "CPU_BOOT_SMP_SHARED_FAIL"),
               text + "\n%Fatal: unrelated failure\n", text + original.PATTERN.search(text).group(0) + "\n",
               re.sub(r"user=\d+/\d+ supervisor=", "user=0/0 supervisor=", text)]
    for changed in damaged:
        require(changed != text, "Console negative made no change")
        try:
            original.parse(cpu, changed)
        except ValueError:
            continue
        raise ValueError("Damaged Linux/userspace output accepted")
    config = (location(cpu) / "kernel.config").read_text()
    changes = [("CONFIG_MMU=y", "# CONFIG_MMU is not set"),
               ("CONFIG_BINFMT_ELF=y", "# CONFIG_BINFMT_ELF is not set"),
               ("CONFIG_BLK_DEV_INITRD=y", "# CONFIG_BLK_DEV_INITRD is not set"),
               ("CONFIG_RISCV_SBI=y", "# CONFIG_RISCV_SBI is not set")]
    if cpu != 5:
        changes += [("CONFIG_SMP=y", "# CONFIG_SMP is not set"), ("CONFIG_NR_CPUS=2", "CONFIG_NR_CPUS=1")]
    if result["guest_profile"].startswith("verification/backlog6/"):
        changes += [("CONFIG_EXPERT=y", "# CONFIG_EXPERT is not set"),
                    ("CONFIG_CRYPTO_MANAGER_DISABLE_TESTS=y", "# CONFIG_CRYPTO_MANAGER_DISABLE_TESTS is not set"),
                    ("# CONFIG_SYSFS is not set", "CONFIG_SYSFS=y"),
                    ("# CONFIG_PROC_FS is not set", "CONFIG_PROC_FS=y"),
                    ("CONFIG_HZ=100\n", "CONFIG_HZ=250\n"), ("mem=16M", "mem=48M")]
    for old, new in changes:
        require(old in config, "Configuration negative was not armed")
        try:
            check_config(cpu, result["guest_profile"], config.replace(old, new))
        except ValueError:
            continue
        raise ValueError("Changed configured OS profile accepted")
    print(f"PASS CPU{cpu} boot damaged-evidence controls={len(variants) + len(damaged) + len(changes) + 1}")


def run(cpu, execution, guest, binary, build_record, maximum, quantum, profile):
    """Reproduce the initial executions without regenerating or editing inputs."""
    execution.mkdir(parents=True, exist_ok=True)
    require(not (execution / "run.json").exists(), "Use a fresh output directory; existing evidence is never overwritten")
    build = read(build_record)
    check_build(cpu, build, binary)
    check_config(cpu, profile, (guest / "kernel/.config").read_text())
    harts = 1 if cpu == 5 else 2
    firmware = guest / f"opensbi/platform/cpu_backlog5_{harts}/firmware/fw_payload.bin"
    dtb = guest / "board.dtb"
    checkpoint = execution / "checkpoint.bin"
    command = [str(binary), f"+IMAGE={firmware}", f"+IMAGE_BYTES={firmware.stat().st_size}",
               f"+DTB={dtb}", f"+MAX_CYCLES={maximum}", f"+CHECKPOINT={checkpoint}", f"+SEGMENT_CYCLES={quantum}"]
    command_parameters(cpu, command)
    receipt = {"cpu": cpu, "status": "running", "build": build, "firmware_sha256": sha(firmware),
               "dtb_sha256": sha(dtb), "kernel_sha256": sha(guest / "kernel/arch/riscv/boot/Image"), "segments": [],
               "guest_profile": profile, "profile_source_hashes": profile_sources(cpu, profile)}
    if profile.startswith("verification/backlog6/"):
        audit_path = guest / "upstream-source-audit.json"
        check_upstream(read(audit_path))
        require(sha(audit_path) == sha((ROOT / profile).parent / "upstream-source-audit.json"),
                "Built guest used different upstream sources")
        receipt["upstream_audit_sha256"] = sha(audit_path)
    write(execution / "build.json", build)
    write(execution / "run.json", receipt)
    for index in range(1, maximum // quantum + 2):
        argv = command + (["+RESUME"] if index > 1 else [])
        log = execution / f"segment-{index:03}.log"
        item = {"index": index, "command": argv, "resume_checkpoint_sha256": sha(checkpoint) if index > 1 else None,
                "started_epoch": time.time()}
        with log.open("w") as stream:
            completed = subprocess.run(argv, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT)
        item.update(returncode=completed.returncode, log=log.name, log_sha256=sha(log),
                    elapsed_seconds=round(time.time() - item["started_epoch"], 3))
        if completed.returncode == 75:
            item["saved_checkpoint_sha256"] = sha(checkpoint)
        receipt["segments"].append(item)
        with (execution / "run.log").open("ab") as stream:
            stream.write(log.read_bytes())
        receipt["log_sha256"] = sha(execution / "run.log")
        if completed.returncode != 75:
            receipt.update(returncode=completed.returncode, status="pass" if completed.returncode == 0 else "failed")
        write(execution / "run.json", receipt)
        print(f"CPU{cpu} segment {index}: return {completed.returncode}, {item['elapsed_seconds']} seconds", flush=True)
        if completed.returncode != 75:
            break
    require(receipt["status"] == "pass", "External Linux execution incomplete; partial evidence retained")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "negative", "archive", "check", "self-test"))
    parser.add_argument("--cpu", type=int, required=True, choices=range(5, 11))
    parser.add_argument("--execution", type=Path)
    parser.add_argument("--guest", type=Path)
    parser.add_argument("--guest-build-log", type=Path)
    parser.add_argument("--binary", type=Path)
    parser.add_argument("--build-record", type=Path)
    parser.add_argument("--guest-profile", help="Repository-relative configured guest source directory")
    parser.add_argument("--cycles", type=int, default=1_200_000_000)
    parser.add_argument("--segment-cycles", type=int, default=25_000_000)
    args = parser.parse_args()
    if args.action in ("run", "negative", "archive"):
        require(args.execution and args.guest, "--execution and --guest are required")
        execution, guest = args.execution.resolve(), args.guest.resolve()
        if args.action == "run":
            require(args.binary and args.build_record and args.guest_profile,
                    "--binary, --build-record and --guest-profile are required")
            run(args.cpu, execution, guest, args.binary.resolve(), args.build_record.resolve(), args.cycles,
                args.segment_cycles, args.guest_profile)
        elif args.action == "negative":
            negative(args.cpu, execution, guest)
        else:
            require(args.guest_build_log, "--guest-build-log is required")
            archive(args.cpu, execution, guest, args.guest_build_log.resolve())
    elif args.action == "check":
        check(args.cpu)
    else:
        self_test(args.cpu)


if __name__ == "__main__":
    main()
