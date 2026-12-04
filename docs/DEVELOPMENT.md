# Development and verification

## Architecture and decisions

The original folder was empty, with no applicable AGENTS.md or existing framework constraints; Xcode/Swift were installed, Go was not. We chose native AppKit + Swift Package, using the system's window, file picker, drag and drop and Trash interfaces. There are no third-party dependencies, network downloads or model inference services. The task goal and P0 did not change.

- `Sources/ModelShelf/`: native window, fixed cards, drag and drop, search, member details and action confirmation. 1440×960 initial content area; main window minimum 1200×780, cards uniformly 160 pt with 12 pt spacing. Real window evidence for 0.1.0 is in evidence/screenshots.json; 0.1.1 uses ShelfStyle, TaskRowView and MemberDetailsView to centralize sizes/font sizes/layout, and actual minimum/default/enlarged, main window edge dragging, 306 cards and APFS transfer regression passed, see UI_REFINEMENT.md.
- `Sources/ModelShelfDesktop/Coordinator.swift`: background scanning, persistent queue, single-task scheduling, interface snapshots and mutual exclusion of operations. An unfinished task locks both the source package and the target package; cancelling a queued task immediately takes it out of the schedulable state; buttons use the latest task record to handle old snapshots.
- `Sources/ModelShelfCore/Scanner.swift`: top-level folders, regular files, standard shards and manually added manifests. Recursively collects all regular members and empty folders; parses bounded GGUF v2/v3 metadata and recognizable weight indexes; outputs specific blocking reasons. Makes a clear distinction between completeness and inference validity.
- `Sources/ModelShelfCore/Transfer.swift`: forces the copy path; does not use a same-volume rename of the source package as a shortcut to success. 4 MiB buffer, SHA-256 computed while reading the source, target verified by an independent read. Only after the task-owned staging folder is published as a complete target is the source cleaned up.
- `Sources/ModelShelfCore/Deletion.swift`: system Trash, confirmed permanent deletion, records of partial failure, staging/Trash restore. A Trash failure has no permanent-delete fallback. Currently, restoring directly from the system Trash is blocked by TCC; restore via Finder was tested for real; real SMB permanent deletion stopped because the volume lacks the capability.
- `Sources/ModelShelfCore/Store.swift`: local JSON configuration and task log; fsync of the temp file, atomic replace, fsync of the actual parent folder; only app records may be replaced, and model publishing may not overwrite.
- `Sources/CSafeFS/`: level-by-level `openat` + `O_NOFOLLOW`, real volume/folder identity, exclusive create, `renameatx_np(RENAME_EXCL)`, restricted member unlink. Root folder enumeration opens its own descriptor to avoid a cursor shared through dup; a failed folder sync after rename/unlink is returned upward.
- `Sources/ModelShelfProbe/`: an executable used only for acceptance; it reuses the production scan/move/delete code, only offers explicit fault-injection entry points, is not installed with the App, and does not replace acceptance through real UI operations.

## State and recovery protocol

`queued → preflight → copying → verifying → publishing → cleaning → completed`; plus `paused / failed / sourceChanged / cancelled / cleanupPending / temporaryCleanupPending`.

Preflight saves all member paths, identities, sizes, mtimes and folder identities. The staging folder is `.modelshelf-incoming/JOB_UUID/payload` under the target root; if the UUID/token ownership check fails, it is not taken over. After the complete content and the exact folder listing pass verification, the publish intent and the payload inode are saved persistently, and then it is published with a no-overwrite rename. On restart, the gap where the rename succeeded but the log was not yet written is recognized; a target with the same name alone is not enough to take over.

Before source cleanup, the whole final target is verified again; before each member is deleted, the matching target content and the source hash/identity are also checked. A source member is first moved into the source library's `.modelshelf-cleanup/JOB_UUID/member-N`, checked again, and then unlinked. Only known source folders that are really empty are deleted; if new content appears, it is kept. Log recovery after a partial cleanup decides again from the real remaining paths, the staging folder and the complete target.

Pausing during copy stops at a read/write boundary, and complete files that were verified can be reused; the current incomplete file is sent again. Cancelling after publishing only stops source cleanup and does not undo the target. copySeconds covers real copying, source SHA-256 and target fsync; verifySeconds adds up all independent re-verifications (including the source/target re-verification during recovery and before source cleanup), not just the first target hash. Speed is computed only from newly copied bytes; the ETA is not guaranteed to be stable.

Besides the path, the NAS root saves the smbfs type, the share source with the user name removed, the mount point and the folder inode. Every operation re-checks the actual mount; an ordinary local folder with the same name cannot pose as the NAS. After a mount point is renamed, it can be chosen again in Settings; only the same share, the same relative path inside the library and the same folder identity can rebind tasks, and resuming still re-checks the real root and members. When the server rebuilds file identities or the share is renamed, both sides are kept and automatic takeover is refused. Real SMB offline, refusing fake paths, changing the mount point and cancelling cleanup have been verified; disconnect during a transfer was not verified, because a safe copy could not be started.

The publish method is chosen by the target volume's capability (`SafeRoot.publishStrategy`). When the volume declares support for `VOL_CAP_INT_RENAME_EXCL`, the whole payload folder is published with one no-overwrite rename. macOS smbfs does not support it (errno 45 measured), and such volumes use "publish by exclusively creating the folder": `mkdirat` exclusively creates the final package folder (EEXIST if it already exists) → the folder identity is stored in the task's `claimStamp` and written to disk → `completeClaimed` moves the verified members in the payload in one by one → only after the whole package is verified again is it marked published. `completeClaimed` can run again: a member that is only in staging or only in the final target is the normal state; if it is in both places or in neither, it stops. Exiting before the claim identity is written to disk leaves an empty folder, which is handled as a name conflict and is not taken over automatically. If the capability query fails because of permissions or I/O, it still stops and does not fall back.

Renames inside task-owned folders (`.part` → member, source member → source cleanup staging, payload member → claimed folder) use `renameOwned`: it uses `RENAME_EXCL` if available, otherwise it does an ordinary rename after confirming the target name does not exist. Single files put back into the user's folders use `renameClaimingFile`: without `RENAME_EXCL`, it first creates a placeholder with `O_CREAT|O_EXCL`, then replaces its own empty placeholder.

The device number (`st_dev`) is only valid within one mount: restarts, system updates, re-plugging and reconnecting a share can all change it (actually seen from macOS 27.0 → 27.2). So nothing saved (configuration, tasks, deletion records, caches) ever compares device numbers: a library's identity is decided by `LibraryRoot.identifies` (type, source, mount point, folder inode, plus the volume UUID for local disks), and files in the library are compared by `Stamp.sameFile`/`sameIdentity` on inode, type, size and modification time. The node name of an external disk (`/dev/diskNsM`) is also assigned when it is connected; when there is a volume UUID, it may change to another node name. This rule holds on the premise that the scanner does not accept other volumes mounted inside the library (compared by device number within the same scan), and that the recursive deletion of a task's staging folder does not go into mount points. Only two stamps read at the same moment may compare device numbers; the "in use" check uses the library root's current device number plus inode.

Two behaviors seen on the real NAS are handled in code: the modification time of a just-written file is overwritten when it is renamed (`keepModified` sets it again at the final path and checks it); the inode is derived from the path and changes after a rename (`Stamp.sameMovedFile` only compares size and type on SMB, and every caller follows it immediately with a SHA-256 comparison).

Unit tests use `SafeRoot.noExclusiveRenamePrefixes` (or the environment variable `MODELSHELF_SIMULATE_NO_EXCL`) to make local APFS folders take the path without `RENAME_EXCL`. Acceptance on a real share uses `scripts/nas-acceptance.py --nas-dir <dedicated ModelShelf-Synthetic-* folder inside the share>`.

The NAS side can save several locations: `Configuration.remoteLocations` is the saved list, and `remote` is the one currently shown that receives new moves; `Coordinator.selectRemote` / `removeRemote` switch and remove. Task records carry their own source and target roots, so switching locations does not affect existing tasks.

Coordinator first persists the cancel intent as temporaryCleanupPending; initialization keeps that state, and the Continue button only runs the cleanup. The binding rules after choosing the same SMB root again also apply to cancelling. A task's sourceSide saves the direction at creation; for old logs it is only inferred when the endpoints match, so that changing libraries does not reverse the historical direction.

The app's main thread only handles the UI and small task record commits; scanning/hashing/copying/deleting happen in the background. The source library should hold existing models that no other program writes to; we do not promise to withstand all malicious concurrent external writes, system power loss, or a NAS that does not honor persistence semantics.

## Build and ordinary tests

```sh
./scripts/build-macos.sh
./scripts/test.sh          # needs Xcode installed (XCTest); the script picks it automatically
python3 scripts/package-source.py
python3 scripts/verify-delivery.py --run-name new-check
```

verify-delivery unzips, verifies SHA and signature, and does a clean build from source under new `.test-data/install-check-<run-name>` / `.test-data/source-install-check-<run-name>` folders; it does not claim to have opened a desktop window. Existing folders are not overwritten. The actual Finder open for 0.1.0 is in evidence/ui-installed-final.json; the current verification for 0.1.1 is in evidence/UI_LAYOUT_STATUS.json.

The local verification toolchain is in `Dependency.lock.json`. The build script keeps all caches in `.build` and produces the arm64 App, the ad-hoc signature, the signature check and the install ZIP. Swift 6.4's default SwiftBuild fails at the dsymutil stage in the current execution sandbox, so release uses the native SwiftPM build system and does not generate debug symbols; the compiler warns that this build system will be removed in the future, which needs follow-up maintenance with later toolchains. This version was actually built. `--disable-sandbox` only turns off the sandbox for SwiftPM package build subprocesses and does not change the system's Gatekeeper/SIP/TCC.

Core/queue XCTests write into the project's `.test-data` and do not touch the user's models. Final: 43 tests, 0 failures, covering recognition, missing shards/indexes, copy, conflicts, corruption, source changes, cancel, faults, log recovery, source cleanup, permanent deletion scope, safe paths, metadata and queue races; the few tests with simulated volume identity are clearly marked `SIMULATED` in their names. Final log: evidence/tests-final-ui-v4.log.

## Repeatable fixtures and independent verification

Python 3.9+, standard library only. The scripts refuse to overwrite an existing run root; `--run-name` can give a new unique name, and a timestamp is used when it is not given. Results stay in `evidence/<run-name>.json` and `.test-data/<run-name>/`; do not rerun by deleting old evidence.

```sh
python3 scripts/make-fixtures.py .test-data/ui-new --large-mib 2048 --cards 300
python3 scripts/process-acceptance.py --run-name process-new
python3 scripts/performance-acceptance.py --run-name performance-new --large-file '.test-data/ui-new/local/00-大文件传输夹具/large.bin'
```

The fixtures are clearly marked as synthetic data; GGUF files contain the minimal header needed for parsing and have no inference validity. make-fixtures writes an independent Python SHA-256 manifest; by default it does not create large files. performance only runs on the synthetic files inside the project that are passed in; the baseline copy and the app are timed separately on the same storage, including all re-verification time and the peak RSS of subprocesses. Caching affects the numbers; they cannot be used as certification of a network link.

The process test does `_exit(99)` in a real subprocess after copying a block, after a complete file, in the log gap before and after publishing, after publishing, and after a partial source cleanup, then starts a new probe to recover and independently checks all content. The fault boundaries are injected; the process exit and the recovery in a new process are really executed; this does not replace reopening the desktop app or testing the UI pause button.

Real cross-volume tests can use the project's own APFS image. The example image name and mount point must be new paths:

```sh
hdiutil create -size 256m -fs APFS -volname ModelShelfSynthetic -type UDIF .test-data/cross-new.dmg
mkdir .test-data/cross-new-mounted
hdiutil attach .test-data/cross-new.dmg -mountpoint "$PWD/.test-data/cross-new-mounted" -nobrowse
python3 scripts/cross-volume-acceptance.py --run-name cross-new --mount .test-data/cross-new-mounted
hdiutil detach "$PWD/.test-data/cross-new-mounted"
```

The script requires really different device numbers and a dedicated mount point inside the project's `.test-data`; it creates a new isolated synthetic folder. The current macOS warns that some hdiutil options are deprecated, but they still work. The image is only a different APFS volume and must not be written up as a real SMB or Thunderbolt test.

## Desktop acceptance entry point and actual evidence

```sh
open -n "$PWD/dist/ModelShelf.app" --args --state "$PWD/.test-data/ui-new/state" --local "$PWD/.test-data/ui-new/local" --remote "$PWD/.test-data/ui-new/remote"
```

These arguments are only for isolated QA; the window marks synthetic fixtures and that the local folders are not SMB. Everyday users just double-click the App. Each state folder allows only one instance. Actual UI tests need an unlocked desktop and use real drag and drop to cover folder packages, five shards, the reverse direction, no action on the same side, no nesting when dropped on a card on the other side, plus search/details/pause/responsiveness with hundreds of cards. Capture the main window, transfer and details from the running window; do not make images with a rendering script.

The APFS UI operations above, scrolling/search/refresh with 305 cards, cancel during an actual 2 GiB copy, pause and reopen, and recovery after publishing and after partial source cleanup have passed. `scripts/ui-crash-watch.py` only watches the specified project App PID and the dedicated synthetic large file, and sends SIGKILL once when the real partial file reaches the threshold; in the end it exited at 88,080,384 bytes written, and after reopening, continuing through the UI with independent verification passed, see evidence/ui-app-crash-final.json. The failed record from the first watch script, which used log progress as the threshold and did not kill the process, is kept and does not count as a pass.

Real SMB requires the user to authenticate first in the system login dialog; then, under a mounted root confirmed to be `smbfs` with the exact share identity, create a new `ModelShelf-Synthetic-<date>-UUID` test subfolder. Outside this folder, only read, and do not operate on existing models; do not unmount a share that another app is using to simulate a disconnect. If a real disconnect cannot be done safely, record it separately as BLOCKED; simulated results cannot replace it.

## Current limits

See `docs/ACCEPTANCE.md`. Restoring directly from the system Trash in the app is limited by TCC; the interface shows the original path so that the user can put it back in Finder.

## Removing private information before committing

Logs and evidence written by the test and delivery scripts contain absolute local paths. Before committing, run:

```sh
NAS_HOST=<NAS host name> NAS_USER=<SMB account> python3 scripts/scrub-private.py
```

It replaces the login name with `user`, and the NAS host name and SMB account with `my-nas` and `user`; it also replaces the local time zone name and the time zone offset at the end of ISO times, the per-user temp folder number, the names of other apps in the mount list, and the processor model. All these values are read from the local machine at run time; the script contains no private information. `Vendor/` is left alone. Paths in screenshots are not processed, so evidence screenshots are not committed.

When committing, use `TZ=UTC git commit …`, so the commit time has no local time zone.
