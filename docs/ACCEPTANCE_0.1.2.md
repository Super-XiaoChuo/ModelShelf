# ModelShelf 0.1.2 · Combined review and acceptance

**Not yet complete.** On 2026-11-14 the original project was continued, with priority on re-checking safe SMB publish. No safe fallback was found that can be verified under the existing system mount contract; the current number of smbfs mounts is 0. The original A08/A15/A18 gaps are not closed.

## Implemented and actually verified

- Resume after publish: first check, read-only, the final target's identity, its full list and all hashes, then decide on the source cleanup capability. When the source capability is not available, the state "target complete, source waiting for cleanup" is kept exactly; a published target does not need to be renamed again. New tasks still check the capabilities of both ends first; falling back to a plain overwriting rename is forbidden.
- Restore after delete: new records save the SHA-256 of all members before deletion; before restoring, the identity, the exact folder listing and the contents are checked. Modified/replaced/added/missing all stop; all items waiting for restore get a preflight first. It can verify an external put-back, re-entry after the log failed following the restore rename, and continuing after a partial restore.
- When an old delete record has no hashes, automatic restore/reconciliation is clearly and conservatively refused; pre-delete proof cannot be made up afterwards from the content that exists now. TCC was not bypassed.
- Added the read-only diagnostic `ModelShelfProbe capabilities ROOT`, which tells supported / unsupported / unknown apart; an unknown capability is always refused.
- **58 XCTest / 0 failures**, including 15 new tests. Log: `evidence/resume-20261114/tests.log`. At first, running swift test directly failed because the project cache was not set; the original log is kept; test.sh was then fixed to match the build script, and the successful result does not hide the earlier failure.
- The actual Probe exited 99 after publish and before the log; then a new process resumed and moved in the reverse direction; the four members each match by independent SHA-256, the empty folder is kept, there is no duplicate nesting of the package name, and source cleanup passed. `process-recovery.json` / `process-commands.json`. This test uses a small synthetic fixture on the internal APFS disk; it is not a cross-volume, SMB or inference test.

## Safety review

An independent read-only review confirmed that the resume changes did not remove target content re-verification, source identity/content re-verification or exclusive quarantine. The target side is no longer renamed during resume, so the exclusive target rename capability does not need to be obtained again; source cleanup still requires that capability on the source side. When the source is fully offline, the source root identity still has to be recovered first; we do not claim to solve immediate publish reconciliation in that case.

The restore-after-delete tests use a holding folder inside the project to simulate the Trash; reading the actual system Trash can still be refused by TCC. The crash window between the first system Trash move succeeding and the returned path being written to the log was not solved this round.

## Item-by-item status this round

The historical 0.1.1 baseline is still 20 PASS / 2 FAIL / 1 BLOCKED. Below, "This round" only means the scope run in this round; kept evidence is not rewritten as new tests. For detailed evidence, see `evidence/acceptance-status-0.1.2.json`.

| ID | Historical baseline | This round | Actual result or limit |
|---|---|---|---|
| A01 | PASS | PASS | arm64 release build, ZIP unpack, opening in Finder, native main window AX and unique process path passed; a full visual screenshot is still to be added. |
| A02 | PASS | BLOCKED | An old local folder identity mismatch and NAS offline both show the cache and block operations; there is no current SMB mount, so the connect/reconnect acceptance cannot be done this round. |
| A03 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A04 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A05 | PASS | BLOCKED | Layout files unchanged; 0.1.1 visual evidence kept. This round only captured a Stage Manager thumbnail, which was excluded; waiting for the full main window to be brought to the front. |
| A06 | PASS | NOT TESTED | This round the Probe passed whole-package moves in both directions; this does not replace a real UI drag; the 0.1.1 drag evidence is kept. |
| A07 | PASS | PASS | The current engine on real APFS with forced copy in both directions: independent hashes, empty folders, no P/P, source cleanup passed; the measurement across different volumes reuses history. |
| A08 | FAIL | BLOCKED | No current SMB mount; the historical RENAME_EXCL failure is still unsolved. Research into the official pinned-version source did not prove a safe fallback that can be delivered. |
| A09 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A10 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A11 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A12 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A13 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A14 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A15 | BLOCKED | BLOCKED | Disconnect during a real transfer still depends on a safe SMB path and mount; the simulated fake path and offline cancel regression passed. |
| A16 | PASS | PASS | The actual Probe exited 99 after the publish rename and before the log update; resume in a new process passed; the new capability-loss injection still correctly keeps the target and shows source cleanup pending. |
| A17 | PASS | PASS | Partial source cleanup, target corruption/replacement, source change and retry tests passed. |
| A18 | FAIL | BLOCKED | 11 new restore safety tests passed, all with in-project holding simulation / quarantined staging; NAS permanent delete and direct restore from the real Trash did not pass; this cannot pretend that TCC is solved. |
| A19 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A20 | PASS | PASS | The full 58-item unit/queue regression covers this item; historical evidence from the actual external environment is not presented as rerun this round. |
| A21 | PASS | NOT TESTED | This round only small fixtures and unit tests; 2GiB/306 cards/link performance not rerun; the old performance evidence keeps its original version identity. |
| A22 | PASS | PASS | Real Probe exit / resume in a new process and state persistence regression passed; force-quitting the desktop app only reuses old-version evidence. |
| A23 | PASS | BLOCKED | The 0.1.2 app, ZIP, source/dependencies/build scripts and this round's evidence are present; a new full-window screenshot is still to be added, so the full product delivery cannot be claimed as passed. |
| B01 | NOT TESTED | NOT TESTED | Not run this round; the original limits stay. |
| B02 | NOT TESTED | NOT TESTED | Not run this round; the original limits stay. |
| B03 | NOT TESTED | NOT TESTED | Not run this round; the original limits stay. |

## Outputs and running

- `dist/ModelShelf.app`, `dist/ModelShelf-0.1.2-arm64.zip`, `dist/ModelShelf-0.1.2-source.zip`.
- App SHA-256: `66e66a043181fd511179ba1a39705a8cf1cb80c8b4f4c91ab5b0380cd4e6bbad`. Declared arm64 / macOS 14+; built and run only on this Mac's macOS 27.2; ad-hoc signed, not notarized, zero third-party dependencies.
- After unpacking the ZIP, it was actually opened from `.test-data/install-check-012/ModelShelf.app`; the native AX and unique process path check passed; see installed-process.json.
- The actual launch kept the old configuration; after detecting a changed local root identity and the NAS offline, it blocked operations. In the system's automatic reconnect prompt, "Stop process" was clicked; no credentials were entered, nothing was mounted, nothing was written to the NAS.
- This round's screenshots only got tilted Stage Manager thumbnails; all are excluded from the visual evidence. The user was asked to bring the full main window to the front; waiting for the extra captures. The old 0.1.1 screenshots/install package are kept as they are.
- Shortest install: unpack the ZIP and double-click the app; for now you can try scanning/local paths. Real NAS moves still cannot be claimed to work. Build: `./scripts/build-macos.sh`; test: `MODELSHELF_TEST_LOG=evidence/new-log-name.log ./scripts/test.sh`.

## Remaining minimum conditions

1. A safe, non-overwriting folder publish interface is needed, proven by documentation and measurement. The current system SMB path is unsolved; logging in again does not change this capability. A standalone SMB back end involves authentication/share identity/resume contracts; we cannot guess the ABI from private symbols or quietly change the publish rules. See the pinned Apple source links and counterexamples in `evidence/SMB_RESEARCH_20261114.md`.
2. Once the safe interface exists, a real mounted SMB share and an authorized dedicated synthetic root are needed to complete the actual two-way, disconnect-during-transfer and delete verification for A08, A15 and A18. This round does not log in or mount on its own.
3. Add screenshots after the current full window is brought to the front; thumbnails or old-version images will not be passed off as real 0.1.2 captures.

The earlier limits still apply: original environment and performance, 10GbE/Thunderbolt/NFS not tested, other macOS versions not verified. No large fixtures were added, no historical evidence was cleaned up, the user's real models were not touched, and system permissions were not changed.
