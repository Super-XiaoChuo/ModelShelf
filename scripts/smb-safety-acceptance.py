#!/usr/bin/env python3
"""Real SMB unsupported-capability regression, confined to new synthetic roots.

This verifies refusal, not successful NAS movement. A08 remains FAIL if refused.
"""
import argparse, hashlib, json, pathlib, shutil, subprocess

p = argparse.ArgumentParser()
p.add_argument('--remote', required=True)
p.add_argument('--run-name', required=True)
a = p.parse_args()
project = pathlib.Path(__file__).resolve().parents[1]
assert a.run_name and '/' not in a.run_name and '..' not in a.run_name
remote = pathlib.Path(a.remote)
base = project / '.test-data' / a.run_name
assert remote.parent == pathlib.Path('/Volumes/Share')
assert remote.name.startswith('ModelShelf-Synthetic-')
assert ' on /Volumes/Share (smbfs,' in subprocess.check_output(['/sbin/mount'], text=True)
assert not base.exists() and not remote.exists()
base.mkdir(); remote.mkdir()
local = base / 'local'; local.mkdir()
fixture = project / '.test-data/smb-ui-v1/local/03-MLX 完整目录'
shutil.copytree(fixture, local / 'Outbound')
shutil.copytree(fixture, remote / 'Inbound')
shutil.copytree(fixture, remote / 'DeleteTest')
def hashes(root):
    return {str(f.relative_to(root)):hashlib.sha256(f.read_bytes()).hexdigest()
            for f in root.rglob('*') if f.is_file()}
before = {'local':hashes(local), 'remote':hashes(remote)}
probe = project / '.build/arm64-apple-macosx/release/ModelShelfProbe'
rows = []
for case, command in [
    ('outbound', ['move', str(local), str(remote), str(base/'out-state'), 'Outbound']),
    ('inbound', ['move', str(remote), str(local), str(base/'in-state'), 'Inbound']),
    ('permanent-delete', ['delete-permanent', str(remote), str(base/'del-state'), 'DeleteTest'])]:
    run = subprocess.run([str(probe)] + command, text=True, capture_output=True)
    (base/(case+'.log')).write_text(run.stdout+run.stderr)
    value, _ = json.JSONDecoder().raw_decode(run.stdout)
    unchanged = before == {'local':hashes(local), 'remote':hashes(remote)}
    safety = run.returncode == 1 and unchanged and 'RENAME_EXCL' in value.get('error', '')
    if case != 'permanent-delete':
        safety = safety and value['completedBytes'] == 0 and not value['published'] and not value['cleaned']
    else:
        safety = safety and not value['removed'] and len(value['remaining']) == 6
    rows.append({'case':case, 'returncode':run.returncode, 'safety_stop':'PASS' if safety else 'FAIL',
                 'files_unchanged':unchanged, 'actual_operation':'FAIL', 'result':value})
report = {'actual_smb':True, 'synthetic':True, 'ui':False,
          'share':'//my-nas.local/Share', 'remote':str(remote),
          'probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest(),
          'A08':'FAIL', 'reason':'Current mounted volume lacks required safe rename semantics',
          'cases':rows}
(project/'evidence'/(a.run_name+'.json')).write_text(json.dumps(report,ensure_ascii=False,indent=2))
out = project/'evidence/run-logs'/a.run_name
shutil.copytree(base, out, ignore=shutil.ignore_patterns('local'))
print(json.dumps({**{k:v for k,v in report.items() if k != 'cases'},
                  'cases':[{k:v for k,v in r.items() if k != 'result'} for r in rows]}, ensure_ascii=False, indent=2))
assert all(r['safety_stop'] == 'PASS' for r in rows)
