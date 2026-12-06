# Letting AI tools use ModelShelf (since 0.9.0; upgrade advice added in 0.10.0)

Goal: AI coding tools such as Claude Code can find out which models there are and where each one is; when a model the code needs is on the NAS, bring it back to the Mac; when space needs to be freed, move models to the NAS (with the user's consent).

## Principles

1. **Only ModelShelf moves.** The app is the only process that can touch models. External tools only send requests, and the running app carries them out by exactly the same rules as a manual drag: originals are deleted only after verification passes, models in use cannot be moved, an interrupted move can be finished later, and the task appears in the task list (marked "from Claude Code").
2. **Local only.** Communication goes through the current user's Unix socket; no network port is opened.
3. **Graded permissions, and moving away needs confirmation.** By default AI can look up and bring back; moving a model off the Mac needs the user to click Allow in the app. There is no interface for deleting, changing locations or changing settings; the only thing it can write is the "model source" note (0.10.0; it changes no files and no settings, see below).
4. **Nothing is written into the model library.** No marker files are left. Model paths in code keep working because a model returns to the same location after being moved out and back; the few cases where the location changes are found again through "origin records" (see below).
5. **Threat model.** The permission level is stored in the user's own `config.json`, and any program of the same user can change it; it guards against AI mistakes, not against malicious programs on this Mac (those programs can touch the files directly anyway). What really stops "moving off the Mac" is the confirmation panel in the app.

## Parts

| Part | Location | Role |
| --- | --- | --- |
| Protocol | target `ModelShelfControl` (depends only on Foundation) | request/reply format, socket path and reading/writing, path comparison, hook index format |
| Control interface | `ModelShelfDesktop/ControlServer.swift` | listens on the socket, checks the peer user, hands over to ControlService |
| Request handling | `ModelShelfDesktop/ControlService.swift`, `ModelLocator.swift` | permissions, lookup, bringing back, confirmation for moving to the NAS, space floor, writing the hook index |
| Command line `modelshelf` | target `ModelShelfCLIKit` + `ModelShelfCLI`, packaged as `ModelShelf.app/Contents/Helpers/modelshelf` | used by people and AI in a terminal; the same program also provides the MCP server and the Claude Code hooks |
| Confirmation panel | `ModelShelf/ApprovalPanels.swift` | asks the user to confirm when AI wants to move a model to the NAS |
| Claude Code plugin | `integrations/claude-code/`; the repository root and `Contents/Resources/ClaudeCode` inside the app each have a marketplace manifest | skill + Bash hooks + MCP config + forwarding script |
| Settings | "AI tools" section of the Settings window | permission level, installing the command line, copying the plugin install commands |

The command line cannot be placed at `Contents/MacOS/modelshelf`: APFS is case-insensitive by default, so it would be the same file as the main program `ModelShelf`. When packaging, `Contents/Helpers/modelshelf` is signed separately first, then the whole app.

## Socket and protocol

- Path: `<settings folder>/control.sock`; when the path is longer than 100 bytes, `modelshelf-<first 16 characters of the SHA-256 of the settings folder>.sock` in the temporary folder the system gives the current user (`confstr(_CS_DARWIN_USER_TEMP_DIR)`, not `$TMPDIR`) is used instead. Test instances use `--state` to pick another settings folder, and each has its own socket.
- Security: the app binds only after it has the instance lock; the socket file is 0600; every connection is checked with `getpeereid` to be the current user; the client also checks that the app is the current user.
- Lifetime: at launch, if a socket file already exists and cannot be connected to, it is treated as left over from last time, deleted and recreated; if it is some other file, it is not touched. On quit and on restart for a language change, the interface is closed first and then the lock is released; only a socket file whose inode matches the one the app bound is deleted.
- Format: one question and one answer per connection. The client sends one line of JSON (≤ 64 KB), and the app answers with one line of JSON. Reading the request times out after 5 seconds; a connection that only connects without sending a request (probing whether the app is there) is closed right away. The whole process ignores SIGPIPE, so a peer that disconnects halfway does not make the app quit.
- Request: `{"v":1, "op":"…", "client":"Claude Code", "cwd":"…", …parameters}`; a version mismatch gets `bad_request`.
- Reply: success `{"ok":true, …}`; failure `{"ok":false, "code":"…", "error":"explanation for people", "hint":"what to do next"}`. The text follows the app's interface language.
- Every request (operation, client, result code) is written to the system log (`subsystem == "local.modelshelf.app"`, category `control`); paths are not logged.

### Operations

| op | Parameters | Lowest permission | Notes |
| --- | --- | --- | --- |
| `status` | — | any (including off) | version, permission, folders and space on both sides, the current and other NAS locations, whether reading has finished |
| `list` | `side?`, `query?` | look | models on both sides |
| `where` | `query` | look | matching models and where they are |
| `ensure` | `paths` (paths or names, at most 50) | bring back | for each item: `local` already on the Mac / `started` bringing back started / `moving` already being brought back / `failed` (with a code) |
| `move` | `query`, `to` | bring back (to the Mac) / all (to the NAS) | to the Mac is the same as `ensure`; to the NAS returns a request waiting for confirmation |
| `request` | `id` | look | the result of confirming a move to the NAS: `pending` / `allowed` (with a task) / `denied` / `expired` / `failed` |
| `jobs` | `all?` | look | tasks in progress and the last 10 that ended |
| `job` | `id` (the first 8 characters are enough) | look | a single task; after the user clears the record of a task that AI started, the app still remembers the latest result |
| `cancel` | `id` | bring back | can only cancel tasks that AI started and that have not yet been placed at the destination |
| `space` | — | look | free space on both sides, and Mac models that are not in use and not loaded (largest first) |
| `advice` | `query?`, `refresh?` | look | 0.10.0: this Mac's hardware, each model's source, the findings of the last check, a usage summary and upgrade advice; `refresh` first starts a check (when scheduled checks are not turned on, it returns `updates_off`, still with what this Mac already knows) |
| `set_source` | `query`, `repo` | bring back | 0.10.0: records which Hugging Face repository a model comes from; the app checks it (with a download record, whether the commit is in this repository; without one, by comparing files); a source that does not match is marked "not verified" and gets no in-place update command |

Error codes: `disabled` (turned off), `forbidden` (permission too low), `denied`, `not_found`, `ambiguous` (several matches, candidates listed), `not_managed` (not in a folder ModelShelf manages), `other_location` (in another saved NAS location), `not_ready` (just launched and has not finished reading the folders; can retry), `offline`, `busy`, `in_use`, `not_movable`, `needs_user`, `no_space`, `conflict` (the destination already has the same name), `already_there`, `path_missing` (the model is on the Mac, but the requested path is not there), `updates_off` (the update check is not turned on), `bad_request`, `internal`.

### Task state

In `JobInfo`: `finished` means the task will not move forward by itself any more (done, cancelled, paused, failed, waiting for a check, and originals pending deletion all count); `needsUser` means it ended without being done and the user needs to handle it in the app; `placed` means the model is at `targetPath` (done, or placed with only the originals pending deletion); `succeeded` is true only when done. When waiting for a bring-back, what counts is "`placed`, and the target really exists on the Mac".

`ensure` first looks at whether the model has a task, then at whether the files are there: when there is a task moving it to the NAS (including one that has already placed it on the NAS and is deleting the originals on the Mac), it returns `busy` if the task is running and `needs_user` if it is stopped, and does not say "already on the Mac" just because files are still on the Mac; when there is a NAS→Mac task that has not placed the model yet, it returns `moving`, and if that task is paused, it first checks that both sides are online and the space floor, then continues it. When a specific path is given and the model is on the Mac but this path is not there, it returns `path_missing` and gives the model's actual location; for a bring-back that will place the model at another path (loose files from origin records), the actual location is given in `actualPath` in the result. When two paths in the same request point to the same model, only one task is created.

### Lookup rules

- Paths: absolute paths, `~/…`, `$HOME/…`, and paths relative to the caller's working folder (the request carries `cwd`). When the caller's folder is not in a library, paths starting with `./` or `../` and paths that really exist there all count as the caller's own files (`not_managed`; if they exist they count as already there), and are not taken as library paths or model names; `/System/Volumes/Data/…` and links pointing to folders are normalized first. A path can point to a file inside a model, and is handled as the model that contains it. Comparison is case-insensitive and uses Unicode normalization (consistent with APFS and SMB).
- Both sides are searched with the relative path inside the library: a model matches if its path equals it or is a parent of it.
- **Origin records**: loose shard groups, multi-file models registered by hand, and tasks with a rename become a folder named after the model on the other side. When a task finishes, the app records `origins.json` (original path on the source side → destination location + target name, at most 500 entries); lookups follow it to find the current location, and the reply gives the actual path.
- Names: case-insensitive exact match; if there is none, a containment match (at least 3 characters). Several matches return `ambiguous`; no guessing.
- The list may lag behind the disk: a match on the Mac is first confirmed on disk to still be there; for a model matched on the NAS, if the target location on the Mac already exists, it counts as already on the Mac.
- When nothing is found in the current NAS location, the caches of other saved locations are read; if found there, `other_location` is returned, and the location is not switched automatically.
- Lookup requests wait at most 20 seconds when the app has just launched and has not finished reading both sides; if reading still has not finished, they return `not_ready`.

### Permission levels (`config.aiAccess`)

| Level | Allows |
| --- | --- |
| `off` Off | only `status`; the hooks no longer show hints either |
| `read` Look only | `list` `where` `jobs` `job` `request` `space` `advice` |
| `fetch` Bring back (default) | the above + `ensure`, `move --to mac`, cancelling tasks started by AI, `set_source` |
| `all` Both ways | the above + `move --to nas`, each time confirmed by the user in the app |

### Checks before moving

Same path as a manual drag (the Coordinator's `requestMove`; the interface version `enqueue` wraps it and shows alerts): both sides online, the model has no task, the files are complete, no program is using it (checked again on the spot). AI requests are also checked for:

- **Same name at the destination**: when a folder or file with the same name already exists, `conflict` is returned, instead of creating a task bound to fail.
- **Space floor**: for a bring-back started by AI, the free space on the Mac after the move must be at least max(30 GB, 10% of total capacity) (bring-backs already under way are counted too); otherwise `no_space` is returned.

### Confirming a move to the NAS

The request returns `pending` and a request number at once, without blocking the client. The app shows a floating panel (it counts down and can be clicked even while another dialog of the app is open): it does not take keyboard focus (typing in a terminal is not affected), has no default button (Return does not click by mistake), its buttons can be clicked only after 1.5 seconds, only one is shown at a time and the rest wait in line, and the Dock icon bounces once; no answer within 2 minutes counts as Deny, and closing the panel is also Deny. After the user allows it, the app runs the checks before moving again and then adds the task to the queue; the client uses `request` to get the result. Repeated requests for the same model return the same request number, and at most 3 can wait for confirmation at the same time. The app itself also marks requests with no answer after 2 minutes as `expired`, by time; if the NAS location changes during confirmation, nothing is moved.

## Command line

```
modelshelf status
modelshelf list [word] [--side mac|nas]
modelshelf where <name or path>
modelshelf ensure <path or name>... [--wait] [--timeout s]
modelshelf move <name or path> --to mac|nas [--wait]
modelshelf wait <task>... [--timeout s]
modelshelf jobs [--all] | job <task> | cancel <task>
modelshelf request <request> [--wait]
modelshelf space
modelshelf advice [word] [--refresh]     # 0.10.0, can also be written as updates
modelshelf source <model> <org/name or link>  # 0.10.0
modelshelf mcp
modelshelf hook pre-bash | post-bash
```

- Options: `--json`; `--no-launch`; `--state <folder>` or `MODELSHELF_STATE`; `--client <name>` or `MODELSHELF_CLIENT` (when not given, it is recorded as "Claude Code" if `CLAUDECODE=1` is detected, otherwise "Command line").
- Waiting lasts at most 100 seconds by default (Claude Code's Bash has a 2-minute timeout by default); `--timeout 0` means no limit. If waiting does not finish, the exit code is 7 with a hint to run `modelshelf wait <task>` again; the task goes on as usual, and interrupting the command line does not cancel the task. Progress is written to stderr (every 2 seconds in a terminal, otherwise every 15 seconds).
- Exit codes: 0 success (already being where it should go also counts); 1 failure; 3 cannot connect to or start the app; 4 not found (including the requested path not being there, and the model having been placed at another path); 5 the user needs to act (off, permission too low, denied, another location, same name, not enough space, in use, task waiting to be handled); 6 try again later (not finished reading, another task running, not connected); 7 still in progress (`ensure` without `--wait` also gives 7 when it starts a bring-back, so `modelshelf ensure x && run` does not run before the model arrives); 64 usage error. With several results, the one that most needs handling is used (64 > 3 > 5 > 4 > 1 > 6 > 7 > 0). 2 is not used (Claude Code treats hook exit code 2 as blocking). While waiting, an occasional slow reply is retried; if the app has quit, waiting stops.
- **Automatic launch**: when the app is not running, the first request launches it; later rounds of the wait loop do not launch it again (if the user quits the app, it is on purpose). Without `config.json` (never set up) it does not launch. What is launched is the app the command line is in (after resolving links); when the command line is not inside an app, the app recorded in the hook index is used, then `/Applications` and `~/Applications` are searched. It uses `open -g -a <app> --args --background`, adding `-n --state <folder>` for a non-default settings folder; output is redirected to /dev/null, so it does not pollute MCP's stdout. A `--background` launch shows no window, does not take focus, and does not reconnect the NAS automatically (automatic reconnecting opens `smb://`, which may bring up a Finder login dialog).
- **Sandbox**: when Claude Code has the Bash sandbox on, connecting to a Unix socket is blocked; the command line detects this and suggests using the MCP tools instead or adding the socket path to `sandbox.network.allowUnixSockets`, and does not launch the app because of it.

## MCP server

`modelshelf mcp` reads and writes JSON-RPC 2.0 on stdio (one message per line). It implements `initialize`, `ping`, `tools/list` and `tools/call`; notifications get no reply, unknown methods get -32601; `initialize` is not required first. On `initialize`, if the version the client asks for is one of 2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05, it is echoed back, otherwise 2025-11-25 is returned; the client name is taken from `clientInfo.name`. Only `tools/call` launches the app; tool calls run concurrently, and output is locked.

| Tool | Parameters |
| --- | --- |
| `shelf_status` | — |
| `find_model` | `query` |
| `list_models` | `side?`, `filter?` |
| `ensure_local` | `paths`, `wait_seconds?` (0–90) |
| `move_model` | `model`, `to`, `wait_seconds?` |
| `move_request_status` | `id`, `wait_seconds?` |
| `job_status` | `id`, `wait_seconds?` |
| `list_jobs` | `all?` |
| `cancel_job` | `id` |
| `disk_space` | — |
| `model_advice` | `filter?`, `refresh?` |
| `set_model_source` | `model`, `repo` |

The result is a few lines of text for people plus JSON details (the model list gives text only); on failure `isError: true`. Read-only tools carry `readOnlyHint`.

## Claude Code plugin

```
.claude-plugin/marketplace.json              # repository root (name: modelshelf)
integrations/claude-code/
  .claude-plugin/plugin.json, icon.png
  skills/modelshelf/SKILL.md                 # when and how to use it
  hooks/hooks.json                           # PreToolUse / PostToolUse / PostToolUseFailure (Bash)
  .mcp.json                                  # modelshelf → bin/modelshelf mcp
  bin/modelshelf                             # finds the command line in the app and forwards to it
```

- Installing (a copy ships inside the app, matching the app version, with no need to access the repository): in Claude Code, `/plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode`, then `/plugin install modelshelf@modelshelf`. "Copy Install Commands" in the Settings window copies exactly these two lines. Once the repository is public, `/plugin marketplace add Super-XiaoChuo/ModelShelf` followed by `/plugin install modelshelf@modelshelf` also works.
- While the plugin is enabled, `bin/` is on Claude's Bash PATH, so the skill writes `modelshelf …` directly. The forwarding script looks, in order, at `MODELSHELF_CLI`, the command-line location recorded in the hook index, `/Applications` and `~/Applications`; when run as a hook, if it cannot find the command line or hits an error, it exits 0 with no output.
- The flow the skill describes: before code uses a model, `ensure` it first; when a command fails because a path does not exist, run `where` first; look before downloading, and download into the library with `--local-dir`; when space is short, run `space`, then ask the user, then `move --to nas`; when an experiment is done, ask on its own initiative whether to put the model back on the NAS; never `mv`/`cp`/`rsync` by itself, and never touch `.modelshelf-*`; exit code 7 is not an error; on `forbidden`, tell the user to drag in the app or change the setting. In Claude Code, prefer the MCP tools (not affected by the Bash sandbox), and use the command line when chaining with `ensure … && run` is needed.
- Before publishing, check with `claude plugin validate .` and `claude plugin validate integrations/claude-code`.

### Hooks

The hooks only read `<settings folder>/ai-index.json`, which the app writes (0600; the root folders of both sides, the model names and library paths of each NAS location, origin records, tasks in progress, the locations of the command line and the app, the permission level); they do not connect to the app, do not read the full scan cache and do not run Spotlight, taking about 20 milliseconds each time. The app updates it after every scan and when a task is added to the queue and when it ends. When the permission is "Off", the hooks do nothing.

**Before Bash runs (`hook pre-bash`)**

1. Any command that itself calls `modelshelf` is always let through (otherwise it would block the bring-back it suggested itself).
2. Split the words by shell rules (quotes, backslash escapes, `;` `|` `&` separators), and look for paths under the Mac folder: absolute paths, `~/`, `$HOME/`, `--x=path`, paths embedded in code strings, and relative paths when the current folder is in the library.
3. When the path does not exist on the Mac and the model is on the NAS (or being brought back): **block this command the first time** in a session (only when it can be remembered: there must be a session id and it must be possible to write it down; when it cannot be remembered, only a note is added, so as not to block every time); the reason says where the model is and the `modelshelf ensure '<path>' --wait` to run first (`modelshelf wait <task>` when it is being brought back; ask the user to switch when it is in another location; ask the user to bring it back in the app when the permission is look only); after that, for the same model, only a note is added, with no more blocking.
4. Download commands (`hf download`, `huggingface-cli download`, `modelscope download`, `git clone` from Hugging Face or ModelScope): the download's target folder and paths inside it are not blocked under item 3. When `--local-dir` points into the library and the NAS has a model at the same location, or both sides already have a model with the same name, **ask the user to confirm**, with the reason saying where the existing copy is. `ollama pull` is not recognized (ModelShelf does not move Ollama's shared cache).
5. Anything else is let through, with no output.

**After Bash runs (`hook post-bash`, PostToolUse and PostToolUseFailure)**: when the output or error message contains a path under the Mac folder that does not exist, and the model is on the NAS, a note is added for Claude (once per model per session); nothing is blocked.

What has already been said in a session is recorded in `modelshelf-hook/` in the system temporary folder (named by a hash of the session id, 0600); hooks of several commands running in parallel take turns reading and writing under a lock. When the permission changes or the app quits, the index is updated at once (on quit, "moving now" is cleared).

## Upgrade advice (0.10.0)

For the design, rules and review, see [UPDATES_AND_COPIES.md](UPDATES_AND_COPIES.md). The points related to AI:

- The usage that `advice` gives is a summary (days used in the last 30/90 days, days recorded while the app was open, the last time, which programs, how many bring-backs), not the daily record; the hardware is the chip, memory, number of GPU cores and the memory the GPU can use. These reach the AI tool, and the explanation in Settings says so.
- The update check is turned on by the user in Settings (off by default). When it is not on, `refresh` returns `updates_off`, and the skill asks Claude to tell the user how to turn it on, and not to look things up online itself.
- When the user asks Claude to help find a source, the skill asks it to search only with names that are already public (repository names in model cards, model release names), without sending folder names, paths, hardware or usage; once found, hand it to the app with `set_source` to check.
- Download commands are only shown, and run only if the user agrees; the commands always carry `--revision` and specific files, so the whole repository is never downloaded into a folder that already holds files.
- `/modelshelf:upgrades`: a command in the plugin that reads the advice by the rules above and explains it to the user in groups.
- When AI moves a model to the NAS and the NAS already has the same copy kept from the bring-back, the confirmation panel says "nothing is copied; after the NAS copy is checked as intact, only the Mac copy is deleted"; in this case `conflict` is no longer reported.

## The "AI tools" section of the Settings window

- **Allow AI tools**: Off / Look only / Bring back (default) / Both ways. When the interface could not start, the reason is shown here.
- **Command-line tool**: "Install" creates a link at `~/.local/bin/modelshelf` pointing to the command line inside the app; if a file that is not a link is already there, it is not overwritten.
- **Claude Code plugin**: "Copy Install Commands".

## Not done

- No marker files; no Shortcuts (App Intents) and no request folder: the command line and MCP already cover these.
- No interface for deleting, registering, changing locations or changing settings (`set_source` is only a source note); no remote access; no automatic switching of NAS locations.
- No system notifications on its own: tasks started by AI are marked "from …" in the task list, and confirming a move to the NAS has a panel.

## Review record

After the first design draft went to an independent review, these were changed: hooks always exit 0, do not block commands containing `modelshelf`, and block only once per session; origin records were added; task state tells "still in progress" apart from "needs the user"; just after launch, a retryable `not_ready` is returned; confirming a move to the NAS changed from a blocking dialog to a panel that does not take focus plus polling by request number; a space floor and a same-name check were added; only the app's own socket is deleted; waiting defaults to 100 seconds; automatic launch starts only the app the command line is in, and a background launch does not reconnect automatically; path comparison is case-insensitive; hooks now read a small index, and a hint after running was added; `ollama pull` was dropped; MCP does not require `initialize`; exit code 2 is not used.

Found and fixed during end-to-end testing: a client that only connected without sending a request made the app quit on SIGPIPE (SIGPIPE is now ignored, `send` is used, and empty requests are closed right away).

After implementation, the code went to an independent review once more, and these were changed: when a task moving a model to the NAS had placed it and was deleting the originals on the Mac, `ensure` used to say "already on the Mac"; when a specific path was not there, it used to report success because "the model is there"; `./x` in a project folder used to be taken as a library path or model name; AI cancelling a task in "result waiting for a check" brought up an app alert and held up the reply; the confirmation panel did not count down while another dialog of the app was open; after a restart for a language change, the app stayed in the background without showing a window; the hook index was not updated after a permission change; hooks blocked every time when there was no session id; files in a download's target folder were blocked as missing models; `ensure` without `--wait` exited 0 when it started a bring-back; space was not checked for duplicate models in the same request or when continuing a paused task; several MCP calls launched the app at the same time.

## Verification

- Unit tests (`ControlUnitTests`): permission order, socket path fallback, path comparison (case, Unicode, `/System/Volumes/Data`), exit codes, argument parsing, lookup by path/name/working folder/origin record, shell word splitting, download detection, hooks' block-once/added note/other location/look only/being brought back/download confirmation/hint after running, MCP handshake and tools.
- Integration tests (`ControlIntegrationTests`): a real socket + ControlService + Coordinator, with local temporary folders as the two sides: each permission level, protocol version, bringing back to the original location and requesting again, hook index 0600, not found and not managed, space floor, deny/timeout/allow for moving to the NAS, same name at the destination, the user's tasks cannot be cancelled, a client disconnecting halfway, a missing path does not count as already there, a model being moved to the NAS does not count as on the Mac, two paths to the same model create only one task.
- End to end: the packaged app was launched in the background with a separate settings folder, and the command line was run item by item (including automatic launch and a leftover socket), plus a scripted MCP session and hook samples; then three real sessions were run with Claude Code on this Mac (`--plugin-dir` loads the plugin temporarily, without installing): MCP connected and 10 tools were available; `wc -c <model path on the NAS>` was blocked by the pre-run hook, which gave the bring-back command; after a script failed because the model was not there, the post-run hook added a note, and Claude used `ensure_local` to bring it back and then ran it successfully.
