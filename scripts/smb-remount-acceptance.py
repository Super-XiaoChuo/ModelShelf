#!/usr/bin/env python3
"""Detach only our dedicated mount; never unmount the user's /Volumes/Share.

Actual offline/fake-path/remount identity test. Does not claim in-flight SMB I/O,
which is prevented by the unsupported exclusive-rename capability.
"""
from pathlib import Path
import hashlib, json, shutil, subprocess

p = Path(__file__).resolve().parents[1]
mount1 = p/'.test-data/smb-mount-v1'
mount2 = p/'.test-data/smb-mount-v2'
base = p/'.test-data/smb-remount-v1'
child = 'ModelShelf-Synthetic-20261101-safety-v2'
assert not base.exists() and not mount2.exists()
assert ' on '+str(mount1)+' (smbfs,' in subprocess.check_output(['/sbin/mount'],text=True)
base.mkdir(); local = base/'local'; local.mkdir()
shutil.copytree(p/'.test-data/smb-ui-v1/local/03-MLX 完整目录', local/'ReconnectFixture')
probe = p/'.build/arm64-apple-macosx/release/ModelShelfProbe'
state = base/'state'; records = []
def run(name, command, expected):
    r = subprocess.run(command, capture_output=True, text=True, timeout=25)
    (base/(name+'.log')).write_text(r.stdout+r.stderr)
    records.append({'name':name,'command':command,'exit':r.returncode,'stdout':r.stdout,'stderr':r.stderr})
    assert r.returncode == expected, (name,r.returncode,r.stderr)
    return r
def hashes(root):
    return {str(f.relative_to(root)):hashlib.sha256(f.read_bytes()).hexdigest()
            for f in root.rglob('*') if f.is_file()}
expected = hashes(local)
run('initial-safe-stop',[str(probe),'move',str(local),str(mount1/child),str(state),'ReconnectFixture'],1)
run('unmount-dedicated',['/sbin/umount',str(mount1)],0)
offline = run('offline-recovery',[str(probe),'recover',str(state)],1)
assert '无法打开目录' in offline.stdout
fake = mount1/child; fake.mkdir()
marker = fake/'SYNTHETIC-LOCAL-MARKER.txt'; marker.write_text('This is an intentionally fake local mount path.')
rejected = run('fake-path-rejected',[str(probe),'recover',str(state)],1)
assert '库身份已变化' in rejected.stdout
assert list(fake.iterdir()) == [marker] and hashes(local) == expected
marker.unlink(); fake.rmdir()
mount2.mkdir()
run('remount-new-name',['/sbin/mount_smbfs','-N','-o','nobrowse,nopassprompt','//user@my-nas.local/Share',str(mount2)],0)
assert ' on '+str(mount2)+' (smbfs,' in subprocess.check_output(['/sbin/mount'],text=True)
rebind = run('rebind-policy',[str(probe),'check-rebind',str(state),str(mount2/child)],0)
assert json.loads(rebind.stdout) == {'allowed':True,'actualSMB':True}
report={'synthetic':True,'actual_smb':True,'desktop_ui':False,'inflight_disconnect_tested':False,
        'reason':'SMB copy cannot begin because exclusive rename is unsupported',
        'offline_rejected':True,'fake_local_path_rejected':True,'source_hashes_unchanged':True,
        'new_mount_name_identity_rebind':'PASS','user_existing_mount_untouched':True,
        'remaining_test_mount':str(mount2),'cases':records,
        'probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest()}
(p/'evidence/smb-remount-v1.json').write_text(json.dumps(report,ensure_ascii=False,indent=2))
shutil.copytree(base,p/'evidence/run-logs/smb-remount-v1',ignore=shutil.ignore_patterns('local'))
print(json.dumps({k:v for k,v in report.items() if k!='cases'},ensure_ascii=False,indent=2))
