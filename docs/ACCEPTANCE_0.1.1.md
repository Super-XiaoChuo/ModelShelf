# ModelShelf 0.1.1 current acceptance and delivery

**Not finished yet. Required items: 20 PASS / 2 FAIL / 1 BLOCKED.** The user's three UI requirements and the new APFS operation regression passed; the real NAS two-way move A08 and permanent delete A18 failed, and disconnect during transfer A15 is blocked.

2026-11-01, Apple Silicon Mac, macOS 27.2 (26B5091g), Xcode 27.1, Swift 6.4. App arm64, minimum declared macOS 14 (only tested on this machine's system). Zero third-party dependencies, ad-hoc signed, not Developer ID signed/notarized.

Current App SHA-256: `8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b`.

## Evidence carry-over rules

0.1.1 changes only the native UI, the version and the docs. The nine core, queue coordination and C file operation files are byte-for-byte identical to the 0.1.0 source package; the original 43 XCTest, real cross-volume, process failure and force-quit recovery evidence keep their original version and were not rerun this round. The table below marks the new run verification item by item; the full original observations and evidence list are in the [0.1.0 baseline](ACCEPTANCE_REPORT.md) and `evidence/acceptance-status-0.1.1.json`. PASS does not mean that all historical tests of that item were rerun this round.

## Results by item

| ID | Status | New 0.1.1 verification or carried-over scope |
|---|---|---|
| A01 | PASS | Unzipping the final 0.1.1 install ZIP, arm64/ad-hoc check, 17.81-second clean source build, Finder open and single-process path check passed. |
| A02 | PASS | Reopening the final installed version kept the left and right libraries, actually scanning 5 local packages and 2 SMB packages; SMB was read-only this round. |
| A03 | PASS | After two-way APFS drags of six-member MLX and five shards, independent hashes match member by member; the native member table lists the complete list. |
| A04 | PASS | The real missing-shard card shows a clear error and keeps the uniform size; the unchanged core rejection path tests were not rerun. |
| A05 | PASS | UI-01/02/03 all PASS: all model cards 160 pt, left and right equal width in the same window; uniform fonts/alignment, main window at four sizes, member window at three sizes. |
| A06 | PASS | With the current binary, six-member MLX and five GGUF shards were both actually moved both ways through the UI, full hash, source cleanup, no nested duplicate package name; APFS only. |
| A07 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A08 | FAIL | Not rerun this round; original status and remaining conditions kept. |
| A09 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A10 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A11 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A12 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A13 | PASS | Real pause and continue during a 2 GiB copy; the unfinished large file was copied again; window and task button layout passed. |
| A14 | PASS | Canceled at about 860 MB after actually continuing; both source files' hashes unchanged, the final target does not exist, the task's own staging folder was cleared. |
| A15 | BLOCKED | Not rerun this round; original status and remaining conditions kept. |
| A16 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A17 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A18 | FAIL | New: in the 306-package interface, canceled after the delete confirmation; the fixture was not deleted. The original NAS delete FAIL and the TCC limit on direct Trash restore both stay. |
| A19 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A20 | PASS | Real scrolling of 306 cards/searching item 299, member details; the final installed version reads the real library capacity. |
| A21 | PASS | Interaction with 306 cards and pause/continue/cancel during a 2 GiB copy were actually run; performance numbers still use the unchanged engine baseline; no claim of measured NAS or hardware bandwidth. |
| A22 | PASS | Not rerun this round; original status and remaining conditions kept. |
| A23 | PASS | Current App/installer package/source, build, three real pictures and item-by-item versioned evidence are complete; the installed version's main window/member details 34/35 were reshot and passed; the old blank 32/33 are kept and excluded. |
| B01 | NOT TESTED | Not rerun this round; original status and remaining conditions kept. |
| B02 | NOT TESTED | Not rerun this round; original status and remaining conditions kept. |
| B03 | NOT TESTED | Not rerun this round; original status and remaining conditions kept. |

## Current delivery and shortest use

- App: `dist/ModelShelf.app`; install: `dist/ModelShelf-0.1.1-arm64.zip`; full source/dependency record/scripts/evidence: `dist/ModelShelf-0.1.1-source.zip`.
- Unzip the install ZIP, put the App in your own Applications folder and double-click it; choose the left and right libraries, check the members first, then drag the whole card. The current my-nas SMB can only browse/scan; the safety capability preflight rejects move and permanent delete.
- Unzipped in a separate install folder inside the project and opened through Finder; the only running instance now is `.test-data/install-check-ui-layout-011-final/ModelShelf.app`; not installed to `/Applications`. Install-and-open is proven by the real main window AX, the exact process path and the match with the ZIP binary.
- The source ZIP passed a separate clean build in 17.81 seconds; at the end only docs and evidence were added, and the 18 build inputs still match item by item. Recorded in `evidence/delivery-verification-ui-layout-011-final.json`, `evidence/ui-layout-0.1.1/installed-open.json` and `dist/DELIVERY_CHECK.json`.

## Real run screenshots

- Final installed version, main window: `evidence/ui-layout-0.1.1/run-3/34-installed-main-after-unlock.jpg`.
- Real transfer: `evidence/ui-layout-0.1.1/run-3/21-transfer-copying.jpg`, 2 GiB APFS synthetic fixture, not NAS.
- Final installed version, six-member details: `evidence/ui-layout-0.1.1/run-3/35-installed-members-after-unlock.jpg`.
- All sizes, long names, missing shards, 306 cards and the paused state are in [UI_REFINEMENT.md](UI_REFINEMENT.md). The images are unedited native screenshots; SHA and validity are in `evidence/ui-layout-0.1.1/screenshots.json`.
- The extra install screenshots 32/33 are blank pictures; the tool then clearly reported a locked screen; the original failure record is kept and excluded. After the user unlocked, 34/35 were reshot successfully, and the current screenshot status is PASS; the exact run path and hash are in `evidence/ui-layout-0.1.1/installed-process-after-unlock.json`.

## Performance, limits and next steps

Performance keeps the baseline of the unchanged engine: 2 GiB on internal APFS with warm cache, copy 2.088 seconds, cumulative re-verification 4.501 seconds, total 6.962 seconds, Probe peak RSS about 16 MiB; see the baseline report and `evidence/performance-final-v4.json`. There is no successful NAS throughput data; 10GbE, Thunderbolt and NFS are not tested; it does not represent real model inference.

SMB no-overwrite rename of files/folders measured errno 45 (ENOTSUP); falling back to "first check it does not exist, then plain rename" is not allowed. The next required condition is to verify a real SMB interface that meets the original no-overwrite publish and safe source cleanup contract, and then complete A08/A15/A18; see `evidence/SMB_LIMITATION.md`. The user's login and unlocking are not a fix for this compatibility gap. Direct restore from the Trash by the app is also limited by TCC; three synthetic items were actually restored through Finder; no system security settings were changed.

No real user models were deleted, nothing was released publicly, nothing was bought, no messages were sent and no reminders were added. The scope of synthetic files left on the NAS and the place to continue are in NEXT_SESSION.md.
