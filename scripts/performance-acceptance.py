#!/usr/bin/env python3
"""Real sequential I/O; no inference, NAS or bandwidth certification. Does not simulate progress."""
import pathlib,subprocess,json,hashlib,time,os,re,resource,argparse,datetime
parser=argparse.ArgumentParser()
parser.add_argument("--run-name", default="performance-"+datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
parser.add_argument("--large-file", required=True, help="Synthetic input created under project .test-data")
args=parser.parse_args()
if not args.run_name or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_" for c in args.run_name):raise SystemExit("Invalid run name")
project=pathlib.Path(__file__).resolve().parents[1];probe=project/'.build/arm64-apple-macosx/release/ModelShelfProbe'
base=project/'.test-data'/args.run_name
if base.exists():raise SystemExit('Refuse to overwrite performance fixtures')
base.mkdir();src=base/'source';dst=base/'destination';(src/'Large').mkdir(parents=True);dst.mkdir()
original=pathlib.Path(args.large_file).resolve();file=src/'Large'/'large.bin'
assert original.is_relative_to(project/'.test-data') and original.is_file(),'Input must be a synthetic fixture under project .test-data'
def sequential_copy(source,target,with_hash=False):
 start=time.monotonic();hasher=hashlib.sha256() if with_hash else None
 with source.open('rb') as i,target.open('xb') as o:
  while b:=i.read(4*1024*1024):
   o.write(b)
   if hasher is not None:hasher.update(b)
  o.flush();os.fsync(o.fileno())
 return time.monotonic()-start
def sha(path):
 h=hashlib.sha256()
 with path.open('rb') as f:
  while b:=f.read(4*1024*1024):h.update(b)
 return h.hexdigest()
sequential_copy(original,file);size=file.stat().st_size;digest=sha(file)
baseline=dst/'baseline.bin';baseline_seconds=sequential_copy(file,baseline);assert sha(baseline)==digest;baseline.unlink()
hash_start=time.monotonic();assert sha(file)==digest;standalone_hash_seconds=time.monotonic()-hash_start
baseline_hash_seconds=sequential_copy(file,baseline,with_hash=True);assert sha(baseline)==digest;baseline.unlink()
(base/'baseline.json').write_text(json.dumps({'seconds':baseline_seconds,'size':size,'sha256':digest}))
state=base/'state';start=time.monotonic();r=subprocess.run([str(probe),'move',str(src),str(dst),str(state),'Large'],capture_output=True,text=True);elapsed=time.monotonic()-start
(base/'engine-stdout.log').write_text(r.stdout);(base/'engine-resource.log').write_text(r.stderr)
assert r.returncode==0,r.stderr+r.stdout
job=json.loads(next((state/'jobs').glob('*.json')).read_text());assert job['state']=='completed';assert not file.exists();assert sha(dst/'Large'/'large.bin')==digest
rss=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
report={'fixture_root':str(base),'probe_sha256':hashlib.sha256(probe.read_bytes()).hexdigest(),'synthetic':True,'inference_test':False,'smb':False,'ui_response_test':False,'storage':'Both directories on Mac internal APFS; warm filesystem cache; no claim of raw device/network bandwidth','block_bytes':4*1024*1024,'size_bytes':size,'baseline_copy_fsync_seconds':baseline_seconds,'baseline_copy_sha256_fsync_seconds':baseline_hash_seconds,'standalone_source_sha256_seconds':standalone_hash_seconds,'engine_copy_fsync_and_source_hash_seconds':job['copySeconds'],'engine_all_independent_hash_seconds':job['verifySeconds'],'engine_total_wall_seconds':elapsed,'engine_copy_MiB_per_second':size/job['copySeconds']/2**20,'baseline_MiB_per_second':size/baseline_seconds/2**20,'copy_ratio_engine_to_baseline':job['copySeconds']/baseline_seconds,'copy_ratio_engine_to_hashing_baseline':job['copySeconds']/baseline_hash_seconds,'maximum_resident_bytes':rss,'independent_sha256_match':True,'source_removed':True,'status':'PASS'}
(project/'evidence'/(args.run_name+'.json')).write_text(json.dumps(report,indent=2));print(json.dumps(report,indent=2))
