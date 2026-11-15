#!/usr/bin/env python3
"""Synthetic filesystem layouts, NOT inference models. Never edits an existing test root."""
import argparse, pathlib, struct, json, hashlib, os, time
parser=argparse.ArgumentParser();parser.add_argument('root');parser.add_argument('--large-mib',type=int,default=0);parser.add_argument('--cards',type=int,default=0);args=parser.parse_args()
base=pathlib.Path(args.root).resolve()
project=pathlib.Path(__file__).resolve().parents[1]
if not base.is_relative_to(project/'.test-data'):raise SystemExit('Fixture root must be inside this project .test-data')
if args.large_mib < 0 or args.cards < 0:raise SystemExit('Fixture sizes must be nonnegative')
if base.exists(): raise SystemExit('Refusing to overwrite existing fixture root')
local=base/'local';remote=base/'remote';local.mkdir(parents=True);remote.mkdir()
def put(path,data):
 path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data);os.utime(path,(1600000000,1600000000))
def string(s): b=s.encode();return struct.pack('<Q',len(b))+b
def gguf(n=None,total=1):
 entries=string('general.name')+struct.pack('<I',8)+string('SYNTHETIC fixture - no inference')
 if n is not None: entries+=string('split.no')+struct.pack('<IH',2,n)+string('split.count')+struct.pack('<IH',2,total)
 data=b'GGUF'+struct.pack('<IQQ',3,0,1 if n is None else 3)+entries
 return data+b'\0'*((-len(data))%32)
put(local/'01-单个模型.gguf',gguf())
for n in range(1,6):put(local/f'02-Q4-模型-{n:05d}-of-00005.gguf',gguf(n-1,5))
for name,data in {'config.json':b'{"model_type":"synthetic"}','tokenizer.json':b'{"synthetic":true}','model.safetensors':struct.pack('<Q',2)+b'{}','model.safetensors.index.json':b'{"weight_map":{"fixture.weight":"model.safetensors"}}','README.md':'合成夹具，不是可推理模型。'.encode(),'assets/notes.txt':b'all accessories must move'}.items():put(local/'03-MLX 完整目录'/name,data)
put(local/'04-很长的模型名称用于验证所有卡片保持统一高度以及两行名称省略与成员详情不改变单张卡片的尺寸（合成数据）'/'README.txt',b'synthetic long name')
put(local/'05-缺片示例-00001-of-00005.gguf',gguf(0,5))
put(remote/'NAS-已有文件包'/'README.txt',b'Synthetic local destination, NOT SMB')
put(remote/'NAS-已有文件包'/'nested'/'part.bin',b'all members')
if args.large_mib:
 path=local/'00-大文件传输夹具'/'large.bin';path.parent.mkdir();block=hashlib.sha256(b'ModelShelf synthetic block').digest()*32768
 with path.open('wb') as f:
  for _ in range(args.large_mib):f.write(block)
  f.flush();os.fsync(f.fileno())
 put(path.parent/'README.txt',b'Synthetic deterministic file. No inference, no network benchmark.')
for n in range(args.cards):put(local/f'滚动测试-{n:03d}'/'data.bin',f'synthetic card {n}'.encode())
manifest={}
for path in base.rglob('*'):
 if path.is_file():
  h=hashlib.sha256()
  with path.open('rb') as f:
   while data:=f.read(4*1024*1024):h.update(data)
  manifest[str(path.relative_to(base))]={'size':path.stat().st_size,'sha256':h.hexdigest(),'mtime':path.stat().st_mtime}
(base/'fixture-manifest.json').write_text(json.dumps({'synthetic':True,'inference_validated':False,'files':manifest},ensure_ascii=False,indent=2))
print(base)
