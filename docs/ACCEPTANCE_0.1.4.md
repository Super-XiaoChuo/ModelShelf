# ModelShelf 0.1.4 · Resume hardening and current acceptance

**Not yet complete.** The required items currently stand at **14 PASS / 2 FAIL / 7 BLOCKED**. This covers the current version and the clearly listed historical evidence; the whole acceptance was not rerun. The known product gaps in A08/A18 are still FAIL; they were not smoothed over into passes because the NAS was not mounted this round. A15 depends on A08. The actual install and opening of 0.1.4, the three-state screenshots and the UI interactions are blocked by the locked desktop.

## What was implemented this time

- Publish-state reconciliation first verifies, read-only, the target's root identity, payload identity, all members and SHA-256. When the source is temporarily not reachable, it can still recognize a complete published target and keep the source-cleanup-pending state; any source cleanup still verifies both sides and the source volume's capability first.
- Handling a same-name target that shows up late, before publish: while the task's own original payload is still in the staging folder, it can confirm that nothing was published, then rename or cancel; a foreign target is neither overwritten nor merged. The Coordinator reconciles in the background and locks repeated buttons; when already published or the state is unclear, renaming is not allowed, so the target is not lost.
- Before a Trash operation, the intent with a plain file bookmark, the original identity and the full hashes are persisted. If the system's returned location or the log update fails, a restore entry is kept; the delete is not judged successful just because the source path disappeared. The bookmark does not gain implicit security permissions and does not pop up authentication or a mount.
- When the saved Trash path no longer works or has been replaced by something else, the bookmark is used to try to locate the original object, still verifying identity, the full folder and hashes; the replacement is left alone. The log for the last restore entry is marked restored at the same time, so no empty restore mapping is left behind.
- Permanent delete adds an owner, identity, hash and identity re-check after quarantine staging and before unlink. The final check and unlink are still separate system operations; we do not claim an atomic compare-and-delete guarantee against arbitrary malicious concurrent replacement.
- UI layout files unchanged: cards all 160pt high, 12pt spacing, title 18pt / two lines, body 13pt, date and status 12pt. The 0.1.3 appearance fixes are kept. A byte comparison only proves that the code is the same; it does not replace 0.1.4 run screenshots.

## Verification done

| Scope | Result and evidence |
|---|---|
| Current Swift tests | 100 items, 0 failures; `evidence/resume-v014/tests-v3.log`. Includes 29 new delete-intent tests, 11 existing restore-after-delete tests and 12 queue tests. |
| Two earlier failures | The first-round compile failure and 1 fixture-state failure out of 95 items are kept in `tests.log` and `tests-v2.log` respectively. The latter fixed the simulated crash snapshot and strengthened the assertion that an online source must not be cleaned either; the focused 13 items and the final 100 items passed. |
| Real process exit and resume | The current release Probe exited 99 at a copy chunk, at file completion, after publish before the log, after publish, and after partial source cleanup; the new process resumed all of them; `evidence/process-v014.json`. |
| Source offline / path replaced after publish | 3 scenarios with actual exit 99 / resume in a new process; renaming an APFS folder is used to simulate offline or replacement; both sides are kept, and source cleanup only happens after the original root is back; `evidence/resume-v014/offline-publication-process.json`. This is not an actual SMB disconnect. |
| Delete crash window | The project holding back end exited 91 after the move and before the path was returned; another real process read the bookmark persisted earlier and restored. The system Trash was not called; `evidence/resume-v014/deletion-intent-final.json`. |
| Real different volumes | Internal APFS and a 256MiB isolated APFS image volume, about 9MiB / four members / empty folder in both directions; independent hash, source cleanup, no P/P passed; `evidence/cross-v014.json`. This project's image was unmounted afterwards. |
| C no-overwrite boundary | 13 items, including 16 independent processes competing for the same name with only 1 winner, late-arriving file/folder/link conflicts, injected ENOTSUP with no plain-rename fallback, fsync error after a successful rename; `evidence/resume-v014/smb-rename-contract-xaqqkb9o.json`. C-layer injection plus static reasoning about the Swift code cannot be called a full cross-layer fsync injection test. |
| Independent review | `publication-review.md`, `deletion-review.md`. The original bookmark P2 was fixed and is covered by 5 tests; no new P0/P1 found; a static review is not NAS/TCC verification. |
| Desktop | CUA clearly returned Mac is locked; a manual unlock was requested; no new 0.1.4 screenshots, and old images are not reused in their place; `evidence/resume-v014/ui-blocker.json`. |

All destructive cases ran only inside this project's new synthetic root; there was no real model inference verification, no NAS authentication or writing this round, and no change to global system permissions. Old evidence and old outputs are kept.

## Item-by-item status

ID | Status | Actual scope and remaining issues | Evidence (relative to evidence/)
---|---|---|---
A01 | BLOCKED | Apple Silicon release build and signing passed; the actual 0.1.4 install, opening and screenshots are blocked by the locked screen. | `resume-v014/build.log`, `resume-v014/ui-blocker.json`
A02 | BLOCKED | No SMB mount this round; configuration / reopening / reconnect cannot be re-verified. Passing root identity and error path tests cannot replace a real share. | `resume-v014/tests-v3.log`, `resume-v014/ui-blocker.json`
A03 | PASS | Actual scan of small synthetic GGUF / five shards / MLX / plain packages; member and accompanying file lists passed; inference not verified. | `resume-v014/tests-v3.log`
A04 | PASS | With actual minimal valid headers, missing shard / header mismatch / missing and out-of-range index block the move. | `resume-v014/tests-v3.log`
A05 | BLOCKED | The source files for the uniform card and font layout are the same as in 0.1.3; the old-version captures at three sizes / long name / details keep their original identity; the 0.1.4 three-state screenshots have not been taken yet. | `resume-v014/ui-source-scope.json`, `resume-v014/ui-blocker.json`, `ui-appearance-0.1.3/screenshots.json`
A06 | BLOCKED | 0.1.4 back-end whole-package two-way and queue entry tests passed, but the real UI drag of a folder package / five shards in both directions has still not been run because of the locked screen. | `resume-v014/tests-v3.log`, `resume-v014/ui-blocker.json`
A07 | PASS | The current release Probe really copied/verified/published/cleaned up the source in both directions between internal APFS and a separate APFS disk image volume; hashes, empty folders, no duplicate nesting passed. | `cross-v014.json`, `resume-v014/tests-v3.log`
A08 | FAIL | The RENAME_EXCL not-supported problem on the real my-nas SMB is not fixed; currently no SMB mount, no new NAS tests. The new C boundary regression and interface research do not replace NAS moves. | `smb-safety-v2.json`, `resume-v014/SMB_INTERFACE_BOUNDARY.md`, `resume-v014/smb-rename-contract-xaqqkb9o.json`
A09 | PASS | Insufficient space, injected I/O, actual file permission failures; source and target states checked item by item. | `resume-v014/tests-v3.log`
A10 | PASS | Same-length content corruption found by SHA; the target was not published and the source is intact. | `resume-v014/tests-v3.log`
A11 | PASS | Source modification, replacement, extra files and changes during a cleanup retry all refuse dangerous operations. | `resume-v014/tests-v3.log`
A12 | PASS | A pre-existing same-name target, or one arriving late before publish, stays unchanged; the new async Coordinator rename/cancel entry passed. 16 processes publishing the same name: only one winner, the 15 failed sources are kept. | `resume-v014/tests-v3.log`, `resume-v014/smb-rename-contract-xaqqkb9o.json`, `resume-v014/publication-review.md`
A13 | PASS | Current engine pause / reuse / corrupted staging tests and real Probe exit/restart during copy passed; the GUI pause interaction was not re-verified in this version; the historical 0.1.1 UI evidence is kept. | `resume-v014/tests-v3.log`, `process-v014.json`
A14 | PASS | Current tests for staging cancel, offline/queued/repeated-button resume and cancel reconciliation after publish passed; real SMB offline cancel reuses the 0.1.0 historical record; no network test is claimed for this round. | `resume-v014/tests-v3.log`
A15 | BLOCKED | Disconnect during an actual SMB transfer depends on A08. New APFS folder-rename simulations of source offline / original path replaced / target replaced passed, but there was no acceptance with a real network loss or remount. | `resume-v014/offline-publication-process.json`, `resume-v014/tests-v3.log`
A16 | PASS | The release Probe exited 99 after publish and before the log; after the new process proved the target complete, it only marked source cleanup pending; with the source offline, read-only reconciliation still works, and a log failure does not start source cleanup. | `process-v014.json`, `resume-v014/offline-publication-process.json`, `resume-v014/tests-v3.log`
A17 | PASS | Exit/resume after part of the source was cleaned up, target corruption / source replacement and failure retry passed; the complete target is kept. | `process-v014.json`, `resume-v014/tests-v3.log`
A18 | FAIL | The NAS permanent delete capability failure is unsolved; direct restore from the system Trash by the app still has not passed. 29 new intent tests + 11 restore tests and the two-process exit-91 restore only prove the project holding back end; we do not pretend that TCC is solved. | `resume-v014/deletion-intent-final.json`, `resume-v014/deletion-review.md`, `smb-safety-v2.json`
A19 | PASS | Chinese/space paths, overlapping roots, links pointing outside, shared caches and an out-of-range index block dangerous operations. | `resume-v014/tests-v3.log`, `cross-v014.json`
A20 | PASS | Regression of size, date, capacity and search scan logic passed; logical size or cached throughput is not treated as physically freed space / device bandwidth. | `resume-v014/tests-v3.log`
A21 | BLOCKED | 512MiB real APFS sequential I/O, baseline copy / app copy / verification / RSS recorded; the 306-card fixture is ready; current UI search/details/pause/scrolling not verified. | `performance-v014.json`, `resume-v014/ui-blocker.json`
A22 | PASS | The current 100 tests include persisted configuration / queue state / restart protection; actual Probe exit and restart at five stages and the new two-process delete restore passed. Actual GUI force-quit reuses historical evidence, not rerun in this version. | `resume-v014/tests-v3.log`, `process-v014.json`, `resume-v014/offline-publication-process.json`, `resume-v014/deletion-intent-final.json`
A23 | BLOCKED | App / install ZIP / source / scripts / item-by-item report can be delivered; archive and clean-build re-checks are recorded separately; the 0.1.4 real-run three-state screenshots and install-and-open are still missing. | `resume-v014/ui-blocker.json`
B01 | NOT TESTED | No measurement on a real 10GbE link | 
B02 | NOT TESTED | No measurement on a real Thunderbolt link/volume | 
B03 | NOT TESTED | NFS and other mount protocols not tested | 

## Performance and environment

Apple Silicon, macOS27.2 (26B5091g), Swift6.4, Xcode27.1, macOS27.0 SDK; target macOS14+, not measured on a macOS 14 system. No third-party packages; dependencies are locked in `Dependency.lock.json`.

512MiB synthetic file, two folders on internal APFS, file cache already warm: baseline copy+fsync 0.097s; baseline copy+SHA+fsync 0.277s; app copy+source hash 0.257s; all independent verification 1.073s; total wall clock 1.350s; Probe peak RSS 16.1MiB. The app copy is about 2.65 times slower than the baseline without hashing, and close to the baseline with hashing (0.93 times). The extra time is mainly the required multi-stage content re-verification; a sample at a single size cannot prove how memory behaves at every scale. This version's GUI response test was not run; these cached results are not called physical disk, SMB, 10GbE or Thunderbolt bandwidth.

## Blockers and minimum conditions to continue

1. **A08, A15, the NAS part of A18**: the current system SMB mount does not provide a verified no-overwrite folder publish / safe quarantine primitive. Earlier, `RENAME_EXCL` on real files and folders both gave errno45. A new check of the official interfaces still found no safe fallback the app can use; pre-check + plain rename cannot be used. The full boundary and pinned source evidence are in `evidence/resume-v014/SMB_INTERFACE_BOUNDARY.md`. Simply logging in again cannot fix it. To continue with the original system mount approach, a callable system interface with clear no-overwrite semantics is needed; switching to a standalone SMB client first needs the scope change of the transport/authentication/identity contract to be made clear, and it cannot assume that system secrets can be reused. After the safe path is proven, verify two-way, competition, disconnect and delete on an authorized isolated share.
2. **A18 direct restore from the system Trash**: bookmark intent and local holding restore are implemented and verified, but the real Trash/TCC on this Mac still has not passed. Once a desktop is available, verify only with new synthetic fixtures; a permission refusal must be recorded and reported honestly, and global security settings are not changed. Finder's Put Back does not count as a successful direct restore by the app.
3. **A01/A05/A06/A21/A23**: unlocking manually and keeping the desktop available is enough to continue with opening the current installed build, the three-state screenshots, the two-way drag of a folder package / five shards, and the 306-card and large-file interactions. No NAS login is needed for these local tests. The new fixture is `.test-data/ui-v014`, not yet selected in the UI; first set these two project folders in the old instance and then quit, so that the old offline SMB configuration does not trigger a system reconnect automatically.
4. **A02**: configuration and reconnect can only be re-verified once there is a current real SMB mount; for now repeated logins are not requested, and the safety compatibility above comes first.

## Outputs and shortest steps to use

- `.app`: `dist/ModelShelf.app`.
- Install ZIP: `dist/ModelShelf-0.1.4-arm64.zip`; source ZIP: `dist/ModelShelf-0.1.4-source.zip`.
- Build from source: `./scripts/build-macos.sh`; test: `MODELSHELF_TEST_LOG=evidence/new-test.log ./scripts/test.sh`.
- Full archive verification: `dist/DELIVERY_CHECK.json`. For the current version, install ZIP unpack, source SHA, arm64/ad-hoc signature and a 17.12-second independent clean build all PASS; see `evidence/delivery-verification-recovery-014.json`. Later documentation/evidence updates do not change the 18 build inputs; for the final all-file source verification, see `dist/DELIVERY_CHECK.json`.
- Screenshots for this version: none yet. The kept 0.1.3 main window / minimum / enlarged / member details captures are in `evidence/ui-appearance-0.1.3/`; the old 0.1.1 in-transfer images keep their original identity.

To install, unpack the install ZIP and double-click ModelShelf.app; choose the libraries on both sides, check the member details first, then drag the whole card. This development acceptance build refuses to move on SMB volumes known not to support safe rename. Only ad-hoc signed, not Developer ID signed/notarized; nothing needs to be bought, and system protection does not need to be turned off. The 0.1.3 output backup is in `dist/releases/0.1.3/`; the old ZIP is not overwritten. The current 0.1.4 has not actually been opened yet; a successful compile is not treated as a full delivery.
