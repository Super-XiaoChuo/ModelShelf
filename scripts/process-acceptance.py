#!/usr/bin/env python3
"""Real process death/restart acceptance; all data synthetic and confined to .test-data."""
import pathlib, subprocess, json, hashlib, time, os, argparse, datetime
parser=argparse.ArgumentParser()
parser.add_argument("--run-name", default="process-"+datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
args=parser.parse_args()
if not args.run_name or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_" for c in args.run_name):raise SystemExit("Invalid run name")
project=pathlib.Path(__file__).resolve().parents[1]
probe=project/'.build/arm64-apple-macosx/release/ModelShelfProbe'
base=project/'.test-data'/args.run_name
if base.exists():raise SystemExit('Refuse to overwrite existing process fixture')
base.mkdir(parents=True)
def digest(root):
 return {str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in root.rglob('*') if p.is_file()}
report={'synthetic':True,'ui_test':False,'fixture_root':str(base),'probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest(),'cases':[]}
for event in ['copyChunk','afterFile','afterPublishBeforePersist','afterPublish','afterCleanupMember']:
 case=base/event;src=case/'source';dst=case/'destination';state=case/'state';src.mkdir(parents=True);dst.mkdir();model=src/'Model';model.mkdir();(model/'nested').mkdir()
 for name,data in {'config.json':b'{}','nested/weights.bin':bytes(range(256))*32768,'tokenizer.json':b'{"synthetic":true}'}.items():(model/name).write_bytes(data)
 before=digest(model)
 killed=subprocess.run([str(probe),'move',str(src),str(dst),str(state),'Model','--crash',event],text=True,capture_output=True)
 (case/'crash.log').write_text(killed.stdout+killed.stderr)
 jobs=list((state/'jobs').glob('*.json'));assert len(jobs)==1
 durable=json.loads(jobs[0].read_text());published=(dst/'Model').exists()
 if published:assert digest(dst/'Model')==before
 if event in ['copyChunk','afterFile']:assert digest(model)==before
 resumed=subprocess.run([str(probe),'recover',str(state)],text=True,capture_output=True)
 (case/'recovery.log').write_text(resumed.stdout+resumed.stderr)
 assert killed.returncode==99,(event,killed.returncode,killed.stderr)
 assert resumed.returncode==0,(event,resumed.stderr,resumed.stdout)
 assert not model.exists() and digest(dst/'Model')==before
 completed=json.loads(jobs[0].read_text());assert completed['state']=='completed'
 report['cases'].append({'event':event,'crash_exit':killed.returncode,'recovery_exit':resumed.returncode,'durable_state_at_crash':durable['state'],'durable_published_at_crash':durable['published'],'actual_target_at_crash':published,'all_hashes_match':True,'source_removed_after_recovery':True,'reused_files':completed['reused'],'status':'PASS'})
(project/'evidence'/(args.run_name+'.json')).write_text(json.dumps(report,ensure_ascii=False,indent=2))
print(json.dumps(report,ensure_ascii=False,indent=2))
