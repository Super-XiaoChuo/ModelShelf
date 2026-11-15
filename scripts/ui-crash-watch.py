#!/usr/bin/env python3
"""One bounded, explicitly synthetic real-app SIGKILL acceptance injection.

Start this watcher, then move the 00 large fixture using the actual desktop UI.
It never starts a transfer or edits task state. Only the exact project app PID
with a newly copying project-contained fixture can be killed.
"""
from pathlib import Path
import argparse, datetime, hashlib, json, os, signal, subprocess, time

p = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--run-name', required=True)
parser.add_argument('--app', default=str(p/'dist/ModelShelf.app'))
args = parser.parse_args()
assert args.run_name.replace('-', '').isalnum()
app = Path(args.app).resolve()
assert app.is_relative_to(p) and app.name == 'ModelShelf.app'
binary = app/'Contents/MacOS/ModelShelf'
state = Path.home()/'Library/Application Support/ModelShelf'
output = p/'evidence/run-logs'/args.run_name
output.mkdir(parents=True, exist_ok=False)
started = time.time()
deadline = time.monotonic() + 55
while time.monotonic() < deadline:
    for path in (state/'jobs').glob('*.json'):
        try:
            j = json.loads(path.read_text())
            created = datetime.datetime.fromisoformat(j['created'].replace('Z', '+00:00')).timestamp()
            if (created < started - 1 or j['state'] != 'copying'
                    or j['package']['spec']['name'] != '00-大文件传输夹具'):
                continue
            for root in [j['source'], j['destination']]:
                assert Path(root['path']).resolve().is_relative_to(p/'.test-data')
                assert root['volume']['type'] == 'apfs'
            payload = Path(j['destination']['path'])/'.modelshelf-incoming'/j['id']/'payload'
            # In-file UI progress is intentionally not fsynced each chunk.
            # Observe actual temporary bytes, never invent journal progress.
            parts = list(payload.glob('*.modelshelf-part-'+j['id']))
            partial_bytes = sum(f.stat().st_size for f in parts)
            if partial_bytes < 64*1024*1024:
                continue
            processes = subprocess.check_output(['ps', '-axo', 'pid=,command='], text=True)
            candidates = []
            for row in processes.splitlines():
                fields = row.strip().split(None, 1)
                if len(fields) == 2 and fields[1] == str(binary):
                    candidates.append(int(fields[0]))
            assert len(candidates) == 1, 'Must identify exactly one project app process'
            pid = candidates[0]
            (output/'before-kill.json').write_text(json.dumps(j, ensure_ascii=False, indent=2))
            os.kill(pid, signal.SIGKILL)
            report = {'injection': 'SIGKILL of actual ModelShelf desktop app', 'pid': pid,
                      'app': str(app), 'app_binary_sha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
                      'job_id': j['id'], 'observed_state': j['state'],
                      'observed_completed_bytes': j['completedBytes'],
                      'observed_partial_file_bytes': partial_bytes,
                      'synthetic_project_roots_only': True,
                      'timestamp': datetime.datetime.now(datetime.timezone.utc).isoformat()}
            (output/'injection.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
            print(json.dumps(report, ensure_ascii=False), flush=True)
            raise SystemExit(0)
        except (FileNotFoundError, json.JSONDecodeError):
            pass
    time.sleep(0.02)
raise SystemExit('No eligible real copying job within 55 seconds; no process was killed')
