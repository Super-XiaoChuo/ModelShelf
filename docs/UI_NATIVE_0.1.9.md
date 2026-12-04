# Native window acceptance of the fix candidate · 2026-11-15

**This round's native resizing and MLX round trip of the candidate have passed; the full product is still not finished.** In this round the user asked to first investigate cgWindowNotFound, then add real continuous resizing of the candidate and MLX two-way mouse drags, and to package only once things were stable. Only the project's synthetic APFS folders were touched; no real NAS, system share or existing model was connected.

The candidate is still `.test-data/header-font-candidate/f68c1d023494473bb69bed62a05e50eb/ModelShelf.app`, bundle `0.1.9-dev`, SHA-256 `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`. 0.1.9 was made only after the native supplementary evidence for details passed. The original binding of the old 0.1.8 is kept in dist/releases/0.1.8, and the old ZIP is unchanged. The product source of the final version and of the candidate differ only in the About version string; see release-source-binding.json.

## Window binding investigation

First it was checked read-only that the original PID50296 was the isolated 0.1.8 instance and that both old tasks were done. It was quit normally with CUA, the process list confirmed 0 ModelShelf instances, then the only candidate, PID65828, was launched with the same isolated root, and binding by exact path succeeded. The new candidate's log window numbers: main 1354, details 1406. The exact launch command and hashes are in `evidence/ui-native-0.1.9/launch.json`.

The earlier failed candidate PID59765 had the same bundle ID and app name as the old PID50296; the failed candidate only wrote the start before showWindow, with no didBecomeKey. This evidence supports investigating multi-instance routing, but cannot confirm how the tool picks a process internally. In this round the single instance successfully completed several AX, mouse, screenshot and MLX two-way operations, and cgWindowNotFound has not reappeared so far; this is not written up as the root cause being fully and permanently solved, nor attributed to the screen lock.

## Verified and to be verified

|Item|Status|Evidence|
|---|---|---|
|The candidate's real main window and details are visible|PASS|Native screenshots 01, 07; PID/binary identity fixed.|
|MLX six members, real mouse left→right→left|PASS|Dragged from the title starting point to the area of an existing card on the other side; after the CUA drag, a click on the target completed the release. Two native drop_accepted and operation=16, matching two new completed/published/cleaned6 tasks.|
|MLX contents and paths|PASS|size/SHA-256/mtime consistent member by member, no nesting of the package name; after the round trip, the paths and the above attributes of the 316 members exactly equal this round's baseline. The other 310 members unchanged.|
|Header font of the fixed-size details|PASS|Two audits of the real 800×712pt window, each 53 items with 0 failures; the three column headers are really 12pt semibold, not just a change in the report.|
|Attempts by the tool to resize at the right edge, at the left edge, and details horizontally|NOT TESTED|The input reached the right window, but the size did not change; 4 times, 2.225–9.375ms from press to release, 1–2 drag samples each, no live_resize=true. The end notification cannot be counted as success.|
|Main window continuous horizontal and vertical resizing, and card stability|PASS|Real manual drag by the user at 08:23:39–40; 11 live_resize=true samples: 1440×992→1200×780→1521×983. Every sample had 306 cards, uniform size/height 160; at the end 6211 checks with 0 failures.|
|Details continuous horizontal and vertical resizing, and font stability across sizes|PASS|The second manual action produced 88 live_resize samples for window 1447, width 720–929, height 594–798, both axes growing and shrinking; final 812×682. 53 items before and after and a separate 69 items had no failures; the header was always 12pt semibold (fully measured before and after).|
|Updated install package|PASS (scope of this round)|0.1.9 build, unzip, signing, a 28.07-second build from separate source, and full main/details screenshots of the installed version passed; the default double-click configuration flow was not tested. See DELIVERY_0.1.9.md.|

The native logger only observes events and layout; it does not generate input, resize windows or call transfers. The timing of the short gestures the tool sends is a measured fact, but it is not enough on its own to claim that it is why the size did not change.

## Evidence

Under `evidence/ui-native-0.1.9/`: `before-files.json`, `mlx-outbound-check.json`, `mlx-roundtrip-check.json`, `resize-right-edge-attempt.json`, `real-resize-review.json`, `screenshots.json`, and two MLX task snapshots. The screenshots are really JPEG; for the three files that first wrongly used the .png extension, only the extension was changed, and the pixel bytes were not; `screenshots.json` gives the real format, size and SHA.

The main window's 316-member root is `.test-data/ui-mouse-v017/run-ae2f42989a3e4a658b5f2bb5bbd3c1d1`. This round's new native log is `state/native-input-990A2B7F-9255-45B5-BE3C-8F8BA0C15704.jsonl`. There are two old completed five-shard tasks, which are not counted as new tests of this candidate; this round only added two completed MLX tasks.

After receiving the user's resizing: first read the new resize/live_resize and end audits, and check the 3 column headers of details, that all 306 cards are the same size, and the margins/text; then take real screenshots of the three sizes through CUA. If any layout problem reappears, fix it and re-verify. Only when these required UI sub-items pass will the final version and install package go ahead; rendered images or fixed-size checks do not replace continuous mouse resizing.

## Checks after the reply to the first manual action

After the user replied "resized", the separate report `manual-resize-verification.json` and the fixed `manual-resize-native-snapshot.jsonl` confirmed that the main window passed. For details, only three activations at 08:23:20/22/35 were recorded, all 800×712 with 53 checks and 0 failures, followed by a click near the top bar and a return to the main window; the details size did not change. The source code explicitly allows resizing details, minimum 720×560, with no maximum size, aspect lock or refusing callback; nothing was found in the program that forbids resizing.

The later main window screenshots 09/10 are tilted Stage Manager thumbnails, not acceptable layout screenshots; they are kept but excluded from the pass record. Raise did not restore the full view, and clicking the thumbnail returned windowNotFoundAtPosition. After details was reopened, 12/13 were still tilted thumbnails; the normal app-switch shortcut did not restore the screenshots. System Stage Manager/security settings are not changed. The original full-window images 01–08 and the native logs are kept.

A second request for supplementary evidence, for the details window only, was sent to the user: bring "Model members · 03-MLX 完整目录" to the front, slowly drag the outermost bottom-right corner of the window larger/smaller so that both width and height change, and keep it open. This item is still waiting for a reply and native logs, so updating the install package cannot start. What remains now is the details test and acceptable screenshots; there is no need to repeat the manual main-window action or the MLX move.

## Final resizing conclusion after the second manual reply

2026-11-15 08:36:51–53 UTC, the user actually operated details window 1447: 88 real-time size samples, 100 native drag events. Before and after, the three header columns were really 12pt semibold and the 18 member cells 12pt, and the separate 69 checks of the four edges/buttons/column widths and the six-member space all passed. The intermediate samples measure size only, so there is no claim of a full per-frame font audit; the real minimum height was 594, with no false claim of manually reaching 560. The minimum layouts of the three sizes have separate real AppKit rendering evidence. After the second reply, screenshot 14 was still a Stage Manager thumbnail and is excluded as a layout screenshot; the valid full windows 01/07 keep the original candidate identity.

In this round, native continuous resizing of the main window (11) and details (88) and the candidate's MLX round trip are done. The other A06 items as a whole (separate mouse items for other starting points/same side/missing shards), the full A21 large-file responsiveness, and the real NAS/deletion gaps stay as in the item-by-item table, and cannot be closed by this sub-item PASS.

Supplementary evidence for installing the final version: 15-installed-main.jpg and 16-installed-members.jpg are full real window images, with native 6211/53 checks and 0 failures. The invalid candidate screenshot 14 does not affect the separate binding of these two new installation images; installed-desktop-verification.json fixes the executable, path, PID and the hashes of the screenshots/AX/native logs.
