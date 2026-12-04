#!/usr/bin/env python3
"""Package complete relinkable source; --verify-vendor-only performs no packaging."""
import argparse
import hashlib
import json
import os
import pathlib
import re
import tempfile
import zipfile

VERSION = '0.10.1'
PROJECT = pathlib.Path(__file__).resolve().parents[1]
# Test records (evidence/) and early experiments stay on the developer's
# machine; they are not part of the published source.
SOURCE_DIRS = ['Sources', 'Tests', 'scripts', 'docs', 'Vendor', 'Resources', 'integrations', '.claude-plugin']
ROOT_FILES = ['Package.swift', 'Dependency.lock.json', 'README.md', 'README.zh-CN.md', 'CHANGELOG.md', 'LICENSE', 'LICENSES.md', '.gitignore']


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked_file(path):
    relative = path.relative_to(PROJECT)
    current = PROJECT
    for part in relative.parts:
        current /= part
        if current.is_symlink():
            raise ValueError('Refusing symlink: ' + str(relative))
    if not path.is_file():
        raise ValueError('Required regular file missing: ' + str(relative))
    return path


def verify_vendor():
    vendor = PROJECT / 'Vendor/libsmb2'
    lock_path = checked_file(vendor / 'SOURCE_LOCK.json')
    lock = json.loads(lock_path.read_text())
    if lock.get('source_binding') != 'LOCAL_WORKTREE_HASHED' or lock.get('requested_revision_verified') is not False:
        raise ValueError('Unexpected vendored source provenance; review the explicit lock')
    records = lock.get('files', [])
    expected = {}
    for record in records:
        relative = pathlib.PurePosixPath(record['path'])
        if relative.is_absolute() or '..' in relative.parts or str(relative) != record['path']:
            raise ValueError('Unsafe vendor manifest path')
        name = str(relative)
        if name in expected:
            raise ValueError('Duplicate vendor manifest path: ' + name)
        path = checked_file(vendor / name)
        if path.stat().st_size != record['bytes'] or sha(path) != record['sha256']:
            raise ValueError('Vendor source hash/size mismatch: ' + name)
        expected[name] = record['sha256']
    required = {'COPYING', 'LICENCE-LGPL-2.1.txt'}
    if not required <= expected.keys():
        raise ValueError('Complete LGPL notice/text must be present in SOURCE_LOCK.json')
    actual_sources = {str(p.relative_to(vendor)) for folder in ['lib', 'include']
                      for p in (vendor/folder).rglob('*') if p.suffix in {'.c', '.h'} and p.is_file()}
    locked_sources = {p for p in expected if pathlib.PurePosixPath(p).suffix in {'.c', '.h'}}
    if actual_sources != locked_sources:
        raise ValueError('Unrecorded or missing vendor C/header input')
    # This project has no network-resolved SwiftPM dependencies. Refuse a new
    # external dependency until its separate offline build policy is reviewed.
    dependency = json.loads(checked_file(PROJECT/'Dependency.lock.json').read_text())
    if dependency.get('version') != VERSION or dependency.get('external_packages') != []:
        raise ValueError('Release version/external dependency lock mismatch')
    if re.search(r'\.package\s*\(', checked_file(PROJECT/'Package.swift').read_text()):
        raise ValueError('Network/package declarations are not permitted in this offline build')
    return {'version': VERSION, 'source_binding': lock['source_binding'],
            'requested_revision_verified': False, 'vendor_files_verified': len(expected),
            'vendor_lock_sha256': sha(lock_path), 'vendor_source_sha256': expected,
            'network_resolution': False}


def collect_files():
    files = set()
    for directory in SOURCE_DIRS:
        root = PROJECT / directory
        if not root.is_dir() or root.is_symlink():
            raise ValueError('Missing or unsafe source directory: ' + directory)
        for path in root.rglob('*'):
            if '__pycache__' in path.parts or path.suffix == '.pyc':
                continue
            if path.is_symlink():
                raise ValueError('Refusing symlink in source archive: ' + str(path))
            if path.is_file():
                files.add(checked_file(path))
    for name in ROOT_FILES:
        files.add(checked_file(PROJECT / name))
    return sorted(files)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--verify-vendor-only', action='store_true')
    args = parser.parse_args()
    vendor = verify_vendor()
    if args.verify_vendor_only:
        print(json.dumps({k: v for k, v in vendor.items() if k != 'vendor_source_sha256'}, indent=2))
        return
    output = PROJECT / 'dist'
    output.mkdir(exist_ok=True)
    install = checked_file(output / f'ModelShelf-{VERSION}-arm64.zip')
    files = collect_files()
    entries = [{'path': str(p.relative_to(PROJECT)), 'size': p.stat().st_size, 'sha256': sha(p)} for p in files]
    manifest = json.dumps({'version': VERSION, 'vendor': vendor, 'files': entries}, ensure_ascii=False, indent=2).encode()
    archive = output / f'ModelShelf-{VERSION}-source.zip'
    descriptor, temporary_name = tempfile.mkstemp(prefix='source-package-', suffix='.zip', dir=output)
    os.close(descriptor)
    temporary = pathlib.Path(temporary_name)
    try:
        with zipfile.ZipFile(temporary, 'w', compression=zipfile.ZIP_DEFLATED) as z:
            for path in files:
                z.write(path, 'ModelShelf/' + str(path.relative_to(PROJECT)))
            z.writestr('ModelShelf/SOURCE_MANIFEST.json', manifest)
        with zipfile.ZipFile(temporary) as z:
            if z.testzip() is not None:
                raise ValueError('Corrupt source archive')
            for entry in entries:
                data = z.read('ModelShelf/' + entry['path'])
                if len(data) != entry['size'] or hashlib.sha256(data).hexdigest() != entry['sha256']:
                    raise ValueError('Source changed during packaging: ' + entry['path'])
        temporary.replace(archive)
        (output / 'SOURCE_MANIFEST.json').write_bytes(manifest)
    finally:
        temporary.unlink(missing_ok=True)
    artifacts = [install.name, archive.name, 'SOURCE_MANIFEST.json']
    (output / 'SHA256SUMS.txt').write_text(''.join(sha(output/name) + '  ' + name + '\n' for name in artifacts))
    print(json.dumps({'source_archive': str(archive), 'source_files': len(entries), 'version': VERSION,
        'bytes': archive.stat().st_size, 'zip_crc_and_sha256_verified': True,
        'vendor_files_verified': vendor['vendor_files_verified'], 'includes_relinkable_vendor_source': True}, indent=2))


if __name__ == '__main__':
    main()
