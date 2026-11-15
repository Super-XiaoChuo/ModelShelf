#!/usr/bin/env python3
"""Actual Probe process death/restart; APFS root replacement simulates offline paths.

No NAS, credentials, user files, or system Trash are accessed. Every mutation is
inside a newly allocated project fixture; the before/after evidence is retained.
"""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

project = Path(__file__).resolve().parents[1]
probe = project / ".build/arm64-apple-macosx/release/ModelShelfProbe"
base = Path(tempfile.mkdtemp(prefix="offline-publication-", dir=project / ".test-data"))
environment = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"}
if os.environ.get("TMPDIR"):
    environment["TMPDIR"] = os.environ["TMPDIR"]
commands, cases = [], []


def digest(root):
    return {str(f.relative_to(root)): hashlib.sha256(f.read_bytes()).hexdigest()
            for f in sorted(root.rglob("*")) if f.is_file()}


def invoke(*args):
    command = [str(probe), *map(str, args)]
    result = subprocess.run(command, text=True, capture_output=True, env=environment, timeout=30)
    commands.append({"argv": command, "exit": result.returncode,
                     "stdout": result.stdout, "stderr": result.stderr})
    return result


for mode in ["source-offline", "source-replaced", "destination-replaced"]:
    run = base / mode
    source, target, state = [run / n for n in ["source", "target", "state"]]
    (source / "Model/empty").mkdir(parents=True)
    target.mkdir()
    for name, data in {"weights.bin": b"SYNTHETIC" * 16384, "config.json": b"{}",
                       "tokenizer.json": b'{"synthetic":true}',
                       "README.txt": b"Not an inference model; local APFS simulation"}.items():
        (source / "Model" / name).write_bytes(data)
    original = digest(source / "Model")
    crash = invoke("move", source, target, state, "Model", "--crash", "afterPublishBeforePersist")
    assert crash.returncode == 99, crash.stderr
    journal = next((state / "jobs").glob("*.json"))
    at_crash = json.loads(journal.read_text())
    assert at_crash["publishIntent"] and not at_crash["published"]
    assert digest(target / "Model") == original
    selected = target if mode == "destination-replaced" else source
    hidden = run / "original-root-offline"
    selected.rename(hidden)
    if mode.endswith("replaced"):
        (selected / "Model").mkdir(parents=True)
        (selected / "Model/sentinel.txt").write_text("Unrelated replacement must be preserved")
        replacement = digest(selected)
    failed = invoke("recover", state)
    stopped = json.loads(journal.read_text())
    assert failed.returncode != 0
    assert not stopped["cleaned"]
    assert digest(hidden / "Model") == original
    if mode == "destination-replaced":
        assert not stopped["published"]
        assert digest(source / "Model") == original
    else:
        assert stopped["published"] and stopped["state"] == "cleanupPending"
        assert digest(target / "Model") == original
    if mode.endswith("replaced"):
        assert digest(selected) == replacement
        selected.rename(run / "replacement-retained")
    hidden.rename(selected)
    resumed = invoke("recover", state)
    completed = json.loads(journal.read_text())
    assert resumed.returncode == 0, resumed.stdout + resumed.stderr
    assert completed["state"] == "completed" and not (source / "Model").exists()
    assert digest(target / "Model") == original
    assert (target / "Model/empty").is_dir() and not (target / "Model/Model").exists()
    cases.append({"case": mode, "status": "PASS", "actual_crash_exit": crash.returncode,
                  "offline_recovery_exit": failed.returncode, "stopped_state": stopped["state"],
                  "publication_reconciled": stopped["published"], "final_recovery_exit": resumed.returncode,
                  "all_member_hashes_match": True, "empty_directory_preserved": True,
                  "source_removed_only_after_root_restored": True, "no_double_nesting": True})

report = {"status": "PASS", "probe_sha256": hashlib.sha256(probe.read_bytes()).hexdigest(),
          "fixture_root": str(base), "actual_process_exit_and_restart": True,
          "root_unavailability_is_simulated": True, "actual_smb": False, "actual_cross_volume": False,
          "cases": cases, "commands": commands}
destination = project / "evidence/resume-v014/offline-publication-process.json"
destination.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({"status": "PASS", "cases": len(cases), "evidence": str(destination)}))
