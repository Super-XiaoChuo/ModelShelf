#!/usr/bin/env python3
"""Read-only artifact checks plus a dist report; never opens the desktop app."""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import re
import subprocess
import zipfile

parser = argparse.ArgumentParser()
parser.add_argument("--run-name", required=True)
args = parser.parse_args()
if not re.fullmatch(r"[a-z0-9-]+", args.run_name):
    raise SystemExit("Invalid run name")
project = Path(__file__).resolve().parents[1]
dist, evidence = project / "dist", project / "evidence"
final = json.loads((evidence / "FINAL_EVIDENCE.json").read_text())
verification_name = "delivery-verification-" + args.run_name + ".json"
verified = json.loads((evidence / verification_name).read_text())
matrix = json.loads((evidence / final["acceptance"]).read_text())
manifest = json.loads((dist / "SOURCE_MANIFEST.json").read_text())
version = final["version"]
assert re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
assert manifest["version"] == matrix["version"] == version
assert verified["status"] == "PASS"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


with zipfile.ZipFile(dist / f"ModelShelf-{version}-source.zip") as archive:
    assert archive.testzip() is None
    assert archive.read("ModelShelf/SOURCE_MANIFEST.json") == (dist / "SOURCE_MANIFEST.json").read_bytes()
    for item in manifest["files"]:
        assert sha(project / item["path"]) == item["sha256"], item["path"]
        assert hashlib.sha256(archive.read("ModelShelf/" + item["path"])).hexdigest() == item["sha256"]
checkout = Path(verified["source_check_path"])
assert checkout.is_relative_to(project / ".test-data")
for name, digest in final["build_inputs"].items():
    assert sha(project / name) == sha(checkout / name) == digest, name
# macOS ditto stores UTF-8 name bytes without always setting the standard flag.
with zipfile.ZipFile(dist / f"ModelShelf-{version}-arm64.zip", metadata_encoding="utf-8") as archive:
    assert archive.testzip() is None
    assert hashlib.sha256(archive.read("ModelShelf.app/Contents/MacOS/ModelShelf")).hexdigest() == final["app_sha256"]
    assert archive.read("INSTALL.txt") == (project / "docs/INSTALL.txt").read_bytes()
app = dist / "ModelShelf.app"
installed = Path(verified["installed_check_path"])
assert installed.is_relative_to(project / ".test-data")
assert sha(app / "Contents/MacOS/ModelShelf") == sha(installed / "Contents/MacOS/ModelShelf") == final["app_sha256"]
environment = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "TMPDIR": "/private/tmp"}
subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)],
               env=environment, check=True, capture_output=True, text=True)
architecture = subprocess.run(["/usr/bin/file", str(app / "Contents/MacOS/ModelShelf")],
                              env=environment, check=True, capture_output=True, text=True).stdout
assert "arm64" in architecture
for line in (dist / "SHA256SUMS.txt").read_text().splitlines():
    digest, name = line.split(None, 1)
    assert Path(name.strip()).name == name.strip()
    assert sha(dist / name.strip()) == digest
artifacts = [f"ModelShelf-{version}-arm64.zip", f"ModelShelf-{version}-source.zip",
             "SOURCE_MANIFEST.json", "SHA256SUMS.txt"]
desktop_status = "NOT TESTED"
desktop_evidence = final.get("desktop_open_evidence")
if desktop_evidence:
    desktop_path = (evidence / desktop_evidence).resolve()
    assert desktop_path.is_relative_to(evidence.resolve())
    desktop = json.loads(desktop_path.read_text())
    assert desktop["version"] == version
    assert desktop["app_sha256"] == final["app_sha256"]
    assert Path(desktop["app_path"]).resolve() == installed.resolve()
    desktop_status = desktop["status"]
    assert desktop_status in {"PASS", "FAIL", "BLOCKED", "NOT TESTED"}
    if desktop_status == "PASS":
        assert desktop["window_observed"] is True
        assert desktop["synthetic_paths_explicit"] is True
        for name, digest in desktop["evidence_sha256"].items():
            record = (evidence / name).resolve()
            assert record.is_relative_to(evidence.resolve())
            assert sha(record) == digest
report = {
    "version": version, "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "overall": final["overall"], "archive_and_build_status": "PASS",
    "desktop_open_status": desktop_status, "desktop_open_evidence": desktop_evidence,
    "current_screenshots": final["current_screenshots"],
    "current_acceptance": "../evidence/" + final["acceptance"],
    "required_counts": matrix["current_run_counts"], "app_sha256": final["app_sha256"],
    "probe_sha256": final["probe_sha256"], "architecture": "arm64",
    "signature": "ad-hoc; no Developer ID; not notarized",
    "zip_crc_and_all_source_sha256": "PASS", "source_entries_verified": len(manifest["files"]),
    "build_inputs_byte_identical_to_independent_clean_build": len(final["build_inputs"]),
    "clean_source_build_verified": "../evidence/" + verification_name,
    "clean_build_seconds": verified["clean_source_build_seconds"],
    "initial_clean_build_archive_entries": verified["source_files_in_archive"],
    "scope": "Artifact extraction, integrity, build inputs and signature only; no UI or NAS proof",
    "installed_app": str(installed), "tests": final["tests"],
    "artifacts": [{"path": str(dist / name), "sha256": sha(dist / name),
                   "bytes": (dist / name).stat().st_size} for name in artifacts]
}
(dist / "DELIVERY_CHECK.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
print(json.dumps({"version": version, "archive_status": "PASS", "overall": final["overall"],
                  "source_entries": len(manifest["files"]), "build_inputs": len(final["build_inputs"])},
                 ensure_ascii=False))
