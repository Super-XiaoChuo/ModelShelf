# Current: A06 / A21 passed, 0.1.10 installed copy verified · 2026-11-15

The remaining work specified for this round has been tested for real: A06, five scenarios, 42 checks passed; A21, browsing/search/source member details/pause and resume during an actual 8GiB copy passed. Found and fixed two display-only defects, "source cleanup recovery wrongly shown as Queued" and "source cleanup pause stuck at 0 members"; the two new focused tests each passed in one run. Final 331 file checks / 23 UI checks passed; the hash/size/mtime of 306 members match, 302 unrelated members are unchanged, and source cleanup completed. Candidate 2 only continued from the original paused state, with no repeated copy or continuous resizing. Details in A06_A21_0.1.10.md and ACCEPTANCE_0.1.10.md.

Overall still not finished: 17 PASS / 2 FAIL / 4 BLOCKED. A01 default configuration, A02 actual mount, A15 actual mount disconnect and A23 complete delivery are still BLOCKED; A08 safe publishing on a generally mounted NAS and A18 standalone delete/restore are still FAIL. Do not proactively connect to the real NAS, system shares or existing models, and do not rerun the already passed A06/A21/MLX/shards/resizing/20 protocol items.

0.1.10 App/install ZIP built in 20.63 seconds, independent clean source build 29.89 seconds; complete screenshots of the official installed copy's main window/6-member details verified, 8 members unchanged, 0 tasks. The final archive check is recorded in dist/DELIVERY_CHECK.json; 132 build inputs match the independent build. The old 0.1.9 is kept in dist/releases/0.1.9, and the two old ZIPs are unchanged. The current official installed copy is PID14095, with the explicit new synthetic root run-79abe88516064739b6304974a463af93, App hash b32f874d…; exact path/arguments in installed-010-launch.json. All tasks of the previous A21 large-file root run-77cb60b621844ef18a3955921afd895b are completed; the state is kept and will not be rerun. To switch instances, first check argv exactly and stop your own instance, then launch explicitly with synthetic data; do not query an App that has quit.

The isolation incident must stay disclosed: after CUA quit, a query once reopened the app without arguments as PID88023, which was stopped immediately; the audit of the local default state found no new tasks/persistent writes, but reading the default configuration or scanning old folders cannot be ruled out. Do not write "the default configuration was never accessed". See this round's report and the incident/audit evidence.

|P0 work item|Related acceptance|Current status|
|---|---|---|
|P0-01 Mac product|A01/A23|BLOCKED, installed copy verified; default configuration and overall delivery not closed|
|P0-02 Configuration/NAS|A02/A08/A15/A19|FAIL, general NAS compatibility and actual mount not closed|
|P0-03 Two columns with uniform cards|A05/A06|PASS, historical resizing plus this round's fix for the cards' original member list|
|P0-04 Whole package recognition|A03/A04|PASS, historical scope kept|
|P0-05 Metadata/details|A03/A05/A20|PASS, additional evidence this round for the original list in source cleanup and for details|
|P0-06 Two-way drag|A06/A08/A13|FAIL, A06 now PASS, A08 still FAIL|
|P0-07 Source cleanup after publishing|A04/A07–A12/A16/A17|FAIL, actual NAS compatibility gap|
|P0-08 Pause/cancel/resume|A09/A13–A17/A22|BLOCKED, A15 actual mount gap|
|P0-09 Delete/restore|A12/A18|FAIL, standalone delete/restore not finished|
|P0-10 Performance/responsiveness|A13/A20/A21|PASS, local 8GiB/300 cards scope|
|P0-11 Path persistence|A02/A15/A19/A22|BLOCKED, actual mount scope|
|P0-12 Reviewable delivery|A01/A05/A08/A21/A23|BLOCKED, the required items overall have not all passed|

Next, only handle gaps that have not been accepted yet, and do not repeat items passed this round: A08 general NAS safety capability and identity qualification, and A18 standalone delete/restore, still need implementation and isolated protocol verification; A01 default configuration, A02/A15 actual mount path and disconnect, and A23 full acceptance still lack evidence. The current authorization forbids the real NAS/system shares/existing models, so later work still uses isolated synthetic data; when an actual mount or new permission is needed, state the smallest action needed to fill the gap, and do not pose as PASS.

The older checkpoints below are history and are not current next actions.

# Current: A06 additional evidence passed, A21 found a status display defect · 2026-11-15

The five remaining real mouse scenarios of A06 are done, and 42 independent checks had no failures: 3 new tasks completed, 316 members changed exactly as expected (4 moved, 312 unchanged), and after the same-side and missing-shard refusals there were zero tasks/zero file changes. Evidence `evidence/ui-a06-a21-0.1.9/a06-verification.json`. Do not rerun the original MLX/five shards/continuous resizing.

In A21's first round, an actual 8GiB synthetic package was moved completely; the hash/size/mtime check of 306 members passed, and the peak RSS was about 337MiB. Baseline copy 9.327 seconds, app copy 7.736 seconds; verification in total 22.659 seconds, including the re-verification after the pause. During the copy stage only the progress was captured; search/scrolling/details actually happened during the source cleanup verification stage after resuming, so it cannot be claimed that interaction during copying fully passed. The title still showing "Queued" while source cleanup resumes is an observed defect, and a minimal fix of the displayed state is in progress; the published 0.1.9 files are kept as they are; next, a separate 0.1.10-dev candidate will re-verify this defect and interaction during copying for real, and only after that passes will the install package be updated.

The only current test instance is PID94407; the exact path/explicit synthetic arguments are in `a21-launch.json`; root run-77cb60b621844ef18a3955921afd895b, task completed. This round strictly did not proactively access the real NAS/existing models. There was also an isolation incident where a query after CUA quit unexpectedly launched PID88023 without arguments: it was stopped, and a local audit of the default state found no new tasks/writes, but reading the default configuration or scanning old folders cannot be ruled out; see cua-quit-relaunch-incident.json and default-state-local-audit.json. From now on, first check the PID and launch explicitly, then bind CUA; querying an app that has quit is forbidden.

Overall not finished; A08/A18 FAIL and A01/A02/A15/A23 BLOCKED remain; A21 is FAIL for now, and the item-by-item summary table will be updated once there is evidence after the fix. The older checkpoints below are history only and are not current next actions.

# Latest: 0.1.9 installed version verified · 2026-11-15

The candidate MLX mouse round trip and the continuous two-axis resizing of the main window/details specified for this round passed, and the details table header is stable as a real 12pt semibold. The second manual reply for details produced 88 resize samples; 53 end checks and 69 independent checks had no failures. Only after that was 0.1.9 made; the build from independently unzipped source took 28.07 seconds, and signing and actual main window/details screenshots of the installed copy passed. The only current installed copy is PID84424; launch arguments and hash in evidence/ui-native-0.1.9/installed-launch.json. The original 316 synthetic members are unchanged, and the four tasks are still completed; do not rerun the passed MLX again or ask the user to repeat the resizing.

First read DELIVERY_0.1.9.md, ACCEPTANCE_0.1.9.md and UI_NATIVE_0.1.9.md. Overall still 15 PASS / 2 FAIL / 6 BLOCKED; A01 default double-click/configuration, A02/A15 actual mount, A06 independent other starting points/same side/missing shards, A21 large-file interaction and A23 complete delivery are not all closed, and A08/A18 are still FAIL. The user currently only authorizes synthetic data; do not automatically connect to the real NAS, the default configuration, system shares or existing models. The old 0.1.8 App/Probe/manifest are archived in dist/releases/0.1.8, and the two old ZIPs are unchanged. The candidate and the official version differ only in About, but native events do not pose as a rerun on the official version; this round did not rerun the mock/the old 20 protocol items.

The following are historical continuation records; the old "waiting for details / not packaged" status has been replaced by the results above.

# Latest native candidate continuation · 2026-11-15

After the user's first "resized" reply, continuous two-axis resizing of the main window PASSED: 11 actual live_resize samples, minimum 1200×780, final 1521×983, all 306 cards uniformly 160 high, 6211 end checks with 0 failures. Details only had an 800×712 activation record and no resize yet; it was reopened, and only additional evidence for details was requested. The later tilted thumbnail screenshots are excluded; the install package stays unchanged. The current block is narrowed to actual resizing of details and qualified screenshots; the main window is no longer listed as to-do. See manual-resize-verification.json.

**Not finished yet.** After ruling out parallel instances with the same bundle, the single candidate PID65828 was bound by exact path successfully, and the MLX six-member real mouse round trip is done: two jobs completed/published/cleaned6, and the 316 members exactly back to the baseline. The fixed 800×712 details passed an actual audit of 53 items with 0 failures, and the table header is stable at 12pt semibold. The tool's 4 short edge drags caused no actual size change; the user was asked to slowly drag both windows larger/smaller, and we are waiting for native logs and a reply. At the user's request the install package stays unchanged; nothing is packaged before continuous resizing passes. See `UI_NATIVE_0.1.9.md`, `evidence/ui-native-0.1.9/`; multiple instances is a direction of investigation backed by evidence, and we do not claim that the tool's root cause is permanently fixed.

# Latest native UI additional evidence · 2026-11-15

**Not finished yet.** After the user brought it to the front, the actual window/member details of the installed 0.1.8 were visible, and the five-shard mouse round trip by the title finished; the two tasks cleaned up 5 shards each, SHA/size/mtime match, no nesting, 311 unrelated members unchanged. Stable default/compact audits of 306 cards had 6167 checks each with no failures; actual mouse width of details 800→850 pt. But an independent re-check found that the table header went from 12pt semibold → 11pt regular, which the old 50-item audit missed. The real underlying table header font has been fixed and assertions before/after drawing added; the separate 0.1.9-dev candidate passed three sizes, 6 images/18699 checks with 0 failures, and 28 independent binding checks passed. The MLX round trip, other starting points/same side/missing shards and continuous two-axis resizing are not done yet; the tool again gave noWindowsAvailable/cgWindowNotFound, and the new candidate also failed before binding on a brand-new synthetic root; this is not interpreted as a confirmed locked screen. See `UI_MOUSE_0.1.8_RESUMED.md` and `evidence/ui-mouse-0.1.8-resumed/`.

No NAS/system share/existing model operations this time. The old 0.1.8 install package is unchanged and does not contain the offline cancel fix below. The new candidate contains the font and cancel fixes, but it is not a new official release, and the old images are not rebound to the new version. The old 0.1.8 acceptance is truthfully 14 PASS / 3 FAIL / 6 BLOCKED (A05 adds the observed font defect); after the candidate fix, actual mouse is still BLOCKED; the new candidate PID59765 has ended, and the 19 synthetic members are unchanged.

# Latest bounded additional evidence: reconnect with the same identity after offline cancel · 2026-11-15

**In this batch, 1 new combination PASSED after a fix; the product is not finished yet.** The old 20 items were only reviewed, not rerun; verified: socket cut when the real second member was at 65,536 bytes → offline cancel → a new process reconnects with the same GUID/volume/root identity, and refresh/schedule do not automatically move it again. Found and minimally fixed a problem where Transfer.swift wrongly wrote UNKNOWN because it was offline, although there was no publish intent; the real UNKNOWN guard is kept. On an explicit retry, only one staging disposition was refused, there were 0 successful deletes/publishes, and all source staging was kept. See `A14_CANCEL_RECONNECT_0.1.8.md`, `evidence/cancel-reconnect-0.1.8/summary.json`.

The fix is in the current working tree and in a separate scratch candidate; **the existing 0.1.8 App/install ZIP/source ZIP are unchanged and do not contain this fix**. The old clean build and protocol evidence keep their original input boundaries and cannot pose as a full pass of the current fix. A08 FAIL/A15 BLOCKED/A18 FAIL are unchanged. This time the desktop, the real NAS, the default configuration, system shares, existing models and GitHub were not operated on; the fixture/Probe have both exited, and the failure state is kept. This bounded batch is over; the tests are not extended automatically.

# Current mouse acceptance fix 0.1.8 · 2026-11-15

**Not finished yet.** The 0.1.7 real window screenshots/mouse attempts have been added: dragging the right edge changed the width once, but continuous two-axis resizing was not completed; dragging the title selected text, zero tasks/316 original files all unchanged. 0.1.8 fixed the card hitTest/text selection and a misleading refusal hint, and the arm64 build passed; real mouse re-verification is still blocked by `cgWindowNotFound`. Build/code checks cannot be written up as a drag PASS. See `UI_MOUSE_0.1.8.md` and `evidence/ui-mouse-0.1.7/summary.json`.

Currently only synthetic data is authorized; the real NAS/system shares/existing models were not touched. The 0.1.7 App and manifest are stored in dist/releases/0.1.7; the old ZIPs are unchanged. Next, first get a complete foreground window, then on the same newly created synthetic root re-verify the MLX/five-shard mouse round trip, continuous resizing and the details button. The product is currently still 14 PASS / 2 FAIL / 7 BLOCKED; the A08/A15/A18 gaps were not closed by the UI fix.

# Current UI 0.1.7 · 2026-11-15

This round's three UI improvements passed actual .app rendering: library header 136→108pt, single-task area 124pt/empty task area 48pt, footer and details buttons 20pt from the bottom, dynamic height measurement for details, ordinary pause in grey. Model cards stay 160pt, with text starting point/font size unchanged. Main 6 images, 307 cards, 18,789 checks, 0 failures; additional empty-task evidence, 306 cards, 18,681 checks, 0 failures; this is not mouse/screen acceptance. The wide size is the current screen's actual content 1728×962 and must not be written as 1800×1100.

App/install ZIP/source ZIP produced; unzip/signing/independent source build in 27.49 seconds passed; the actually running executable and the unzipped install executable have the same hash. Evidence `evidence/ui-0.1.7/summary.json`, notes `docs/UI_0.1.7.md`. All data only in a newly created synthetic project root; original member hashes unchanged; no NAS/system share/existing model operations. 119 core, coordinator, Probe and dependency files are unchanged relative to the 0.1.6 source; protocol tests not rerun. The old 0.1.6 App/Probe/manifest are in dist/releases/0.1.6; the old ZIPs and failure records are kept.

The complete product is still 14 PASS / 2 FAIL / 7 BLOCKED, not finished; see ACCEPTANCE_0.1.7.md. The layout sub-items of P0-03/05/10 have new evidence; the other P0 mappings and gaps carry over from the 0.1.6 section below, and A08/A15/A18 etc. cannot be rewritten because a UI sub-item PASSED. The next step is still the UI feedback specified by the user, and real interaction acceptance once authorization/tools are available; do not touch the real NAS automatically.

# Current 0.1.6 · 2026-11-15

**Not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED.** This round finished the production SMB routing, strong identity across reconnects, and the UNKNOWN/cleanup recovery integration; 20 different real isolated loopback scenarios PASS on the same release Probe. Not a mock, not a NAS device/system mount test, and the debug rerun counts are not added on top. First read `ACCEPTANCE_0.1.6.md`, `A08_PRODUCTION_0.1.6.md`, `evidence/smb-loopback-v3/a08-production-0.1.6-summary.json`.

The code path is App/Coordinator/TransferEngine → SMBTransferEngine → CSMBTransport → the libsmb2 locked in the project. Only the `modelshelf-isolated-v3` identity profile is qualified; an unknown publish is only checked read-only and not resent, and service restart/identity loss/foreign objects with the same content refuse source cleanup. Source cleanup verifies content member by member while keeping the same DELETE handle, and refuses concurrent writes. Standalone manual delete/restore is not yet connected to the new backend. Operations on the real NAS/system shares/existing models are still forbidden this round.

The UI improved the text and safe buttons for unknown publish, pending source cleanup and unknown capacity; the sizes of the same kind, model cards 160pt/task rows 124pt, are kept. Actual .app AppKit view rendering of 6 images at three sizes passed, and 306 cards and a real paused task were checked; see UI_0.1.6.md. Install unzip/signing/independent source rebuild and actual opening of the installed copy are verified; exact paths in DELIVERY_0.1.6.md; rendering does not pose as screenshots/real mouse operation. The two earlier rounds of transparent-background rendering were judged invalid and are kept; the new CGContext composition passed independent bitmap verification, and the final run-80eff81ea88743c7876ce5077e8fe1bc passed its checks with 0 failures.

P0 mapping: P0-01/12→A01/A23 build archive in progress, complete delivery BLOCKED; P0-02/06/07→A02/A06/A08 production protocol scope passed, real NAS/drag not verified; P0-03/05→A05/A20 UI re-check at three sizes; P0-04→A03/A04 full list/missing shards passed on the real protocol; P0-08/11→A13–A17/A22 new reconnect/recovery scope passed, mount rename not tested; P0-09→A18 standalone deletion still FAIL; P0-10→A21 large file/actual interaction still BLOCKED.

The following are kept historical checkpoints and do not stand for new results or authorization boundaries of the current version.

# Continuing: production SMB path 0.1.6 · 2026-11-15

The user's latest authorization was extended to production backend integration, identity across reconnects and implementing recovery states; data operations are still limited to isolated loopback newly created in the project and synthetic fixtures. The old boundary "must not connect to production" was replaced by this explicit authorization; the real NAS, system shares and existing models are still forbidden. The old 0.1.5 App/Probe/manifest are saved in dist/releases/0.1.5, and the old ZIPs are kept.

Implementing the actual TransferEngine → SMBTransferEngine → CSMBTransport → vendored libsmb2 path and the Coordinator/App/Probe integration; the new code is still in build and real protocol acceptance and cannot be recorded as PASS. Identity is limited to the real ServerGUID, volume serial, FileInternalInformation and creation time of modelshelf-isolated-v3; across a service epoch or when identity capability is lost, UNKNOWN is kept. After the current stage, UI takes priority.

# Latest real SMB loopback · 2026-11-15 (production still 0.1.5)

The user has explicitly allowed setting up a writable isolated loopback service in this project; the old paragraph's "this round must not start any service" has been updated within the limits of this authorization. **8 focused real protocol scenarios passed; the product is not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED, A08 still FAIL.** Final C build `20261115T031342Z-ee150b3fae3c4dbeb8691bb9c7859215`; full run `68be354165ce4829b256f07e87edb951`, concurrency additional-evidence run `6bb9cb9f6b8944edad9def4ac0043f69`. 9 real SET_INFO, 5 commits, 4 refusals, 0 resends on recovery; source kept, 8 services exited normally. Not a mock, not a NAS, and not connected to production/source cleanup.

First read `docs/A08_LOOPBACK_20261115.md`, `experiments/smb_loopback_v2/README.md`, `evidence/smb-loopback-v2/DELIVERY.json`. After a bind EPERM in the default sandbox, it was run as authorized; the service always binds only to 127.0.0.1. Found and fixed a Darwin select ABI problem in the test service; the old failures are kept. Client persistent object identity and the production pending/UNKNOWN adaptation are not finished yet; evidence about the backing inode must not be treated as a product capability.

The next priority, the UI, has had a static check, and no clear layout defects were found; currently no desktop control tool is available, and the actual run and screenshots are NOT RUN. See `docs/UI_NEXT_REVIEW_20261115.md`. Do not ask for an unlock again, and do not start the old default NAS configuration. The real NAS/system shares/existing models are still outside this authorization.

# Latest candidate API tool · 2026-11-15 (production still 0.1.5)

**Not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED.** Added `experiments/smb_candidate_api_v1`, which compiles an offline probe of the real libsmb2 API from the existing approved working tree; 10 binary gates passed; 17 new input/source lock boundary tests passed. 55 C + 38 headers locked before and after; final build `20261115T024929Z-266e531f5c144a19bbeb716e6983b4e2`, final input test `offline-vz9zpp8u`. No SMB API was executed, no service was started, and nothing was connected to production; the old 27 mock items were not rerun.

Received the evidence summary of the pinned-commit connector handed over from the root session; the actual local build is still LOCAL_WORKTREE_HASHED, not a run verification of that pinned commit. First read `docs/SMB_CANDIDATE_API_V1.md` and the `README.md` of the experiment folder. All 16 real protocol cases NOT RUN; the current session has no desktop control tool available, and the App was not launched, the default configuration was not read and no unlock was requested. Later work needs exact source binding, an approved writable loopback runner and a reliable identity/stage observation adapter; when they are missing, keep UNKNOWN, and source cleanup or blind resends are forbidden. The new tools and the old products/evidence are archived separately.

# Latest isolated experiment · 2026-11-15 (production still 0.1.5)

**Not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED, unchanged.** Added the standalone mock `experiments/smb_candidate`; the unified run `run-a8d_hekq` is 27 tests / 0 failures / 0 errors; this is not a production test or real SMB acceptance. The pinned candidate commit cannot be read locally, and the existing loopback fixture lacks WRITE/SET_INFO; the source semantics are not verified, and protocol tests were not run. A trusted commit receipt, stable object generations etc. are explicit model assumptions and cannot be used to connect to production or to change A08/A15/A18 to PASS.

First read `docs/SMB_CANDIDATE_20261115.md` and `experiments/smb_candidate/README.md`; the new evidence is in `evidence/smb-candidate-20261115/`. This time there was no access to the NAS, the desktop, credentials/private configuration or real models; no source deletion, no permission changes, no service installation; the root README, the existing ZIPs, the 0.1.5 acceptance and the build records stay as they were. The next step is first to get the exact pinned source and check the real protocol and identity contract; the working tree cannot replace the specified commit, and rerunning old tests cannot pose as progress.

# Current checkpoint · 0.1.5 / 2026-11-14

**Not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED.** First read `ACCEPTANCE_0.1.5.md`, `evidence/acceptance-status-0.1.5.json` and `evidence/resume-v015/local-scope.json`. This round strictly did only local safe development: no NAS, desktop, credentials/private configuration, permission changes, system Trash or permanent deletion; no unlock requested. This round's 30 selected safe tests all PASS; the 100 tests of 0.1.4 are still the historical full record and cannot be added up to claim that all 130 passed.

New implementation: supported/unsupported/unknown capability classification and explicit refusal errors; real progress of the current member and a note about resending from the start; restore problems are persisted, the record to restore is chosen by full ID, and app moves are distinguished from checks that the original path already exists. The review found a mismatch in the same-name menu, a stalled queue after cancel, and historical records wrongly called this round's check; all are fixed, and the safe-v2 regression passed.

Current App SHA-256: `dbe337eb2d1b9240fc8ace40e59b16148f21805ab3319ea9581f7157b91360ee`. The actual release Probe exited 99 after writing 4MiB of the second member; the new process re-hashed the first member and reused it, the second member was sent again from zero, and the full payload matches the source hash; it paused before publishing, with all sources kept. Evidence `resume-v015/member-process-recovery.json`; this is a local process failure, not an SMB disconnect or a test of a published whole package. The new fixture `.test-data/resume-v015`, about 83MiB, is kept; historical data is not cleared. No new mounts or repositories.

A08's safe compatibility fallback still has no proof; it stays fail closed and does not fall back to an ordinary rename; A15 real SMB disconnect and A18 real NAS/Trash are still not closed. The card size/font code was not changed; the new restore picker and status text were not tested on the desktop. If the next round is still limited to local work, only run the safe entry point `/bin/zsh scripts/test-local-preserving.sh`; do not run the full suite, which includes permanent deletion/permission changes, by default. To reproduce from source use `python3 scripts/member-recovery-acceptance.py`; the fixture only allows APFS folders inside the current project's .test-data with a fixed marker/layout, and the state stops before publishing.

This version's products: `dist/ModelShelf.app`, `dist/ModelShelf-0.1.5-arm64.zip`, `dist/ModelShelf-0.1.5-source.zip`. The old 0.1.4 App/manifest are in `dist/releases/0.1.4`; the old ZIPs and evidence are fully kept. The independent source build/unzip used run-name `local-015`; the 19.10-second clean build, signing, source SHA and install unzip PASS, see `evidence/delivery-verification-local-015.json` and `dist/DELIVERY_CHECK.json`; an archive PASS cannot be taken as a desktop PASS. Later real-environment and manual steps are listed separately in this version's acceptance report and are not required this round.

## 0.1.5 P0 mapping

| Work item | Related acceptance | Status | Current progress/gap |
|---|---|---|---|
| P0-01 Mac product | A01/A23 | BLOCKED | Built; desktop not operated this round |
| P0-02 Configuration/NAS | A02/A08/A15/A19 | FAIL | Capability classification and refusal passed; real SMB compatibility unresolved |
| P0-03 Two-column cards | A05/A06 | BLOCKED | Layout code kept; run acceptance of the new version missing |
| P0-04 Complete package | A03/A04/A19 | PASS | Explicitly inherits the 0.1.4 scan/member evidence |
| P0-05 Metadata/details | A03/A05/A20 | BLOCKED | Old evidence for the logic kept, new screenshots missing |
| P0-06 Two-way drag | A06/A08/A13 | FAIL | UI not operated this round; SMB gap remains |
| P0-07 Source cleanup after complete publishing | A04/A07–A12/A16/A17 | FAIL | Original checks not weakened; only added recovery that keeps the source before publishing; SMB failed |
| P0-08 Pause/cancel/resume | A09/A13–A17/A22 | BLOCKED | Second-member interruption/substitution/resend passed; real disconnect not verified |
| P0-09 Conflict/deletion | A12/A18 | FAIL | Restore state/ID selection completed; real NAS/Trash not passed |
| P0-10 Performance/responsiveness | A13/A20/A21 | BLOCKED | Small fixture this round; large files or UI not re-verified |
| P0-11 Paths/persistence | A02/A15/A19/A22 | BLOCKED | Local fake mount/identity change refusal passed; real reconnect missing |
| P0-12 Reviewable delivery | A01/A05/A08/A21/A23 | BLOCKED | ZIP/source/evidence archived; actual run and NAS acceptance still missing |

The following are historical checkpoints; later authorization follows the latest local restrictions; do not follow old paragraphs to automatically operate on the NAS, the desktop, deletion or permissions.

# Current checkpoint · 0.1.4 / 2026-11-14

**Not finished yet: 14 PASS / 2 FAIL / 7 BLOCKED.** First read `ACCEPTANCE_0.1.4.md` and `evidence/acceptance-status-0.1.4.json`. Publish state reconciliation, late conflict rename/cancel, bookmark intent before deletion and restore are fixed; 100 tests/0 failures, 13 C boundary cases, actual Probe crash recovery at five stages, three offline/substitution simulations and real two-way APFS cross-volume passed. There is no real SMB move pass this round.

Current release App SHA-256: `3e5b4654c3b828092d6201a24a7f2a8bd89dd87c2a99cca3064a66fe5ff92752`. The 0.1.4 desktop open, real drag, three-state screenshots and 306-card interaction are still blocked by the locked screen; a manual unlock was requested. 0.1.3 screenshots cannot be rewritten as 0.1.4. The earlier complete fixes to card look/size/font/boundary layout are kept, and the four UI source files are byte-identical.

The safe SMB interface gap remains; the known failures of A08/A18 are not fixed, and A15 is blocked. The new interface boundary is in `evidence/resume-v014/SMB_INTERFACE_BOUNDARY.md`. Do not log in again and again in place of a compatibility fix, and no fallback to an ordinary rename is allowed. Real Trash/TCC restore has not passed either. Do not delete real models or change global permissions.

The isolated APFS test image has been unmounted; `.test-data/cross-v014.sparseimage` is kept. The new UI synthetic roots are `.test-data/ui-v014/local` and `remote` (the latter is only local APFS, not a NAS). It contains 306 local cards and a 512MiB file; it is not configured in the UI. After unlocking, first use CUA to switch the running old 0.1.3 instance to these two folders and quit it normally, then open the 0.1.4 installed copy, so that the old NAS configuration does not reconnect automatically. The last confirmed location of the old instance was `.test-data/install-check-013/ModelShelf.app`; after the screen locked, the current process identity was not proven again and must be re-confirmed. The 0.1.4 clean build/unzip re-check used the unique run-name `recovery-014`, and the desktop open should point to `.test-data/install-check-recovery-014/ModelShelf.app`; install ZIP unzip, signing, source hash and a 17.12-second independent clean build PASS, see `evidence/delivery-verification-recovery-014.json`; that copy has not actually been opened yet.

Next: after unlocking, use the actual UI to finish two-way dragging of the folder package and the five shards, check independent hash/no nesting/source cleanup, and record real screenshots during copy or verification, member details, minimum/default/enlarged windows, 306 cards and search/pause. Copying 512MiB locally is fast; if it cannot be observed for long enough, it is allowed to adjust the scale with the existing synthetic fixtures in the project test root; do not simulate progress. Then add the real Trash synthetic restore; test the NAS only after both the safe interface and an authorized isolated mount are confirmed. After the new evidence is done, re-seal the source ZIP and audit the whole archive; there is no need to rerun unchanged core tests without reason.

Old version products/screenshots/failure logs are all kept; the historical table below does not mean the current version has run it.

## 0.1.4 P0 work list

| Work item | Related acceptance | Current status | Matching implementation and evidence entry |
|---|---|---|---|
| P0-01 Mac product | A01/A23 | BLOCKED | App/ZIP built; actual open blocked by the locked screen |
| P0-02 Configuration and NAS | A02/A08/A15/A19 | FAIL | LibraryRoot; real SMB safety capability not completed |
| P0-03 Two columns with uniform cards | A05/A06 | BLOCKED | Four UI files same as 0.1.3; this version's screenshots/drag to be verified |
| P0-04 Complete package recognition | A03/A04/A19 | PASS | Scanner; tests-v3.log |
| P0-05 Details and metadata | A03/A05/A20 | BLOCKED | Scan logic passed; real capture of this version's details to be verified |
| P0-06 Two-way whole-package drag | A06/A08/A13 | FAIL | APFS engine two-way passed; this version's UI blocked, SMB failed |
| P0-07 Source cleanup after complete target | A04/A07–A12/A16/A17 | FAIL | Transfer; local/cross-volume/recovery passed, SMB gap remains |
| P0-08 Pause/cancel/resume | A09/A13–A17/A22 | BLOCKED | 100 tests and actual process recovery passed, real SMB disconnect not verified |
| P0-09 Conflicts and deletion | A12/A18 | FAIL | Late conflict fixed; delete bookmark restore passed the holding test, real NAS/Trash not closed |
| P0-10 Performance and responsiveness | A13/A20/A21 | BLOCKED | 512MiB I/O recorded; this version's 306-card interaction to be verified |
| P0-11 Paths and persistent data | A02/A15/A19/A22 | BLOCKED | Safe reconciliation for source offline/substitution passed; real reconnect to be verified |
| P0-12 Reviewable delivery | A01/A05/A08/A21/A23 | BLOCKED | This version's actual run screenshots and SMB acceptance still missing |

# Latest continuation · 0.1.3 / 2026-11-14

Overall not finished yet. This time the black-text-on-black-background cards exposed by the complete screenshots were fixed; actual screenshots of the installed version at default/compact/enlarged/long name/member details passed. First read ACCEPTANCE_0.1.3.md and evidence/ui-appearance-0.1.3/screenshots.json. NAS A08/A15/A18 are still not closed; this version's in-transfer screenshots and the A06/A21 retests have not been run yet, and historical evidence is not rewritten. The old 0.1.2 products are saved in dist/releases/0.1.2; current installed copy .test-data/install-check-013/ModelShelf.app.

# Current continuation · 2026-11-14

0.1.2 implemented the recovery safety fixes, 58 tests / 0 failures; real Probe exit 99 after publishing with recovery, and APFS two-way small fixtures passed. App/ZIP build and actual open passed; complete screenshots are still affected by Stage Manager and are pending. There is currently no SMB mount; no safe system mount fallback was found, and A08/A15/A18 are not closed. See ACCEPTANCE_0.1.2.md. The historical version states below are kept and do not mean they were run again this round.

# Work status

**The current UI improvements are actually verified: UI-01/02/03 and the operation regression PASS.** 0.1.1 uses a uniform card and font layout; real window resizing, 306 cards, the member table, six-member/five-shard two-way drag and 2 GiB pause/cancel passed. Final install ZIP unzip, signature check, independent source build and Finder open passed; the current App SHA-256 is 8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b. New acceptance entry points ACCEPTANCE_0.1.1.md / UI_REFINEMENT.md. The 0.1.0 core baseline below keeps its original version identity, and the SMB items that did not pass stay as they are.

**Not finished yet.** Wrap-up on the afternoon of 2026-11-01: A01–A23 are **20 PASS / 2 FAIL / 1 BLOCKED**. The actual Mac desktop, the APFS file flows and the complete delivery evidence are verified; real SMB moves and permanent deletion did not pass, and disconnect during transfer is still blocked. See ACCEPTANCE_REPORT.md; the partial passes below must not be used to claim that the product is finished.

Project /Users/user/Projects/Model_Switch, initially empty, no applicable AGENTS.md, no unrelated changes and no Git commits. Chose Swift/AppKit + Foundation/CryptoKit + C, for which the toolchain was already present, arm64, macOS 14+, zero third-party dependencies. The written requirements take priority; not extended to chat, inference, a download marketplace or automatic hot/cold scheduling.

| Work item | Implementation | Acceptance mapping and evidence entry | Status |
|---|---|---|---|
| P0-01 Runnable Mac app | Sources/ModelShelf; scripts/build-macos.sh | A01/A23; ui-installed-final.json, delivery-verification-final-ui-v4.json | PASS |
| P0-02 Local/NAS configuration | Models.LibraryRoot; Coordinator.configure/refresh/rebound | A02/A08/A15/A19; ui-smb-offline-final.json, smb-safety-v2.json | FAIL: configuration, scanning, rebinding passed; current SMB moves fail |
| P0-03 Two columns with uniform cards | Views.CardView/LibraryPanel; MainWindow | A05/A06; screenshots.json, records of actual two-way drag | PASS |
| P0-04 Complete model package | Scanner, PackageSpec, manual registration | A03/A04/A19; tests-final-ui-v4.log, member screenshots | PASS |
| P0-05 Metadata and details | Scanner; MainWindow.details/search | A03/A05/A20; ui-305-*.txt, screenshot 16 | PASS |
| P0-06 Two-way drag whole-package move | CardView/LibraryPanel; Coordinator queue | A06/A08/A13; ui-mlx-*.json, ui-shards-*.json | FAIL: APFS two-way UI passed; SMB two-way failed |
| P0-07 Source cleanup after complete target | Transfer; CSafeFS | A04/A06–A12/A16/A17; cross-volume, hash, faults and safety gates | FAIL: APFS safety flow passed; SMB publish/source cleanup capability insufficient |
| P0-08 Pause/cancel/disconnect/restart | Transfer; Store; Coordinator | A09/A11/A13–A17/A22; ui-app-crash-final.json, ui-cancel-copying-final.json | BLOCKED: verified except real SMB disconnect during transfer |
| P0-09 Conflicts and whole-package deletion | MainWindow; Deletion | A12/A18; ui-conflict-files.json, trash-finder-restoration.json | FAIL: local Trash/confirmation/scope passed; NAS permanent deletion failed, and the app's direct Trash restore is limited by TCC |
| P0-10 Performance and interface responsiveness | 4 MiB I/O; background queue | A13/A20/A21; performance-final-v4.json, 305 cards and interaction during transfer | PASS: limited to the tested APFS scenarios |
| P0-11 Paths and persistent data | LibraryRoot; CSafeFS; Store | A02/A15/A19/A22; root identity, actual force quit and rebinding | BLOCKED: real SMB disconnect during transfer still to be verified |
| P0-12 Reviewable delivery and verification | dist, docs, evidence, source/lock records | A01/A05/A08/A21/A23 | FAIL: delivery files and screenshots complete, required SMB acceptance not passed |

The table above is the 0.1.0 baseline; evidence paths are relative to evidence/. 43 XCTest / 0 failures; five-stage real Probe exit/restart; recovery of the actual desktop App after SIGKILL; real two-way between different APFS volumes; real UI folder/five-shard two-way, conflict rename, pause/cancel/reopen, recovery from a partial source cleanup failure, 305 cards and the minimum window; system Trash and Finder restore were all actually run. The source ZIP of this baseline was cleanly built in a separate folder, and the install ZIP was unzipped and opened via Finder; App hash c4de0f2c2aaa2d7b1f517b12ee64ea0fc0119ea8253d0687ec6bf7a1150fb089. 0.1.1 did not rerun the unchanged core tests; the new UI operations and their binary identity are recorded separately.

## Key fixes this round

- Root enumeration does not share a cursor, fixing repeated scanning and the unallocated projector check; shard header consistency and missing shard/index/shared cache blocking cannot be ignored manually.
- Target/source folder identity, the staging folder owner token, the source hash, the complete final target and the remaining members are all checked again; publish races, log failures and folder sync failures stop dangerous operations.
- Unfinished tasks lock both source and target; cancel-queue races and old button snapshots cannot rewrite completed tasks.
- After the real SMB ENOTSUP, added a preflight of the no-overwrite rename capability of the source/target volumes; never fall back to an ordinary overwriting rename.
- Offline cancel first persists the cancel intent; after reopening and rebinding, the button only retries the staging cleanup and cannot copy again; a new regression test passed.
- Historical tasks save the source side direction, so changing the library configuration does not reverse historical directions. The standard window/edit menus, Command-W in details and the minimum window entry point have been tested for real.

## Remaining conditions and safe wrap-up

The insufficient safety capability of actual mounts for A08/A18 is the current product compatibility gap. Syscall probing and research of the official interfaces have been done; the user must not be asked to log in again and again. A15's disconnect during transfer depends on it. First a real SMB path that meets the original publish contract must be proven, then acceptance continues; the full investigation is in evidence/SMB_LIMITATION.md.

The user's /Volumes/Share is kept; the three dedicated mounts of this task have all been unmounted. On the NAS only three synthetic folders remain, 16 files in total with 490 bytes of content (including failed staging/probes); the exact list is in nas-synthetic-retained-final.json. The three synthetic Trash entries have all been restored, and no junk is left for the user to handle. No real models were deleted, nothing was published publicly, nothing was bought, no messages were sent, and no system security settings were changed.

The one-off morning modelshelf reminder has been deleted, and no duplicate wake-up was added. The platform's old goal still shows paused, and the tool cannot set it to active; this round continued under the explicit authorization to continue and did not mark it complete. Continuing now needs a specific change in the SMB capability conditions; the exact resume entry point is in NEXT_SESSION.md.

## Installed version screenshots completed · 2026-11-01 16:08

After the user unlocked and brought it to the front, the main window and six-member details of the instance unzipped from the final ZIP were captured and passed; the running process is unique, and the binary SHA-256 is still 8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b. Evidence in ui-layout-0.1.1/run-3/34, 35 and installed-process-after-unlock.json; the old blank images 32/33 are still excluded. Only evidence and archives were added; the implementation was not changed and no new NAS writes were done; A08/A18 FAIL and A15 BLOCKED stay.
