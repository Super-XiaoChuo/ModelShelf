# 0.1.8 native mouse re-check, additional evidence · 2026-11-15

**Not yet complete.** After the user confirmed the Mac was unlocked and the app was brought to the front, the five-shard mouse move in both directions and the independent file verification passed. The details table header font was found to change across resizing; a minimal fix went into a standalone candidate, and an AppKit rendering regression run was done. Continuous two-axis resizing of the main window and details, and the MLX mouse move in both directions, are still blocked by the desktop control tool. Only synthetic APFS data inside the project was used; no real NAS, system share, default configuration or existing model was accessed.

## Bound installed build

Actually ran `.test-data/install-check-ui-018-final/ModelShelf.app` 0.1.8, executable SHA-256 `6f44c91a1bb10903ae1dc375ba562006c5c5a3f5e2de7053a45847a7b4c53570`. After the original PID 25426 exited normally, PID 50296 was started with the same isolation arguments; see `evidence/ui-mouse-0.1.8-resumed/relaunch.json`.

The root is `.test-data/ui-mouse-v017/run-ae2f42989a3e4a658b5f2bb5bbd3c1d1`, with explicit `--state …/state --local …/local --remote …/remote --ui-input-evidence`. Originally 316 members, 6583 bytes, 305 packages on the left and 1 package on the right. The "NAS" column means a local synthetic APFS folder and does not count as a NAS measurement. The current working tree also has an offline cancel fix; the old 0.1.8 run this time does not contain that fix; the old package was not overwritten.

## Measured sub-items

|Sub-item|Status|Observation|
|---|---|---|
|Main window and member details of the actual installed build visible|PASS|Native screen captures taken; 306 packages actually scanned, MLX details list 6 members.|
|Five-shard mouse move in both directions, starting from the title|PASS|Two native drop_accepted with targets 1/0, two drag_session_end operation=16, matching two completed/published tasks, each cleaned=5.|
|Five-shard files and final paths|PASS|size/SHA-256/mtime of the five shards match, the other 311 members are unchanged; outbound remote/02-Q4-模型.gguf/<original shard name>, return local/02-Q4-模型.gguf/<original shard name>, no duplicate nesting of the package name. That the originally loose shards come back inside one package folder level is expected behavior.|
|Stable card layout of the main window, default/compact|PASS|Outer frame 1440×992 and 1200×780 pt, each stable audit 6167 items, 0 failures; 306 cards 160 pt high, 676/556 pt wide respectively. The compact size comes from the menu, not from continuous mouse resizing.|
|One native horizontal size change of details|PASS|Outer frame 800×712→850×712 pt; actual live_resize=true and end notification, the original 50 checks have no failure.|
|Details table header font constant across resizing|FAIL|Initially 12pt semibold, 11pt regular after dragging wider. The three columns are the same as each other and the data cells are all 12pt, but the old audit did not check the header's fixed font size/weight; the 50 green checks cannot be used to hide this problem.|
|Later dragging of the details corner/bottom edge|NOT TESTED|Mouse events arrived, but the size did not change; the two end notifications and the screenshot file names do not mean a successful resize.|
|Continuous two-axis resizing of main window/details|BLOCKED|Native mouse verification over the whole size range was not completed; in the end the tool returned noWindowsAvailable/cgWindowNotFound.|
|MLX in both directions; drag start from icon/body text/empty space|BLOCKED|noWindowsAvailable was returned before the later MLX input; no matching task.|
|Standalone same-side and missing-shard drop scenarios|NOT TESTED|One same-side refusal happened during the return, with no extra job, but the full standalone scenarios were not run.|

After CUA `drag` returned, the system drag preview was still there; a mouse click at the target coordinates then completed the native drop. Both input steps are kept; the move button, menu move and back-end entry were not used. We do not claim that one tool call completed a normal continuous gesture.

## Evidence index

Folder `evidence/ui-mouse-0.1.8-resumed/`:

- `baseline.json`, `checkpoint-shards-outbound.json`, `final-files-and-jobs.json`: independent file and task verification before, during and after.
- `native-drag-verification.json`: observations of native input, drag and drop, layout and fonts; `native-logs/` and `jobs/` are fixed snapshots, `snapshot-hashes.json` lists the hashes.
- `01-main-default.png`, `07-main-compact-setup.png`: the actual default/compact main window; the latter was set through the menu.
- `03-members-default.png`, `04-members-mouse-resize.png`: details at default size and the result of a real horizontal drag wider.
- `05-members-wide.png`, `06-members-height-shrink.png`: failed attempts where the size did not change, excluded from the success count.
- `10-relaunched-shards-drag.png`, `11-main-drag-state.png`: drag previews not yet released.
- `12-shards-release.png`, `13-shards-return.png`: screenshots of the finished tasks in both directions.
- `operations.json` is a partial live operation record; failed calls that were not written there are added in this document; it is not a complete input trace.

## Blocking limits

At first the main window allowed AX/screenshots, but coordinate input failed; member details could receive the mouse. After reopening the same installed build, the five-shard round trip was completed; the next MLX input failed again. The app list still reported ModelShelf as running; rebinding by AX and by the exact install path returned cgWindowNotFound. The bundle ID also matches several historical copies, which cannot be launched without telling them apart. The tool error does not prove that the screen locked again or that the app crashed; system settings are not changed, and the user is not asked to unlock again and again.

Next step: in a full window that can be operated, verify the fix candidate, and add the MLX round trip, the other start points/same side/missing shard, and continuous horizontal and vertical resizing of both windows. There is no need to rerun the five-shard part that passed or unrelated back-end scenarios. A05/A06 as whole items still have not passed; A08/A15/A18 are unchanged.

## Table header fix and standalone candidate

In `MemberDetailsView.swift`, the `MemberHeaderCell.font` setter pins every later font write to the real underlying `super.font = 12pt semibold`; the getter still reads the real underlying value, so it does not just change the measured result. `UIEvidence.swift` checks font size/weight of the three headers column by column, and checks again after the actual cacheDisplay, keeping both measurements, from before and after drawing.

The standalone scratch build took 26.41 seconds the first time and 6.17 seconds after the after-drawing assertion was added, both exit 0. The build log keeps the sandbox-exec/deprecated build-system warnings; the warnings are not hidden. Candidate: `.test-data/header-font-candidate/f68c1d023494473bb69bed62a05e50eb/ModelShelf.app`, bundle label `0.1.9-dev`, executable SHA-256 `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`. This is not a new official release package; the About text in the source and the packaged version have not been bumped yet; the old dist output is unchanged. The candidate also contains the earlier working-tree offline cancel fix, but the back-end acceptance was not rerun this time.

Actual AppKit rendering root `.test-data/ui-v017/run-empty-1659856f5c6d4c1c88153739e21c3179`: 306 cards, the main window at three sizes and details at three sizes, 6 images in total, 18,699 checks, 0 failures; the original synthetic members are unchanged. The three headers are 12pt semibold before and after drawing at every size. `header-font-verification.json` is an independent re-check; `header-font-render-postrender.log` and `header-font-candidate-f68c1d023494473bb69bed62a05e50eb.json` record the binary, source and runner binding. This is AppKit view rendering, not screen captures or a mouse re-check.

The first restricted run hit SIGABRT (-6) at the `RegisterApplication → NSApplication init` stage, before reaching product view logic; the failed root `run-empty-7660115da6f64de7b41d4349b4e4619e` and its logs are kept. The rendering above was then done in the normal, already authorized app run environment, without changing any system security setting.

To verify the native mouse after the fix, a separate small synthetic root was made and the candidate was started as PID59765; CUA binding by exact path immediately returned cgWindowNotFound. Zero native mouse input, zero tasks, 19 members completely unchanged; only this new test process was ended, and the old 0.1.8 process was left alone. See `header-font-native-launch.json`, `header-font-native-blocked.json`. There was no endless retrying, and the user was not asked to unlock again.

The final machine index is `evidence/ui-mouse-0.1.8-resumed/summary.json`, recording the size/hash and version of 16 images. The fix candidate's 6 original rendered images and the report were also copied byte for byte into `header-font-render/` in that folder; the original root is kept. The main window at three sizes is `main-minimum-appkit-view.png`, `main-default-appkit-view.png`, `main-wide-appkit-view.png`; details correspondingly `members-minimum-appkit-view.png`, `members-default-appkit-view.png`, `members-wide-appkit-view.png`. These images are not labeled as native screen captures.
