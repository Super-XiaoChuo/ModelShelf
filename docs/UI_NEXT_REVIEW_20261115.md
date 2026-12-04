# 0.1.5 UI static check and next desktop acceptance · 2026-11-15

**Conclusion: in the specified layout code, no P0/P1 defect that can be proven statically was found, and no problem with card size, fonts of the same kind or overlap of fixed controls that needs an immediate change was found. The new desktop acceptance is still NOT RUN; the status of existing acceptance items such as A05 is unchanged.**

This round only read and checked the actual AppKit `NSView.frame`, fonts, scroll areas, and the `NSWindow` and `NSAlert` configuration. The App was not launched, the default app configuration was not read, the NAS was not opened, the desktop was not operated, and no images were generated in place of actual screenshots. The only new content is this document; production code and install products were not changed. The historical 0.1.1 screenshots still belong to the original binary and cannot be recorded as measured results for 0.1.5.

## Current code check

The line numbers below match the workspace files read this time. The conclusions describe static constraints and do not prove AppKit's actual text rasterization, pop-up menu sizes or continuous resizing behavior.

| Check item | Static result | Code location |
| --- | --- | --- |
| Size of all model cards | Cards share a height of 160 pt with 12 pt vertical spacing; regular packages, error packages, offline packages and receiving placeholder cards all use the same `CardView`, and width and height are assigned uniformly per card. The left and right columns share the same width calculation. | `Sources/ModelShelf/Views.swift:7-8,132,265-268`; `Sources/ModelShelf/MainWindow.swift:83-87,127-145` |
| Scroll bars and equal width on left and right | The model libraries and the task area on both sides call the same scroll configuration and explicitly use overlay scroll bars. Card frames sit inside the scroll content width, 4 pt from each side. | `Sources/ModelShelf/Views.swift:18-24,232,259-268`; `Sources/ModelShelf/MainWindow.swift:48` |
| Card fonts of the same kind and starting point | Title 18 pt semibold, metadata 13 pt, date/status 12 pt; all text starts at x=88 inside the card. Titles have two lines, and long titles/status have a tooltip; regular content and receiving content share the layout. | `Sources/ModelShelf/Views.swift:12-14,104-118,166-175` |
| Card inner margins | Icon x=20; title top margin 16; menu right margin 16; details button right margin 16, bottom margin 12. The status line is to the left of the details button, with 12 pt between them. There is no code branch where the fixed card height grows with error text or long names. | `Sources/ModelShelf/Views.swift:163-175` |
| Task rows | Rows share a height of 124 pt with 8 pt row spacing; name, progress text, progress bar and member/error text are on separate lines. Details/pause/cancel/rename use fixed slots and are hidden by state without changing the positions of controls of the same kind. | `Sources/ModelShelf/Views.swift:15-16`; `Sources/ModelShelf/MainWindow.swift:165-189`; `Sources/ModelShelf/TaskRowView.swift:49-52,64-76` |
| Task text | Name 13 pt semibold, progress and notes 12 pt; progress numbers use monospaced digits. The 0.1.5 member status reuses the original note line and tooltip and adds no text area that squeezes the buttons. | `Sources/ModelShelf/TaskRowView.swift:15-16,28-38`; `Sources/ModelShelfCore/Models.swift:180-183` |
| Member details | Title 20 pt, summary 13 pt, location/completeness/table 12 pt. Header and content are both inset 8 pt horizontally; the size column is right-aligned; table row height is 28 pt; the fixed size/date columns are 288 pt wide in total, the rest of the width goes to the path column, and the path column has a minimum of 240 pt. | `Sources/ModelShelf/MemberDetailsView.swift:4-7,22-36,47-66,89,106-114` |
| Member window edges and actions | Content 24 pt from left and right; title top margin 20; bottom buttons bottom margin 12; the table scrolls on its own, the buttons are fixed, and 16 pt is kept between the table bottom and the button top. At the minimum member window width of 720, the path column still has more than 240 pt of usable width. | `Sources/ModelShelf/MemberDetailsView.swift:79-92`; `Sources/ModelShelf/MainWindow.swift:351-357` |
| 0.1.5 restore picker | The accessory is a native 560×28 pt `NSPopUpButton`; each item stores the full record ID, and after selection it restores by full ID. A new `NSMenuItem` is created for each item so that identical titles are not merged; the full ID/path/status are in the tooltip. | `Sources/ModelShelf/MainWindow.swift:264-294` |

Model cards and task rows are not the same kind of content component; they use heights of 160 pt and 124 pt respectively, and the source does not require them to be the same height. The restore picker uses the native control's default font and does not explicitly apply `ShelfStyle`; that alone cannot prove a visible font size difference from other native dialogs, so it is not listed as a defect.

## Window sizes and how edges are measured

The 1440×960 at `MainWindow.swift:20` is the **content area**; the minimum 1200×780 at `:24` is the **window frame** of `window.minSize`. In `main.swift:85-99`, "Compact Window" sets the frame and "Default Window Size" calls `setContentSize`. The next screenshots and geometry records must record both the frame and the content size, and must not treat the default 960 and the minimum 780 as the same height measure. The actual title bar height was not measured this round.

Let the current content width and height be `W,H`; the code directly gives:

- Each column is `(W - 72) / 2` wide; when the overlay scroll content has the same width, each card is `(W - 88) / 2` wide.
- At `W=1200` the card width is 556; at `W=1440` it is 676; for example at `W=2560` it is 1236. At every size the card height is fixed at 160 and the spacing at 12. 2560 is a formula example, not a window actually measured this round.
- In the main window, the outer edges of the left text/cards and of the right cards are both 28 pt from the content edge. The header top margin is 20 pt, and the bottom note box's bottom margin is 8 pt; these are the current explicit values, and "there is margin on all four sides" was not turned on our own into "all four sides must be equal".
- The task area body height is `min(224, max(144, H × 0.2))`, and the model library body scrolls on its own. At the default content height of 960, the task area is 192 high, the model library panel 596, and the card scroll area 412.
- At the minimum window width, the usable task row width is 1152; the name box's right edge is at 760 and the leftmost action button at x=772, a gap of 12 pt; 8 pt is kept between each of the four action slots. The header title also does not intersect the search field. As the window gets wider, the text widths grow and the fixed buttons move along the right edge.

Basis: `Sources/ModelShelf/MainWindow.swift:66-94`, `Sources/ModelShelf/Views.swift:249-273`, `Sources/ModelShelf/TaskRowView.swift:64-76`. This round there is no evidence of control overlap in minimum/default/enlarged windows, so no new optimization work is added for the layout that is already consistent.

## Acceptance that must be completed on an actual desktop

All the items below are **NOT RUN** and cannot be replaced by geometry calculated from code or by historical screenshots. Next time, first use an available desktop tool to confirm the exact 0.1.5 installed copy and binary hash; launch with brand-new synthetic `--state`, `--local` and `--remote` arguments for the project, all three given explicitly. The isolated entry point is at `Sources/ModelShelf/main.swift:15-38`. Do not open an instance with the default configuration, so that old NAS settings are not loaded.

| Scenario to verify | Evidence to actually observe/keep |
| --- | --- |
| Main window minimum 1200×780 frame, default 1440×960 content, actual enlarged, and continuous edge dragging through intermediate sizes | Record the frame and the content area; use screenshots to check that the left and right cards have the same width and height, that title/search/buttons/task title/bottom note are visible, and that the margins on all four sides and the scroll areas do not cover each other. |
| Different card content | Single file, five shards, folder package, two-line long name, missing-shard error, offline cache, receiving placeholder card; compare the same font size/text starting point/160 pt height, and check last-line truncation of the title and the tooltip. |
| 0.1.5 task text and buttons | With synthetic data, in the real copy/verify/pause/retry/cancel/cleanup-pending/completed states, observe the name, the actual member byte notes, long paths and long errors; check the tooltip after truncation, the fixed button slots and the readability of the note line. Progress screenshots must not be faked, and loopback service logs must not replace the App's running screen. |
| Member details minimum/default/enlarged | Long titles, long relative paths, many members, packages with empty folders; check the alignment of the three column headers/content, right-aligned sizes, complete and readable dates, table scrolling, fixed bottom actions, and copying selected text. |
| Real readability of the restore picker | Use dedicated synthetic records to cover several items with the same name, different full IDs, long names/long paths/long status; open the menu, select, cancel, use the keyboard up/down keys/confirm, read the full tooltip. Whether the fixed 560 pt width hides key distinguishing information, and whether the open menu stays within the usable screen area, can currently only be listed as to be observed; it cannot yet be concluded that clipping has happened. |
| Restore picker identity and cancel | Compare the selected full ID with the matching synthetic record; make sure items with the same name are not mismatched. After cancelling, check that the queue can still be scheduled. Only opening/selecting/cancelling does not mean an actual Trash restore has passed; the system Trash/TCC and NAS behavior continue to be listed separately within their own acceptance boundaries. |
| 306 cards/search/scrolling and actual window interaction | Use the project's synthetic library to check long list scrolling, searching for the last few records, clearing the search, refreshing, member details and switching between sizes. Responsiveness can only be recorded as what actually happens when running, not inferred from static code. |
| Final three-state screenshots and install identity | Keep screenshots of the current installed copy's real main window, real in-transfer state and member details, plus the exact PID/executable path/hash; blank screenshots, thumbnails, images of old versions and code-generated images do not count toward this version's acceptance. |

That the restore picker may meet long text is an input coverage requirement to be observed on the desktop, not a defect confirmed this round. The production layout was not changed because desktop tools were missing, and A05 was not changed from BLOCKED to PASS. The existing 0.1.5 acceptance basis is still in `docs/ACCEPTANCE_0.1.5.md`.

## Source files bound to this check

| File | SHA-256 |
| --- | --- |
| `Sources/ModelShelf/Views.swift` | `4d06cfdbb553ca2d3ba729d5147aef1630071b1f691e43e87a7a60b20380827d` |
| `Sources/ModelShelf/TaskRowView.swift` | `34edc967bd59abcdd0b702ba197a7524a9030c6d51d541e6b6c6b69869500d75` |
| `Sources/ModelShelf/MainWindow.swift` | `e43ded9d0ea7d553189fd470613827087a718269f0c70563d03f8b00fead6042` |
| `Sources/ModelShelf/MemberDetailsView.swift` | `0cebbe946b48039b844f82fa96d86aa0f1b4ca92dc4fc00639c2221fb7d02772` |
| `Sources/ModelShelf/main.swift` | `8cb44c39cbbd2ba5a039521a68c6b9d1840982d1f5a63f5e6b844ae8bbdf1dc3` |
