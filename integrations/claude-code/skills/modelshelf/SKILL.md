---
name: modelshelf
description: Use when code or a command needs AI model files (safetensors, gguf, checkpoints, LoRAs, Core ML, Hugging Face snapshots) on this Mac and ModelShelf manages them; when a model path is missing ("No such file", "not found", "Can't load"); before downloading a model; or when the Mac is running out of disk space. ModelShelf keeps models in a library folder on the Mac and on a NAS, and moves them between the two on request.
---

# ModelShelf

ModelShelf is a Mac app that moves AI models between a library folder on this Mac and one on a NAS. A move keeps the model's place inside the library: a model under `<Mac library>/video/ltx` goes to `<NAS library>/video/ltx` and comes back to the same Mac path. The app does every move itself and checks every file with SHA-256.

You talk to it through the `modelshelf` command (on the Bash PATH while this plugin is enabled) or through the ModelShelf MCP tools. Prefer the MCP tools when they are available: they are not affected by the Bash sandbox. Use the command when you want to chain it with the command that needs the model (`modelshelf ensure … --wait && python run.py`).

Start with `modelshelf status` (or `shelf_status`) to learn where the two library folders are and what you are allowed to do.

## Rules

- Never move, copy or delete model files in the libraries yourself (`mv`, `cp`, `rsync`, `rm`), and never touch `.modelshelf-*` folders. Ask ModelShelf.
- Moving a model to the NAS takes it away from programs on this Mac. Only ask for it when the user wants space freed or agreed to it; the user always confirms it in the app.
- A command that ends with exit code 7 (or a result that says it is still moving) is not an error: the move goes on. Wait again with `modelshelf wait <task>` or `job_status`. `ensure` without `--wait` also ends with 7 when it started a move, so always use `--wait` before running code that needs the model.
- Exit code 5 or a result with `needsUser` means the user has to act in the app (allow access, answer a request, resolve a paused or failed task, free space). Tell the user what ModelShelf said; do not work around it.

## Before code loads a model

1. Find the paths the code will read (arguments, config files, `from_pretrained` paths, `--model` flags).
2. For paths inside the Mac library, run `modelshelf ensure '<path>' --wait` (or `ensure_local` with `wait_seconds`). Models already on the Mac are left alone; models on the NAS come back to the same path. Several paths can go in one call.
3. Run the code once it reports the models are on the Mac.

If a command fails because a model path does not exist, run `modelshelf where '<path>'` before anything else: the model is often on the NAS.

## Before downloading a model

Check `modelshelf where <name>` first. If ModelShelf has it, bring it back instead of downloading. When you do download into the library, use a real folder (`hf download <repo> --local-dir '<Mac library>/<folder>/<name>'`), not the Hugging Face cache, so ModelShelf can manage it.

## When the Mac runs out of space

Run `modelshelf space` (or `disk_space`). It lists the largest Mac models that are not in use. Suggest a few to the user; for each one they agree to, run `modelshelf move '<path>' --to nas --wait`. ModelShelf shows the user a confirmation in the app. If the settings do not allow AI tools to move models to the NAS (`forbidden`), tell the user they can drag the models in the ModelShelf window or change Settings → AI tools.

## After experiments

If you brought large models back for a one-off task, offer to move them to the NAS again when you are done. Do not do it unasked.

## Codes

- `not_found`: neither side has it. `not_managed`: the path is outside the ModelShelf folders (ModelShelf cannot help).
- `other_location`: it is in another saved NAS location; the user switches locations in the app.
- `not_ready`: the app just started and is reading the folders; try again in a few seconds.
- `in_use` / `busy`: a program has the files open, or another task is moving it.
- `no_space`: bringing it back would leave too little free space on the Mac; ask the user what to move away first.
- `conflict`: something with the same name is already at the destination.
- `path_missing` (exit code 4): the model is on the Mac, but not the path you gave; the message says where the model is. ModelShelf keeps loose files (shard groups, single files) in a folder named after the model, so after a move their path can change: update the path in the code instead of moving files.
- `disabled` / `forbidden` / `denied`: settings or the user said no.
- Sandbox error from `modelshelf`: use the MCP tools, or the user adds the socket path shown to `sandbox.network.allowUnixSockets`.
