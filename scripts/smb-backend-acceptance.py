#!/usr/bin/env python3
"""Real SMB tests, only within an explicitly named new synthetic test directory."""
import argparse, pathlib, subprocess, json, hashlib, shutil
p=argparse.ArgumentParser();p.add_argument('--remote',required=True);p.add_argument('--run-name',required=True);args=p.parse_args()
project=pathlib.Path(__file__).resolve().parents[1]
remote=pathlib.Path(args.remote);base=project/'.test-data'/args.run_name
assert args.run_name and '/' not in args.run_name and '..' not in args.run_name
assert remote.parent==pathlib.Path('/Volumes/Share') and remote.name.startswith('ModelShelf-Synthetic-')
assert ' on /Volumes/Share (smbfs,' in subprocess.check_output(['/sbin/mount'],text=True)
assert not remote.exists() and not base.exists()
remote.mkdir();base.mkdir();local=base/'local';local.mkdir()
shutil.copytree(project/'.test-data/smb-ui-v1/local/03-MLX 完整目录',local/'MLX-Package')
probe=project/'.build/arm64-apple-macosx/release/ModelShelfProbe'
def hashes(root):
 return {str(f.relative_to(root)):hashlib.sha256(f.read_bytes()).hexdigest() for f in root.rglob('*') if f.is_file()}
expected=hashes(local/'MLX-Package');rows=[]
for source,dest,name in [(local,remote,'outbound'),(remote,local,'inbound')]:
 result=subprocess.run([str(probe),'move',str(source),str(dest),str(base/(name+'-state')),'MLX-Package'],text=True,capture_output=True)
 (base/(name+'.log')).write_text(result.stdout+result.stderr)
 row={'direction':name,'returncode':result.returncode,'source':str(source),'destination':str(dest),'stdout':result.stdout,'stderr':result.stderr}
 rows.append(row)
 if result.returncode:break
 row['all_hashes_match']=hashes(dest/'MLX-Package')==expected
 row['source_removed']=not (source/'MLX-Package').exists()
 row['no_double_nesting']=not (dest/'MLX-Package'/'MLX-Package').exists()
 row['status']='PASS' if all(row[k] for k in ['all_hashes_match','source_removed','no_double_nesting']) else 'FAIL'
report={'synthetic':True,'actual_smb':True,'ui_drag_test':False,'share':'//my-nas.local/Share','probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest(),'cases':rows}
(project/'evidence'/(args.run_name+'.json')).write_text(json.dumps(report,ensure_ascii=False,indent=2));print(json.dumps(report,ensure_ascii=False,indent=2))
