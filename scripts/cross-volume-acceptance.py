#!/usr/bin/env python3
import pathlib,subprocess,hashlib,json,os,argparse,datetime
parser=argparse.ArgumentParser()
parser.add_argument("--run-name", default="cross-"+datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
parser.add_argument("--mount", required=True, help="Already mounted disposable volume under this project .test-data")
args=parser.parse_args()
if not args.run_name or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_" for c in args.run_name):raise SystemExit("Invalid run name")
project=pathlib.Path(__file__).resolve().parents[1];probe=project/'.build/arm64-apple-macosx/release/ModelShelfProbe'
base=project/'.test-data'/args.run_name;mounted=pathlib.Path(args.mount).resolve()
assert mounted.is_relative_to(project/'.test-data') and mounted.is_dir(),'Mount must be under project .test-data'
assert mounted.stat().st_dev != (project/'.test-data').stat().st_dev,'Refusing plain local directory masquerading as a volume'
if base.exists():raise SystemExit('Refuse to overwrite cross-volume fixtures')
base.mkdir();src=base/'source';src.mkdir();dst=mounted/('ModelShelf-synthetic-'+args.run_name);dst.mkdir()
assert src.stat().st_dev != dst.stat().st_dev,'Must be actual distinct volumes'
def hashes(root):
 return {str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in root.rglob('*') if p.is_file()}
model=src/'中文 模型包';(model/'weights').mkdir(parents=True);(model/'empty').mkdir()
for name,data in {'weights/part-01.bin':b'synthetic'*1024*1024,'config.json':b'{}','tokenizer.json':b'{"synthetic":true}','README.md':b'not an inference model'}.items():(model/name).write_bytes(data)
before=hashes(model);rows=[]
for source,target,name in [(src,dst,'outbound'),(dst,src,'inbound')]:
 state=base/(name+'-state');r=subprocess.run([str(probe),'move',str(source),str(target),str(state),model.name],capture_output=True,text=True)
 (base/(name+'.log')).write_text(r.stdout+r.stderr)
 assert r.returncode==0,r.stdout+r.stderr
 assert not (source/model.name).exists();assert hashes(target/model.name)==before;assert not (target/model.name/model.name).exists();assert (target/model.name/'empty').is_dir()
 job=json.loads(next((state/'jobs').glob('*.json')).read_text())
 rows.append({'direction':name,'source_device':source.stat().st_dev,'target_device':target.stat().st_dev,'source_fs':job['source']['volume'],'target_fs':job['destination']['volume'],'state':job['state'],'source_removed':True,'independent_hashes_match':True,'no_double_nesting':True,'copy_seconds':job['copySeconds'],'all_verification_seconds':job['verifySeconds']})
report={'synthetic':True,'real_cross_volume':True,'smb':False,'fixture_root':str(base),'probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest(),'cases':rows};(project/'evidence'/(args.run_name+'.json')).write_text(json.dumps(report,ensure_ascii=False,indent=2));print(json.dumps(report,ensure_ascii=False,indent=2))
