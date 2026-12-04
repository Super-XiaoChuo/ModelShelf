# ModelShelf 0.1.3 · appearance fix and delivery recheck

**Not finished as a whole.** New screenshots taken this time found black text on black card backgrounds, which was fixed; the NAS safe publish/source cleanup compatibility has not changed, and A08/A15/A18 are not closed.

## Changes and actual observations this time

The full screenshots of 0.1.2 showed: the window uses light Aqua, but the cards fixed the system's dynamic background color as a dark CGColor when they were initialized, which caused low contrast. 0.1.3 resolves the background and border by effectiveAppearance after the card is added to the window, and redraws when the appearance changes. The selection highlight is kept.

Uniform 160 pt card height, 12 pt spacing, title 18 pt/two lines, body 13 pt, date and status 12 pt, and the drag code are unchanged. The installed copy's default window, minimum window, large window, long-name scrolling and six-member details were all checked, and the full original screenshots saved: `evidence/ui-appearance-0.1.3/screenshots.json`. These are interface evidence of cached synthetic model packages; both sides were offline and moving/deleting was forbidden, and the completed tasks at the bottom are historical records, not transfers of this round. No inference verification.

The App was opened through Finder after unzipping it from the install ZIP; the single process path/hash is in `installed-process.json`. The system reconnect that the old configuration started automatically at launch was stopped in Finder; no credentials were entered and nothing was written to the NAS. System appearance, Stage Manager and security settings were not changed.

## Verification and limits

- The Release build passed; see `evidence/ui-appearance-0.1.3/build.log`.
- This round only changed the CardView appearance handling and the About version. Core, Coordinator, Probe and Tests are identical to 0.1.2 word for word, so the 0.1.2 results of 58 tests/zero failures and real process recovery are still cited; they were not rewritten as 0.1.3 reruns. See `source-scope.json`.
- The separate clean build of the new source (19.23 seconds) and the install archive verification PASS; see `evidence/delivery-verification-appearance-013.json`; the final full archive audit is in `dist/DELIVERY_CHECK.json`. Build verification does not replace UI or NAS acceptance.
- A05 real recheck of the new version's colors, sizes, text and window edges PASS. A06 real UI drags and A21 large file/306-card performance were not rerun this round; the matching 0.1.1 evidence is kept as it is.
- This round completed the screenshots of the main interface and member details; screenshots of the new version during transfer are still NOT TESTED, and the old version's real transfer images and their exact version identity are kept.

## Required items not yet closed

- A08: safe real SMB two-way whole-package moves did not pass. The system SMB does not support the required RENAME_EXCL, and there is no verified safe alternative yet.
- A15: disconnect and resume during a real transfer is blocked by A08.
- A18: NAS permanent deletion and the App restoring directly from the system Trash did not pass; the crash gap between the first successful move into the Trash and the path log reaching disk is not solved.
- A02: connecting/reconnecting in the current environment was not rechecked; the latest check found no SMB mount.
- A23: screenshots of the new version during an active transfer and all required acceptance items are not complete yet, so the full delivery cannot be claimed as passed.

For the detailed item-by-item status see `evidence/acceptance-status-0.1.3.json`; for the carried-over safety tests and limits see `ACCEPTANCE_0.1.2.md`. The 20 PASS/2 FAIL/1 BLOCKED of 0.1.1 is only a historical baseline.

## Artifacts and installation

`dist/ModelShelf.app`, `dist/ModelShelf-0.1.3-arm64.zip`, `dist/ModelShelf-0.1.3-source.zip`. Unzip the install ZIP and double-click ModelShelf.app; build from source with `./scripts/build-macos.sh`. Only ad-hoc signed, no Developer ID signing/notarization; Apple Silicon, actually run on this Mac with macOS27.2, other macOS versions not rechecked. 10GbE/Thunderbolt/NFS still NOT TESTED.

The old 0.1.2 App is kept in `dist/releases/0.1.2/`, and the old ZIPs and evidence are kept. The current desktop installed copy is `.test-data/install-check-013/ModelShelf.app`, default size, 0 active tasks. Next, first solve a safe SMB interface backed by evidence; do not sign in again in place of a compatibility fix, and do not relax the rules of no overwriting/deleting the source only after verification.
