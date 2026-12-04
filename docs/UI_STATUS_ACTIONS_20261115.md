# 0.1.6 task status and layout follow-up

This round changes the real AppKit views `Sources/ModelShelf/TaskRowView.swift` and
`Sources/ModelShelf/MainWindow.swift`. The SwiftUI interface was not changed; the project's main interface is not SwiftUI.

## Interface behavior that was fixed

- When the publish result is unknown, and for a publish intent in the direct SMB log that was committed but not yet confirmed, only "Check Publish Result" and "Details" are offered. The rename and cancel entries are hidden; the entry to the rename dialog has its own state guard as well. The decision matches the Coordinator's read-only resume entry; the publish intent of a normal local task is not marked as a read-only check on its own.
- While a check is running, the main action is disabled and shows "Checking…". A task that really is in a publish request shows "Publishing…"; publishing is not wrongly called a check that has already started.
- When the target has been published and source cleanup is pending, the main action shows "Continue Source Cleanup"; while cleanup is running it shows "Pause Cleanup". The explanation states clearly that both the published target and the remaining source are kept; on continue, the target is checked first, and the source is cleaned up only after verification passes; if the target was damaged later, it does not claim that the target is still complete now based on the old publish state. The full error reason can still be read from the tooltip and details.
- When temporary data is waiting to be cleaned up, "Clean Temporary Files" is shown clearly, and an unclear cancel entry is not shown at the same time.
- When the new direct SMB backend does not report total capacity, the capacity row shows "Total capacity not provided" and does not show the unknown value as 0 bytes.

## Layout and text consistency

The confirmed shared layout constants are kept: model card 160 pt, task row 124 pt; cards of the same kind use exactly the same frame allocation. Task titles are 13 pt, progress and explanations 12 pt, buttons 13 pt; the main button stays fixed in the original 112 pt slot. Hiding state-specific actions does not make text, progress bars or buttons of the same kind jump to a new position.

The main window's minimum outer frame is 1200×780, default content 1440×960. A static check found no new defects in the earlier layout on all four edges, so the main window margins, the two-column ratio, the model card size and the member details style were not changed. Real edge dragging, text rasterization and screenshots still need separate observation and are not replaced by these source-code conclusions.

## Verification limits

The real `swift build --target ModelShelf` for the first view change passed; the log is kept:
`evidence/ui-task-actions-build-20261115-final.log`.
That build used the `.build-smb-bridge-audit` cache inside the project, did not read the default app configuration, and did not connect to a NAS.
After that, the same unknown-publish decision as the Coordinator was added, as well as the text fix "do not assert that the target is complete now based on the old publish state". The hashes below are for the fixed source; the final candidate must rely on the parent task's unified release build and its evidence, and the earlier build log above must not be taken as verification of the final source.

This file does not count a successful compile as real desktop operation, screenshots or A05 acceptance passing. The parent task collects real AppKit window layout evidence separately; for its results, the exact binary identity and whether it was on screen or off screen, that record is what counts.

SHA-256 of the UI files in this round:

| File | SHA-256 |
| --- | --- |
| `Sources/ModelShelf/TaskRowView.swift` | `f25d800ae5520a6feaf3264a613ca52a6ca959aab169cfaaddf795c2f4141696` |
| `Sources/ModelShelf/MainWindow.swift` | `f25deabf9cc7d3be6640c8c03e4d2f1e5f9a196c62b401e402ef6e2e3f4bbeff` |
| `Sources/ModelShelf/Views.swift` (not changed in this round) | `4d06cfdbb553ca2d3ba729d5147aef1630071b1f691e43e87a7a60b20380827d` |
