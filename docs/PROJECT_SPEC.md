# ModelShelf project spec and scope

Confirmed with the project owner on 2026-11-15. Where it conflicts with earlier documents, this file wins.

## Scope

- The feature scope is P0 of `docs/01_REQUIREMENTS.txt`, plus one addition: **the NAS side can save several locations and switch between them** (for example folders on an SSD volume and on an HDD volume); models dragged to the NAS go into the location currently shown.
- Done means: A01–A23 in `docs/03_ACCEPTANCE.txt` all PASS. B01–B03 (10 GbE, Thunderbolt, other protocols) are not done and are marked NOT TESTED.
- Added 2026-11-28 (requested by the project owner): **let AI tools use ModelShelf**: a local socket control interface, the `modelshelf` command line, an MCP server, a Claude Code plugin (skill + hooks), permission levels, and every move to the NAS confirmed by the user in the app. Design and implementation: see `docs/AI_INTEGRATION.md`.
- Added 2026-11-28 (requested by the project owner): **when bringing back to the Mac, keep the copy on the NAS if the NAS has plenty of space** (Settings can change this to delete or always keep), and **check for new model versions regularly and give upgrade advice based on hardware and usage habits** (Hugging Face only, off by default, no automatic downloads). Design, rules and review: see `docs/UPDATES_AND_COPIES.md`.
- Not done: everything listed in section 7 of the requirements (inference, downloading (upgrade advice only gives the download command), automatic tiering, multi-select batch dragging, byte-level resume, etc.); direct moves between NAS locations (HDD → SSD has to go through the Mac).

## NAS approach

- The NAS is an SMB share already mounted by macOS; the system keeps the password, and the app does not store credentials.
- macOS smbfs does not support no-overwrite rename (`RENAME_EXCL`, errno 45). On such volumes:
  - **Publish**: exclusively create the target package folder (fails if one with the same name exists; no overwrite, no merge) → write that folder's identity into the task log → move the verified members one by one from the task's staging folder → verify the whole package with SHA-256 again → only then clean up the source.
  - Publishing is not a single atomic step. After an interruption the task log has a placeholder record, and resuming the task moves the remaining members; if the app exits before the placeholder record is written to disk, an empty folder is left at the target, and the app reports a name conflict and suggests deleting that empty folder and retrying; it does not take it over automatically.
  - Renames inside folders the task owns (staging, source cleanup staging, the claimed package folder) use "rename after confirming the target name does not exist"; single files put back into the user's folders use "first exclusively create a placeholder file, then replace your own placeholder".
- Volumes that support `RENAME_EXCL` (APFS etc.) behave as before: the whole package is published with one no-overwrite rename.
- The libsmb2 direct backend in the repository is kept but is not the product direction; the interface has no entry point for it.

## Testing and the real NAS

- Real NAS acceptance is only done in the **SSD share** of `my-nas.local` (mounted as `/Volumes/Models`), and only reads and writes inside its dedicated `ModelShelf-Synthetic-…` folder; outside that folder it is read-only, and existing files are not touched. **Nothing is created or changed in the `New` share (HDD).**
- Permanent-deletion tests only run on synthetic fixtures.
- Unit tests and fixtures are all written under the project's `.test-data/`.

## Engineering rules

- Commit in small steps to `main` and push; commit messages, documents and code comments are written in English. Only `README.zh-CN.md` is in Chinese (the app itself stays bilingual).
- Documents only keep the current state: `docs/ACCEPTANCE.md` (item-by-item acceptance), `CHANGELOG.md` (change log), `docs/DEVELOPMENT.md` (architecture and build). The per-version documents and evidence of 0.1.x are kept as history and are no longer updated.
- Evidence keeps only key JSON and screenshots, in `evidence/`. Failed intermediate runs are not archived, but the change log says what was found.
- Acceptance status uses only PASS / FAIL / BLOCKED / NOT TESTED; simulated results do not pose as a real NAS or real interface operations.
