#!/usr/bin/env python3
"""Render the actual 0.1.7 .app against a new local synthetic APFS fixture.

Never opens default configuration, connects SMB, or reuses an existing fixture.
The paused task is produced by the production Probe exiting before publication.
This records AppKit view renders, not desktop screenshots or mouse acceptance.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import uuid

PROJECT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app', type=Path, default=PROJECT / 'dist/ModelShelf.app')
parser.add_argument('--probe', type=Path, default=PROJECT / '.build/arm64-apple-macosx/release/ModelShelfProbe')
parser.add_argument('--mode', choices=['paused', 'empty'], default='paused')
args = parser.parse_args()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write_json(path, value):
    with path.open('x', encoding='utf-8') as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2)
        stream.write('\n')


def inventory(path):
    found = {}
    for entry in sorted(path.rglob('*')):
        require(not entry.is_symlink(), 'Synthetic fixture unexpectedly contains a symlink')
        if entry.is_file():
            found[str(entry.relative_to(path))] = {'size': entry.stat().st_size, 'sha256': digest(entry)}
    return found


app = args.app.absolute()
probe = args.probe.absolute()
require(app.suffix == '.app' and app.resolve() == app and app.is_relative_to(PROJECT),
        'App must be an existing canonical .app inside this checkout')
require(probe.resolve() == probe and probe.is_file() and probe.is_relative_to(PROJECT),
        'Probe must be a canonical built executable inside this checkout')
with (app / 'Contents/Info.plist').open('rb') as stream:
    info = plistlib.load(stream)
require(info.get('CFBundleShortVersionString') == '0.1.7', 'This runner requires the 0.1.7 candidate')
executable = app / 'Contents/MacOS/ModelShelf'
require(executable.is_file(), 'Application executable missing')
base = PROJECT / '.test-data/ui-v017'
base.mkdir(parents=True, exist_ok=True)
require(base.resolve() == base, 'Refusing a symlinked fixture parent')
run = base / ('run-' + args.mode + '-' + uuid.uuid4().hex)
require(not run.exists(), 'Refusing to reuse or overwrite a fixture')
subprocess.run([sys.executable, str(PROJECT / 'scripts/make-fixtures.py'), str(run), '--cards', '300'],
               cwd=PROJECT, check=True, timeout=30, stdout=subprocess.PIPE, text=True)
(run / 'SYNTHETIC_UI_EVIDENCE').write_text('ModelShelf synthetic AppKit UI evidence v017\n')
local, remote, state = [run / name for name in ['local', 'remote', 'state']]
state.mkdir()
report = {
    'schema_version': 'modelshelf.ui-appkit-run/v1', 'status': 'RUNNING', 'mode': args.mode,
    'root': str(run), 'app': str(app), 'app_sha256': digest(executable),
    'probe': str(probe), 'probe_sha256': digest(probe), 'bundle_version': '0.1.7',
    'synthetic_data_only': True, 'nas_tested': False, 'screen_capture': False,
    'real_mouse_drag_verified': False, 'model_inference_tested': False,
}
try:
    original = {'local': inventory(local), 'remote': inventory(remote)}
    write_json(run / 'original-file-hashes.json', original)
    if args.mode != 'empty':
        command = [str(probe), 'move', str(local), str(remote), str(state), '03-MLX 完整目录']
        command += ['--crash', 'beforePublish']
        with (run / 'real-task.log').open('xb') as log:
            result = subprocess.run(command, cwd=PROJECT, stdout=log, stderr=subprocess.STDOUT, timeout=45)
        report['probe_command'] = command
        report['probe_exit_code'] = result.returncode
        require(result.returncode == 99, 'Unexpected production Probe result')
        jobs = list((state / 'jobs').glob('*.json'))
        require(len(jobs) == 1, 'Expected exactly one actual transfer journal')
        job = json.loads(jobs[0].read_text())
        require(not job.get('published', False) and not job.get('cleaned', []), 'Fixture crossed publication/cleanup boundary')
        require(job['source']['path'] == str(local) and job['destination']['path'] == str(remote),
                'Production journal roots differ from the new isolated fixture')
        require(job['source']['volume']['type'] == 'apfs' and job['destination']['volume']['type'] == 'apfs',
                'Synthetic roots must both be local APFS')
        write_json(run / 'task-before-ui.json', job)
        # Reuse the production-captured roots and IDs. No journal progress is synthesized.
        write_json(state / 'config.json', {'local': job['source'], 'remote': job['destination'],
                                         'smbURL': '', 'registrations': {}})
        report['task_before_ui'] = {'id': job['id'], 'state': job['state'], 'completedBytes': job['completedBytes']}
    # All source files and pre-existing target members must still match before App launch.
    for side, folder in [('local', local), ('remote', remote)]:
        current = inventory(folder)
        require(all(current.get(name) == value for name, value in original[side].items()),
                'Original synthetic members changed while preparing the UI fixture')
    command = [str(executable), '--state', str(state), '--local', str(local), '--remote', str(remote), '--ui-evidence', str(run)]
    report['app_command'] = command
    with (run / 'app-render.log').open('xb') as log:
        result = subprocess.run(command, cwd=PROJECT, stdout=log, stderr=subprocess.STDOUT, timeout=60)
    report['app_exit_code'] = result.returncode
    require(result.returncode == 0, 'Application failed; retain logs and fixture')
    rendered = json.loads((run / 'ui-evidence.json').read_text())
    require(rendered['bundle_version'] == '0.1.7' and rendered['bundle_path'] == str(app), 'Wrong app identity in render report')
    require(rendered['status'] == 'PASS_APPKIT_LAYOUT_ONLY' and rendered['snapshot_count'] == 6,
            'Actual AppKit layout checks failed; see ui-evidence.json')
    for snapshot in rendered['snapshots']:
        image = Path(snapshot['png'])
        require(image.parent == run and digest(image) == snapshot['png_sha256'], 'Rendered image hash or path mismatch')
    for side, folder in [('local', local), ('remote', remote)]:
        current = inventory(folder)
        require(all(current.get(name) == value for name, value in original[side].items()),
                'Original synthetic members changed during App rendering')
    require(digest(executable) == report['app_sha256'], 'Application executable changed during rendering')
    report.update(status='PASS_APPKIT_LAYOUT_ONLY', report=str(run / 'ui-evidence.json'),
                  actual_model_cards=len(rendered['snapshots'][0]['measurements']['cards']),
                  geometry_checks=len(rendered['checks']), failed_checks=rendered['failed_check_count'], snapshots=6,
                  original_members_unchanged=True,
                  task='Actual pre-publication copy journal; no fabricated progress' if args.mode == 'paused' else
                       'No transfer task')
except Exception as error:
    report['status'] = 'FAIL'
    report['error'] = str(error)
    write_json(run / 'runner-summary.json', report)
    print(json.dumps({'status': 'FAIL', 'root': str(run), 'error': str(error)}, ensure_ascii=False))
    raise
write_json(run / 'runner-summary.json', report)
print(json.dumps(report, ensure_ascii=False, indent=2))
