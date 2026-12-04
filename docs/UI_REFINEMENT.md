# UI consistency and window resizing acceptance · 0.1.1

**The three UI requirements raised by the user have actually been verified and passed. The product as a whole is not finished yet: A08/A18 FAIL and A15 BLOCKED remain.** 2026-11-01, run in a real AppKit window on this machine; all model files are synthetic project fixtures and do not stand for model inference verification.

App binary SHA-256: `8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b`. Build log `evidence/build-ui-layout-0.1.1-repair2.log`. New evidence entry points `evidence/UI_LAYOUT_STATUS.json`, `evidence/ui-layout-0.1.1/screenshots.json`. The original 0.1.0 products/screenshots and the failure history keep their version identity.

## Results

| ID | Status | Actual result and evidence |
|---|---|---|
| UI-01 Uniform model card size | PASS | Single GGUF, five shards, MLX, ordinary package, long name, missing shard, selected, copying, paused/receiving states are all 160 pt high with 12 pt spacing, same width on left and right; run-3/02, 04, 06, 21, 23, 31 screenshots and geometry-samples.json |
| UI-02 Alignment/font size of text of the same kind | PASS | Title 18 pt, metadata 13 pt, date/status 12 pt, with a shared text starting point; titles have two lines with last-line truncation, and the tooltip keeps the full name. Member table 12 pt, 28 pt row height, sizes right-aligned, dates with monospaced digits, 8 pt padding for header and content each; run-3/07–10, 23, 31 |
| UI-03 Edges and resizing layout | PASS | Main window minimum, default, enlarged and actual edge dragging to an intermediate size; member window minimum/default/enlarged; search, the left and right action areas, the task title and the bottom note are visible, and the body scrolls on its own; run-3/02–05, 08–10, 13 |
| UI-R1 Real operation regression | PASS | Six-member MLX and five shards both dragged for real in both directions, independent SHA-256 matches, source cleaned up, no repeated nesting of the package name; 2 GiB pause, continue and cancel during copy, source unchanged, final target does not exist, own staging cleaned up; transfer-regression.json, mlx-forward.json, shards-forward.json, shards-return.json |
| UI-R2 306 cards and member operations | PASS | Actually scanned 306 packages, scrolled in the minimum window, searched for item 299, opened member details, and cancelled after the delete confirmation. The fixture was not deleted; run-3/27–29 screenshots, 30-delete-confirm-ax.txt |
| Final install archive | PASS | Unzipping the current binary's install ZIP, signature/arm64, independent source build 17.81 seconds, Finder open and the exact process path passed; evidence/delivery-verification-ui-layout-011-final.json, installed-open.json. After the user unlocked, actual screenshots of the installed version's main window and six-member details were added (run-3/34, 35); the exact process identity is recorded separately |

Evidence files are all relative to `evidence/ui-layout-0.1.1/`, except where a full path is given.

## Sizes and implementation

| Main window frame (pt) | Each card on both sides (pt) | How triggered |
|---|---|---|
| 1200 × 780 | 556 × 160 | Compact Window menu |
| 1362 × 902 | 637 × 160 | Real drag of the bottom-right edge |
| 1440 × 992 | 676 × 160 | Default Window Size menu; content height 960 |
| 2560 × 1320 | 1236 × 160 | macOS Zoom menu |

The raw screenshots are 2× pixels; sampled border pixels match the layout parameters; no screenshots were generated or modified. Member window frames were verified at 720×560, 800×712 and 2560×1320 pt; column widths change with the space while font sizes do not. The first edge-drag attempt on the member window did not change its size, so run-3/11, 12 only prove the minimum size; enlarging used 13, and the attempt was not counted as a success.

ShelfStyle centralizes sizes, fonts and buttons; all cards share CardView, and the overlay scroll bar does not make one side narrower. MainWindow keeps the 28 pt main outer margin and two columns of equal width, with the task title and the bottom note fixed. TaskRowView lays out name, progress and path separately, actions align in fixed slots, and the details button of finished tasks sits on the right. MemberDetailsView uses a native three-column table; the content scrolls and the bottom actions are fixed. The Compact/Default menus act on the current main window or member window.

The drag preview code was changed to a bitmap snapshot of the current card itself, using the same bounds, and actual two-way dragging passed; the tool's app window screenshots did not capture the system's floating preview window, so **we do not claim that the floating preview has been independently verified by screenshots**. This does not affect the model card size and whole-package operation results that have actually been verified.

## Real transfers and scope

Operations were only in the two APFS synthetic folders `.test-data/smb-ui-v1/local` and `.test-data/ui-native-v2/target`; **this is not a NAS move test**. The six members and the five shards went back to the original left library. The 2 GiB package is still in the right APFS test folder; after pausing, the unfinished large file was sent again, and after continuing it was cancelled at about 860 MB. The hashes of the source's two members are exactly the same as before, and the task's staging folder does not exist. The empty shared parent folders `.modelshelf-incoming` / `.modelshelf-cleanup` are kept normally; the first check wrongly counted the empty parent folders as leftovers; the original record is kept with a correction note, and this is not a product cleanup failure.

Finally the left library was restored to the five-package APFS fixture and the right library to the real `/Volumes/Share/ModelShelf-Synthetic-20261101-safety-v2`; the real SMB on the right only read the folder and did not retry the known unsupported dangerous operations. No active tasks, no new file writes on the NAS.

## Fixes and verification boundaries

run-1 actually found that long titles had no ellipsis at the end and that the padding of the member table header was inconsistent; run-2's direct tail truncation turned the title into a single line again. In the end, following the notes on `maximumNumberOfLines` / `truncatesLastVisibleLine` in the local AppKit SDK, wrapping plus last-line truncation was used, and run-3's actual re-check passed. run-3/30-delete-confirm.jpg is a blank white image returned by the tool and is excluded as visual evidence; the AX record keeps the actual confirmation text.

The final install check found leftover old test processes; before closing them it was confirmed that 16 tasks were completed, 4 cancelled and none active; after that only the installed instance unzipped from the final ZIP was kept. CUA may bind to another path among several copies with the same bundle ID, so it was checked separately that the actual process is `.test-data/install-check-ui-layout-011-final/ModelShelf.app`. The additional screenshots 32/33 were pure white, and after the tool was reset it clearly returned a locked screen; neither counts as visual evidence. The actual Finder open, the main window AX (5/2 packages on left/right) and the single process identity have been checked. The user then unlocked and brought it to the front, and the complete main window 34 (2880×1984 px) and six-member details 35 (1600×1424 px) of the installed version were captured successfully; that screenshot block is lifted. The current main window/transfer/member images are 34, 21 and 35, all of the same 8c3787… version. The original blank images 32/33 are still excluded; the original state is saved separately in installed-open-before-unlock.json.

The nine files for scanning, member identity, Transfer, Deletion, Store, Coordinator and the C file operations are byte-for-byte identical to the 0.1.0 source package. The earlier results of 43 XCTests, cross-volume, fault/restart and Trash/Finder restore are kept for their original version; this round did not rerun them and does not falsely claim that new tests passed. The current UI's windows, screenshots and APFS operations were all actually run on the new binary.

Overall the A items are still 20 PASS / 2 FAIL / 1 BLOCKED. The real SMB gaps in no-overwrite publishing/source cleanup and the disconnect during transfer are unresolved; the TCC limit on the app restoring directly from the Trash, the missing notarization, and the untested 10GbE/Thunderbolt/NFS still apply. See ACCEPTANCE_REPORT.md and evidence/SMB_LIMITATION.md for details.
