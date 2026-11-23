#!/usr/bin/env python3
"""Replace this machine's private identifiers in text files before committing.

Evidence and logs written by the test and delivery scripts contain absolute
paths and details of the machine they ran on. This replaces, in every tracked
or new text file:

- the login name with `user`;
- the NAS host name and SMB account, when given (environment NAS_HOST,
  NAS_USER), with `my-nas` and `user`;
- this Mac's time zone name with `Local/Zone`, and its UTC offsets at the end
  of ISO times (`…T14:03:00+HH:MM`) with nothing;
- the per-user temporary folder id (`/var/folders/ab/…`) with `xx/user-temp`;
- the mount lines that other installed iOS apps add to mount listings;
- this Mac's processor name with `Apple Silicon`.

Nothing here names a private value: everything is read from this machine when
the script runs. Vendor/ is left untouched because its files are hash-locked.
Commit afterwards with `TZ=UTC git commit …` so that the commit time does not
carry the local offset either.
"""
import datetime, getpass, os, pathlib, re, subprocess

root = pathlib.Path(__file__).resolve().parents[1]
subs = [(re.compile(re.escape(getpass.getuser()).encode()), b'user')]
if os.environ.get('NAS_HOST'):
    subs.append((re.compile(re.escape(os.environ['NAS_HOST']).encode(), re.I), b'my-nas'))
if os.environ.get('NAS_USER'):
    subs.append((re.compile(re.escape(os.environ['NAS_USER']).encode() + b'@'), b'user@'))

# Time zone: its name, and its offsets in winter and summer of this year.
zone = os.path.realpath('/etc/localtime').split('/zoneinfo/')[-1]
if '/' in zone:
    subs.append((re.compile(re.escape(zone).encode()), b'Local/Zone'))
offsets = set()
for month in (1, 7):
    moment = datetime.datetime(datetime.date.today().year, month, 15, 12).astimezone()
    seconds = int(moment.utcoffset().total_seconds())
    if seconds:
        sign = '+' if seconds > 0 else '-'
        hours, minutes = divmod(abs(seconds) // 60, 60)
        offsets.add(f'{sign}{hours:02d}:{minutes:02d}')
for offset in offsets:
    colon = re.escape(offset).encode()
    plain = re.escape(offset.replace(':', '')).encode()
    subs.append((re.compile(rb'(\d{2}:\d{2}(?::\d{2})?(?:\.\d+)?)' + colon + rb'(?![\d:])'), rb'\1'))
    subs.append((re.compile(rb'(\d{2}:\d{2}:\d{2}) ' + plain + rb'(?!\d)'), rb'\1'))

# The per-user temporary folder.
subs.append((re.compile(rb'/var/folders/[A-Za-z0-9_+]{2}/[A-Za-z0-9_+]{8,}'), b'/var/folders/xx/user-temp'))
# Mount listings name the iOS apps installed on this Mac.
subs.append((re.compile(rb'[^\n]*/Applications/(?!Xcode)[^/\n]+\.app/Wrapper[^\n]*\n'), b''))
# The processor model.
try:
    chip = subprocess.run(['sysctl', '-n', 'machdep.cpu.brand_string'], capture_output=True, text=True).stdout.strip()
    if chip.startswith('Apple M'):
        subs.append((re.compile(re.escape(chip).encode()), b'Apple Silicon'))
except OSError:
    pass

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
