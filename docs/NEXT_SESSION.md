# Current: after 0.10.2 (not released) verification progress, fast moves, task details window, full-screen menu · 2026-12-06

Asked by the user while a 150 GB move ran: the menu bar menu did not open over a full-screen app, the verification took long with no sign of progress, and the task details alert was taller than the screen and could not be closed. Changes are in `../CHANGELOG.md` (Unreleased); the version number is unchanged.

- Full-screen menu: measured with test apps on macOS 27.2, the `NSStatusItem` menu of a `.regular` (Dock icon) app does not show over another app's full-screen space (tracking starts, nothing is drawn; `menu.popUp` fails too). An `.accessory` app works, and so does a borderless non-activating `NSPanel` with `[.canJoinAllSpaces, .fullScreenAuxiliary]` at `.popUpMenu` level. `StatusMenuPanel` (`Sources/ModelShelf/StatusMenu.swift`) draws the same `NSMenuItem`s; `MenuBarItem.toggle` builds them through `menuNeedsUpdate`. Checked on screen in the installed app over full-screen TextEdit: opens, Esc and a click elsewhere close it, an item's action runs, the other app stays full screen. Do not go back to `statusItem.menu`.
- Stale menu bar picture: after a screen lock the desktop menu bar was seen showing an old picture of the item while the item itself was current; removing and adding the item cleared it. `MenuBarItem.renew()` runs on wake, screen wake and unlock. The trigger was not reproduced, so the fix is not confirmed.
- Verification progress: `TransferJob.verifiedBytes` is display only (0 on entering `.verifying`, nil otherwise, never saved with a value); `verifyTarget(report: true)` reports every 0.2 s and once at the end; `job.rate` is the read-back speed while verifying. `JobInfo.verifiedBytes` carries it to the command line and MCP. `Coordinator.verifyEstimate` gives the "then about N minutes of verification" while copying.
- Fast moves (`Configuration.fastMoves`, off by default; ignored with `strictRecheck`): `TransferEngine.readBack = false` notes each file's stamp right after it is written and the verification only hashes files whose stamp moved; such a task has `readBack == false`. Acceptance item A10 holds only with the default.
- Task details: `TaskDetailsWindow` replaces the modal `NSAlert`. A modal alert left open made `osascript -e 'quit app "ModelShelf"'` fail with -128 (user cancelled) during install; close it first.
- Measured over Wi-Fi on the user's NAS: a 150 GB move copied in 1109 s and verified in 1231 s. Read-back stays at about 125–135 MB/s whatever the read size or number of readers, and reading while writing gave 136 MB/s in total, so overlapping verification with the copy would not save time there. Wired Ethernet is the real speed-up.
- Tests: 265 pass (`VerifyEstimateTests`, new items in `FastRecheckTests`). UI rendered off-screen in light, dark and English. Not done: the user has not tried fast moves or the new details window on a real task; the stale-picture fix is unconfirmed.

Below are checkpoints of older versions.

# Current: 0.10.2 no longer compares saved device numbers (including review changes) · 2026-12-04

Rule: a device number is valid only within one mount; saved things (configuration, tasks, delete records, caches) never compare device numbers. A library's identity is decided by `LibraryRoot.identifies` (local volume UUID, SMB share address, mount point, type, folder number); files in a library compare number, type, size and modification time (`Stamp.sameFile`/`sameIdentity` do not include the device number; the `ignoreDevice` parameter has been removed). This rule holds because of the scanner: `collect` in `Scanner.scan` and `walk` in `inspect` use the device number read in the same pass, and do not accept other volumes mounted inside the library. Only two stamps read at the same moment may compare device numbers (`validatePair`, and the `lsof` comparison in InUse, which uses only packages scanned in the current run). Do not add the device number back into comparisons.

- The node name of an external disk (`/dev/diskNsM`) is also assigned when the disk is attached: with a UUID, one node name may change to another, but a change to a different source (such as an SMB address) is still not accepted (the A15 test in `InterruptedMemberRecoveryTests` guards this). Old records without a UUID still compare the node name. The configuration is written back only when a record lacks a UUID.
- In use: `InUseScanner.keys(of:device:)` uses the library root's current device number plus the inode; the Coordinator's `usageDevices` and `usage` are read in the same pass, and `usersNow` is read fresh.
- `SafeRoot.removeOwnedTree` stops and keeps anything whose device number differs from that of its parent folder (a mount point); `Scanner.shape` does not read volumes mounted inside.
- Tests: `RenumberedDiskTests`, 12 items: library identity, external disk changing node name, `Stamp ==`; interruption at each of four stages, then all device numbers change, then continue (both verification modes, with and without UUID); restore from delete records; in use (held by `tail -f`, the device numbers in the package are old); mounting a disk image with `hdiutil` inside the library and inside a task's staging folder. With the device number added back to `sameFile` and InUse, 4 items fail (confirmed).
- Independent review: no data safety hole found; the points raised (external disk node name, InUse still using the saved device number, `Stamp ==`, comments not matching the code, recursive delete possibly entering a mount point, configuration written back on every restart) have all been handled. Accepted: old records without a UUID compare only type, source, mount point and inode (a one-time migration; content is still guarded by SHA-256); a restore from the Trash compares the files in the Trash (with SHA-256 and the cross-volume rename failure as a fallback).

Below are checkpoints of older versions.

# Current: 0.10.1 the local disk got a new device number · 2026-12-04

After the user upgraded to macOS 27.2 and opened the app, the Mac column turned grey and showed "Not connected, or the library identity has changed". Comparing the saved library with the current folder, only the device number had changed (same `/dev/disk3s5`, mount point and folder number): macOS assigns device numbers when it mounts at startup, and they change after a system update.

- Fix: `VolumeInfo.uuid` (`ms_volume_uuid`, `fgetattrlist` reads `ATTR_VOL_UUID`, not read for SMB); `LibraryRoot.identifies` unifies the checks of `openVerified` and `canRebind`: a local disk with a UUID compares the UUID, and old records without a UUID do not compare the device number; `LibraryRoot.current()`; after a successful scan, the Coordinator's `adoptIdentity` saves the current device number and UUID back to the configuration, and the library id stays the same.
- Tests: `RenumberedDiskTests` (UUID record, still accepted after the number changes, not accepted when the UUID differs, comes online after app launch and is saved back).
- Not changed: file stamps recorded in tasks still compare the device number (`ignoreDevice: job.source.isSMB` etc. in `Transfer.swift`). A local task not finished before a restart will, if the device number changed after the restart, stop in states such as "source changed", and will not delete files. To change this, these comparisons should ignore the device number after the library UUID has been checked; that needs a separate review. (Solved in 0.10.2, see above.)

# Current: 0.10.0 keeping NAS copies and upgrade advice · 2026-11-28

Scope is in `PROJECT_SPEC.md`, per-item status in `ACCEPTANCE.md`, this round's changes in `../CHANGELOG.md`, and design, rules and review in `UPDATES_AND_COPIES.md`.

- Kept copies: task fields `keptSource`/`keptStamps`/`keptRecorded`/`release` (`ModelShelfCore/Models.swift`); engine `keepSource`, `cancelRelease` (`Transfer.swift`); record `KeptCopy` (`ModelShelfCore/Copies.swift`, stored in `copies.json`); the Coordinator's `keepsNASCopy`, `releaseJob`, `twin`/`staleCopy`, `recheckCopy`, `deleteNASCopies`, `pruneCopies`. A release task must always read the copy on the NAS once first; do not change it back to looking only at size and time.
- Update check: `ModelShelfDesktop/HuggingFace.swift` (local download records, name parsing, HF client), `UpdateCheck.swift` (recognition, comparison, advice rules, download commands), `UpdateService.swift` (scheduling, merging results, setting sources), `UsageLog.swift` (`usage.json`, including sampling days), `Hardware.swift`. UI: `Sources/ModelShelf/UpdatesView.swift`. Folder names must not be sent out (`HFLocal.candidates` uses only the names in the model card).
- Tests: `CopiesTests` (keep, release, corruption, cancel, rename, crash recovery and checking both sides, on real files), `UpdateTests` (HF answers simulated with tables), the last two items of `ControlIntegrationTests`.
- End to end: the packaged app with a separate configuration folder; after `ensure` brings a model back, the files on the NAS are kept and `copies.json` has a record; with `advice` off it returns `updates_off` (exit code 5); with it on, one real request was made to huggingface.co using the public repository `openai-community/gpt2` as a manual source, and parsing and advice were normal.
- Not done: the UI (updates window, two Settings sections, card marks, the duplicates button in the NAS column, the buttons in details) has not been looked at on screen (it would take over the user's screen); release and deleting duplicates have not run on the real NAS; no online check has been done for the user's own models (the user has to turn it on themselves).

Below are checkpoints of older versions.

# Current: 0.9.0 AI tool interface · 2026-11-28

Scope and specification are in `PROJECT_SPEC.md`, per-item status in `ACCEPTANCE.md`, this round's changes in `../CHANGELOG.md`, and interface design and verification in `AI_INTEGRATION.md`.

0.9.0 lets AI tools such as Claude Code use ModelShelf through a local socket: the `modelshelf` command (`Contents/Helpers/modelshelf`), an MCP server (`modelshelf mcp`), and a Claude Code plugin (`integrations/claude-code/`; the app carries a marketplace in `Contents/Resources/ClaudeCode`). Code: `Sources/ModelShelfControl` (protocol, socket, path comparison), `Sources/ModelShelfDesktop/Control*.swift` and `ModelLocator.swift`, `Sources/ModelShelfCLIKit`, `Sources/ModelShelf/ApprovalPanels.swift`.

- Run tests with `scripts/test.sh`; a plain `swift test` cannot find XCTest.
- End to end: put test libraries under `.test-data/` (in `/tmp` they are rejected because of the link, and the app pops up "cannot start"); `MODELSHELF_STATE=<test config folder> dist/ModelShelf.app/Contents/Helpers/modelshelf …` starts a separate instance in the background with `open -n`, without affecting the app in use. When done, `pkill -f <test config folder>`.
- Real Claude Code: `claude -p … --plugin-dir integrations/claude-code`; for hook logs use `--debug hooks`, written to `~/.claude/debug/`.
- When changing ControlServer, keep `testClientsThatHangUpDoNotHurt`: a client that only connected without sending a request once made the app exit with SIGPIPE.
- Not done: checking the confirmation panels on a real screen, a separate regression of AI bring-back on the real NAS, installing the plugin into the user's own Claude Code (waiting for the user to decide).

Below are checkpoints of older versions.

# 0.8.11 required acceptance completed · 2026-11-25

Scope and specification are in `PROJECT_SPEC.md`, per-item status in `ACCEPTANCE.md`, and this round's changes in `../CHANGELOG.md`.

A01–A23 all PASS (B01–B03 not done, as agreed). 0.4.0 changed the UI to the "module shelf" the user chose: Mac on the upper shelf, NAS on the lower shelf, each model package is a module with a cover pattern, and dragging it to the other shelf moves it; the background color can be chosen in Settings. The UI code is in `Sources/ModelShelf/ShelfViews.swift` (modules, covers, shelf boards, backgrounds); the transfer engine is unchanged. The design preview pages were web mock-ups the user looked at when choosing, and are not in the repository.

Real NAS tests are done only in the `ModelShelf-Synthetic-…` folder on the SSD share; do not operate on the HDD share; test folders must be deleted after use (deleting a top-level folder of the share needs the user present to confirm). UI acceptance and engine regression are done as in the 0.3.1 section.

Known limits:

1. Wired or 10GbE links not tested (B01).
2. Only ad-hoc signing, no Developer ID and no notarization; macOS 14 not actually tested.
3. The scenario of corrupting a file directly on the server side cannot be done.
4. The app cannot restore directly from the system Trash; the user puts items back in Finder.
5. UI items not redone on the new UI (rename on a same-name conflict, cancel from the UI, changed mount point, fake folder, delete on the Mac side) carry over the 0.3.x records; the three backgrounds Mist, Graphite and Forest were not each screenshotted in the app.
6. The hover buttons cover the bottom strip of the cover; pressing on that strip does not drag the module.
7. In the first pass of the 0.4.0 real NAS engine regression, one verification read-back reported "SHA-256 read: Bad file descriptor (9)" (`evidence/nas-040-first-run.json`); the task failed safely, and the reruns afterwards all passed. It happened shortly after force-unmounting and remounting the share; presumably an occasional smbfs connection problem, not confirmed; `ReadAhead` and `SafeRoot.hash` were re-checked, and the handle is not closed before the read thread ends. If it happens again, first check whether it is related to remounting the share.
8. 0.4.1 added "In use" detection (`Sources/ModelShelfCore/InUse.swift`, libproc looks up open descriptors and file mappings): it can see only the current user's processes, and use by other computers on the NAS cannot be detected; not verified with a real inference program; the real NAS engine regression was not rerun for 0.4.1.
9. The NAS has its recycle bin on: things removed with "Delete Permanently" in the app and with `rm` during tests actually went into the share's `#recycle` and still take space; they must be emptied on the NAS.
10. 0.5.0 added skins (`Skin`, `Sources/ModelShelf/ShelfViews.swift`): Books and Cartridges. Only the light background has been looked at, on local synthetic fixtures; dark backgrounds, hundreds of packages and the minimum window have not been checked.
11. 0.6.0 added the opening animation (`Launch.swift`), the dashboard page and readings (`Stats.swift`, `ModelShelfCore/SystemStats.swift`), and a menu bar item. By default, after the window is closed the app keeps running in the menu bar. `evidence/ui-0.6.0/README.md` lists the items that were not confirmed (cold-launch animation, menu bar menu, notifications, etc.).
12. 0.6.4: the app's own leftovers in the NAS recycle bin (`#recycle`, mirroring the original paths) are cleaned up by `NASRecycleBin` (`RecycleBin.swift`); the switch is `Configuration.nasRecycle`. For the real NAS regression use `scripts/nas-acceptance.py --probe $(swift build -c release --show-bin-path)/ModelShelfProbe`; the probe at the default path may be old. For files just copied to the NAS with another tool, the app's first delete may report "source changed"; after a rescan it is normal (cause not investigated). NAS-side hashing not done.
13. 0.6.5: `FileCache` in `Loaded.swift` (mmap + mincore to look at the file cache, msync(MS_INVALIDATE) to clear the cache) and `RuntimeScanner` (large-memory processes that have loaded an inference library) together give the "may already be loaded in memory" hint, `Coordinator.loaded`. For a read-only check use `ModelShelfProbe loaded <folder>`. On macOS, knowing exactly who has read a file needs Endpoint Security (requires Apple's approval and root), so that path was not taken; APFS by default does not update the access time on every read, so that cannot be used either.
14. 0.8.11: the time each file takes during copy (waiting for the source, writing, waiting for the hash, flushing to disk, rename) is written to the system log at notice level; look it up with `log show --info --predicate 'subsystem == "local.modelshelf.app"'`. On 2026-11-25, a real test with a 5.9 GB synthetic package in the test folder on the SSD share (Wi-Fi): the actual upload speed per 2 seconds varied between 115–230 MB/s, dropping at the flush to disk at the end of each large file; download was steady at about 225 MB/s; neither cold nor warm cache showed a slow start. One 107 GB upload by the user averaged 139 MB/s, with under 20 MB/s for about the first two minutes; the cause was not found (there was no Time Machine backup at the time).

Below are historical checkpoints of older versions; they are not current next steps.

# Current: 0.3.1 required acceptance completed · 2026-11-16

Scope and specification are in `PROJECT_SPEC.md`, per-item status in `ACCEPTANCE.md`, and this round's changes in `../CHANGELOG.md`.

A01–A23 all PASS (B01–B03 not done, as agreed). 0.3.1, on top of 0.3.0, fixed the engine problems pointed out by an independent code review and a batch of UI defects. Real NAS tests are done only in the `ModelShelf-Synthetic-…` folder on the SSD share; do not operate on the HDD share; test folders must be deleted after use (deleting a top-level folder of the share needs the user's explicit consent in that round).

How to do UI acceptance: after `scripts/build-macos.sh`, start the app with `open dist/ModelShelf.app` (running the executable directly from a background shell does not show a window), `scripts/ui-drive.swift` sends real mouse events, and `screencapture -l <window number>` takes screenshots; while the screen is locked, both screenshots and clicks fail. Engine regression: first `scripts/build-macos.sh`, then `python3 scripts/nas-acceptance.py --nas-dir /Volumes/Models/ModelShelf-Synthetic-…`; add the environment variable `MODELSHELF_RECHECK=full` to run strict mode.

Known limits, none of which code can solve on this machine:

1. Wired or 10GbE links not tested (B01). The upload copy stage is already close to the link limit; the remaining overhead is one read-back verification.
2. Only ad-hoc signing, no Developer ID and no notarization; macOS 14 not actually tested (the build machine is macOS 27).
3. The scenario of corrupting a file directly on the server side cannot be done: the same share cannot be mounted a second time under another host name. Same-length corruption was injected through the same mount.
4. The app cannot restore directly from the system Trash (TCC limit); the user puts items back in Finder.
5. The change "disable the Move to button when the other side is not connected" was not confirmed with a screenshot.

Below are historical checkpoints of older versions; they are not current next steps.

# Current: 0.2.0 required acceptance completed · 2026-11-15

Scope and specification are in `PROJECT_SPEC.md`, per-item status in `ACCEPTANCE.md`, and this round's changes in `../CHANGELOG.md`. The earlier restrictions "do not connect to the real NAS" and "do not change the publish contract" have been replaced by `PROJECT_SPEC.md`.

A01–A23 all PASS (B01–B03 not done, as agreed). Real NAS tests are done only in the `ModelShelf-Synthetic-…` folder on the SSD share; do not operate on the HDD share.

Optional follow-up work:

1. Re-measure upload speed on a wired or 10GbE link (B01). On wireless, the release version differs from a basic copy by about 18%, which is the normal overhead of hashing and syncing.
2. Reproducing the "fake folder" scenario at the original `/Volumes` path needs administrator rights; it is currently verified on a custom mount point.

Below are historical checkpoints of 0.1.x; they are not current next steps.

# Current: A06 / A21 passed, 0.1.10 installed copy verified · 2026-11-15

The remaining work assigned for this round was tested for real: A06, five scenarios, 42 checks passed; A21, browsing/searching/source member details/pause and resume during a real 8GiB copy passed. Found and fixed two display-only defects, "source cleanup resume wrongly shows Queued" and "source cleanup pause stuck at 0 members"; two new focused tests each passed once. Final 331 file checks/23 UI checks passed; 306 members hash/size/mtime match, 302 unrelated members unchanged, source cleanup done. Candidate 2 only continued the original paused scene, with no repeated copy or continuous resizing. Details in A06_A21_0.1.10.md and ACCEPTANCE_0.1.10.md.

Overall still not finished: 17 PASS / 2 FAIL / 4 BLOCKED. A01 default configuration, A02 real mount, A15 real mount disconnect and A23 complete delivery are still BLOCKED; A08 safe publish on a generally mounted NAS and A18 separate delete/restore are still FAIL. Do not connect on your own to the real NAS, system shares or existing models; do not rerun the passed A06/A21/MLX/shards/resizing/20 protocol items.

0.1.10 App/install ZIP build 20.63 seconds, separate clean source build 29.89 seconds; full screenshots of the release installed copy's main window/6-member details verified, 8 members unchanged, 0 tasks. The final archive verification is recorded by dist/DELIVERY_CHECK.json; the 132 build inputs match the separate build. The old 0.1.9 is kept in dist/releases/0.1.9 and the two old ZIPs are unchanged. The current release installed copy is PID14095, explicit new synthetic root run-79abe88516064739b6304974a463af93, App hash b32f874d…; exact path/arguments in installed-010-launch.json. All tasks in the previous A21 large-file root run-77cb60b621844ef18a3955921afd895b are completed; the scene is kept and will not be rerun. To switch instances, first check argv exactly, stop your own instance, then start explicitly in synthetic mode; do not query an App that has exited.

The isolation incident must stay disclosed: after CUA quit, a query once reopened PID88023 without arguments; it was stopped at once; the local default state audit shows no new tasks/persistent writes, but reading the default configuration or scanning old folders cannot be ruled out. Do not write "the default configuration was never accessed". Details in this round's report and the incident/audit evidence.

|P0 work item|Related acceptance|Current status|
|---|---|---|
|P0-01 Mac artifacts|A01/A23|BLOCKED, installed copy verified; default configuration and overall delivery not closed|
|P0-02 Configuration/NAS|A02/A08/A15/A19|FAIL, general NAS compatibility and real mount not closed|
|P0-03 Two columns of uniform cards|A05/A06|PASS, historical resizing and this round's fix of the card's original list|
|P0-04 Whole-package recognition|A03/A04|PASS, historical scope kept|
|P0-05 Metadata/details|A03/A05/A20|PASS, this round's added evidence for the source cleanup original list and details|
|P0-06 Two-way drag|A06/A08/A13|FAIL, A06 has PASSed, A08 still FAIL|
|P0-07 Source cleanup after publish|A04/A07–A12/A16/A17|FAIL, real NAS compatibility gap|
|P0-08 Pause, cancel, resume|A09/A13–A17/A22|BLOCKED, A15 real mount gap|
|P0-09 Delete and restore|A12/A18|FAIL, separate delete/restore not finished|
|P0-10 Performance and responsiveness|A13/A20/A21|PASS, local 8GiB/300-card scope|
|P0-11 Path persistence|A02/A15/A19/A22|BLOCKED, real mount scope|
|P0-12 Reviewable delivery|A01/A05/A08/A21/A23|BLOCKED, not all required items passed overall|

Next, handle only the gaps not yet accepted, and do not repeat the items passed this round: A08 general NAS safety capability and identity qualification, and A18 separate delete/restore, still need implementation and isolated protocol verification; A01 default configuration, A02/A15 real mount paths and disconnect, and A23 complete acceptance still lack evidence. The current authorization forbids the real NAS/system shares/existing models, so later work still uses isolated synthetic data; when a real mount or new permissions are needed, state clearly the minimum action needed to fill the gap, and do not pass anything off as PASS.

The old checkpoints below are history and are not current next steps.

# Current: A06 additional evidence passed, A21 found a status display defect · 2026-11-15

The five remaining A06 real mouse scenarios are done, and the independent 42-item verification has no failures: 3 new tasks completed, the 316 members changed exactly as expected (4 moved, 312 unchanged), and zero tasks/zero file changes after the same-side and missing-shard rejections. Evidence `evidence/ui-a06-a21-0.1.9/a06-verification.json`. Do not rerun the original MLX/five-shard/continuous resizing.

In the first A21 round, the real 8GiB synthetic package was moved completely, the 306 members' hash/size/mtime checks passed, peak RSS about 337MiB. Basic copy 9.327 seconds, app copy 7.736 seconds; the cumulative verification of 22.659 seconds includes re-verification after the pause. The copy stage captured only progress; search/scroll/details actually happened in the source cleanup verification stage after resuming, so it cannot be claimed that interaction during copy fully passed. When source cleanup resumes, the title still shows "Queued": this is an observed defect, and the display state is being minimally fixed; the released 0.1.9 files are kept as they are; next, a separate 0.1.10-dev candidate re-verifies this defect and interaction during copy for real, and only after that passes is the install package updated.

The only current test instance is PID94407; exact path/explicit synthetic arguments in `a21-launch.json`; root run-77cb60b621844ef18a3955921afd895b, task completed. This round strictly did not access the real NAS/existing models on its own. There was also an isolation incident in which, after CUA quit, a query unexpectedly started PID88023 without arguments: it was stopped; a local default state audit shows no new tasks/writes, but reading the default configuration or scanning old folders cannot be ruled out; see cua-quit-relaunch-incident.json and default-state-local-audit.json. From now on, first check the PID and start explicitly, then bind CUA; querying an app that has exited is forbidden.

Overall not finished yet; A08/A18 FAIL and A01/A02/A15/A23 BLOCKED remain; A21 is FAIL for now, and the per-item summary table is updated after there is evidence from the fix. The old checkpoints below are history only, not current next steps.

# Latest: 0.1.9 installed version verified · 2026-11-15

The candidate MLX mouse round trip and continuous two-axis resizing of main/details assigned for this round passed; the details table header is really 12pt semibold and stable. The user's second manual reply for details produced 88 resize samples; the 53-item end check and the 69-item independent check have no failures. Only after that was 0.1.9 made; the 28.07-second build from separately unzipped source, signing, and real main/details screenshots of the installed copy passed. The only current installed copy is PID84424; launch arguments and hash in evidence/ui-native-0.1.9/installed-launch.json. The original 316 synthetic members are unchanged and the four tasks are still completed; do not rerun the passed MLX or ask the user to repeat the resizing.

First read DELIVERY_0.1.9.md, ACCEPTANCE_0.1.9.md and UI_NATIVE_0.1.9.md. Overall still 15 PASS / 2 FAIL / 6 BLOCKED; A01 default double-click/configuration, A02/A15 real mount, A06 separate other starting points/same side/missing shard, A21 large-file interaction and A23 complete delivery are not all closed, and A08/A18 are still FAIL. The user currently authorizes only synthetic data; do not automatically connect to the real NAS, the default configuration, system shares or existing models. The old 0.1.8 App/Probe/manifests are archived in dist/releases/0.1.8; the two old ZIPs are unchanged. The candidate and the release version differ only in About, but native events are not passed off as a rerun on the release version; this round did not rerun mock/the old 20 protocol items.

Below are historical handoff records; the old "waiting for details/not packaged" status has been replaced by the results above.

# Latest handoff: main window continuous resizing passed, only the details evidence is waiting for a reply

The user has replied "resized" to the first request. Native log 08:23:39—40: main window, 11 live_resize samples 1440×992→1200×780→1521×983, 306 cards uniformly 160 high, end check of 6211 with 0 failures; the independent evidence manual-resize-verification.json is fixed. Details 1406 had no size change at all, only activation/title bar clicks, so the item cannot be fully PASS. "Model members · 03-MLX 完整目录" has been reopened; an async request asked the user to slowly enlarge/shrink only this separate window from its outermost bottom-right corner, changing both width and height, keep it open, and reply "details resized". Currently waiting for that reply and the log; no GUI input is injected during the handoff.

The later screenshots 09/10/12/13 show only tilted thumbnails; Raise and app-switch did not bring the window back, and clicking a thumbnail gave windowNotFoundAtPosition; all are excluded as valid layout screenshots. Do not ask again to repeat the main window operations or rerun MLX. Updating the install package is still gated on stable real resizing of details; dist and the release version stay unchanged.

## Packaging boundary after details passes (read-only check, not yet done)

The next version must first keep `dist/ModelShelf.app` and the general manifests/verification/reports in a separate `dist/releases/0.1.8`; this old-version archive folder does not exist yet, and the old 0.1.8 install ZIP and source ZIP stay as they are. A version update needs the build script, the source archive/independent verification scripts, Dependency.lock.json, About and the install instructions updated together. The experiments allowlist and source_hashes scope of `package-source.py` and `verify-delivery.py` must also take in the source/scripts of `cancel_reconnect_v018` and `ui_header_font_v019`, excluding __pycache__ and generated files. desktop_open_status in `audit-delivery.py` is hard-coded BLOCKED and cannot be evidence that the new install was opened; the exact identity of the unzipped executable and the actual run result must be recorded. Until the gate of real resizing of details is passed, do not change the release version and do not overwrite dist.

# Earlier handoff: the only candidate instance completed the MLX round trip, waiting for real continuous resizing

First read `UI_NATIVE_0.1.9.md`. The old PID50296 exited normally through CUA; after confirming zero ModelShelf processes, only the candidate PID65828 was started; exact-path binding and the MLX native mouse round trip succeeded, and the 316 members' path/size/hash/mtime are back as they were. The candidate is still 0.1.9-dev/ddb8f145…, the root still ae2f429…, native log 990A2B7F…, main window 1354/details 1406. Do not start another parallel instance of the same bundle.

The tool's edge drags lasted only 2–9ms with 1–2 samples; they hit the window but did not actually change its size. An async request asked the user to slowly drag the bottom-right corner of details larger/smaller by hand and, after closing details, to do the same with the main window; currently waiting for the reply/native log; do not count the end notification or the 53 fixed-size checks passing as continuous resizing. Until this handoff ends, avoid interfering GUI input. After the user replies, read the new log, save real screenshots and verify fonts/306 cards/four edges; fix failures directly. Following the user's explicit order, the install package cannot be updated before real resizing is stable; in this round dist and the release version lock were not touched. Use only synthetic data; do not touch the real NAS/models/system shares.

# Earlier handoff: 0.1.8 mouse partly passed, and the table header fix

First read `UI_MOUSE_0.1.8_RESUMED.md`. This round the user brought the window to the front, and the installed version's five-shard two-way native mouse move was completed; finally two tasks completed/published/cleaned5, the 316 members' content kept, 311 unrelated members unchanged, and the original loose shards are back at local/02-Q4-模型.gguf after the return trip. PID50296; exact install hash/path and arguments in the resumed evidence/relaunch.json. Do not repeat this passed part.

The details table header changing from 12pt semibold to 11pt regular after a real drag to widen it has been minimally fixed: MemberHeaderCell.font fixes the real super font, and UIEvidence adds a 3-column assertion before and after drawing. Separate 0.1.9-dev candidate `.test-data/header-font-candidate/f68c1d023494473bb69bed62a05e50eb/ModelShelf.app` hash `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`, three sizes, 6 AppKit pictures/18699 checks with 0 failures, independent 28-item check passed. Its source also contains the earlier cancel fix; the release version/install zip were not changed. Do not rebind the old 0.1.8 mouse evidence to this candidate.

On a brand-new small synthetic root `.test-data/ui-mouse-v017/run-7cfa66cab69740579707ed06317361e4`, the candidate got cgWindowNotFound as soon as CUA binding was tried; zero input/zero jobs/19 members unchanged; PID59765 has been stopped. MLX/other starting points/separate same side and missing shard and continuous horizontal and vertical resizing are still not done. The cause of the exact-path rebinding failure has not been proven; do not repeatedly ask for unlocking or use other input techniques to get around it. Once there are new conditions with an operable window, use CUA to add the remaining real input and the 800→850 resize after the font fix; explicit synthetic arguments, do not read the default configuration, do not access the real NAS/system shares/existing models. If a new release candidate is packaged, the version must be raised and the existing 0.1.8 binding kept.

# Earlier handoff: the bounded cancel regression has ended

First read WORK_STATUS.md, A14_CANCEL_RECONNECT_0.1.8.md, evidence/cancel-reconnect-0.1.8/summary.json. The new combination is only 1 PASS item, and 0 of the old 20 were rerun; it actually found that Transfer.swift wrongly wrote UNKNOWN on an offline cancel; the working tree has been minimally fixed and re-verified independently with the real protocol. Do not repeat this bounded batch or extend it into a new back-end project.

The current working tree differs from the 0.1.8 install package released locally: only the Transfer.swift product source changed; the existing 0.1.8 package/source ZIP are kept as they are and do not contain the new fix. If a new candidate is made later, it should use a new version, keep the old binding first and run the needed regressions; the 0.1.8 evidence must not be overwritten. All real NAS and A18 gaps remain. Neither of the two new run scenes is cleaned up; the detailed paths are indexed by summary.

Desktop cgWindowNotFound: conditions have not changed, and the user has already received the request to bring the window to the front. This batch did not retry the GUI or ask again; without new authorization/changed conditions, keep this boundary. Still forbidden: the real NAS, models, the default configuration, system shares, permission/security settings and GitHub writes. 23/23 not passed.

Below, the earlier place for resuming UI tests is kept, to be used only after conditions change, such as the user providing an operable window:

# 0.1.8 handoff entry point

First read WORK_STATUS.md, UI_MOUSE_0.1.8.md, ACCEPTANCE_0.1.8.md. This round the user explicitly asked for real continuous window resizing and two-way mouse drag on 0.1.7; it was found that dragging the title selects text; a minimal fix went into 0.1.8, but real re-verification is not finished. Do not fall back to repeating the six AppKit pictures or mock.

The desktop tool first succeeded, then returned noWindowsAvailable/cgWindowNotFound; a locked screen is not confirmed. The user has been asked to bring the full window to the front. Once it is back, use cua_repl; do not use osascript/CGEvent as a substitute for control. Do not start the app by default in a way that reads the old NAS configuration.

Isolated root `.test-data/ui-mouse-v017/run-ae2f42989a3e4a658b5f2bb5bbd3c1d1`, all 316 original members kept. Final launch location/hash in evidence/ui-mouse-0.1.7/final-launch.json; final PID 25426, installed copy .test-data/install-check-ui-018-final/ModelShelf.app, no window obtained. Give --state root/state --local root/local --remote root/remote --ui-input-evidence explicitly; first check that there are no active tasks, then switch processes. Use only project synthetic data; do not access the NAS/system shares/existing models.

First complete mouse drags starting from the title, icon, body and blank space; round trips for the 6 MLX members and the 5 shards separately, checking the actual jobs and hashes and no nesting. Then continuously resize the main window and member details horizontally and vertically, checking the end-of-mouse audit and real screenshots. Input diagnostics do not generate input and do not move/resize automatically. The complete product is still not finished.
