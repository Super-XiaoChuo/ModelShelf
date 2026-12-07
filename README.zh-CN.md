# ModelShelf

**在 Mac 和 NAS 之间搬运本地 AI 模型：整个模型一起搬，每个文件都校验。**

[English](README.md)

本地模型动辄几十上百 GB。Mac 的内置存储很贵，NAS 的空间便宜得多。ModelShelf 让常用的模型留在 Mac 上，暂时不用的放到 NAS，要用时再搬回来。

窗口里有两层架子：上层是 Mac，下层是 NAS，每个模型是架子上的一盒卡带。把它拖到另一层，就是搬过去。

![把模型从 Mac 一层拖到 NAS 一层：拔出、复制并校验，然后插进 NAS 的架子](docs/media/move-to-nas.gif)

要搬回来，把鼠标停在它上面，点 **← Mac**。

![在 NAS 上的模型点搬运按钮：复制回 Mac，插回原来的位置](docs/media/move-to-mac.gif)

录屏里的模型都是空的占位文件。

## 为什么不直接用访达拖？

访达复制的是文件，ModelShelf 搬的是模型。

- **认得哪些文件是一个模型。** Hugging Face 式的模型文件夹（配置、tokenizer、权重和子文件夹）作为一个整体搬运；GGUF 分片（`-00001-of-00003.gguf`）自动归到一起；只用来分类的文件夹（`image/`、`loras/`）会被打开，里面的每个模型各算一个。
- **校验通过才删原件。** 每个文件写完后都从目标读回，用 SHA-256 核对，全部通过后才删除源文件。窗口里能看到校验进行到哪、还要多久；走 Wi-Fi 时校验和复制差不多一样久。更看重速度的话，可以在 设置 → 校验 打开“快速搬运”，只核对大小和修改时间（默认关闭；NAS 写坏了而大小和时间没变时查不出来）。
- **正在用的模型不让搬。** 模型被正在运行的程序打开时，拒绝移动；看起来已被载入内存时（例如 PyTorch、MLX 程序），先提醒再让你决定。
- **中断了能接着完成。** 断网或 Mac 睡眠时，任务留在列表里，可以继续、重试或取消。同名的目标文件夹不会被覆盖或合并。

## 功能

- 两种皮肤（卡带、书架），底色可选，支持浅色和深色模式。
- 可保存多个 NAS 位置（例如 SSD 卷和 HDD 卷），每个位置一个标签。
- 按名称、大小、日期、类型或“使用中优先”排序，可只看某一类模型。
- 拔出、插入的动画和可选的音效。
- 状态页：CPU、内存、GPU、网络占用，以及哪些程序载入了哪些模型。
- 菜单栏读数。
- 中英文界面。
- AI 工具可以用：Claude Code 等能查模型在哪，代码要用的模型在 NAS 上时自动取回（见下）。
- 搬回 Mac 时，NAS 空间充裕就在 NAS 上留一份（可在设置里改为总是删除或总是保留）。以后再放回 NAS 不用复制：读一遍 NAS 上那份确认完好，就只删 Mac 上的。NAS 变满时可以在 NAS 一栏上方一键删除与 Mac 重复的副本。
- 升级检查（定期检查默认关闭，点“检查升级”随时查）：在 Hugging Face 上查模型来源仓库有没有新提交，以及做这份模型所用的上游模型有没有新一代（比如 Qwen3.8 → Qwen4，或改了名字的后继），并列出和你同格式的转换版。按这台 Mac 的 GPU 可用内存、最近的使用情况和剩余空间给出「建议升级 / 值得一看 / 暂不需要」，附带下载到新文件夹的命令。只发送模型卡里和 Hugging Face 返回结果里的公开仓库名，不发送文件夹名、文件名和本机信息。

## 系统要求

- Apple Silicon 的 Mac，macOS 14 或更高。目前只在较新的 macOS 上构建和测试过，macOS 14 本身还没实测。
- NAS：任何已由 macOS 挂载的 SMB 共享（访达 → 前往 → 连接服务器）。密码由系统保管。

## 安装

从[最新发布](https://github.com/Super-XiaoChuo/ModelShelf/releases/latest)下载 `ModelShelf-…-arm64.zip`，解压后把 `ModelShelf.app` 拖进“应用程序”。

App 只有 ad-hoc 签名，没有经过苹果公证，所以第一次打开会被系统拦下。到 **系统设置 → 隐私与安全性**，在提到 ModelShelf 的那一行点 **仍要打开**，再确认一次，之后就能正常打开。

也可以自己构建：

```sh
git clone https://github.com/Super-XiaoChuo/ModelShelf.git
cd ModelShelf
./scripts/build-macos.sh        # 生成 dist/ModelShelf.app
```

再把 `dist/ModelShelf.app` 拖进“应用程序”。

## 使用

1. 选择 Mac 上存放模型的文件夹。
2. 在访达里或用 **连接 NAS** 按钮连上 NAS，选择共享里一个只放模型的文件夹。所选文件夹里的每个文件夹都会当成一个模型，所以别直接选整个共享。
3. 把模型拖到另一层，或把鼠标停在模型上点箭头按钮。
4. 任务行会显示每个阶段：检查、复制、校验、入库、清理。可以在那里暂停、继续或取消。

搬出去再搬回来，模型回到原来的路径。

## 配合 AI 工具（Claude Code 等）

应用自带一个 `modelshelf` 命令和 Claude Code 插件。装上以后，Claude 写代码、跑脚本时：

- 命令要读的模型不在 Mac 上、而在 NAS 上，会先被拦下来，Claude 按提示让 ModelShelf 取回（校验后放回原路径）再运行；
- 下载一个 ModelShelf 已经有的模型前，会先问你；
- Mac 空间不够时，可以列出没在用的大模型，经你同意后搬到 NAS（每次都要在应用里点允许）。

所有搬运仍由应用完成，和手动拖动一样校验、出现在任务列表里（标「来自 Claude Code」）。通信只走本机当前用户的 socket，不开网络端口。

安装：

1. 打开 ModelShelf 的 **设置 → AI 工具**，点 **复制安装命令**，在 Claude Code 里依次粘贴运行这两行：
   ```
   /plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode
   /plugin install modelshelf@modelshelf
   ```
2. 想在终端里用 `modelshelf` 命令，点 **命令行工具 → 安装**（在 `~/.local/bin` 建链接）。其他支持 MCP 的工具可以把 `modelshelf mcp` 配成 stdio 服务。

权限在 **设置 → AI 工具** 里选：关闭 / 只能查看 / 可以搬回 Mac（默认）/ 两边都可以。AI 工具不能删除模型，也不能改位置和设置。命令和设计细节见 [docs/AI_INTEGRATION.md](docs/AI_INTEGRATION.md)。

## 不做的事

不下载模型（升级建议只给出命令，由你决定运行），不做推理，没有遥测、常驻后台服务和账号，也还不能按使用情况自动搬运（AI 工具按需取回要应用在运行，没运行时命令会在后台把它打开）。

没法上架 Mac App Store：App Store 的沙盒不允许查看其他程序打开了哪些文件，而“使用中”检测靠的就是这个。

## 已知限制

- 目前只在一台 NAS 上测试过，欢迎反馈群晖、威联通、TrueNAS 等设备上的情况。
- 文件内容和修改时间会保留；权限、ACL、扩展属性不保证保留。
- “使用中”检测只能看到这台 Mac 上、当前用户运行的程序，看不到别的电脑正在用 NAS 上的模型。
- 升级建议只认得 Hugging Face：有 `hf download --local-dir` 留下的下载记录且模型卡里写着自己的仓库名，或模型卡里有和文件夹同名、权重大小一致的仓库，才能自己认出来源；模型卡写明了上游模型，才能查新一代。其他的可以手动设置来源。Civitai 暂不支持。使用情况只在应用开着时记录。

## 构建和测试

构建需要 Xcode 命令行工具；运行测试需要 Xcode（提供 XCTest）。Python 3.11 或更高只用于测试夹具。构建过程不下载任何软件包。

```sh
./scripts/build-macos.sh
./scripts/test.sh
python3 scripts/package-source.py   # 随附 LGPL 库所需的源码包
```

设置、文件夹缓存和任务日志在 `~/Library/Application Support/ModelShelf/`。模型文件夹里只会多出两个隐藏的工作目录 `.modelshelf-incoming` 和 `.modelshelf-cleanup`，不会把记录写进模型本身。

开发过程见 [变更记录](CHANGELOG.md)、[项目规范与范围](docs/PROJECT_SPEC.md) 和 [逐项验收](docs/ACCEPTANCE.md)。

## 许可

ModelShelf 以 [PolyForm Noncommercial License 1.0.0](LICENSE) 发布。

- 个人使用、业余项目、学习研究，以及非营利机构使用，**免费**。
- **商业使用需要作者授权**，包括出售 ModelShelf、放进收费的产品或服务，以及在公司业务中使用。需要授权请开 issue 联系。

确切条款以 [LICENSE](LICENSE) 为准。随附的 [libsmb2](Vendor/libsmb2) 单独以 LGPL 2.1 或更高版本授权，见 [LICENSES.md](LICENSES.md)。
