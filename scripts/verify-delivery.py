#!/usr/bin/env python3
"""Verify exact 0.11.0 install/source archives; does not open desktop windows."""
import os
import argparse
import hashlib
import json
import pathlib
import plistlib
import re
import stat
import subprocess
import time
import zipfile

VERSION = '0.11.0'
# Early experiments are not published; none may be in the source archive.
EXPERIMENT_DIRS = []
project = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--run-name', default='')
args = parser.parse_args()
if args.run_name and not re.fullmatch(r'[a-z0-9-]+', args.run_name):
    raise SystemExit('run-name must contain only lowercase letters, digits and hyphens')
suffix = '-' + args.run_name if args.run_name else ''
install = project / ('.test-data/install-check' + suffix)
source = project / ('.test-data/source-install-check' + suffix)
if install.exists() or source.exists():
    raise SystemExit('Existing install checks preserved; use new paths for another run')
install.mkdir(parents=True)
source.mkdir()
records = []


def run(argv, cwd=project):
    result = subprocess.run(argv, cwd=cwd, capture_output=True, text=True)
    records.append({'command': argv, 'cwd': str(cwd), 'exit_code': result.returncode,
                    'stdout': result.stdout, 'stderr': result.stderr})
    (project / ('evidence/delivery-command-log'+suffix+'.json')).write_text(
        json.dumps(records, ensure_ascii=False, indent=2))
    if result.returncode:
        raise SystemExit(result.stdout + result.stderr)
    return result


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def inspect_zip(path):
    require(path.is_file() and not path.is_symlink(), 'Missing/unsafe release archive: ' + str(path))
    with zipfile.ZipFile(path) as archive:
        require(archive.testzip() is None, 'ZIP CRC failed: ' + str(path))
        names = set()
        for item in archive.infolist():
            relative = pathlib.PurePosixPath(item.filename)
            require(not relative.is_absolute() and '..' not in relative.parts and '\\' not in item.filename
                    and not stat.S_ISLNK(item.external_attr >> 16), 'Unsafe ZIP member: ' + item.filename)
            require(item.filename not in names, 'Duplicate ZIP member: ' + item.filename)
            names.add(item.filename)
        return names


install_archive = project/f'dist/ModelShelf-{VERSION}-arm64.zip'
source_archive = project/f'dist/ModelShelf-{VERSION}-source.zip'
inspect_zip(install_archive)
source_names = inspect_zip(source_archive)
expected_artifacts = {install_archive.name, source_archive.name, 'SOURCE_MANIFEST.json'}
checksums = {}
for line in (project/'dist/SHA256SUMS.txt').read_text().splitlines():
    digest, name = line.split(maxsplit=1)
    name = name.strip()
    require(name in expected_artifacts and name not in checksums and re.fullmatch(r'[0-9a-f]{64}', digest),
            'Unexpected release checksum entry')
    require(sha(project/'dist'/name) == digest, 'Release artifact checksum mismatch: ' + name)
    checksums[name] = digest
require(set(checksums) == expected_artifacts, 'Checksum list must cover exactly the ' + VERSION + ' artifacts')
current_vendor = json.loads(run(['python3', 'scripts/package-source.py', '--verify-vendor-only']).stdout)
run(['ditto', '-x', '-k', str(install_archive), str(install)])
app = install/'ModelShelf.app'
run(['codesign', '--verify', '--deep', '--strict', '--verbose=2', str(app)])
run(['codesign', '-dv', '--verbose=2', str(app)])
architecture = run(['file', str(app/'Contents/MacOS/ModelShelf')])
require('arm64' in architecture.stdout, 'Installed app is not arm64')
plist = plistlib.loads((app/'Contents/Info.plist').read_bytes())
require(plist.get('CFBundleShortVersionString') == VERSION, 'Installed app version mismatch')
binary_hash = sha(app/'Contents/MacOS/ModelShelf')
require(binary_hash == sha(project/'dist/ModelShelf.app/Contents/MacOS/ModelShelf'), 'Installed app binary mismatch')
require((install/'INSTALL.txt').read_bytes() == (project/'docs/INSTALL.txt').read_bytes(), 'Install instructions mismatch')
# The `modelshelf` command for the command line and AI tools.
helper = app/'Contents/Helpers/modelshelf'
require(helper.is_file() and not helper.is_symlink() and os.access(helper, os.X_OK), 'Command-line helper missing')
require('arm64' in run(['file', str(helper)]).stdout, 'Command-line helper is not arm64')
run(['codesign', '--verify', '--strict', str(helper)])
helper_hash = sha(helper)
require(helper_hash == sha(project/'dist/ModelShelf.app/Contents/Helpers/modelshelf'), 'Installed helper mismatch')
require(run([str(helper), '--version']).stdout.strip() == 'modelshelf ' + VERSION, 'Command-line helper version mismatch')
require(not (app/'Contents/MacOS/modelshelf').exists() or (app/'Contents/MacOS/modelshelf').samefile(app/'Contents/MacOS/ModelShelf'), 'Unexpected file next to the app binary')
license_files = {
    'libsmb2-COPYING.txt': 'Vendor/libsmb2/COPYING',
    'LICENCE-LGPL-2.1.txt': 'Vendor/libsmb2/LICENCE-LGPL-2.1.txt',
    'THIRD_PARTY_NOTICES.md': 'LICENSES.md',
    'libsmb2-SOURCE_LOCK.json': 'Vendor/libsmb2/SOURCE_LOCK.json',
}
for bundled, original in license_files.items():
    require(sha(app/'Contents/Resources/ThirdParty'/bundled) == sha(project/original), 'Bundled license/source lock mismatch: ' + bundled)
run(['ditto', '-x', '-k', str(source_archive), str(source)])
checkout = source/'ModelShelf'
manifest = json.loads((checkout/'SOURCE_MANIFEST.json').read_text())
require(manifest.get('version') == VERSION, 'Source manifest version mismatch')
require((checkout/'SOURCE_MANIFEST.json').read_bytes() == (project/'dist/SOURCE_MANIFEST.json').read_bytes(), 'Source manifest differs from release manifest')
paths = set()
for entry in manifest['files']:
    relative = pathlib.PurePosixPath(entry['path'])
    require(not relative.is_absolute() and '..' not in relative.parts and str(relative) == entry['path'], 'Unsafe source manifest entry')
    require(entry['path'] not in paths, 'Duplicate source manifest path')
    paths.add(entry['path'])
    path = checkout/entry['path']
    require(path.is_file() and not path.is_symlink() and path.stat().st_size == entry['size'] and sha(path) == entry['sha256'], 'Extracted source hash mismatch: ' + entry['path'])
require(source_names == {'ModelShelf/'+p for p in paths} | {'ModelShelf/SOURCE_MANIFEST.json'}, 'Source archive has missing or unmanifested files')
for directory in EXPERIMENT_DIRS:
    require(any(p.startswith(directory + '/') for p in paths), 'Required verification harness omitted: ' + directory)
require(all(not p.startswith('experiments/') or any(p.startswith(d + '/') for d in EXPERIMENT_DIRS)
            for p in paths), 'Unlisted experiments included')
require(all('__pycache__' not in pathlib.PurePosixPath(p).parts and not p.endswith('.pyc')
            for p in paths), 'Python cache included')
source_hashes = {str(p.relative_to(project)): sha(p) for folder in ['Sources', 'Vendor'] + EXPERIMENT_DIRS
                 for p in (project/folder).rglob('*') if p.is_file() and '__pycache__' not in p.parts and p.suffix != '.pyc'}
require(all(sha(checkout/p) == digest for p, digest in source_hashes.items()), 'Source archive does not match current production/vendor inputs')
extracted_vendor = json.loads(run(['python3', 'scripts/package-source.py', '--verify-vendor-only'], cwd=checkout).stdout)
require(extracted_vendor == current_vendor, 'Extracted vendor verification differs')
start = time.monotonic()
rebuilt = run(['/bin/zsh', './scripts/build-macos.sh'], cwd=checkout)
(project/('evidence/source-clean-build'+suffix+'.log')).write_text(rebuilt.stdout+rebuilt.stderr)
run(['codesign','--verify','--deep','--strict',str(checkout/'dist/ModelShelf.app')])
rebuilt_plist = plistlib.loads((checkout/'dist/ModelShelf.app/Contents/Info.plist').read_bytes())
require(rebuilt_plist.get('CFBundleShortVersionString') == VERSION, 'Clean build version mismatch')
report = {
    'status': 'PASS', 'version': VERSION,
    'scope': 'exact release ZIP extraction, source/vendor SHA-256, complete licenses, offline clean build, architecture and signature only',
    'desktop_open_verified': False, 'ui_or_smb_verified': False,
    'installed_check_path': str(app), 'source_check_path': str(checkout),
    'source_files_in_archive': len(manifest['files']), 'clean_source_build_seconds': time.monotonic()-start,
    'app_binary_sha256': binary_hash, 'rebuilt_app_binary_sha256': sha(checkout/'dist/ModelShelf.app/Contents/MacOS/ModelShelf'),
    'helper_sha256': helper_hash, 'rebuilt_helper_sha256': sha(checkout/'dist/ModelShelf.app/Contents/Helpers/modelshelf'),
    'probe_sha256': sha(project/'.build/arm64-apple-macosx/release/ModelShelfProbe'),
    'source_code_sha256': source_hashes, 'vendor_source_sha256': manifest['vendor']['vendor_source_sha256'],
    'vendor_verification': current_vendor, 'release_archives': checksums,
    'signature': 'ad-hoc; no Developer ID; not notarized',
    'instructions_in_install_zip': True, 'complete_lgpl_and_notices_in_app': True,
    'source_clean_build_log': 'source-clean-build'+suffix+'.log'
}
(project/('evidence/delivery-verification'+suffix+'.json')).write_text(json.dumps(report, ensure_ascii=False, indent=2))
print(json.dumps({k:v for k,v in report.items() if k not in {'source_code_sha256', 'vendor_source_sha256'}}, ensure_ascii=False, indent=2))
