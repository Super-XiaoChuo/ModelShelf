# UI 0.1.7 · synthetic data round

**This round's three improvements are implemented and passed actual AppKit rendering checks; the complete product is not finished yet.**

1. The library header area was tightened from 136pt to 108pt; the drag hint temporarily reuses the capacity line and does not change the position of the card list. The main panel start moved up from 80pt to 72pt.
2. The task area is sized by content: 48pt with no tasks, 124pt with one task, and several tasks scroll inside a limited area. The main window footer and the details action buttons are both 20pt from the bottom. Details compute their height from the actual line wrapping; font size and column alignment stay the same.
3. Pause/restart hints use the secondary text color, failure and source change use red, and pending publish/cleanup uses orange. The full reason is kept. What the actual images verify is the grey pause; the failure and orange branches were only statically reviewed this round, with no claim of dynamic acceptance.

All model cards keep 160pt height and 12pt spacing; title 18pt, meta info 13pt, date/status 12pt, text starting 88pt from the left. Task rows are still 124pt; cards and tasks are different components. The four product UI files went through an independent source review and a visual check of the six images, and no new overlap, misalignment or clipped text was found; the cards partly cut off at the end of the scroll area are normal clipping.

|Size|Main window content size|All model cards at this size|Visible height of the model list|Details content size|Details table start / height|
|---|---|---|---|---|---|
|Minimum|1200×748|556×160|288|720×528|170 / 290|
|Default|1440×960|676×160|500|800×680|170 / 442|
|Enlarged|1728×962|820×160|502|1100×800|158 / 574|

All units are pt. The minimum frames are 1200×780 and 720×560 respectively. The screen's currently available frame is 1728×994, and AppKit shrinks a request for 1100pt of content height, so the enlarged main window was captured explicitly at the actually available area; it must not be written as 1800×1100. The default model list grew from 412pt in 0.1.6 to 500pt; the details table moved up 56pt, and enlarged details moved up another 12pt because the path went from two lines to one.

## Actual run and evidence

- `evidence/ui-0.1.7/` holds the six main deliverable `*-appkit-view.png` images, the matching `*-layout.json`, the raw `ui-evidence.json`, hashes and the summary `summary.json`.
- The main run had 307 cards: 305 really scanned source packages, 1 existing target package, and 1 receiving placeholder card from an actually paused task. The Probe actually copied six members, 171 bytes, and exited 99 before publishing; the App read the journal and showed paused, not published, source not cleaned up. The configuration reuses the journal's root ID, so the direction and the paused placeholder are accurate.
- The main run had 18,789 geometry/font/image checks, 0 failures. `empty/` is the additional evidence for the three sizes with no tasks: 306 cards, 18,681 checks, 0 failures. The two sets are different layout scenarios and are not added up to pose as a full product test count.
- The original synthetic source and the existing target files have the same hashes before and after; both sides are local APFS; no real NAS, system share or network service was connected, and no existing models were operated on.
- Actual App executable SHA-256: `0e82bdace440e462fa4ff35027fd2e448d6d126404db41b8f4fd7ee5e791405a`. The real Probe SHA and path are in the summary. Build log `evidence/ui-0.1.7-build-screen-fit.log`.
- Compared with the 0.1.6 source ZIP, 119 core/desktop coordinator/Probe/C backend/dependency files are byte-identical; the SMB mock or protocol suite was not rerun.
- The initial launch in the default sandbox exited with -6 and gave no images; then two 1800×1100 requests were shrunk by the system and the strict size check failed. All the original failures are kept; their run IDs are in summary.excluded_runs, and they were not counted as PASS.

The images are composited from the actual .app's NSView cache and the actual window background; they **are not desktop compositor screenshots or mouse drag recordings**. Real continuous edge dragging, moving by drag and drop, on-screen observation of details with long titles, and the dynamic display of all task states were not verified this round. Only the layout sub-items of A05/A21 got new evidence; the full A05/A06/A21/A23 cannot be changed to PASS.

To reproduce: `/bin/zsh scripts/build-macos.sh`, then `python3 scripts/ui-appkit-evidence.py`; for no tasks use `--mode empty`. The script must run on a Mac with a GUI session, only creates a new ui-v017 synthetic root inside the project, and refuses the default configuration. The build script disables network dependency resolution. Signing is ad-hoc, not notarized.
