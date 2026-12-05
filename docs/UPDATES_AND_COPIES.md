# 0.10.0 design: keeping a copy on the NAS, model update checks and upgrade advice

2026-11-28. Two new requirements:

1. When bringing a model back to the Mac, there is no need to delete the copy on the NAS if the NAS has plenty of space.
2. Check regularly whether models have new versions, and give upgrade advice based on this Mac's hardware and the user's usage habits.

## 1. Keeping a copy on the NAS when bringing a model back to the Mac

### What the user sees

- **Settings → "NAS copies" → "After bringing a model back, the NAS copy"**
  - Options: delete / keep while the NAS has room (default) / always keep.
  - What "has room" means: at least 20% of the NAS's total capacity is free, and at least 100 GB. Keeping does not take extra NAS space; it just does not free it.
- **Task row**: when done, shows "Done · NAS copy kept".
- **Card**: when both sides are confirmed to hold the same content, the Mac card shows "Ready · also on the NAS" and the NAS card shows "also on the Mac".
- **Dragging the Mac copy back to the NAS**: no more copying. First the NAS copy is read in full and compared with the recorded SHA-256, then the Mac copy is checked and deleted. The NAS is only read, not written, which is more than twice as fast as copying again and reading back. The task shows "The NAS had the same files; only the Mac copy was deleted".
- **NAS panel header**: when there are duplicates, it shows "N also on the Mac · X GB". Clicking it offers "Delete these copies on the NAS…", which runs after confirmation. Useful for freeing space when the NAS fills up.
- **Delete confirmation**: when deleting one side of a duplicate, the confirmation dialog notes that the other side still has "a copy with the same names and sizes (SHA-256 checked when brought back, unchanged since)", and suggests dragging when the user wants to put it back on the NAS: dragging first reads the NAS copy once and then deletes.
- **Details window**: states "The NAS has the same files: SHA-256 checked when brought back on a given date, sizes and times unchanged since". When the record does not match, a "Check Both Sides" button is shown.

### Rules

1. **When to keep**
   - Only for NAS → Mac tasks.
   - The model must be at the same location on both sides: `package.spec.paths == [targetName]`, that is, a whole folder or a single file. Loose shards and moves under a new name still delete the NAS copy as before.
   - The direct-SMB test mode does not keep.
   - Decided when the task is created, from the setting and the NAS's free space at that time, and written to the task's `keptSource`. It does not change after that, but keeping is cancelled when moving under a new name; while running, the engine checks once more that the paths are the same (`keepsSource`).
2. **Engine**
   - A `keepSource` task runs preflight, copy, SHA-256 read-back verification and publish as usual.
   - After publishing it does not enter `cleanSource`:
     - it checks the target once more;
     - it reads the post-publish stamp of each member on the Mac and records it in the task (`keptStamps`). If the original files on the NAS changed in the meantime, nothing is recorded, and the task row says "the original NAS files are left (the two sides do not count as the same copy)";
     - it deletes the task's staging folder on the target side, `.modelshelf-incoming/<id>`;
     - the task is marked done.
   - The files on the NAS are only read, from start to end.
3. **Two-copy records**
   - Stored in `copies.json`. Each record holds:
     - the Mac library id and the NAS location id;
     - `target`: the relative path, the same on both sides;
     - `flat`: whether it is a single file;
     - the member list; each member has: relative path, size, SHA-256, modification time on the Mac, modification time on the NAS (seconds and nanoseconds);
     - the subfolders in the model;
     - the creation time.
   - When a task finishes, the Coordinator writes the record from the task's contents, then marks the task `keptRecorded`. Tasks without the mark (the app quit before writing the record) get their record written at the next launch.
4. **What counts as "the same copy"**
   - The record exists.
   - The current Mac scan has the `target` package, and the current NAS location is the one in the record and also has the `target` package.
   - Both sides are folders or both are single files, as in the record; the sets of relative paths of the subfolders and of the members both equal those in the record.
   - Each member's size and modification time (comparing both seconds and nanoseconds) exactly match the record for that side.
   - Only scan results are read, not file contents. This is only the condition for "may use a release", not proof of the contents: a release reads the NAS copy.
   - When both sides are online and both scans are done: if the model is gone from one side, or the file names, sizes or folders are now different, the record is deleted; if only modification times differ (for example a download record rewritten by a tool, or a file touched), the record is kept, and the details window offers "Check Both Sides": it computes the SHA-256 of every file on both sides; if all match, it records again with the current modification times, otherwise it deletes the record and says which file differs. If files change again during the check, nothing is recorded.
   - When the record does not match, dragging the Mac copy back to the NAS directly suggests "Check Both Sides" and creates no task (otherwise it would fail with a "same-name conflict").
5. **Release: Mac → NAS, with the same copy on the NAS**
   - When `requestMove` finds the same copy, it creates a task with `release = true`:
     - `published = true`;
     - `hashes` taken from the record;
     - `targetName = target`, `flat` taken from the record;
     - `payloadStamp` set to the current stamp of the target on the NAS, as the `finalIdentity`.
   - The engine treats it as a task that is "published, waiting for source cleanup", the same way as resuming a published task: this run first reads the NAS copy in full and compares it with the recorded SHA-256 (in both verification modes), and the member list and subfolders must also match. This is the only copy that will be left, so it must be confirmed intact right now; size and time alone cannot be grounds for deletion.
   - Deleting the Mac files reuses `cleanSource`:
     - the SHA-256 of every Mac member is computed again and compared with the record; it is deleted only if they match;
     - in the default mode, before deleting, each file on the NAS is checked only for whether its size and modification time are the same as when it was just read; if they changed, it is computed again; with "Verify everything again before deleting originals" on, it is read in full again.
     - The evidence chain for deletion is: the NAS copy's SHA-256 right now equals the record; the Mac copy's SHA-256 right now also equals the record.
   - **Cancel**: possible while no Mac file has been deleted yet: files already moved into `.modelshelf-cleanup/<id>` are put back where they were, without reading or touching the NAS. Once part of it has been deleted, it can only go on deleting to the end (what is left on the Mac is no longer complete; the NAS copy is intact).
   - A release needs no NAS space and cannot hit a same-name conflict.
   - The checks before starting are the same as for an ordinary move: both sides online, no task, files complete, no program using it.
   - When an AI tool moves the Mac copy to the NAS, the user must likewise confirm in the app; the confirmation panel says "nothing is copied; after the NAS copy is checked as intact, only the Mac copy is deleted"; in this case no same-name conflict is reported.
6. **Deleting duplicates on the NAS**
   - One at a time; each must satisfy:
     - the two sides are still the same copy;
     - the NAS copy has no task and no program using it;
     - first the SHA-256 of the whole Mac copy is computed and compared with the record (it is the only copy left, so it must be confirmed intact), and after that the Mac files are checked once more for changes;
     - after computing, these files are dropped from the page cache, so the usage record does not treat the model as "maybe loaded".
   - No new tasks are accepted during the whole batch. Deletion on the NAS reuses the one-by-one checks of `DeletionService`; a large model may take several minutes, which the confirmation dialog states.
   - Then the existing `DeletionService` permanently deletes the NAS copy; the recycle bin is handled as set in Settings.
   - Results are reported one by one.
7. **Other interfaces**
   - The AI tool's `ensure`: if the model is on the Mac, it counts as already on the Mac; unchanged.
   - Hook index: when the model is on both sides, it counts as on the Mac and is not blocked.

## 2. Model update checks and upgrade advice

### 2.1 Information about this Mac (offline)

- **Hardware**:
  - chip name (`machdep.cpu.brand_string`), unified memory (`hw.memsize`), number of performance and efficiency cores, number of GPU cores (IOKit `gpu-core-count`);
  - Metal's `recommendedMaxWorkingSetSize`, that is, the limit of memory the GPU can use;
  - macOS version; free space on the Mac and on the NAS.
- **Usage record**: stored in `usage.json`, permissions 0600.
  - Recorded by the model's relative location in the library (`target`), which is the same on both sides, so nothing is lost when the model moves back and forth.
  - Each record:
    - the dates it was used, keeping only the last 180 days;
    - which program used it on each day: a program had its files open, or the "maybe loaded" guess;
    - how many times it was brought back to the Mac and when the latest time was, separately for the user and for AI tools;
    - how many times AI tools ran `ensure` on it.
  - Sampling: while the app runs (including when it runs only in the background), usage detection runs every 5 minutes. Reuses `refreshUsage`, cooldown 240 seconds.
  - The dates on which the app was open and ran detection (sampled days) are recorded too. On days the app was not open nothing can be seen, so "not used" counts only sampled days: when fewer than 30 of the last 90 days were sampled, the advice says "not enough usage recorded", and does not treat "not seen" as "rarely used".
  - After ModelShelf reads a model itself (checking, hashing before deleting duplicates), it clears the page cache, so this is not treated as "maybe loaded".

### 2.2 Recognizing where a model comes from (Hugging Face only)

This version does not cover Civitai.

1. **Local records**: read the files that `hf download --local-dir` leaves in the model folder:
   - `.cache/huggingface/download/<file>.metadata`: the first line is the commit, the second line is the etag (SHA-256 for LFS files, git blob id for other files);
   - `.cache/huggingface/trees/<commit>.json`: the file list of that commit, with size, blob id and `lfs_sha256`.
   - The layout with an extra `<commit>/` subfolder is also supported (tools such as mflux store files this way).
   - The record of a single-file model is under the folder that `--local-dir` points to, stored by the file's path in the repository (`<local-dir>/.cache/huggingface/download/<path-in-repo>.metadata`), so it is searched for level by level upward from the folder that holds the file.
   - Same as huggingface_hub: if the file was changed after the record was written (the file's modification time is more than 1 second later than the record), that record is not used.
   - trees is used only to fill in information about files that exist locally, not as the local file list.
2. **Repository name candidates**: only names written in the README (model card):
   - `huggingface.co/<org>/<repo>` links in the text and `<org>/<repo>` in code and commands;
   - names that are the same as the folder name come first. The folder name is chosen by the user; it is only used for sorting, is never sent, and is never used to build a repository name or to search.
   - `base_model` in the front matter is the upstream, not the model itself, and is not used to recognize the source.
3. **Check**: request `GET /api/models/{repo}/revision/{commit}` one by one, at most 8. Only a 200 response whose `sha` equals the local commit counts as recognized; the returned `id` is used as the canonical repository name. Recognized results are cached; unrecognized models are not tried again for 30 days.
   - **Without a download record** (added after 0.10.2): a repository the card names whose name equals the folder name (ignoring case) is asked for; the folder name only picks among names the card already gives and is never sent. It is accepted as the source (`how: "model-card"`) when every weight file here that the repository also has is the same size there (or has the same SHA-256), and at least one does. At most 2 such names per model.
4. **By hand and by AI**:
   - In the details window, "Set Source…" accepts a pasted `huggingface.co/<org>/<repo>` or `org/repo`.
   - AI tools can set it with the new op `set_source`, which needs the "Bring back" permission or higher.
   - When there is a local commit, the source is accepted only if this commit is found in this repository.
   - When there is not, the files are compared with the repository's latest version: if a weight file has the same SHA-256 or exactly the same size, it is marked "verified"; if nothing matches, it is marked "source not verified": it is still checked and new versions are still shown, but at most as "Worth a look", and no download command is given (if the source is wrong, updating in place would mix another model's files in). If a later check matches, it changes to verified automatically.
5. **Identity of local files**: the first one available, in this order:
   - the etag in the metadata;
   - `lfs_sha256` or the blob id in trees;
   - the SHA-256 that ModelShelf computed when moving: saved into `hashes.json` when the task finishes, recorded by `target` + relative path + size, and used only if the modification times differ by 2 seconds or less (moving only guarantees that precision); the same on both sides;
   - for files under 4 MB that are not in LFS, the blob id is computed on this Mac the git way (SHA-1 of `"blob <length>\0" + content`) and compared with the blobId the repository gives;
   - size only. This is the weakest: a different size shows that it changed; the same size shows nothing (retrained versions often keep the same size), so the conclusion is "cannot tell if it is the latest", never "up to date".

### 2.3 Checking for updates

For each recognized model:

1. **New commits in the same repository**: `GET /api/models/{repo}?blobs=true` gets the latest `sha`, `lastModified`, the file list (size, blobId, LFS sha256), the `safetensors.total` parameter count and `gated`.
   - The latest commit equals the local commit: up to date.
   - When they are not equal, compare each file that exists locally:
     - only documentation files changed (README, `*.md`, LICENSE, NOTICE, `.gitattributes`, images, videos): "only the documents changed", not counted as an update.
     - weight or config files changed: "has an update", listing the changed files and their sizes.
     - the repository added a weight file whose name, without the version number, is the same as a local file, and whose version number is higher: "newer version file in the same repository", for example `ltxv-13b-0.9.8-dev.safetensors`.
     - files that exist locally but are gone from the repository (renamed or resharded) are noted: updating in place would leave the old files behind, so the advice is to download to a new folder.
   - The local commit is not `main` but equals the latest commit of another branch (downloaded with `--revision fp16` or similar): counted as the latest version of that branch, no update reported. Looked up with `GET /api/models/{repo}/refs`.
2. **A newer generation of the model it was made from** (replaces the 0.10.0 name guess, which no longer runs; its finding kinds `newer_repo` / `upstream_newer` are still read from old results). See 2.3a.
3. **How requests are made**:
   - Only `huggingface.co` is contacted, and only the repository names written in model cards, commits and search words derived from repository names are sent; folder names, paths, user names or any other information about this Mac are not sent.
   - The User-Agent is `ModelShelf/<version>`; no cookies, no disk cache.
   - Requests are sent one after another, at most 300 per check, each with a 15-second timeout. Within one check each repository and each list is asked for once (also a "not found" or "needs a sign-in" answer).
   - When huggingface.co cannot be reached, the check stops at once (every other request would wait as long) and keeps the earlier findings; the window says so and offers Retry.
   - Hugging Face answers 401 for repositories that do not exist (or are private), so both 401 and 404 count as "not found"; 403 is recorded as "needs a sign-in". Repositories that require accepting a licence (`gated`) can still be queried for files, and the advice notes "downloading needs a sign-in and accepting the licence".
   - On 429 (too many requests from this network address) the whole check stops, keeping what was found before.
4. **When to check**:
   - Settings → "Model updates" → "Scheduled checks": Off (default) / Daily / Weekly.
   - While the app runs, it looks once an hour whether a check is due. There is also a "Check for Upgrades" button; when the user presses it, the check runs, regardless of this setting.
   - Results are stored in `updates.json`: the time of the last check, the findings for each model, when each model's findings were last brought up to date, and a record of the last run (models, how many were checked, how long it took, why it stopped: `offline`, `too_many` or `budget`, and which library was not connected).
   - A library that is not connected (the NAS) is not checked; its models keep their earlier findings and are marked "Last · <date>" in the window.
   - Progress is reported per model, and each model's findings are shown as soon as it is checked.
5. **Ignore**: the user can choose "Ignore This Version" on a finding; the latest commit or the new repository name is recorded, and the same version is not shown again.

### 2.3a Newer generations

The user asked for the check to go by the kinds of models they have, on Hugging Face only (2026-12-05). A local copy is usually a conversion ("Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit"); what matters is whether the model it was made from has a newer generation ("Qwen4-35B-A3B"), and whether someone has made a copy of that in the same format.

1. **The model it was made from (upstream)**, the first that applies:
   - `base_model` in the local README's front matter;
   - a repository the README mentions, by another author, whose name the model's name starts with (`Qwen/Qwen3-ASR-0.6B` for `Qwen3-ASR-0.6B-8bit`; the folder name is used locally to pick only when there is no source);
   - `cardData.base_model` of the source repository;
   - the source repository itself.
   While the upstream is itself a converted copy (its library is mlx, mlx-serve, mlx-audio, mlx-vlm, mflux or gguf, or its name carries format words), its own `base_model` is followed, at most two steps.
2. **Names**: split at `- _` and spaces.
   - Format and quantisation words are set aside: `mlx`, `serve`, `mflux`, `gguf`, `awq`, `gptq`, `exl2/3`, `onnx`, `coreml`, `bnb`, `dwq`, `mixed` with the digits after it, `\d+bit`, `q\d+(_k_m…)`, `fp\d+`, `bf16`, `int\d+`, `mxfp/nvfp\d+`, `w\d+a\d+`.
   - Sizes are set aside: `35b`, `a3b`, `12hz`, `8steps`, `x2`, `720p`.
   - The family is everything before the first version word, plus the letters of that word: `Qwen3.8` → family `qwen`, version 3.8; `Sonic-H3` → `sonic-h`, 3; `Qwen-Image-Edit-2512` → `qwen-image-edit`, 2511 (a date: compared only with dates).
   - The other words stay (`coder`, `next`, `base`, `tts`).
3. **Candidates**: `GET /api/models?search=<first word of the family>&author=<upstream author>&sort=createdAt&direction=-1&limit=200` (cached per author and word). A candidate:
   - was created after the upstream;
   - has no format or quantisation word the upstream lacks (an FP8 copy is not a new model);
   - is the same family with a higher version, or was renamed: the upstream's family starts with its family plus "-" (`qwen-image` after `qwen-image-edit`) and its version cannot be compared or is higher;
   - has a compatible task: equal, or within {text-generation, image-text-to-text}, {text-to-image, image-to-image}, or the video tasks. Without a task to compare, it must carry all the upstream's other words.
   The highest version wins (same family before renamed); the lineup is every candidate of that family and version; of these the one sharing most words with the upstream, then with fewest other words, then the first published, is the new generation. When no candidate is found the finding is `latest_generation` ("still the latest generation"); an upstream name without a version gives no finding.
4. **Copies in the local format**: the format is the local README's `library_name` (else the source repository's library); the quantisation comes from the name; the converter is the source repository's author.
   - `filter=base_model:<new>&filter=<format>`, `search=<new name>&filter=<format>`, and for MLX formats also `author=mlx-community&filter=base_model:<new>&filter=mlx` (shown as another format).
   - Only names that are the new model's name plus format and quantisation words count (no ControlNets, LoRAs, add-ons such as `-ngram4`).
   - One row per maker: the same quantisation, else one sharing a bit width with the local one, fewest bits first; the others are listed as "also … there".
   - Makers: the local copy's converter, the new model's author, community groups (mlx-community, mflux-community, lmstudio-community); someone else's copy only when it has the local quantisation and none of those does.
   - Order: same format, then maker as listed, then same quantisation, then newest. At most 4 rows; each gets `?blobs=true` for its commit, size (weights like the local ones), licence and `gated`.

### 2.4 Advice (in the app, by fixed rules)

**Inputs**:

- the findings;
- the usage record: on how many days it was used in the last 30 and the last 90 days, which day was the latest, which program used it;
- hardware: the memory the GPU can use, and the weight size of the new version (the sum of the weight file sizes);
- space: free space on the Mac minus the space floor max(30 GB, 10%).

**Whether it fits**:

- new-version weights ≤ 70% of the memory the GPU can use: fits;
- ≤ 100%: tight;
- larger: does not fit.

**Three levels**:

- **Upgrade**: there really is an update ("has an update" and compared by content, or "newer version file in the same repository"), used in the last 30 days (or brought back to the Mac in the last 30 days), fits (tight does not count: when the weights are close to the GPU limit, the rest of the run does not fit), and the source is verified.
- **Worth a look**: there really is an update but one of the conditions above is not met; a change judged only by size; a "possible newer-version repository" or "the upstream has a new version"; not enough usage recorded.
- **Not now**: at least 30 sampled days in the last 90 days, not used during them, and not brought back to the Mac in the last 30 days either; or it does not fit.

**Each item states its reasons**, for example: "Used on 12 of the last 30 days, last 3 days ago (ComfyUI); new weights 26 GB, this Mac's GPU can use about 190 GB; 300 GB free on the Mac".

**When the Mac does not have room for the new version**, add "move models you rarely use to the NAS first", and list the few largest models not used in the last 30 days.

**A new generation** gets its own advice (`generationAdvice`), at most "Worth a look": it is never a drop-in replacement. "Not now" when unused for at least 30 sampled days, or when no copy fits. The reasons, each when it applies:

- the lineup so far, and the size next to the local one with both parameter counts ("much smaller than yours: not a like-for-like replacement" below half);
- variant words of the old name no model of the new generation has ("There is no Qwen4 Coder-Next yet");
- a licence change (fewer restrictions, or read the terms before commercial use);
- a new architecture, and whether the converter of the local copy, or anyone, has a copy in the same format;
- a task change;
- usage (no record yet; used recently, so workflows and prompts may need changes; unused and on the NAS, no hurry);
- local models named after the old one (a LoRA), which will not work with the new generation as is;
- a sign-in and licence needed to download.

Its download command goes to a new folder next to the old one: `hf download <copy> --revision <sha> --local-dir "<Mac library>/<parent folder>/<copy name>"`. The old model is never touched; the window says to keep it until the new one works.

**No automatic download, and no replacing of files**: downloading may need an account or accepting a licence. The advice comes with a download command:

- Always with `--revision <commit-at-check-time>` and specific files, so the whole repository (possibly dozens of variants, hundreds of GB) is never downloaded into a folder that already holds files.
- Update in the same repository: `hf download <repo> <changed-files…> --revision <sha> --local-dir "<path-on-Mac>"`. For single-file models, use the `--local-dir` folder from the record and the path in the repository. When the repository has deleted or renamed a local file, no command is given, and the advice is to download to a new folder. If the model is on the NAS, suggest bringing it back to the Mac first; when the NAS keeps the same copy, note that after updating, that copy is the old version and can be deleted from the NAS shelf.
- Newer version file in the same repository: `hf download <repo> <new-file> --revision <sha> --local-dir …`.
- Newer-version repository: only when it is clearly one model (not a pile of quantized versions), give `hf download <newrepo> --revision <sha> --local-dir "<same-parent-folder>/<new-repo-name>"`.
- No command when the source is not verified.

### 2.5 Interface

- **Toolbar**: when there are findings, there is an extra "Updates N" button. Clicking it opens the updates window (laid out as in the mockup the user approved on 2026-12-05):
  - The top: this Mac's hardware, free space on both sides, the date the usage record started, "Check for Upgrades" and "Settings…".
  - A status box: the last check (time, models, seconds; nothing is downloaded, replaced or deleted by itself) and what is sent. While checking: a progress bar, "checked n / N · checking <model> · m new generations so far". When it stopped: cannot reach huggingface.co, or too many requests (checked n, m left), with Retry. When the NAS was not connected: its models were not checked, show the last results, and a "Connect NAS" button.
  - Counts that jump to their sections: New generation, Repository updated, No new generation, Source unknown.
  - **New generation**: one card per model with the place, name, level, size, usage and what was recognised ("Qwen 3.8 · Coder-Next · 180B parameters · MLX-Serve mixed 4/8 bit"); the upstream and the new generation side by side (date, task when it changed, parameters, licence; "renamed" when it was); the reasons; a table of copies (repository and a note, quantisation, size, fits, date) where a row is chosen with a click; the download command for the chosen row and the space it needs; a reminder to keep the old one; Open on Hugging Face, Copy Download Command, Ignore This Version.
  - **Repository updated**: the 0.10.0 findings in the same repository, as cards with the reasons and command.
  - **No new generation** and **Source unknown**: names only, with "Show Details" for one line per model (the same commit as the latest, sizes only, the upstream still the latest generation) or for "Set Source…" buttons.
- **Card**: for models under "Upgrade", and those under "Worth a look" that really have an update, "· new version" is added after the status line; for a new generation worth a look, "· newer generation: <name> (worth a look)". Both put a small orange flag with an up arrow on the top edge of the book (or cartridge).
- **Details window**: an extra source line, for example "Source: mlx-community/Sonic-Music3-8bit · local version 10aa4ca (2026-10-01) · has an update", and a "Set Source…" button; and a line on the upstream ("Made from Qwen/Qwen3.8-Coder-Next · newer generation: Qwen/Qwen4-35B-A3B").
- **Menu bar menu**: when there are findings, there is an extra item "N model updates…".
- **Settings**:
  - "Model updates" section: scheduled checks (Off / Daily / Weekly), Check for Upgrades, the time of the last check;
  - an explanation that huggingface.co is contacted, and what is sent.

### 2.6 For AI tools

- **socket op `advice`** (look-only permission): returns the hardware, a usage summary, and for each model the source, local version, findings and advice, plus the time of the last check, the record of the last run and, while checking, the progress. A `new_generation` finding carries `generation` (both models' facts, the lineup, the local format, quantisation and converter, and the copies); the model then also has `generationAdvice`.
  - With `refresh: true` it checks first. This requires that "Scheduled checks" is not off; otherwise it returns `updates_off`, with a hint to turn it on in Settings; the reply still includes what this Mac already knows.
  - Usage is given only as a summary (days used in the last 30/90 days, days sampled, the last time, which programs, how many bring-backs), not the daily record.
- **socket op `set_source`** ("Bring back" permission): the parameters are the model (path or name) and the repository; it is saved after checking; the checking rules are the same as item 4 of 2.2; a source that does not match is marked "source not verified", so it does not lead to an in-place update command.
- **Command line**: `modelshelf advice [--refresh] [--json]`, `modelshelf source <model> <repo>`.
- **MCP tools**: `model_advice`, `set_model_source`.
- **skill**: a new "Upgrade advice" section. When the user asks whether a model needs updating, or which version to use:
  - first call `model_advice`, and explain to the user using the levels and reasons the app gives; say that newer versions guessed from names are guesses;
  - on `updates_off`, tell the user how to turn it on, and do not look things up online yourself: the user chose not to look outside;
  - when the user asks for help finding a source, search only with names that are already public (repository names in model cards, model release names), without sending folder names, paths, hardware or usage; once found, hand it to the app with `set_model_source` to check;
  - only show download commands; run them only if the user agrees.
- **Plugin command `/modelshelf:upgrades`**: runs the steps above.

### 2.7 Privacy

- Usage records and hardware information are stored in the local state folder (0600). AI tools the user allows (with a permission no lower than "Look only") can read the summary through the local socket (2.6); what an AI tool reads goes to its provider, and the explanation in Settings says so.
- The app goes online only when the user turns on "Scheduled checks" or presses "Check for Upgrades"; it contacts only huggingface.co and sends what is described in 2.3 and 2.3a (repository names from model cards and from Hugging Face's own answers, and words taken from them); folder and file names never leave this Mac.

## 3. Not done

- No automatic download of new versions, no automatic deletion of old versions.
- No Civitai in this version.
- Models are not recognized by reading locations outside the user's Hugging Face cache (`~/.cache/huggingface/hub`); this version does not read this cache either.
- No system notifications (they need a notification permission prompt); findings are shown only in the toolbar and in the menu bar menu.
- Two-copy records do not span NAS locations: only the NAS location in the record counts.

## 4. Review record

The first design draft and the code already written were given to an independent review (against the code, with the Hugging Face API tested live on public repositories). Accepted and changed:

- **A release must read the NAS copy once** (the most important point). By default the first draft deleted the Mac copy after looking only at size and time; silent corruption on the NAS, a sync tool rewriting files in place, or the SMB attribute cache could all turn "both copies exist" into "not a single good copy". Now both modes first read the NAS copy in full.
- Release tasks can be cancelled (in the first draft a release task was "published" as soon as it was created; cancelling meant reading the whole NAS copy, and after that it was stuck at "originals pending deletion").
- The same-copy test now also compares subfolders and single file versus folder; moving under a new name cancels keeping; if the app quits before the record is written, the record is written at the next launch; records whose modification time changed but whose size did not are not deleted, and go to "Check Both Sides" instead.
- When deleting duplicates, the Mac files are checked both before and after hashing, and the page cache is cleared after hashing; the confirmation dialog states that deletion on the NAS checks files one by one.
- In release tasks the NAS snapshot is not put into `keptStamps` (in keep tasks that field holds the Mac side). `hashes.json` no longer uses the modification time as a key.
- Hugging Face: 401 is treated as not found; `gated` repositories can still be queried; downloads of a branch do not report updates; files of the same model may come from different commits, so each file's own etag is what counts; records older than the file are not used; single-file records are searched for level by level upward; small files get their blob id computed on this Mac; with only sizes, never say "up to date"; search is sorted by creation time; stop on 429.
- Privacy: folder names are no longer used to build repository names or to search; on `updates_off` the AI is not allowed to look online itself; it is stated that AI tools can read the usage summary.
- Advice: the new-version size counts only weights in the same format; tight is at most "Worth a look"; "not used" counts only sampled days; download commands carry `--revision` and specific files, and no command is given when the upstream deleted files, when there are several quantized versions, or when the source is not verified; after updating, a reminder that the NAS copy has become the old version.

Not accepted:

- The review suggested dropping scheduled checks and keeping only "Check Now" (now "Check for Upgrades"): scheduled checks are the requirement itself, so they stay, off by default.
- The review suggested dropping the AI's `set_source`: kept, but a source that does not match is marked "not verified" and gets no in-place update command, so even if the AI sets it wrong, another model's files are not mixed in.
- The review suggested dropping guesses of newer versions by the same author: kept in 0.10.0, but only up to "Worth a look", and both the interface and the AI said it was guessed from the name. After 0.10.2 it was replaced by the generation check (2.3a), which reads the facts Hugging Face gives (task, licence, parameters, architecture, base model tags) instead of guessing from names alone.
- The daily details of the usage record stay on this Mac (needed to compute the last 30/90 days) and are not given out through the interface.

Known limits:

- If a download record in the model folder is rewritten by a tool (a file with the same name gets new contents), or Finder adds a `.DS_Store`, the two sides are no longer the same copy, and "Check Both Sides" will also say they differ. Then it is handled as a same-name case, as before (renamed when it is put back on the NAS, or the old copy on the NAS is deleted first).
