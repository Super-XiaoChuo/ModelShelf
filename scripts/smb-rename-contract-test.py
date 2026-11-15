#!/usr/bin/env python3
"""Test the real C wrapper using APFS fixtures and explicit fault injection.

This neither opens SMB mounts nor establishes SMB compatibility. Fixtures and
binaries are retained under this checkout for review, with no user-file access.
"""
import hashlib
import json
import pathlib
import platform
import subprocess
import tempfile

project = pathlib.Path(__file__).resolve().parents[1]
fixture_parent = project / ".test-data"
fixture_parent.mkdir(exist_ok=True)
run = pathlib.Path(tempfile.mkdtemp(prefix="smb-rename-contract-", dir=fixture_parent))
fixture = run / "fixture"
fixture.mkdir()
source = project / "Sources/CSafeFS/SafeFS.c"
harness = project / "Tests/CSafeFSContractTests/exclusive_rename_contract.c"
header = project / "Sources/CSafeFS/include"
clang = subprocess.run(["xcrun", "--find", "clang"], check=True, text=True, capture_output=True).stdout.strip()
sdk = subprocess.run(["xcrun", "--show-sdk-path"], check=True, text=True, capture_output=True).stdout.strip()
common = [clang, "-isysroot", sdk, "-std=c11", "-Wall", "-Wextra", "-Werror", "-I", str(header)]
compile_wrapper = common + [
    "-Drenameatx_np=contract_renameatx_np", "-Drename=contract_rename",
    "-Drenameat=contract_renameat", "-Drenamex_np=contract_renamex_np",
    "-Dfsync=contract_fsync", "-Dfgetattrlist=contract_fgetattrlist",
    "-c", str(source), "-o", str(run / "SafeFS.o"),
]
link_harness = common + [str(harness), str(run / "SafeFS.o"), "-o", str(run / "rename-contract")]
commands = []
for command in [compile_wrapper, link_harness, [str(run / "rename-contract"), str(fixture)]]:
    result = subprocess.run(command, text=True, capture_output=True, timeout=60)
    commands.append({"argv": command, "returncode": result.returncode, "stdout": result.stdout, "stderr": result.stderr})
    if result.returncode:
        break
cases = [json.loads(line) for line in commands[-1]["stdout"].splitlines()] if len(commands) == 3 and not commands[-1]["returncode"] else []
passed = len(cases) == 13 and all(case["status"] == "PASS" for case in cases)
report = {
    "status": "PASS" if passed else "FAIL",
    "scope": "APFS synthetic syscall-boundary checks; ENOTSUP and EIO are injected",
    "real_smb": "NOT TESTED", "A08": "NOT SATISFIED",
    "system": platform.platform(), "sw_vers": subprocess.run(["sw_vers"], check=True, text=True, capture_output=True).stdout,
    "fixture": str(fixture),
    "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(),
    "harness_sha256": hashlib.sha256(harness.read_bytes()).hexdigest(),
    "cases": cases, "commands": commands,
}
evidence = project / "evidence/resume-v014"
evidence.mkdir(parents=True, exist_ok=True)
report_file = evidence / (run.name + ".json")
report_file.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({"status": report["status"], "passed": len(cases), "real_smb": report["real_smb"], "report": str(report_file)}, ensure_ascii=False))
if not passed:
    print(commands[-1]["stderr"])
    raise SystemExit(1)
