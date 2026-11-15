#!/usr/bin/env python3
"""Real mounted-SMB acceptance with synthetic fixtures only.

Runs the production scanner/transfer/deletion code (through ModelShelfProbe)
between a local APFS library under this project's .test-data and a library
inside a dedicated `ModelShelf-Synthetic-*` directory on an already mounted SMB
share. Nothing outside that dedicated directory is written or deleted.
Every result is checked by an independent Python SHA-256 manifest.
This is not UI evidence and not a throughput certification.
"""
import argparse, hashlib, json, os, pathlib, shutil, subprocess, sys, time

parser = argparse.ArgumentParser()
parser.add_argument('--nas-dir', required=True, help='existing dedicated ModelShelf-Synthetic-* directory on the mounted share')
parser.add_argument('--run-name', default=time.strftime('nas-%Y%m%d-%H%M%S'))
parser.add_argument('--large-mib', type=int, default=256)
parser.add_argument('--probe', default='', help='ModelShelfProbe binary; defaults to the release build if present, else debug')
args = parser.parse_args()

project = pathlib.Path(__file__).resolve().parents[1]
release_probe = project / '.build/arm64-apple-macosx/release/ModelShelfProbe'
probe = pathlib.Path(args.probe) if args.probe else (release_probe if release_probe.exists() else project / '.build/debug/ModelShelfProbe')
nas_dir = pathlib.Path(args.nas_dir)
if not nas_dir.is_dir() or not nas_dir.name.startswith('ModelShelf-Synthetic-'):
    raise SystemExit('NAS directory must be an existing dedicated ModelShelf-Synthetic-* directory')
fixture = project / '.test-data' / args.run_name
nas_run = nas_dir / args.run_name
if fixture.exists() or nas_run.exists():
    raise SystemExit('Refusing to reuse an existing run name')

def run(*cmd, ok=(0,)):
    p = subprocess.run([str(c) for c in cmd], capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr

def probe_json(*cmd):
    code, out, err = run(probe, *cmd)
    start = out.find('{') if '{' in out else out.find('[')
    first = min([i for i in (out.find('{'), out.find('[')) if i >= 0], default=-1)
    value = None
    if first >= 0:
        try:
            value, _ = json.JSONDecoder().raw_decode(out[first:])
        except ValueError:
            value = None
    return code, value, out, err

code, cap, _, err = probe_json('capabilities', nas_dir)
if code != 0 or cap['volume']['type'] != 'smbfs':
    raise SystemExit(f'NAS directory is not on a mounted smbfs volume: {err}')

subprocess.run([sys.executable, str(project / 'scripts/make-fixtures.py'), str(fixture), '--large-mib', str(args.large_mib)], check=True)
local = fixture / 'local'
nas_run.mkdir()
nas = nas_run / 'lib'
nas.mkdir()
original = json.loads((fixture / 'fixture-manifest.json').read_text())['files']

def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        while True:
            data = f.read(4 * 1024 * 1024)
            if not data:
                break
            h.update(data)
    return h.hexdigest()

def tree(root):
    """relative path -> (size, sha256, mtime seconds); application hidden dirs excluded."""
    result = {}
    root = pathlib.Path(root)
    if not root.exists():
        return result
    for path in sorted(root.rglob('*')):
        rel = str(path.relative_to(root))
        if rel.startswith('.modelshelf-') or path.name == '.DS_Store':
            continue
        if path.is_file():
            result[rel] = [path.stat().st_size, sha(path), int(path.stat().st_mtime)]
    return result

def hidden(root):
    out = []
    for name in ('.modelshelf-incoming', '.modelshelf-cleanup'):
        d = pathlib.Path(root) / name
        if d.exists():
            out += [str(p.relative_to(root)) for p in d.rglob('*')]
    return out

def packages(root):
    code, value, out, err = probe_json('scan', root)
    if code != 0:
        raise SystemExit(f'scan failed: {err}')
    return {p['spec']['name']: p for p in value}

def expected_layout(pkg):
    """source relative path -> destination relative path for one package."""
    return {m['source']: os.path.join(pkg['spec']['name'], m['relative']) for m in pkg['members']}

steps = []
def record(step, passed, **detail):
    steps.append({'step': step, 'pass': bool(passed), **detail})
    print(('PASS ' if passed else 'FAIL ') + step, flush=True)

def state(name):
    path = fixture / ('state-' + name)
    path.mkdir()
    return path

def moved_correctly(pkg, src_before, src_root, dst_root):
    layout = expected_layout(pkg)
    dst_now, src_now = tree(dst_root), tree(src_root)
    problems = []
    for source, target in layout.items():
        if dst_now.get(target) != src_before[source]:
            problems.append(f'target mismatch {target}')
        if source in src_now:
            problems.append(f'source remains {source}')
    name = pkg['spec']['name']
    extra = [p for p in dst_now if p.startswith(name + '/') and p not in layout.values()]
    if extra:
        problems.append(f'unexpected target members {extra}')
    if any(p.startswith(os.path.join(name, name) + '/') for p in dst_now):
        problems.append('nested package directory')
    return problems

local_packages = packages(local)
movable = [n for n, p in local_packages.items() if not p['issues']]
blocked = [n for n, p in local_packages.items() if p['issues']]
timings = {}

# 1. Mac -> NAS for every complete package.
st = state('upload')
for name in movable:
    pkg = local_packages[name]
    before = tree(local)
    code, job, out, err = probe_json('move', local, nas, st, name)
    problems = moved_correctly(pkg, before, local, nas) if code == 0 else [err or out[-400:]]
    if job:
        timings['upload ' + name] = {'bytes': job.get('completedBytes'), 'copySeconds': job.get('copySeconds'), 'verifySeconds': job.get('verifySeconds')}
    record(f'A08 Mac→NAS {name}', code == 0 and not problems and job and job['state'] == 'completed' and job.get('claimStamp'),
           members=len(pkg['members']), problems=problems, strategy='claimedDirectory' if job and job.get('claimStamp') else 'other')
record('A08 upload leaves no task staging on either side', not hidden(nas) and not hidden(local), nas=hidden(nas), local=hidden(local))

# 2. A04: the incomplete shard set must not move.
for name in blocked:
    before_local, before_nas = tree(local), tree(nas)
    code, job, out, err = probe_json('move', local, nas, state('blocked-' + str(blocked.index(name))), name)
    record(f'A04 incomplete package refused {name}', code != 0 and tree(local) == before_local and tree(nas) == before_nas,
           issues=local_packages[name]['issues'])

# 3. NAS -> Mac for everything that went up (NAS-side source cleanup).
nas_packages = packages(nas)
st = state('download')
for name in sorted(nas_packages):
    pkg = nas_packages[name]
    before = tree(nas)
    code, job, out, err = probe_json('move', nas, local, st, name)
    problems = moved_correctly(pkg, before, nas, local) if code == 0 else [err or out[-400:]]
    if job:
        timings['download ' + name] = {'bytes': job.get('completedBytes'), 'copySeconds': job.get('copySeconds'), 'verifySeconds': job.get('verifySeconds')}
    record(f'A08 NAS→Mac {name}', code == 0 and not problems and job and job['state'] == 'completed', members=len(pkg['members']), problems=problems)
record('A08 NAS library empty and clean after round trip', not tree(nas) and not hidden(nas), remaining=list(tree(nas)), hidden=hidden(nas))

# Round trip preserved content of everything originally generated (directory
# packages keep their path; loose files/shards now live in a package directory).
roundtrip = tree(local)
by_hash = {}
for rel, (size, digest, mtime) in roundtrip.items():
    by_hash.setdefault((os.path.basename(rel), size, digest, mtime), []).append(rel)
missing = []
for rel, meta in original.items():
    if not rel.startswith('local/'):
        continue
    key = (os.path.basename(rel), meta['size'], meta['sha256'], int(meta['mtime']))
    if key not in by_hash:
        missing.append(rel)
record('A07/A20 round trip keeps every file content, size and mtime', not missing, missing=missing, files=len(roundtrip))

local_packages = packages(local)
directory_name = next(n for n in sorted(local_packages) if 'MLX' in n)
shard_name = next(n for n in sorted(local_packages) if 'Q4' in n and not local_packages[n]['issues'])

# 4. A12: an existing same-name target on the NAS is neither merged nor overwritten.
theirs = nas / directory_name
theirs.mkdir()
(theirs / 'theirs.txt').write_bytes(b'pre-existing synthetic package on NAS')
before_local, before_nas = tree(local), tree(nas)
code, job, out, err = probe_json('move', local, nas, state('conflict'), directory_name)
record('A12 same-name NAS target not merged or overwritten', code != 0 and job and '同名冲突' in (job.get('error') or '')
       and tree(local) == before_local and tree(nas) == before_nas, error=(job or {}).get('error'))
shutil.rmtree(theirs)
shutil.rmtree(nas / '.modelshelf-incoming', ignore_errors=True)

# 5. A16: process exit in the middle of the claimed publication, then a new process recovers.
st = state('crash-publish')
pkg = local_packages[directory_name]
before = tree(local)
code, _, out, err = probe_json('move', local, nas, st, directory_name, '--crash', 'afterClaimedMember')
mid_nas = tree(nas)
partial = code == 99 and tree(local) == before and 0 < len([p for p in mid_nas if p.startswith(directory_name + '/')]) < len(pkg['members'])
code2, job, out2, err2 = probe_json('recover', st)
problems = moved_correctly(pkg, before, local, nas) if code2 == 0 else [err2 or out2[-400:]]
record('A16 exit during claimed publish: source intact, new process completes', partial and code2 == 0 and not problems,
       exit=code, published_members_at_exit=len([p for p in mid_nas if p.startswith(directory_name + '/')]), problems=problems)

# 6. A16: exit after publication, before source cleanup.
st = state('crash-after-publish')
pkg = local_packages[shard_name]
before = tree(local)
code, _, out, err = probe_json('move', local, nas, st, shard_name, '--crash', 'afterPublish')
target_complete = all(tree(nas).get(t) == before[s] for s, t in expected_layout(pkg).items())
source_intact = tree(local) == before
code2, job, out2, err2 = probe_json('recover', st)
problems = moved_correctly(pkg, before, local, nas) if code2 == 0 else [err2 or out2[-400:]]
record('A16 exit after publish: target kept, source cleaned only after recovery', code == 99 and target_complete and source_intact and code2 == 0 and not problems, problems=problems)

# 7. A17: NAS source cleanup fails part way, then retry.
st = state('partial-cleanup')
pkg = packages(nas)[shard_name]
before = tree(nas)
code, job, out, err = probe_json('move', nas, local, st, shard_name, '--fail-after-cleaned', '2')
remaining = [s for s in expected_layout(pkg) if s in tree(nas)]
target_complete = all(tree(local).get(t) == before[s] for s, t in expected_layout(pkg).items())
code2, job2, out2, err2 = probe_json('recover', st)
problems = moved_correctly(pkg, before, nas, local) if code2 == 0 else [err2 or out2[-400:]]
record('A17 partial NAS source cleanup reported, target kept, retry completes',
       code != 0 and job and job['state'] == 'cleanupPending' and len(job['cleaned']) == 2 and len(remaining) == len(pkg['members']) - 2
       and target_complete and code2 == 0 and not problems, cleaned_before_failure=(job or {}).get('cleaned'), problems=problems)

# 8. A13: pause in the large file, then resume in a new process.
large_name = next((n for n in sorted(packages(local)) if '大文件' in n), None)
if large_name:
    st = state('pause')
    pkg = packages(local)[large_name]
    before = tree(local)
    code, job, out, err = probe_json('move', local, nas, st, large_name, '--pause', 'copyChunk')
    paused = code == 0 and job and job['state'] == 'paused' and tree(local) == before and not [p for p in tree(nas) if p.startswith(large_name + '/')]
    code2, job2, out2, err2 = probe_json('recover', st)
    problems = moved_correctly(pkg, before, local, nas) if code2 == 0 else [err2 or out2[-400:]]
    record('A13 pause during NAS upload keeps source, resume completes', paused and code2 == 0 and not problems, problems=problems)
    if job2:
        timings['resumed upload ' + large_name] = {'bytes': job2.get('completedBytes'), 'copySeconds': job2.get('copySeconds'), 'verifySeconds': job2.get('verifySeconds')}
    # Baseline sequential copy of the same file to the same share.
    source_file = nas / large_name / 'large.bin'
    baseline = nas_run / 'baseline-copy.bin'
    local_copy = fixture / 'baseline-source.bin'
    shutil.copyfile(source_file, local_copy)
    start = time.time()
    with open(local_copy, 'rb') as src, open(baseline, 'wb') as dst:
        shutil.copyfileobj(src, dst, 4 * 1024 * 1024)
        dst.flush(); os.fsync(dst.fileno())
    timings['baseline sequential copy to NAS'] = {'bytes': local_copy.stat().st_size, 'copySeconds': time.time() - start}
    baseline.unlink(); local_copy.unlink()

# 9. A18: permanent deletion on the NAS only touches the selected side.
pkg_name = directory_name
nas_pkg = packages(nas)[pkg_name]
twin = local / pkg_name
twin.mkdir()
for rel, meta in tree(nas / pkg_name).items():
    (twin / rel).parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(nas / pkg_name / rel, twin / rel)
before_local = tree(local)
other_nas = {k: v for k, v in tree(nas).items() if not k.startswith(pkg_name + '/')}
code, rec, out, err = probe_json('delete-permanent', nas, state('delete'), pkg_name)
after_nas = tree(nas)
record('A18 NAS permanent delete removes only the selected NAS package',
       code == 0 and rec and not rec.get('error') and not (nas / pkg_name).exists() and after_nas == other_nas and tree(local) == before_local
       and len(rec['removed']) == len(nas_pkg['members']) and not hidden(nas),
       removed=len((rec or {}).get('removed', [])), error=(rec or {}).get('error'), hidden=hidden(nas))

summary = {
    'run': args.run_name,
    'scope': 'Real mounted SMB share, production code through ModelShelfProbe, synthetic fixtures only. Not UI evidence; timings are one run on this link, not a throughput certification.',
    'client': subprocess.run(['sw_vers', '-productVersion'], capture_output=True, text=True).stdout.strip(),
    'share': cap['volume']['source'], 'mount': cap['volume']['mount'], 'filesystem': cap['volume']['type'],
    'exclusiveRename': cap['exclusiveRename'],
    'probe': str(probe.relative_to(project)) if probe.is_relative_to(project) else str(probe),
    'steps': steps, 'timings': timings,
    'passed': sum(s['pass'] for s in steps), 'failed': sum(not s['pass'] for s in steps),
}
out_path = project / 'evidence' / (args.run_name + '.json')
out_path.write_text(json.dumps(summary, ensure_ascii=False, indent=2))
# Only this run's own directory inside the dedicated synthetic directory is removed.
shutil.rmtree(nas_run)
print(f"{summary['passed']} passed, {summary['failed']} failed -> {out_path}")
sys.exit(1 if summary['failed'] else 0)
