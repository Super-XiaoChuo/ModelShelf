# Runtime dependencies and license notes

ModelShelf's own source code is released under the PolyForm Noncommercial License 1.0.0, see `LICENSE` in the root folder: it is free for personal and non-commercial use; commercial use needs a separate license from the author. Below are the license notes for the bundled dependency libsmb2, which is not covered by that license.

ModelShelf 0.1.6 uses the in-project C dependency libsmb2 and uses no third-party SwiftPM packages resolved over the network. This development delivery provides the complete app source code, the source code of the dependency actually used, input hashes, build scripts and relinking instructions; it has not been released publicly, and the ModelShelf project as a whole has not been switched to the LGPL license. The installer package contains no real models, no weights/configurations of others, no Swift compiler and no Python runtime. Synthetic fixtures are used only to verify file and protocol behavior, with no claim to verify model inference.

## libsmb2

- Path: `Vendor/libsmb2`. The main copyright belongs to Ronnie Sahlberg and the contributors named in each source file, including Primary Data Inc. and others.
- The license basis of `lib` and `include` is **LGPL 2.1 or any later version**; for details see `Vendor/libsmb2/COPYING`, and for the full text `Vendor/libsmb2/LICENCE-LGPL-2.1.txt`. The original copyright, license and supplementary notices of each file are all kept.
- The actual delivery source is the libsmb2 **local working tree files** from another local project, with pre-existing modifications. The exact boundary is the per-file byte count and SHA-256 in `Vendor/libsmb2/SOURCE_LOCK.json`; `source_binding` is `LOCAL_WORKTREE_HASHED`.
- The requested revision `d23682238913fb822bdc6229639d9f570a5bc5d1` **was not verified locally**; `requested_revision_verified` is `false`. The upstream attribution in the lock file only states the origin and does not pass this build off as an exact checkout of that commit.
- The released app statically links the actual library source through SwiftPM's `CLibsmb2` target. The complete source ZIP contains the `Sources`, `Vendor`, `Package.swift` and scripts needed to build the app, so the recipient can replace/modify the library and then recompile and relink. The delivery adds no restriction forbidding reverse engineering for debugging a modified library.
- `Sources/CSMBTransport` is ModelShelf's bridge layer; its identity and recovery rules are in its `IDENTITY_CONTRACT.md`. The test-server build script fixes the server-side preauth reply lifetime only in a temporary copy inside the project; this test-server patch does not change the locked production client library.

The app's `Contents/Resources/ThirdParty` contains the original COPYING, the full LGPL text, this attribution note and the actual dependency SOURCE_LOCK. The version in the source ZIP matches the app; when only the app is delivered, the source ZIP of the same version should be provided with it.

### Supplementary attributions inside the library

`lib/md4c.c` uses the **RSA Data Security, Inc. MD4 Message-Digest Algorithm**; its original notice is below; the full notices of the original file and the related header files are still in the source package:

> Copyright (C) 1990-2, RSA Data Security, Inc. All rights reserved.
>
> License to copy and use this software is granted provided that it is identified as the "RSA Data Security, Inc. MD4 Message-Digest Algorithm" in all material mentioning or referencing this software or this function.
>
> License is also granted to make and use derivative works provided that such works are identified as "derived from the RSA Data Security, Inc. MD4 Message-Digest Algorithm" in all material mentioning or referencing the derived work.
>
> RSA Data Security, Inc. makes no representations concerning either the merchantability of this software or the suitability of this software for any particular purpose. It is provided "as is" without express or implied warranty of any kind.
>
> These notices must be retained in any copies of any part of this documentation and/or software.

`lib/md5.c` states that the implementation was written by Colin Plumb in 1993 and is in the public domain, and keeps Ian Jackson's notes on his changes. The SHA/HMAC implementation keeps its RFC 4634 origin notes; for the license and attribution of the other library files, the original notices kept in each file apply.

## Offline build and relinking after changing the library

With Xcode/Command Line Tools already installed, unzip the source ZIP of the same version and run in the `ModelShelf` folder:

```sh
/bin/zsh scripts/build-macos.sh
```

This command first verifies all locked C/header inputs and the license texts, then builds the arm64 App. SwiftPM automatic resolution and remote updates are disabled; there is no installer or network download step. The generated `dist/ModelShelf.app` is signed ad-hoc, without Developer ID signing or notarization.

To use your own modified libsmb2, first change the `Vendor/libsmb2` source, then update your own local lock file yourself. The example below only updates the actual byte counts/hashes of existing lock entries; adding/deleting source files requires adjusting the entry list as well, and the build check rejects anything left out:

```sh
python3 - <<'PY'
import hashlib, json
from pathlib import Path
root = Path('Vendor/libsmb2')
path = root / 'SOURCE_LOCK.json'
lock = json.loads(path.read_text())
for entry in lock['files']:
    data = (root / entry['path']).read_bytes()
    entry['bytes'] = len(data)
    entry['sha256'] = hashlib.sha256(data).hexdigest()
lock['source_binding'] = 'LOCAL_WORKTREE_HASHED'
lock['requested_revision_verified'] = False
lock['recipient_modified'] = True
lock['license_sha256'] = hashlib.sha256((root / 'COPYING').read_bytes()).hexdigest()
path.write_text(json.dumps(lock, indent=2) + '\n')
PY
/bin/zsh scripts/build-macos.sh
```

This is how to rebuild the app with the modified library; the new hashes are not passed off as the originally delivered acceptance version. A rebuilt library or app needs its behavior verified again.

## System components

AppKit, Foundation, CryptoKit, Darwin/POSIX and the Apple platform cryptography components come from the existing Apple system SDK/system libraries. This delivery does not copy the Apple SDK, Xcode or macOS frameworks. Build tools and system frameworks are used under the licenses the user already has. Test scripts use the Python standard library.

The dependency boundary is in `Dependency.lock.json`. There are currently no external SwiftPM packages, so no `Package.resolved` is faked; the vendored C source is governed by a separate SOURCE_LOCK.
