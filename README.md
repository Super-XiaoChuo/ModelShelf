# ModelShelf

**Move local AI models between your Mac and a NAS: whole models at a time, with every file verified.**

[中文说明](README.zh-CN.md)

Local models take tens or hundreds of gigabytes. Storage inside a Mac is expensive, and a NAS is cheap. ModelShelf keeps the models you use on the Mac, parks the rest on the NAS, and moves them back when you need them.

The window has two shelves: your Mac on top, the NAS below. Each model is a cartridge on a shelf. To move a model, drag it to the other shelf.

![Dragging a model from the Mac shelf to the NAS shelf: it is pulled out, copied and verified, then plugged into the NAS shelf](docs/media/move-to-nas.gif)

To bring it back, point at it and click **← Mac**.

![Clicking the move button on a NAS model: it is copied back to the Mac and plugged into its old place](docs/media/move-to-mac.gif)

The models in these recordings are empty placeholder files.

## Why not just drag it in Finder?

Finder copies files. ModelShelf moves models.

- **It knows what a model is.** A Hugging Face–style folder (config, tokenizer, weights and subfolders) moves as one unit. Split GGUF files (`-00001-of-00003.gguf`) are grouped together. Folders that only sort your models (`image/`, `loras/`) are opened, and each model inside them is its own item.
- **The original is deleted only after the copy has been verified.** Each file is read back from the destination and checked with SHA-256. Only then is the source removed. The window shows how far the read-back is and how long it has left; over Wi-Fi it takes about as long as the copy. If you prefer speed, Settings → Verification → Fast moves checks only sizes and modification times instead (off by default; a bad write that keeps both is then not found).
- **It doesn't move a model that is in use.** If a running program has the model open, the move is refused. If a model looks like it has been loaded into memory (for example by a PyTorch or MLX program), you are warned first.
- **Interrupted moves can be finished.** If the network drops or the Mac sleeps, the task stays in the list. You can resume it, retry it or cancel it. Nothing is overwritten or merged into a folder with the same name.

## Features

- Two skins, cartridges or books, and a choice of background colours. Light and dark mode are both supported.
- Several NAS locations (for example an SSD volume and an HDD volume), with one tab for each.
- Sort by name, size, date, type, or in use first, and filter by model type.
- Pull-out and plug-in animations with optional sounds.
- A status page showing CPU, memory, GPU and network use, and which programs have which models loaded.
- Menu bar readouts.
- English and Chinese interface.
- Works with AI tools: Claude Code and others can look up where a model is, and bring it back from the NAS when code needs it (see below).
- When a model is brought back to the Mac and the NAS has room, its NAS copy can stay (or always go, or always stay; see Settings). Putting it back on the NAS later copies nothing: the NAS copy is read once to make sure it is intact, then only the Mac copy is deleted. When the NAS fills up, the copies that are also on the Mac can be deleted from the top of the NAS shelf.
- Upgrade check (scheduled checks off by default; "Check for Upgrades" runs it on demand): on Hugging Face, looks for newer commits of the repositories your models came from, and for a newer generation of the model each one was made from (Qwen3.8 → Qwen4, or a renamed successor), with copies of it in your format. Suggests upgrade, worth a look, or not now, from this Mac's GPU memory, how each model has been used lately and free space, with a download command into a new folder. Only public repository names from model cards and from Hugging Face's answers are sent; never folder or file names or anything else about this Mac.

## Requirements

- A Mac with Apple Silicon and macOS 14 or later. It has been built and tested on recent macOS only. macOS 14 itself has not been tested yet.
- For the NAS: any SMB share that macOS has mounted (Finder → Go → Connect to Server). Your password stays with macOS.

## Install

Download `ModelShelf-…-arm64.zip` from the [latest release](https://github.com/Super-XiaoChuo/ModelShelf/releases/latest), unzip it and drag `ModelShelf.app` into Applications.

The app has an ad-hoc signature and is not notarized, so macOS stops it the first time. Open **System Settings → Privacy & Security**, click **Open Anyway** next to the line about ModelShelf, and confirm. After that it opens normally.

To build it yourself instead:

```sh
git clone https://github.com/Super-XiaoChuo/ModelShelf.git
cd ModelShelf
./scripts/build-macos.sh        # builds dist/ModelShelf.app
```

Then copy `dist/ModelShelf.app` into Applications.

## Use

1. Choose the folder on your Mac that holds your models.
2. Connect to the NAS in Finder, or with the **Connect NAS** button, and choose a folder on the share that holds only models. Every folder inside the chosen folder shows up as a model, so don't choose the whole share.
3. Drag a model to the other shelf, or point at it and click the arrow button.
4. The task row shows each stage: check, copy, verify, place and clean up. Pause, resume or cancel from there.

A model that you move out and back again returns to the same path.

## Use with AI tools (Claude Code and others)

The app comes with a `modelshelf` command and a Claude Code plugin. Once they are installed, while Claude writes code and runs scripts:

- A command that would read a model that is on the NAS, not the Mac, is stopped first. Claude then has ModelShelf bring the model back to the same path, verified, and runs the command again.
- Before downloading a model that ModelShelf already has, you are asked.
- When the Mac is short of space, Claude can list the large models that are not in use and, if you agree, move them to the NAS. You allow each such move in the app.

The app still does every move, with the same checks as a drag, and the task shows up in the task list marked "from Claude Code". It talks only over a socket for your user on this Mac; no network port is opened.

To install:

1. In ModelShelf, open **Settings → AI tools**, click **Copy Install Commands**, and paste and run the two lines in Claude Code:
   ```
   /plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode
   /plugin install modelshelf@modelshelf
   ```
2. To use `modelshelf` in a terminal, click **Command-line tool → Install** (it adds a link in `~/.local/bin`). Other tools that support MCP can run `modelshelf mcp` as a stdio server.

Choose what AI tools may do in **Settings → AI tools**: off, look only, bring back to the Mac (the default), or both ways. AI tools cannot delete models or change locations and settings. The commands and the design are described in [docs/AI_INTEGRATION.md](docs/AI_INTEGRATION.md).

## What it doesn't do

ModelShelf has no downloads (upgrade advice only shows a command for you to run), no inference, no telemetry, no resident background service and no account. It does not yet move models automatically based on use. (Bringing models back for AI tools needs the app running; if it is not, the command opens it in the background.)

It can't be sold on the Mac App Store. The App Store sandbox doesn't allow an app to check which files other programs have open, and the in-use check depends on that.

## Limitations

- It has been tested against one NAS so far. Reports from Synology, QNAP, TrueNAS and others are welcome.
- File contents and modification times are kept. Permissions, ACLs and extended attributes may not be.
- The in-use check only sees programs running on this Mac under your account. It can't see another computer using a model on the NAS.
- Upgrade advice only knows Hugging Face. A model is recognised by itself when `hf download --local-dir` left its download record and the model card names its repository, or when the card names a repository after the folder whose weights have the same sizes; a newer generation is found when the card says what the model was made from. For others the source can be set by hand. Civitai is not supported. Usage is only recorded while the app runs.

## Build and test

Building needs the Xcode Command Line Tools. Running the tests needs Xcode, which provides XCTest. Python 3.11 or later is only used by the test fixtures. The build downloads no packages.

```sh
./scripts/build-macos.sh
./scripts/test.sh
python3 scripts/package-source.py   # source archive for the bundled LGPL library
```

Settings, the folder cache and task logs are kept in `~/Library/Application Support/ModelShelf/`. Inside your model folders, ModelShelf adds only two hidden working folders, `.modelshelf-incoming` and `.modelshelf-cleanup`. It never writes its records into a model.

How it was built is recorded in the [changelog](CHANGELOG.md), the [project spec and scope](docs/PROJECT_SPEC.md) and the [acceptance checklist](docs/ACCEPTANCE.md).

## License

ModelShelf is released under the [PolyForm Noncommercial License 1.0.0](LICENSE).

- **Free** for personal use, hobby projects, study and research, and for noncommercial organizations.
- **Commercial use requires the author's permission.** That includes selling ModelShelf, shipping it in a paid product or service, and using it for a company's business. Open an issue to ask.

The [LICENSE](LICENSE) file has the exact terms. The bundled [libsmb2](Vendor/libsmb2) is licensed separately under LGPL 2.1 or later; see [LICENSES.md](LICENSES.md).
