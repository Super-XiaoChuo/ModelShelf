#!/usr/bin/env python3
"""Replace this machine's private identifiers in text files before committing.

Evidence and logs written by the test and delivery scripts contain absolute
paths. This replaces the login name with `user`, and, when given, the NAS host
name and SMB account (environment NAS_HOST, NAS_USER) with `my-nas` and `user`.
Vendor/ is left untouched because its files are hash-locked.
"""
import getpass, os, pathlib, re, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
subs = [(re.compile(re.escape(getpass.getuser()).encode()), b'user')]
if os.environ.get('NAS_HOST'):
    subs.append((re.compile(re.escape(os.environ['NAS_HOST']).encode(), re.I), b'my-nas'))
if os.environ.get('NAS_USER'):
    subs.append((re.compile(re.escape(os.environ['NAS_USER']).encode() + b'@'), b'user@'))
listed = subprocess.run(['git', 'ls-files', '-co', '--exclude-standard', '-z'], cwd=root, capture_output=True, check=True).stdout
changed = 0
for name in filter(None, listed.split(b'\0')):
    path = root / name.decode()
    if name.startswith(b'Vendor/') or path.is_symlink() or not path.is_file():
        continue
    data = path.read_bytes()
    if b'\0' in data[:8192]:
        continue
    new = data
    for pattern, replacement in subs:
        new = pattern.sub(replacement, new)
    if new != data:
        path.write_bytes(new)
        changed += 1
print(f'{changed} files changed')
