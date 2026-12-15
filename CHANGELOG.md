# Changelog

## Unreleased

- With iOS simulators open, the app could keep most of a processor core busy all the time. The check of which programs use the models goes through every running program's memory mappings. A running simulator adds about 300 system programs, and when its runtime has no shared library cache each of them maps the system libraries file by file (about 2,900 mappings each was measured), so with several simulators open one check walked millions of mappings and, running in the background every five minutes, was not finished when the next was due. The mappings of a simulator's own system programs are no longer walked: they work on the simulator's files, not on a model library. Their open files are still looked at, and apps installed in a simulator are checked in full. Measured with one such simulator open: a check took 2.4 s before and 0.14 s after.
- Routine checks of which programs use the models (the five-minute timer, opening the menu, pointing at a model, the status page) now leave at least twenty times their own length between them, so they take at most a twentieth of the time however many programs are running. The check before a move or a delete and the refresh button still run at once.
- The status page, which also comes up by itself when the app is left alone, kept itself current when nobody could see it: redrawn every two seconds, with GPU use per program read each time and the running programs checked every ten seconds, also while the window was covered, minimised, on another desktop or behind a sleeping display. An app left open in the background therefore never rested (about 4% of a core was measured). The page is now kept current only while the window can be seen, and catches up at once when it comes back into view.
- Routine checks remember, for each program, which model files its memory mappings held and the size of its address space, and do not go through the program's mappings again while that size is unchanged (for five minutes at most; mapping or unmapping a file changes the size). Measured: a check of all programs took 0.07 s, the next one 0.016 s. The check before a move or a delete does not use what was remembered.

## 0.11.0 · 2026-12-07

- First release published on GitHub: the install zip, the source archive and their SHA-256 sums are attached to the release. The README now points to it.
- A copy downloaded with a browser has every file marked as downloaded (`com.apple.quarantine`). Approving the app on first launch may not cover the `modelshelf` command inside it, which Claude Code and terminals run on their own; macOS could then stop it, and the AI tool hook would fail without a word. When the app runs, it now takes the mark off that command and off the Claude Code plugin it carries, and nothing else.
- The install zip carries no extended attributes (before, `__MACOSX` entries for the attribute macOS adds to every file made on the build Mac).
- The AI tool hook lets a command through unchecked only when it runs `modelshelf` itself. It used to skip any command with "modelshelf" anywhere in it, so a model library inside a folder named like `~/modelshelf-models` was never checked (and the tests failed in a clone placed in such a folder).
- `docs/` keeps only the current documents (specification, acceptance, AI integration, development, updates and copies, install notes, original requirements). The records of earlier versions and the working notes were removed; they remain in the git history.
- Books skin: a model being moved onto a shelf is shown as a 3D book (design 2, "leaning back").
  - Pressing a book tips it forward, top towards you; dragging lifts it out of its slot and carries it with a soft shadow.
  - Let go over the other shelf: it flies to its place there and lies open, leaning back a little, while it is copied. The neighbours slide aside to make room. Pages turn while the copy runs (900 ms a page, two pages half a turn apart) and the right page shows the percentage; the left page shows copied / total.
  - When the copy is in place, the book shuts with a few quick pages and a clap, turns back to its spine, tips over its slot and is pushed in. Let go anywhere else, it goes back and is pushed into its own slot.
  - No captions are drawn in the animation. With Reduce Motion on, books do not tip, fly or turn pages.
  - The cartridge skin keeps its look; the carried cartridge is drawn the same new way.
- Dragging is now handled inside the window instead of by a system drag session. Fast repeated clicks and drags could leave a book drawn as an empty outline (its spine gone) when a drag ended in a way the old code did not see; now the carried state is kept in one place and always ends when the button is let go.
- Less work while pointing, clicking and dragging, which caused visible stutter when the GPU was busy:
  - Modules are redrawn only when what they show changes (before: every module on every refresh, which also ran after hovering).
  - The hover outline is a layer, not a redraw; shadows of modules and sparkles have fixed shapes; the shine on books is clipped instead of masked.
  - The drop banner and the ledge are redrawn only when they change, not on every pointer move.
  - Free space of NAS locations (for the tab tooltips) is read off the main thread, at most every 30 seconds.
- A model that has just arrived keeps its slot until the next reading of the library shows it, so it does not vanish for a moment in between.
- Upgrade check, by the kinds of models in the libraries and on Hugging Face only (`docs/UPDATES_AND_COPIES.md`, 2.3a):
  - For each model, the model it was made from is found (the card's `base_model`, a repository the card names, or the card on Hugging Face), and the same author's later models are looked through for a newer generation: a higher version of the same family (Qwen3.8-Coder-Next → Qwen4-35B-A3B) or a renamed successor (Qwen-Image-Edit-2512 → Qwen-Image-2.1), with a compatible task, and not a converted copy.
  - For the new generation, copies in the local copy's format (mlx-serve, mflux, …) are listed: one per maker, the local copy's maker, the model's author and community groups first, someone else's only for the same quantisation; with size, whether it fits this Mac, date and a download command into a new folder next to the old one.
  - Its advice is at most "worth a look", with reasons: the lineup so far and the size next to the local one, missing variants, licence, architecture and task changes, usage, LoRAs made for the old model, sign-in.
  - A model with no download record is recognised when its card names a repository after the folder and the weights have the same sizes there. The folder name only picks among names in the card and is never sent.
  - The old name guess (`newer_repo`, `upstream_newer`) no longer runs.
  - Progress per model; results appear as each model is checked. When huggingface.co cannot be reached the check stops at once. Each repository is asked for once per check.
  - A NAS that is not connected keeps its models' earlier results (before, they were dropped), marked "Last" in the window.
- The updates window is new, laid out as in the approved mockup: status and privacy box, counts that jump to sections, a card per new generation (upstream → new generation, reasons, a table of copies to choose from, the command for the chosen copy, keep-the-old-one note), repository updates, and folded lists of models with nothing new or no known source. States for checking, cannot connect, too many requests and NAS not connected.
- On the shelf, a model with a newer version or generation worth a look gets a small orange flag on its top edge, and the tooltip names the new model. The details window says what the model was made from and whether a newer generation is out.
- "Check Now" is now "Check for Upgrades". The scheduled check stays off by default; the button checks on demand.
- AI tools: `model_advice` / `modelshelf advice` include the `new_generation` and `latest_generation` findings, `generationAdvice`, the last run and the progress; the plugin's skill and `/modelshelf:upgrades` explain them.
- Verification shows its progress. While the copy is read back and checked, the task's bar runs again from the start, and the row says how much has been checked, the speed and the time left; the menu bar shows a shield with the percentage instead of the truck. While copying, the row also says about how long the verification after it will take (from the last read-back into the same library, else the copy speed). `modelshelf jobs` and `job_status` report the verification percentage and speed (`verifiedBytes`).
  - Measured on the user's NAS over Wi-Fi: a 150 GB move took 18.5 minutes to copy and 20.5 minutes to verify. Reading back runs at about 125–135 MB/s whatever the read size or number of reads, and reading while writing gave 136 MB/s in total, so verifying during the copy would not save time there. The verification is unchanged.
- New setting "Fast moves (no read-back)" under Verification, off by default. When on, a file just written is not read back: its size and modification time are noted when written, and the verification only confirms they did not change (a file whose size or time moved is still read back and hashed). Corruption that keeps both, such as a bad write on the server, is not found, and the originals are deleted anyway; the task's details say "only sizes and modification times were checked". Ignored while "Verify everything again before deleting originals" is on. Acceptance item A10 holds only with the default.
- Task details open in a window of fixed size instead of a system alert. The alert listed every original file still to delete, so for a large model it was taller than the screen and its button could not be reached; it also held up the app while open. The window scrolls, closes with OK or Esc, does not block the app, follows the task while open, keeps the file list folded (with a count), and has "Show in Finder".
- The menu bar menu opens over another app's full-screen window. On macOS 27 the system menu of an app with a Dock icon does not appear there (the click starts the menu but nothing is shown; measured with test apps, an app without a Dock icon and a panel that can join every space both work). The menu is now such a panel, with the same items, drawn like a menu, closed by a click elsewhere, Esc or a choice; arrow keys, Return and ⌘Q work.
- After the screen was locked, the menu bar was seen to keep showing an old picture of the item (the readings of the moment the screen locked, wider than the item, over its neighbour) while the item itself was current. The item is now made anew after the screen is unlocked or the Mac wakes; removing and adding it was seen to clear the old picture.
- `modelshelf advice` before the first check says that nothing has been checked yet and how to check, instead of listing every model as "source unknown". While the first check runs, only models already looked at can be listed that way.

## 0.10.2 · 2026-12-04

- Device number problems are now solved in one go. macOS assigns device numbers temporarily when it mounts a disk: a restart, a system update, unplugging and plugging a disk back in, or reconnecting a share can all change them. Now nothing that is saved (settings, tasks, deletion records, caches) compares device numbers any more:
  - Whether a library is the same one as before: a disk in this Mac is compared by volume UUID, the NAS by share address (since 0.10.1). When external disks are plugged in in a different order, the disk node name (like `/dev/disk4s1`) changes as well as the device number; when there is a UUID, one node name may be replaced by another, but a change to a different source is still not accepted.
  - Whether a file in the library is the same one as before: compared by file number, type, size and modification time; SHA-256 is still verified before deleting, as before.
  - For this, scanning does not accept other disks or shares mounted inside the library: such a folder is listed as a model that cannot be moved, with the note "Another disk or share is mounted here", and it is not scanned inside.
  - Result: the known limit of 0.10.1 is gone. A move that was not finished before a restart can be finished after the restart even though the device number changed; a model deleted to the Trash before a restart can also be restored.
  - The NAS side used to be handled separately with `ignoreDevice: isSMB`; now it is the same rule, and this parameter has been removed.
- "Which program is using it" is looked up with the library's current device number plus the file number, not the device number recorded at scan time: after the NAS reconnects and before the rescan finishes, a model in use can still be recognized and will not be moved or deleted.
- If another disk is mounted inside a task's staging folder, cleanup does not go in to delete it; it is kept.
- Equality comparison of `Stamp` no longer includes the device number either; scanning does not read mounted volumes when deciding a folder's type either.
- The changes went through a separate review, and all review comments have been addressed.
- The repository is now in English: commit messages (rewritten), documents, the changelog, script comments and the plugin. Only `README.zh-CN.md` stays in Chinese; the app itself is still bilingual. The install notes in the zip are now `INSTALL.txt`. Plugin version 0.10.2 (its README and one error message changed).

## 0.10.1 · 2026-12-04

- Fix: after a system update (such as macOS 27.0 → 27.2) or a restart, the Mac column could turn gray and show "Not connected, or the library identity has changed", when in fact the folder had not changed. macOS assigns device numbers when it mounts disks at startup; after a system update the same disk may get a different number, and the app treated the device number as part of the library identity.
  - Now, for disks in this Mac, the volume UUID is recorded (it does not change across restarts) and used instead of the device number for the check; libraries saved earlier have no UUID, so they are checked by disk, mount point, file system and folder number, and the UUID is recorded once the check passes.
  - A different volume UUID still counts as a different disk, so it is not mistaken for the same one. The NAS (SMB) side never compared device numbers, so it is not affected.
  - Known limit: tasks not finished before a restart recorded each file's device number at the time; after a restart the device number changes, so continuing will stop because of it (for example "source changed"). These checks happen before anything is touched, so no files are deleted when it stops.

## 0.10.0 · 2026-11-28

- New: when bringing a model back to the Mac, a copy can stay on the NAS. Settings → "NAS copies": Delete it / Keep while the NAS has room (default, at least 20% and at least 100 GB left) / Always keep.
  - When both sides hold the same copy, the card shows "also on the NAS" / "also on the Mac", and details state on which day it was checked.
  - Putting it back on the NAS again does not copy: it first reads the whole copy on the NAS and compares it with the recorded SHA-256, then checks and deletes the one on the Mac. Until that delete you can cancel, and it goes back to where it was.
  - Above the NAS column it shows "N also on the Mac · X GB", and you can delete these copies on the NAS (after first checking that the one on the Mac is intact).
  - When the modification times on the two sides change but the sizes do not, you can "Check Both Sides" in details; if they match, they count as the same copy again.
  - When an AI tool moves such a model to the NAS, the confirmation panel states that nothing will be copied.
- New: model update check and upgrade advice (off by default). Settings → "Model updates": Off / Daily / Weekly, or Check Now in the "Updates" window.
  - Recognizes models downloaded from Hugging Face (from the download record left by `hf download --local-dir`, and the repository name written in the model card), and checks for new commits in the same repository, new version files in the same repository, and newer versions under the same author's name (marked as a guess).
  - Based on this Mac's available GPU memory, usage over the last 30/90 days (only counting days the app was open) and free space, it sorts them into upgrade / worth a look / not now, gives the reasons, and adds a download command (with `--revision` and the exact files). It does not download automatically.
  - "Updates N" in the toolbar, "newer version available" on cards, a menu bar menu item, the source in details and "Set Source…".
  - It only contacts huggingface.co, and only sends the repository names written in model cards, commit IDs and search words derived from repository names; it does not send folder names, paths or information about this Mac. Usage records are kept on this Mac.
  - AI tools: `modelshelf advice`, `modelshelf source`, the MCP tools `model_advice`, `set_model_source`, the plugin command `/modelshelf:upgrades`.
- For the design, rules and review records see `docs/UPDATES_AND_COPIES.md`.

## 0.9.0 · 2026-11-28

- New: AI tools can use ModelShelf. Claude Code and others can find out whether a model is on the Mac or on the NAS; when a model the code needs is on the NAS, they have ModelShelf bring it back to its original path; when space runs short, with the user's consent, they move models to the NAS. All moves are still done by the app, with the same checks and verification as a manual drag; the task row is marked "from Claude Code". For the design and details see `docs/AI_INTEGRATION.md`.
  - A local control interface in the app: a Unix socket for the current user (0600, the peer user is checked); no network port is opened.
  - The `modelshelf` command (in `ModelShelf.app/Contents/Helpers/`): `status`, `list`, `where`, `ensure`, `move`, `wait`, `jobs`, `cancel`, `space` and more; when the app is not running, it opens the app in the background; `modelshelf mcp` is the MCP server.
  - Claude Code plugin (a copy ships inside the app): the skill explains when to bring models back, to check before downloading, and not to move files itself; before Bash runs, if a model the command will read is on the NAS, it blocks once and gives the command to bring it back; before downloading a model that already exists, it asks the user to confirm; if a NAS model path shows up in the output of a failed command, it reminds Claude.
  - New "AI tools" in the Settings window: Off / Look only / Bring back (default) / Both ways; install the command line tool; copy the plugin install commands. Every move to the NAS needs a click on Allow in a panel that pops up in the app; no answer within 2 minutes counts as a refusal.
  - A bring-back started by AI keeps at least max(30 GB, 10%) free on the Mac; if the destination already has something with the same name, it reports that directly and does not create a task.
- Loose shard groups and manually added files change path after moving to the other side; now their origin is recorded, so they can still be found by their original path.
- The app can be started in the background with `--background` (no window, no automatic NAS reconnect).

## 0.8.11 · 2026-11-25

- The speed in the task row is now the speed over the last 10 seconds. It used to show the average since copying started; if the first minute or two was slow, the shown speed and remaining time took a long time to catch up, long after the network speed had recovered.
- During copy, the time taken for each file is written to the system log: how long waiting for the source file, writing, waiting for the hash, syncing to disk and renaming each took; only sizes and seconds are recorded, not file names. If it gets slow again, `log show --info --predicate 'subsystem == "local.modelshelf.app"'` shows which part was slow.
- The English README now has the link to the development notes, matching the Chinese version.

## 0.8.10 · 2026-11-24

- Fix: a `manifest.json`, common in web front ends, was taken as a model marker, so a project folder holding web pages, videos and code would be split into a dozen or so "models". Now `manifest.json` only counts when it sits together with weight files or with component folders that hold weights (transformer, vae and so on). Core ML `.mlpackage` and `.mlmodelc` are recognized as one model by name and are not split.
- When choosing a folder, if the choice is the top level of a whole share or a whole disk, it warns first: every folder inside will be put on the shelf as a model, and it suggests creating a folder inside that holds only models. You can now create a new folder directly in the chooser.
- After a newly chosen folder is scanned, if most items (at least 3) do not look like models, it warns once. These items are still shown and can still be moved as usual.
- The README and install instructions state that on the NAS side you should choose a folder that holds only models.

## 0.8.9 · 2026-11-23

- Fix: when the mouse rested on a model, the model floated up, but the "Move to NAS / Move to Mac", file list and more buttons still judged clicks by the position before floating, so clicking the top half of a button did nothing, and clicking the empty space below a button triggered it instead. Now clicks are judged by where the model is actually drawn, including the shrink on press and positions during animation.
- The README front page has two animated images: dragging to the NAS, and clicking a button to bring a model back to the Mac (English interface, placeholder models).

## 0.8.8 · 2026-11-23

- Preparing to make the repository public: the front page README is now in English, the Chinese version moved to `README.zh-CN.md`, and both were rewritten for someone seeing this project for the first time.
- License changed to PolyForm Noncommercial 1.0.0: free for personal and noncommercial use; commercial use needs the author's permission. The bundled libsmb2 is still LGPL.
- Privacy: everywhere the interface shows a path (task rows, tooltips, Settings, location tabs and file details), the home folder is written as `~`, so screenshots or screen recordings do not reveal the login name. Real software names and model names in tests and the changelog were replaced with made-up names.
- Test records (`evidence/`) and early experiments (`experiments/`) stay only on this Mac and no longer go into the repository or the source package; they have also been removed from past commits.
- Fix: when started with the test fixture arguments, the bottom of the window was replaced with "Synthetic fixture · local folder" in Chinese, untranslated even in the English interface. Now it shows "Originals are deleted only after verification", the same as in normal use.
- Fix: at the moment a move finished, if the shelf was redrawn twice at the same moment, the ghost in the original place would jump to the far left before fading out. Now it fades out in place.

## 0.8.7 · 2026-11-17

- "Running models" on the status page is split into three aligned columns: model name, the program using it (left-aligned), that program's memory (right-aligned, tabular digits). A guessed program name is followed by "(maybe)".
- Tighter guessing for "maybe loaded": when a program has a model of another family open, a model left in the cache after an earlier program quit is no longer attributed to it (for example, after an image program quits, its model no longer shows as being used by another video program). A program named after a model family only claims models of its own family. Models of the same family still count (a LoRA goes to the program that has the base model of the same family open).

## 0.8.6 · 2026-11-17

- Program names are now always written in a form you recognize: the app name or the Python environment name; interpreter names like python3.12 no longer appear. The same goes for card badges, the status page and the "In use, cannot move" message.
- Shorter text: each row on the status page only says "program name memory", with "maybe" in front of guesses; a program-only row only shows memory. The card badge "Maybe loaded SomeApp" became "Maybe SomeApp".

## 0.8.5 · 2026-11-17

- "Running models" on the status page now has one row per program. Before, the base model and the LoRA loaded by the same program each took a row, and each row showed that program's full memory, so it looked as if the same model had been detected twice at 80 GB each. Now the row is named after the largest model and followed by "+1", and the description gives the program name, the memory (only once) and the names of the other models.
- The same program no longer appears twice, both as a model's user and as a "program only" row (before, matching was by name, and the interpreter name and the app name of the same program were treated as two programs); now matching is by process, and the name is always the app name.
- When guessing which program "may have loaded a model", programs whose name is in the same family as the model come first (for example, a video program whose name has the same family word comes before another program with more memory). Within a row, models known to be in use come first; mere guesses are written as "maybe includes".
- Detection in the model library itself has no duplicates: a read-only scan of both libraries showed each model exactly once.

## 0.8.4 · 2026-11-17

- The whole move process was reordered as "pull out → ghost → insert":
  - The moment you hold a model and drag it out, it pops out with a "click" and stars burst from the slot; only a floating dashed outline is left in the original place.
  - After dropping it on the other shelf, the ghost in the original place keeps floating there; on the other shelf, an equally floating ghost appears where the model will stand, showing the copy progress, with the shelf below opening a groove. If the position is out of view, it scrolls there automatically.
  - At 100%, after verification and deleting the original files, the ghost in the original place disappears; the target ghost turns solid, presses down into the slot with a "click", and stars and shooting stars burst out.
  - If it is not dropped on the other shelf, or is cancelled in the confirmation dialog: the model drops back into its original slot.
- Fixed three things that were wrong in 0.8.2/0.8.3: the outline still showed buttons while dragging; during a move, the original place would repeatedly play the "insert back" animation and stars by mistake; at the moment of finishing, the original place would flash back to a solid cartridge before being pulled away.
- Progress is only shown on the target ghost; the ghost in the original place no longer shows progress. When a move is started with a button or menu (no drag), the pop-out animation and sound play when the move starts.
- On synthetic fixtures, a 3 GB synthetic model was moved once each way, and burst screenshots confirmed the process above frame by frame. All 176 unit tests pass.

## 0.8.3 · 2026-11-17

- Small stars and small shooting stars burst from the slot when plugging and unplugging: a few when picking a model up; a cluster when a move starts and the model is pulled away; the most at the moment it locks into the target groove, with stars flying up and to the sides, falling and fading, and shooting stars streaking out to both sides with tails. They do not appear when the system has "Reduce motion" turned on.
- Fix: after every move, the whole row of models turned gray and showed "Offline" for about a second before coming back, which looked like a disconnect. Now, when rereading the same folder, the display stays as it is and is updated directly once reading finishes; when the folder or NAS location changes, it still shows "Scanning" first.
- On synthetic fixtures, burst screenshots confirmed the stars and shooting stars in all three places, that nothing turns gray after a move, and that switching NAS location shows the correct content. All 176 unit tests pass.

## 0.8.2 · 2026-11-17

- Plug animation: when a move starts, the model first presses down into the slot, then pops out and stays above the shelf; a groove opens on the other shelf to wait for it. After the move, the old one is pulled away upward, and the new one presses down into the groove from above, overshoots slightly and locks in; the shelf shakes with it and the seam lights up. On cancel or failure, the model drops back into its own slot. The Books skin works the same way.
- Plug sounds: pulling out is two light "tick" sounds, inserting is one solid "click", with a tap felt on the trackpad at the same time. The sounds are synthesized by the program; there are no audio files. Settings has a new "Slot sounds" switch and "Listen".
- When the system has "Reduce motion" turned on, no animation plays; only the sound stays.
- On synthetic fixtures, burst screenshots confirmed the groove, pull-away, press-in and seam light; the sound and the haptic feel cannot be heard or felt in a test. All 176 unit tests pass.

## 0.8.1 · 2026-11-17

- The sort menu has "In use first": models being used by a program come first, then those that may have been loaded, the rest by name. It uses the usage state the app already has and does not add more checks.
- All 176 unit tests pass.

## 0.8.0 · 2026-11-17

- Sort menu: besides by name, by size and by date, there is now "By type" and "Reversed". Size defaults to largest first, date to newest first; tick "Reversed" to flip it.
- Show only one kind: the lower half of the sort menu lists the categories that appear on the two shelves and how many each has; pick one to show only that kind, and the button shows the current category; pick "All" to go back. The category is the first-level folder the model is in (image, video, speech…); models at the top level are grouped by format (MLX, GGUF, safetensors…). The filter is not remembered; everything is shown when reopened.
- The card label of a single safetensors file shows "safetensors".
- Confirmed with screenshots on synthetic fixtures. All 176 unit tests pass.

## 0.7.9 · 2026-11-17

- Moved out and back, the path stays the same: a single-file model (such as `image/loras/x.safetensors`) is still a single file in the same place after moving, and is no longer wrapped in a folder of the same name. Publish does not overwrite existing files; the same name still counts as a conflict; you can rename and then move, and after renaming it stays in the original subfolder.
- Checking after an interrupted publish works for single files too: on a network volume a file's identity may change after a rename, so the check compares size and type, and then SHA-256 decides.
- After all models in a category folder have been moved away, an empty folder holding only hidden files (download cache, .DS_Store) no longer shows as a card; the folder itself stays on disk.
- Remaining limits: a loose multi-file group (such as a set of GGUF shards at the top level) is still placed in a folder named after the group after moving. Single files that were already wrapped in a same-name folder by 0.7.8 and earlier are not reverted automatically.
- 4 new unit tests (folder tree identical file by file after moving back and forth, a volume without exclusive rename, same-name conflict and rename, resume after an interrupted publish); all 176 pass. On a real NAS (a synthetic folder on the SSD share): a single file and a model folder were each moved out and back once, with SHA-256 and paths exactly the same; a single file was interrupted after publish, then resumed to completion.

## 0.7.8 · 2026-11-17

- Fix: folders used for categories in the model library (such as `image/`, `video/`, `image/loras/`) used to be treated as one whole model. Now it goes into such folders and recognizes each model inside separately, up to three levels deep.
- How it decides: a folder with files such as `config.json`, `model_index.json`, `manifest.json`, or with component folders such as `transformer/`, `vae/` that have a config, is one model; a folder holding only a few different weight files (the parts of one model) is one model; in folders like `loras` and `checkpoints`, each weight file counts as one; a download folder with only one commit-hash subfolder counts as one; anything else is still handled as one whole folder.
- Moves keep the original subfolders: `image/loras/x` moved to the other side is still at `image/loras/x`, and missing folders are created automatically; the same name in the same place still counts as a conflict, with no overwrite and no merge. Category folders themselves are never deleted.
- The card tooltip shows the subfolder the model is in. The type of a single safetensors file is shown as "safetensors".
- Known limits (existing behavior): a single weight file is placed in a folder of the same name after moving. Direct SMB scanning still only looks at the first level.
- 4 new unit tests; all 172 pass; a read-only scan of the real Mac model library now finds 11 models instead of 5 folders.

## 0.7.7 · 2026-11-16

- The count, capacity bar and "X free / Y" in the title bars of both shelves are all moved to the far right and aligned vertically. The "Add" and "Folder" buttons on the Mac shelf moved to after the path.
- Confirmed with screenshots on synthetic fixtures. All 168 unit tests pass.

## 0.7.6 · 2026-11-16

- "X free / Y" and the capacity bar in the Mac and NAS shelf title bars are aligned vertically: although the NAS shelf has no buttons, it keeps the same position; the capacity text has a fixed width, so the start of the capacity bar no longer moves with the text length.
- Confirmed with screenshots on synthetic fixtures. All 168 unit tests pass.

## 0.7.5 · 2026-11-16

- The NAS shelf's title bar became location tabs: each saved NAS location (a different NAS, or a different folder on the same one) is a tab; click to switch; the current one has a background color; the "+" at the end adds a new location. The old "Location" pop-up button is gone.
- Tabs use the folder name; when two location folders have the same name, the share name is added, and if they are still the same, the server name. Resting the mouse on a tab shows the full path, free space and the number of models last seen. Right-click a tab that is not current to remove that location (it can also be removed in Settings).
- The NAS shelf drops the "Add" and "Folder" buttons, and the path is no longer shown separately (it is in the tab's tooltip). The Mac shelf is unchanged.
- Tested on synthetic fixtures: tab display for three locations, click to switch, tooltip content. Right-click removal was not tested. All 168 unit tests pass.

## 0.7.4 · 2026-11-16

- The default color scheme (when the background in Settings is "System") is now the "Clear Sky Blue" the user picked, and, as asked, one step lighter than the draft: light mode is a very pale blue background with light gray-blue shelves; dark mode is a dark blue background with blue-gray shelves brighter than the background, no longer a gap that is bright on top and black below.
- The shelf shadow is lighter; the darkening along the lower edge of the shelf in the Cartridges skin is reduced.
- The five backgrounds Fog, Mist, Graphite, Forest and Ocean are unchanged.
- Tested both light and dark appearances on synthetic fixtures. All 168 unit tests pass.

## 0.7.3 · 2026-11-16

- The menu bar readings now have small icons in front instead of words like `CPU`, `MEM`: a chip with a smiley face (CPU), a memory stick (memory), a globe (network), a display with a smiley face (Mac free space), a drive enclosure with an indicator light (NAS free space), a cartridge with a play triangle (number of models in use), a small truck (move progress).
- The icons are template images drawn by the app itself and change color automatically with the menu bar's light or dark look. When the menu is opened, each row also has the same icon in front, for easy matching.
- Tested: what the menu bar actually shows with all six turned on; the small truck and cartridge icons were also rendered enlarged and checked separately. All 168 unit tests pass.

## 0.7.2 · 2026-11-16

- The Cartridges skin covers went from 4 kinds to 16: dots, bars, concentric rings, diagonal stripes, waves, mosaic, triangles, sunrise, distant mountains, horizontal bands, bubbles, zigzag, fish scales, crosses, rays, stacked circles. The colors are still the original blue family.
- Covers are no longer fixed by model kind (the kind is still written at the top of the cartridge). Each shelf assigns patterns from left to right, making sure that any 11 consecutive models have different patterns; a model's pattern depends on its name and its position on the shelf, so it may change after sorting or adding/removing models.
- Tested on synthetic fixtures: a shelf with 35 models, scrolled through two screens, no repeated covers next to each other. All 168 unit tests pass.

## 0.7.1 · 2026-11-16

- The bar under the shelf no longer scrolls along with the models: it stays fixed across the whole shelf, both ends extending to the window edges; when scrolling left and right (including the bounce at the ends), only the models move, so it looks like a section of one very long shelf. Same in both skins.
- Tested on synthetic fixtures: 30 models scrolled to the far left, the middle and the far right; the bar is always whole. All 168 unit tests pass.

## 0.7.0 · 2026-11-16

- The shelves now scroll left and right: each shelf has only one row; when there are more models they extend to the right, and you can move sideways with a trackpad swipe or the mouse wheel (same in both skins). While scrolling, the module under the pointer updates its hover state correctly.
- The menu bar now uses short English abbreviations throughout: `CPU`, `MEM`, `NET`, `MAC`, `NAS`, `USE`, and `MOVE` during a move; the six matching switches in Settings use the same abbreviations, with the meaning shown on hover. The status button at the top left of the main window is likewise `CPU … MEM …`.
- New language switch: Settings → Appearance → Language, choose Chinese or English; on first launch it follows the system language. After switching, the app reopens automatically; if a task is running it does not reopen, and the change takes effect the next time it opens.
- English covers the main window, cards, task rows, Settings, the status page, the menu bar, common dialogs and task states. Model kinds and problems found by scanning (such as "Missing part 2/5") are translated when shown. Rare fault messages (error reasons inside the transfer engine and delete/restore) are still in Chinese.
- Tested on synthetic fixtures: sideways scrolling of 30 models (wheel and trackpad), the English main window / Settings / status page, and the automatic reopen after switching back to Chinese in Settings. All 168 unit tests pass.

## 0.6.8 · 2026-11-16

- Main interface text was simplified; stiff terms were replaced with everyday words. Only text changed; moving, verification and deletion behave the same.
- Renames: "Register" → "Add", "Directory" → "Folder", "Model package" → "Model", "Member" → "File", "Publish" → "Place", "Clean source / Source cleanup" → "Deleting originals", "Preflight" → "Check", "Dashboard" → "Status", "Clean" in the task area → "Clear".
- Shelf title bar: the personal folder in paths is shortened to `~`; the count is written as "6 models · 67.1 MB"; capacity is written as "X free / Y", no longer showing the file system type; the search field only says "Search".
- Card states shortened: "Ready", "Offline", "X in use", "Same-name task running".
- Task rows: fixed words like "Copied" and "Cleaned 0/N" removed; when done, only size and time taken are shown; buttons are now "Continue", "Retry", "Cancel", "Check Result". The task area title is now "Tasks", with the small explanation on the right and the long explanation at the bottom removed.
- The explanations in the delete, move, rename, connect NAS, restore and other dialogs were each cut to one or two sentences; the delete confirmation still lists the model name, file count, size and path.
- After a restart, the note on a task is now one sentence, for example "The move was not finished when the app quit. Click 'Continue' to resume."
- Rarer fault messages (such as the explanation when it cannot be confirmed whether a model was placed) were not all rewritten this time and still use old terms such as "publish" and "source".
- Tested on synthetic fixtures: the main interface, the drag hint, the "may be in use" confirmation, the task row after a move finished. All 168 unit tests pass.

## 0.6.7 · 2026-11-16

- "Running models" on the status page now also lists running inference programs: a program that has loaded an inference library and uses more than 1 GB of memory is listed by program name even if the model it uses is not in this model library (the app cannot tell which model it is), followed by memory use and GPU share. A solid orange dot means a model in the model library; a hollow circle means only the program is known.
- While the status page is open, this list updates every 10 seconds; after leaving the status page it stops checking.
- Tested on this Mac: it listed the two programs running at the time with their memory and GPU share. All 168 unit tests pass.

## 0.6.6 · 2026-11-16

- Under the GPU row on the status page, the programs using the GPU and each one's share are listed (at most three, only those at 2% or more). The data comes from the system's record of each program's accumulated GPU time, taking the difference between two samples; no administrator rights are needed; it samples only while the status page is open.
- Program names are made recognizable where possible: processes inside an app bundle show the app name; Python processes show the name of the environment they are in (for example `.venvs/some-env` shows "some-env"); when it cannot tell, the process name is shown.
- Each program's share is its share of GPU time; they do not necessarily add up to the total usage above. GPU power is not done: without administrator rights there is no public data to get.
- Tested on this Mac: when total usage was 100%, the first one listed was the program generating images at the time, matching the result calculated separately with a system command. All 168 unit tests pass (2 new).

## Repository cleanup · 2026-11-16

- Added license files (libsmb2 is still LGPL).
- All evidence screenshots removed from the repository; this Mac's login name and the NAS host name in logs and evidence replaced with placeholders (`scripts/scrub-private.py`). The app itself did not change; the version is still 0.6.5.

## 0.6.5 · 2026-11-16

- New detection of "maybe loaded into memory", covering a case the existing "in use" detection cannot see: PyTorch-based programs (such as ComfyUI) close the file after reading the weights into memory, and no process holds it any more.
  - How: no administrator rights needed, and file contents are not read. It shows a note only when both are true: more than 80% of the model's large files are still in the system file cache (the whole thing was read recently); and there is a running program that uses more than 1 GB of memory and has loaded an inference library (PyTorch, MLX, llama, ONNX Runtime and so on). When several programs match, the one installed closest to the model comes first.
  - What you see: the top of the spine shows "Maybe loaded …"; a confirmation pops up before moving (you can still move); a reminder line is added to the delete confirmation; it is listed under "Running models" on the status page, saying "maybe in …". It is only a reminder and does not block operations the way "in use" does.
  - Files the app itself moved to the Mac are dropped from the file cache after the move, so they do not look as if another program had read them.
  - Checks happen at the same times as "in use" (startup scan, refresh, mouse resting on a module, entering the status page); there is no timed polling.
- Limits: this is an inference, not proof. The file cache only says "read or written recently", so a model that was just downloaded, or a program that has unloaded the model but is still open, may trigger the note; after the program quits, the note goes away. Which program it is attributed to is also only the most likely one. Only the Mac side is checked.
- Verification: a read-only check on a real model program running on this Mac: its 4 model files were recognized (cache 99–100%), other model libraries on the same Mac were at 0%; one file at 88% was not recognized because the threshold was 90% at the time; the threshold was later changed to 80%, and that file was not checked again after the change. The interface flow (spine note, move confirmation, no note after bringing it back) was confirmed on synthetic fixtures with a simulated program. The reminder in the delete confirmation and the row on the status page were not looked at in screenshots.
- All 166 unit tests pass (2 new).

## 0.6.4 · 2026-11-16

- New setting "Files deleted on the NAS": **Delete outright** (default) or **Keep in NAS recycle bin**.
  - Background: when the NAS has a recycle bin turned on, files deleted over SMB are moved by the NAS itself into `#recycle` at the top of the share. Models deleted by the app, original NAS files cleaned up after bringing models back to the Mac, and staging cleaned up by cancelling a task all used to stay there, still taking space.
  - Delete outright: after each delete, finished move or cancel, the `.modelshelf-cleanup` and `.modelshelf-incoming` in `#recycle` that belong to this model library are removed. Only the app itself writes these two folders; other contents of the recycle bin are not touched. Leftovers of the same kind from before are also removed at that time.
  - Keep in NAS recycle bin: no cleanup. The files are under `.modelshelf-cleanup/…/member-N` in the recycle bin, and their names are not the original file names.
  - When the NAS has no recycle bin, the two choices make no difference. The text in the delete confirmation changes with the setting.
- Real NAS (a dedicated synthetic folder on the SSD share) regression: all 26 engine items pass (`evidence/nas-064-fast.json`). In the app, one delete on the real NAS under each setting: after Delete outright, no app leftovers in the recycle bin, and other files in the recycle bin of the same folder are still there; with Keep in recycle bin, the leftovers stay. Cleanup after a finished move and after cancel use the same code, and were not looked at separately on the real NAS.
- Known: empty folder shells of deleted model packages may be left in the recycle bin (created by the NAS recycling empty folders); they take no space and are not handled.
- All 164 unit tests pass (2 new).

## 0.6.3 · 2026-11-16

- The Settings page was redone in the minimal style of the status page: it uses the main window's background color and dot grid, and drops cards, icons and paragraphs of explanation; each section has a small heading, each item one row, name on the left and switch or choice on the right, with a thin line between sections.
  - Locations: one row per location, the name followed by the path; the current NAS location has an orange dot in front.
  - "Show status page when idle" merged into one option (Never / After 1, 3, 5, 10, 30 min); the opening animation switch and "Preview" moved to "Appearance".
  - The menu bar display items are now clickable text; an orange dot means selected.
  - The old explanation text is now a tooltip shown when the mouse rests on the item's name.

## 0.6.2 · 2026-11-16

- Status page simplified further: each row keeps only name, numbers and a thin line, with the small explanation text and the hint at the top right removed; at the bottom the "Models" column is removed, and "Storage" now only shows free space on both sides.
- New "Running models" section on the status page: lists the models currently opened by other programs, and the programs holding them with their memory; click a row to go back to the shelf and point to that model. When there are none it shows "None".

## 0.6.1 · 2026-11-16

- The status page was redone in a minimal style: it uses the main window's background color and dot grid; no more dark panel, rings and pie charts. CPU, memory, GPU and network each get one row: on the left a large number and a line of explanation, on the right a thin line for the last two minutes, with an orange dot at its end for the current value. Below are three columns of text: Storage (free space on the Mac and NAS plus a thin ratio line), Models (count and size on both sides, the largest one), In use (model name, the program holding it and its memory; click "Show" to go back to the shelf).
- The way in and the way back are unchanged.

## 0.6.0 · 2026-11-16

- **Opening animation**: in the Books skin, a cloth-bound book opens from its spine; in the Cartridges skin, a cardboard box has its tape torn and its flaps opened; then the books or cartridges drop onto the shelves one by one. Click or press any key to skip; it does not play when the system has "Reduce motion" turned on; it can be turned off in Settings, and you can click "Preview" to watch it again.
- **Dashboard**: the whole window shows the state of this Mac and the model library. CPU (ring gauge and per-core bars), memory breakdown (ring), GPU usage and uptime, network up/down curves, Mac and NAS space usage (pie charts), model breakdown and the largest few, models in use (which program, how much memory), two-minute CPU and memory curves. Enter from the CPU/memory readings in the top bar; click any empty space or press any key to go back to the shelf.
  - It shows automatically after a period of idle time (3 minutes by default, can be changed or turned off in Settings); it does not switch while a task is moving.
  - Each row in "Models in use" has "Show on Shelf", which goes back to the shelf and makes that module jump.
  - Data is read every 2 seconds. Temperature and fans are not shown.
- **Menu bar item**: shows what is ticked in Settings (CPU, memory, network speed, Mac free space, NAS free space, number of models in use), adding progress when there is a move task; opening it shows the current readings and "Open Shelves / Open Dashboard / Settings / Quit".
  - In Settings you can turn off the menu bar item, and choose whether it keeps running in the menu bar after the window is closed (keeps running by default). When it keeps running, quit with ⌘Q or with "Quit" in the menu bar.
- When a move finishes and the app is not in front, a system notification is sent (the first time it asks for notification permission).
- All 162 unit tests pass (1 new: system readings). Interface records and items not confirmed are in `evidence/ui-0.6.0/README.md`. Transfer code was not changed; the real NAS regression was not rerun for this version.

## 0.5.4 · 2026-11-16

- New "Clean" button on the right of the task area: clears the records of finished and cancelled tasks in one click. Running, paused and waiting tasks are kept; only records are deleted, model files are not touched. The button is hidden when there are no records to clean.
- All 161 unit tests pass (1 new: deleting task records). Clicking the button on local fixtures confirmed: the record file was deleted and the list emptied.

## 0.5.3 · 2026-11-16

- Books skin: the narrowest spine widened from 40 to 60, so the name, type and size of small models are easier to read; the thickest is still 140.

## 0.5.2 · 2026-11-16

- Both skins switched to color schemes based mainly on light blue. Spines take one of eight colors by name: light blue, steel blue, navy, mist blue, gray-green, off-white and so on; cartridge shells are colored by type: light blue (GGUF), steel blue (shards), blue-gray (MLX), pale blue-gray (folder). Cover patterns were also brought into the same blue family, some with beige. Slots are no longer pure black.
- Progress and hover outlines still use orange, to contrast with the blue.

## 0.5.1 · 2026-11-16

- Books skin: all books are the same height, no longer uneven; thickness still varies with model size.
- Animation (both skins): when the mouse moves over a module, it floats up with a bounce, the shadow deepens, and a light sweeps from left to right; on press it shrinks slightly; a module being moved away bobs slowly above the shelf. It does not play when the system has "Reduce motion" turned on.
- All 160 unit tests pass. Records are at the end of `evidence/ui-0.5.0/README.md`.

## 0.5.0 · 2026-11-16

- **Two switchable skins** (Settings → Appearance → Skin, takes effect immediately after switching):
  - **Books** (default): each model package is a book spine, thicker the larger it is (capped at about 100 GB); the name runs vertically along the spine, and thick spines have two lines. Books in use or with errors have a status-colored bookmark; those with missing files have gray diagonal stripes. A book being moved is lifted, with progress shown along its left edge.
  - **Cartridges**: the old modules become cartridge-shaped, with cut corners, grip ridges and metal contacts, plugged into slots in the shelf board. Shell colors differ by type; the sticker is still the pattern computed from the name. A cartridge being moved is pulled partly out.
- Hover buttons no longer block dragging: pressing on a button and dragging moves the model package just the same; a single click still runs the button.
- In the Books skin, Chinese names are rotated 90° as a whole, not stacked character by character.
- All 160 unit tests pass. Interface records are in `evidence/ui-0.5.0/README.md`. Transfer code was not changed; the real NAS regression was not rerun for this version.

## 0.4.2 · 2026-11-16

- "In use" is no longer checked every 4 seconds. Instead it is checked at these times: at startup and after every scan finishes, when clicking the refresh button at the top right, when the mouse moves onto a module (at least 8 seconds apart), and at the moment you click move or delete.

## 0.4.1 · 2026-11-16

- **In-use detection**: when a model file is opened or mapped into memory by another program on this Mac (for example an inference program loading it), the module shows "SomeApp in use" with an orange light, and cannot be dragged, moved or deleted. It is rechecked in the background every 4 seconds, and goes back to normal automatically once the program lets go of the file. It is checked once more at the moment you click move or delete. One whole-machine check takes about 0.09 seconds.
  - It can only see the current user's own processes; models in use by other computers through the NAS cannot be detected.
  - A file opened by another program after the move has started is not stopped midway.
- **Scanning skips NAS system folders**: `#recycle`, `@eaDir`, `#snapshot`, `.Trashes` and so on are no longer treated as model packages. Before, when the share root was chosen as the model library, the whole recycle bin was scanned, which was slow and added a fake module.
- During a scan the status shows "Scanning", no longer "Offline".
- All 160 unit tests pass (4 new: open, map, other processes, timing). Interface records are at the end of `evidence/ui-0.4.0/README.md`. The real NAS engine regression was not rerun for this version (transfer code not changed).

## 0.4.0 · 2026-11-16

### Interface changed to a "module rack"

- Each model package is a module you can pick up; the upper shelf is the Mac, the lower shelf is the NAS, and modules stand on the shelf boards. Dragging a module to the other shelf moves it.
- A module's cover is computed from the model name; the same model always gets the same image. The type decides the pattern: a single-file GGUF is concentric circles, shards are bars, MLX is dots, a plain folder is diagonal stripes.
- The small light at the top right of a module shows its state: green ready to move, orange transferring, yellow paused or waiting, red missing shards or failed, gray offline. A transferring module shows progress on its cover; the target shelf shows a dashed "Receiving" empty slot.
- The member details, menu and move-to buttons only appear when the mouse rests on a module; right-click also opens the menu.
- A shelf with many packages automatically takes more height; each shelf wraps and scrolls on its own.
- New "Background" in Settings: System, Fog, Mist, Graphite, Forest, Ocean. The accent color is now orange.
- While a task is running, only 1 finished history record is kept, leaving the height to the module rack.

The transfer engine, task rows, location management in Settings, member details and the various confirmation dialogs were not changed.

### Verification

- All 156 unit tests pass.
- With the new interface, on a real NAS: first setup, two-way drag, button move, pause and continue, and permanent delete were redone, and target hash checks matched; for the rest see `evidence/ui-0.4.0/README.md`.
- Real NAS engine regression: all 26 items pass (`evidence/nas-040-fast.json`). The run before that had 3 failures (`evidence/nas-040-first-run.json`): during the readback verification of the first large file upload, the NAS returned "Bad file descriptor" once; the task failed as designed, source kept, not published; the other two failures were the staging folder it left behind. Engine code was not changed in this version; the cause has not been found, see `docs/NEXT_SESSION.md`.

## 0.3.1 · 2026-11-16

### Transfer engine (fixes after a separate code review)

- In quick recheck mode, a source file may be cleaned up based on size and modification time only if "this run hashed it itself". Tasks resumed after a restart, and members left in the cleanup staging from last time, are always SHA-256 hashed again. Before, in these two cases with the NAS as source, only size and type were compared.
- When a source member in cleanup staging is not hashed, its modification time must match the record exactly; otherwise it is hashed.
- When parallel read-ahead hits "a short read that is not at end of file", it keeps reading instead of treating it as end of file; after copying, it checks that the bytes read equal the source file size.
- If the local read cache cannot be turned off during readback verification, it reports an error directly instead of silently reading from the cache.
- New unit test: when resuming a published task, a source rewritten with the same length (modification time unchanged) is stopped. All 156 pass.

### Interface

- The app has its own icon (Dock, Finder, confirmation dialogs). `scripts/make-icon.swift` can regenerate it.
- On a same-name conflict, the existing package on the target side is no longer marked "Failed", and no extra same-name "Receiving" card appears; it keeps its own state and notes that it cannot be operated on for now.
- The task count separates "running" and "waiting" (failed or paused tasks do not count as running).
- The main button of a task row (pause, continue / retry) is now a solid accent color; before, the contrast in dark mode was too low.
- 0 bytes is shown as "0 bytes", no longer "Zero KB".
- Clicking "View Restorable Deletions" while a task is running now gives a message; before, nothing happened.
- When the other side is not connected, the "Move to…" button on cards is disabled.

### Verification

- Real NAS engine regression: all 26 items pass in each of the two modes (`evidence/nas-031-fast.json`, `nas-031-strict.json`).
- Added interface acceptance for sorting, renaming on a same-name conflict, cancelling from the interface, a changed mount point and a fake folder; see `evidence/ui-0.3.1/README.md`.

## 0.3.0 · 2026-11-15

### Interface redone

- Card-style two columns: one card per model package (type icon, two-line name, size/file count/time, status label, "Move to NAS / Move to Mac" button, more menu). The top of each panel shows connection state, path and a capacity bar.
- Task area at the bottom: each task shows five stages (preflight, copy, verify, publish, source cleanup), progress, speed and remaining time; finished tasks collapse to one line.
- A separate Settings window: model library locations (add, switch and remove several NAS locations), verification strength, restorable deletions.
- Light and dark modes; search field, sorting, empty-state guidance, the target panel highlights while dragging in and previews the move that will happen, "Show in Finder" in the card menu.
- After a share is mounted or unmounted, the panel updates its connection state automatically, with no manual refresh.

### Faster transfers

- Copying now uses a parallel read-ahead pipeline: two reader threads read ahead in 4 MiB blocks, with hashing and writing at the same time.
- Readback verification bypasses the local cache. Before, when a file just written to the NAS was read back, macOS returned it from local memory, which meant the content on the NAS was never really read; now it is a real readback.
- Duplicate hashing removed: the old flow hashed the target 3 times and the source 2 extra times around publish. Now the target is fully read back and hashed once; before source cleanup, it confirms that size and modification time on both sides match what was recorded at verification, and if not, it hashes again. Settings can switch back to "hash both sides fully once more before source cleanup".
- When resuming, members that already passed verification are not hashed again.
- Measured (`evidence/perf-0.3.0.json`): local 4 GiB whole package 9.5 seconds → 2.9 seconds; real NAS 1 GiB download 8.1 → 6.0 seconds, upload 14.3 → 12.5 seconds. The upload's copy stage is already close to the link limit (about 170 MiB/s at the time); the rest of the time is one required readback verification.

### Verification

- `scripts/nas-acceptance.py` extended to 26 items, adding: same-length content damage, source changed after copy, a new file added to the source package, cancel during upload, out of space, retry after a write failure. Default mode and strict mode each pass all 26 on a real NAS.
- The new interface passed interface acceptance on a real NAS; records in `evidence/ui-0.3.0/README.md`.
- All 155 unit tests pass (5 new for quick recheck).

### Removed

- The old interface's self-check screenshot tools (`--ui-evidence`, `--ui-input-evidence`, `scripts/ui-appkit-evidence.py`) were deleted along with the old interface. Places in the 0.1.x docs that mention them are historical records.

## 0.2.0 · 2026-11-15

### Moving and deleting on a really mounted NAS now works

- Volumes that do not support no-overwrite rename (SMB shares mounted by macOS) now use "exclusive-mkdir publish" instead of stopping before copy. Details in `docs/PROJECT_SPEC.md`.
- NAS permanent delete is no longer blocked by the same capability gate.
- Real tests on a share found and fixed two problems:
  - A file just written had its modification time reset by the server when renamed. Now, after a file lands at its final path, the modification time is set again and checked.
  - That share derives inodes from paths, so they change after a rename, and source cleanup and delete wrongly reported "source changed" after staging. On SMB, the comparison after staging is now size and type plus SHA-256.
- Results: `evidence/nas-ssd-02.json` (SSD share, release build) and `evidence/nas-run-03.json` (HDD share), all 20 items pass in each (two-way move of 5 packages, missing shard refused, same-name conflict, resume after quitting mid-publish, resume after quitting after publish, retry after partial source cleanup failure, pause and resume transfer, NAS permanent delete). They were run with production code through `ModelShelfProbe`, not by dragging in the interface.

### Multiple NAS locations

- The NAS side can save several locations (for example folders on the SSD and on the HDD). "Switch Location" below the NAS panel switches, adds and removes them; new moves go into the location currently shown, and existing tasks keep the location they were created with.
- Removing a location only deletes the setting saved in the app; files on the NAS are not touched.

### Other

- `scripts/test.sh`: when the system's default toolchain is the Command Line Tools, it switches to the installed Xcode automatically (only for that run).
- New `scripts/nas-acceptance.py`: repeatable acceptance on a really mounted SMB share, with results checked by independent hashing in Python.
- All 150 unit tests pass (11 new for exclusive-mkdir publish, 3 for multiple NAS locations).

### Interface acceptance and disconnects

- Interface acceptance was done on a real NAS (SSD share) with the app from the install package: choosing folders on first launch, two-way mouse drag, unmounting the share during a transfer, a changed mount point, a fake folder, resume after reopening, NAS permanent delete, the local Trash, switching between several locations. Records in `evidence/ui-0.2.0/README.md`.
- Fix: after a connection drop, the server still locked an unfinished staging file, so it could not be deleted when resuming (EBUSY) and the task failed again. Now, if it cannot be deleted, it is moved to `stale/` in the staging area and copied again.
- The NAS panel title shows the current location's folder name and number (for example "ui-lib-a · location 1/2"); the switch menu shows folder names, and the full path is in the hover tooltip.
- New `scripts/ui-drive.swift`: clicks and drags in the window with real mouse events, for interface acceptance (needs Accessibility permission).

### Performance

- During copy and verification, hashing reads the buffer directly instead of making an extra copy. In debug builds this copy made uploads about twice as slow; in release builds the effect is small.
- SSD share, release build, 512 MiB, wireless link: the app's copy stage 28.4 seconds, a baseline sequential copy in the same environment 24.1 seconds; the gap comes from the source SHA-256 and per-file sync to disk. The separate target verification takes another 14.3 seconds. See `evidence/nas-ssd-02.json`. Wired/10-gigabit links not tested.

## 0.1.10 and earlier

The acceptance, delivery and UI records of 0.1.x were in `docs/` until 2026-12-06; they remain in the git history.
