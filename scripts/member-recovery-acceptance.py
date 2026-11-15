#!/usr/bin/env python3
"""Small local process-exit/restart fixture; stops before publish and preserves source.

No network, mounts, system Trash, permissions, credentials or production state.
Only this newly allocated fixture's incomplete generated member is retransmitted.
"""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

project = Path(__file__).resolve().parents[1]
probe = project / ".build/arm64-apple-macosx/release/ModelShelfProbe"
fixtures = project / ".test-data/resume-v015"
fixtures.mkdir(parents=True, exist_ok=True)
base = Path(tempfile.mkdtemp(prefix="member-process-", dir=fixtures))
for name in ["source/SyntheticModel/empty", "target", "state"]:
    (base / name).mkdir(parents=True)
(base / "SYNTHETIC_RECOVERY").write_text("ModelShelf synthetic recovery v1\n")
source = base / "source/SyntheticModel"
(source / "a-first.bin").write_bytes(b"SYNTHETIC completed first member; no inference\n")
(source / "b-second.bin").write_bytes(b"A" * (4 * 1024 * 1024) + b"Z" * (128 * 1024))
(source / "c-tokenizer.json").write_text('{"synthetic":true}')
environment = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
               "TMPDIR": "/private/tmp"}


def digest(root):
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(root.rglob("*")) if p.is_file()}


def invoke(phase):
    result = subprocess.run([str(probe), "synthetic-member-recovery", str(base), phase],
                            cwd=project, env=environment, capture_output=True, text=True, timeout=30)
    (base / (phase + ".stdout.log")).write_text(result.stdout)
    (base / (phase + ".stderr.log")).write_text(result.stderr)
    return result


before = digest(source)
crash = invoke("crash")
assert crash.returncode == 99, crash.stderr
journal = next((base / "state/jobs").glob("*.json"))
stopped = json.loads(journal.read_text())
assert set(stopped["hashes"]) == {"a-first.bin"}
assert stopped["currentMember"] == "b-second.bin"
payload = base / "target/.modelshelf-incoming" / stopped["id"] / "payload"
partial = payload / ("b-second.bin.modelshelf-part-" + stopped["id"])
assert partial.stat().st_size == 4 * 1024 * 1024
first_inode = (payload / "a-first.bin").stat().st_ino
assert digest(source) == before and not stopped["published"] and not stopped["cleaned"]
resumed = invoke("resume")
assert resumed.returncode == 0, resumed.stdout + resumed.stderr
finished = json.loads(journal.read_text())
assert finished["state"] == "paused" and not finished["published"] and not finished["cleaned"]
assert finished["reused"] == ["a-first.bin"]
assert (payload / "a-first.bin").stat().st_ino == first_inode
assert digest(source) == digest(payload) == before
assert (payload / "empty").is_dir() and not (base / "target/SyntheticModel").exists()
assert not partial.exists()
traces = []
for line in resumed.stdout.splitlines():
    try:
        value = json.loads(line)
    except json.JSONDecodeError:
        continue
    if isinstance(value, dict) and value.get("event"):
        traces.append(value)
chunks = [t["memberBytes"] for t in traces
          if t["event"] == "copyChunk" and t.get("member") == "b-second.bin"]
assert chunks == [4 * 1024 * 1024, 4 * 1024 * 1024 + 128 * 1024], chunks
report = {
    "status": "PASS", "version": "0.1.5", "fixture_root": str(base),
    "probe_sha256": hashlib.sha256(probe.read_bytes()).hexdigest(),
    "synthetic": True, "inference": False, "real_process_exit_and_restart": True,
    "actual_smb": False, "network_disconnect": False, "source_cleanup_entered": False,
    "published": False, "source_preserved": True, "all_payload_hashes_match": True,
    "first_member_rehashed_and_reused": True, "first_target_inode_preserved": True,
    "second_member_restarted_from_zero": True, "second_member_chunk_progress": chunks,
    "crash_exit": crash.returncode, "resume_exit": resumed.returncode,
    "final_state": finished["state"], "before_hashes": before,
    "child_environment_keys": sorted(environment), "traces": traces,
    "scope": "Local APFS process failure; full verified staging payload retained before publication, never a NAS test"
}
out = project / "evidence/resume-v015/member-process-recovery.json"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({"status": "PASS", "evidence": str(out), "fixture": str(base)}))
