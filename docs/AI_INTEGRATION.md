# 让 AI 工具使用 ModelShelf（0.9.0 起，0.10.0 加升级建议）

目标：Claude Code 等 AI 编程工具能查到有哪些模型、各在哪；代码要用的模型在 NAS 上时把它搬回 Mac；需要腾空间时（经用户同意）把模型搬到 NAS。

## 原则

1. **只由 ModelShelf 搬。** 应用是唯一能动模型的进程。外部工具只发请求，由正在运行的应用按和手动拖动完全相同的规则执行：校验通过才删原文件，正在用的不让搬，中断后能接着完成，任务出现在任务列表里（标「来自 Claude Code」）。
2. **只在本机。** 通信走当前用户的 Unix socket，不开网络端口。
3. **权限分级，搬走要确认。** AI 默认能查询和取回；把模型从 Mac 搬走必须用户在应用里点允许。没有删除、改位置、改设置的接口；唯一能写的是「模型来源」备注（0.10.0，不改文件、不改设置，见下）。
4. **不往模型库里写东西。** 不留标记文件。代码里的模型路径之所以一直有效，是因为搬出去再搬回来位置不变；少数会换位置的情况靠「来源记录」找回（见下）。
5. **威胁模型。** 权限级别存在用户自己的 `config.json` 里，同一用户的任何程序都能改；它防的是 AI 的误操作，不防本机恶意程序（那些程序本来就能直接动文件）。真正挡住“从 Mac 移走”的是应用里的确认面板。

## 组成

| 部分 | 位置 | 作用 |
| --- | --- | --- |
| 协议 | target `ModelShelfControl`（只依赖 Foundation） | 请求/回复格式、socket 路径与读写、路径比较、钩子索引格式 |
| 控制接口 | `ModelShelfDesktop/ControlServer.swift` | 监听 socket，核对对方用户，交给 ControlService |
| 请求处理 | `ModelShelfDesktop/ControlService.swift`、`ModelLocator.swift` | 权限、查找、取回、搬到 NAS 的确认、空间下限、写钩子索引 |
| 命令行 `modelshelf` | target `ModelShelfCLIKit` + `ModelShelfCLI`，打包为 `ModelShelf.app/Contents/Helpers/modelshelf` | 人和 AI 在终端里用；同一个程序也提供 MCP 服务和 Claude Code 钩子 |
| 确认面板 | `ModelShelf/ApprovalPanels.swift` | AI 要把模型搬到 NAS 时请用户确认 |
| Claude Code 插件 | `integrations/claude-code/`；仓库根目录和应用内 `Contents/Resources/ClaudeCode` 各有一份 marketplace 清单 | skill + Bash 钩子 + MCP 配置 + 转交脚本 |
| 设置 | 设置窗口「AI 工具」一节 | 权限级别、安装命令行、复制插件安装命令 |

命令行不能放在 `Contents/MacOS/modelshelf`：APFS 默认不区分大小写，会和主程序 `ModelShelf` 是同一个文件。打包时先单独签 `Contents/Helpers/modelshelf`，再签整个应用。

## socket 与协议

- 路径：`<配置目录>/control.sock`；路径超过 100 字节时改用系统给当前用户的临时目录（`confstr(_CS_DARWIN_USER_TEMP_DIR)`，不用 `$TMPDIR`）下的 `modelshelf-<配置目录 SHA-256 前 16 位>.sock`。测试实例用 `--state` 指定别的配置目录，各有各的 socket。
- 安全：应用拿到实例锁之后才绑定；socket 文件 0600；每个连接用 `getpeereid` 核对是当前用户；客户端也核对应用是当前用户。
- 生命周期：启动时如果已有 socket 文件，连不上就当作上次留下的删掉重建，是别的文件就不碰；退出和换语言重启时先关接口再释放锁，只删除 inode 与自己绑定时一致的 socket 文件。
- 格式：一个连接一问一答。客户端发一行 JSON（≤ 64 KB），应用回一行 JSON。读请求超时 5 秒；只连接不发请求（探测应用在不在）的连接直接关闭。整个进程忽略 SIGPIPE，对方中途断开不会让应用退出。
- 请求：`{"v":1, "op":"…", "client":"Claude Code", "cwd":"…", …参数}`；版本不一致回 `bad_request`。
- 回复：成功 `{"ok":true, …}`；失败 `{"ok":false, "code":"…", "error":"给人看的说明", "hint":"下一步怎么做"}`。文字跟随应用的界面语言。
- 每个请求（操作、客户端、结果代码）记入系统日志（`subsystem == "local.modelshelf.app"`，类别 `control`），不记路径。

### 操作

| op | 参数 | 最低权限 | 说明 |
| --- | --- | --- | --- |
| `status` | — | 任何（含关闭） | 版本、权限、两侧文件夹与空间、当前及其他 NAS 位置、是否读完 |
| `list` | `side?`、`query?` | 查看 | 两侧模型 |
| `where` | `query` | 查看 | 匹配到的模型及所在 |
| `ensure` | `paths`（路径或名字，最多 50 个） | 取回 | 每项：`local` 已在 Mac / `started` 开始取回 / `moving` 已在取回 / `failed`（带代码） |
| `move` | `query`、`to` | 取回（到 Mac）/ 全部（到 NAS） | 到 Mac 等同 `ensure`；到 NAS 返回待确认的请求 |
| `request` | `id` | 查看 | 搬到 NAS 的确认结果：`pending` / `allowed`（带任务）/ `denied` / `expired` / `failed` |
| `jobs` | `all?` | 查看 | 进行中的任务和最近 10 个已结束的 |
| `job` | `id`（前 8 位即可） | 查看 | 单个任务；AI 发起的任务被用户清除记录后，应用仍记得最近的结果 |
| `cancel` | `id` | 取回 | 只能取消 AI 发起、还没放到目的地的任务 |
| `space` | — | 查看 | 两侧剩余空间，以及没在用、没被载入的 Mac 模型（从大到小） |
| `advice` | `query?`、`refresh?` | 查看 | 0.10.0：这台 Mac 的硬件、每个模型的来源、上次检查的发现、使用摘要和升级建议；`refresh` 先开始一次检查（没打开定期检查时回 `updates_off`，仍附带本机已知的信息） |
| `set_source` | `query`、`repo` | 取回 | 0.10.0：记下模型来自哪个 Hugging Face 仓库；应用会核对（有下载记录时查提交在不在这个仓库，没有时比对文件），对不上的标「未核实」，不给原地更新命令 |

错误代码：`disabled`（已关闭）、`forbidden`（权限不够）、`denied`、`not_found`、`ambiguous`（多个匹配，列出候选）、`not_managed`（不在 ModelShelf 管理的文件夹里）、`other_location`（在另一个已保存的 NAS 位置）、`not_ready`（刚启动、还没读完文件夹，可重试）、`offline`、`busy`、`in_use`、`not_movable`、`needs_user`、`no_space`、`conflict`（目的地已有同名）、`already_there`、`path_missing`（模型在 Mac 上，但要的那个路径不在）、`updates_off`（没打开更新检查）、`bad_request`、`internal`。

### 任务状态

`JobInfo` 里：`finished` 表示不会再自己推进（完成、取消、暂停、失败、待核对、原文件待删除都算）；`needsUser` 是结束了但没有完成、要用户在应用里处理；`placed` 表示模型已在 `targetPath`（完成，或已入库只是原文件待删除）；`succeeded` 只在完成时为真。等待取回时以“`placed` 且目标在 Mac 上确实存在”为准。

`ensure` 先看模型有没有任务，再看文件在不在：有搬到 NAS 的任务（包括已经放到 NAS、正在删 Mac 上原文件的）时，进行中返回 `busy`，停着返回 `needs_user`，不会因为 Mac 上还有文件就说“已在 Mac 上”；有还没放好的 NAS→Mac 任务时返回 `moving`，任务已暂停就先查两侧在线和空间下限再继续它。给的是具体路径时，模型在 Mac 上但这个路径不在，返回 `path_missing` 并给出模型的实际位置；会放到别的路径的取回（来源记录里的散放文件）在结果的 `actualPath` 里给出实际位置。同一次请求里两个路径指向同一个模型，只建一个任务。

### 查找规则

- 路径：绝对路径、`~/…`、`$HOME/…`，以及相对调用方工作目录的路径（请求带 `cwd`）。调用方目录不在库里时，`./`、`../` 开头的路径和那里实际存在的路径都算调用方自己的文件（`not_managed`，存在就算已在），不会被当成库里的路径或模型名；`/System/Volumes/Data/…`、指向文件夹的链接都先规范化。路径可以指向模型里的某个文件，按所在的模型处理。比较不区分大小写，按 Unicode 规范化（和 APFS、SMB 一致）。
- 用库内相对路径在两侧找：模型的路径等于它或是它的上级就算匹配。
- **来源记录**：散放的分片组、手动登记的多文件模型、改过名的任务，到另一侧会变成以模型名命名的文件夹。任务完成时应用记下 `origins.json`（源侧原路径 → 目的地位置 + 目标名，最多 500 条），查找时顺着它找到现在的位置，回复里给出实际路径。
- 名字：不区分大小写的完全匹配；没有再找包含关系（至少 3 个字符）。多个匹配返回 `ambiguous`，不猜。
- 列表可能落后于磁盘：Mac 上的匹配先在磁盘上确认还在；NAS 上匹配到的模型，如果 Mac 上的目标位置已经存在，就当作已在 Mac。
- 当前 NAS 位置找不到时读其他已保存位置的缓存，找到返回 `other_location`，不自动切换位置。
- 查找类请求在应用刚启动、两侧还没读完时最多等 20 秒，仍没读完返回 `not_ready`。

### 权限级别（`config.aiAccess`）

| 级别 | 允许 |
| --- | --- |
| `off` 关闭 | 只有 `status`；钩子也不再提示 |
| `read` 只能查看 | `list` `where` `jobs` `job` `request` `space` `advice` |
| `fetch` 可以搬回 Mac（默认） | 以上 + `ensure`、`move --to mac`、取消 AI 发起的任务、`set_source` |
| `all` 两边都可以 | 以上 + `move --to nas`，每次都要用户在应用里确认 |

### 搬运前的检查

和手动拖动走同一条路径（Coordinator 的 `requestMove`，界面版本 `enqueue` 包着它弹提示框）：两侧在线、模型没有任务、文件完整、没有程序正在使用（当场再查）。AI 请求另外检查：

- **目的地同名**：已有同名文件夹或文件时返回 `conflict`，不建一个注定失败的任务。
- **空间下限**：AI 发起的取回，搬完后 Mac 剩余空间必须不少于 max(30 GB, 总容量的 10%)（已在路上的取回也算进去），否则返回 `no_space`。

### 搬到 NAS 的确认

请求立即返回 `pending` 和请求号，不阻塞客户端。应用显示一个浮动面板（应用里开着别的对话框时也能倒计时、能点）：不抢键盘焦点（用户在终端里打字不受影响），没有默认按钮（回车不会误点），按钮 1.5 秒后才能点，一次只显示一个、其余排队，Dock 图标跳一下；2 分钟没回应按拒绝，关掉面板也是拒绝。用户允许后应用重新做一遍搬运前检查再加入队列；客户端用 `request` 查结果。同一模型重复请求返回同一个请求号，同时最多 3 个待确认。应用自己也按时间把超过 2 分钟没回应的请求记为 `expired`；确认期间 NAS 位置换了就不搬。

## 命令行

```
modelshelf status
modelshelf list [关键词] [--side mac|nas]
modelshelf where <名字或路径>
modelshelf ensure <路径或名字>... [--wait] [--timeout 秒]
modelshelf move <名字或路径> --to mac|nas [--wait]
modelshelf wait <任务号>... [--timeout 秒]
modelshelf jobs [--all] | job <任务号> | cancel <任务号>
modelshelf request <请求号> [--wait]
modelshelf space
modelshelf advice [关键词] [--refresh]     # 0.10.0，也可以写 updates
modelshelf source <模型> <org/name 或链接>  # 0.10.0
modelshelf mcp
modelshelf hook pre-bash | post-bash
```

- 选项：`--json`；`--no-launch`；`--state <目录>` 或 `MODELSHELF_STATE`；`--client <名字>` 或 `MODELSHELF_CLIENT`（没指定时检测到 `CLAUDECODE=1` 记为 "Claude Code"，否则「命令行」）。
- 等待默认最多 100 秒（Claude Code 的 Bash 默认 2 分钟超时），`--timeout 0` 不限；没等完退出码 7 并提示再运行 `modelshelf wait <任务号>`，任务照常继续，中断命令行不会取消任务。进度写 stderr（终端里每 2 秒，否则每 15 秒）。
- 退出码：0 成功（已经在要去的地方也算）；1 失败；3 连不上或启动不了应用；4 没找到（包括要的路径不在、模型放到了别的路径）；5 需要用户处理（关闭、权限不够、拒绝、另一个位置、同名、空间不够、正在使用、任务待处理）；6 稍后再试（还没读完、有别的任务、未连接）；7 还在进行（`ensure` 不带 `--wait` 开始取回时也是 7，所以 `modelshelf ensure x && 运行` 不会在模型到之前运行）；64 用法错误。多个结果取最需要处理的那个（64 > 3 > 5 > 4 > 1 > 6 > 7 > 0）。不用 2（Claude Code 把钩子退出码 2 当作阻止）。等待时偶尔一次回复慢会重试，应用退出了就停止等待。
- **自动启动**：应用没在运行时，第一次请求会启动它，之后的等待循环里不再启动（用户退出应用是有意的）。没有 `config.json`（从没设置过）不启动。启动的是命令行所在的那个应用（解析链接后）；命令行不在应用里时用钩子索引里记的应用，再找 `/Applications`、`~/Applications`。用 `open -g -a <应用> --args --background`，非默认配置目录加 `-n --state <目录>`；输出重定向到 /dev/null，不会污染 MCP 的 stdout。`--background` 启动不显示窗口、不抢焦点、不自动重连 NAS（自动重连会打开 `smb://`，可能弹出访达登录框）。
- **沙箱**：Claude Code 开着 Bash 沙箱时连 Unix socket 会被拦，命令行据此提示改用 MCP 工具或在 `sandbox.network.allowUnixSockets` 里加上 socket 路径，不会因此去启动应用。

## MCP 服务

`modelshelf mcp` 在 stdio 上读写 JSON-RPC 2.0（每行一条）。实现 `initialize`、`ping`、`tools/list`、`tools/call`，通知不回复，未知方法回 -32601；不强制先 `initialize`。`initialize` 时客户端要求的版本是 2025-11-25、2025-06-18、2025-03-26、2024-11-05 之一就照搬，否则回 2025-11-25；从 `clientInfo.name` 取客户端名。只有 `tools/call` 会启动应用；工具调用并发执行，输出加锁。

| 工具 | 参数 |
| --- | --- |
| `shelf_status` | — |
| `find_model` | `query` |
| `list_models` | `side?`、`filter?` |
| `ensure_local` | `paths`、`wait_seconds?`（0–90） |
| `move_model` | `model`、`to`、`wait_seconds?` |
| `move_request_status` | `id`、`wait_seconds?` |
| `job_status` | `id`、`wait_seconds?` |
| `list_jobs` | `all?` |
| `cancel_job` | `id` |
| `disk_space` | — |
| `model_advice` | `filter?`、`refresh?` |
| `set_model_source` | `model`、`repo` |

结果是给人看的几行文字加上 JSON 详情（模型列表只给文字）；失败时 `isError: true`。只读工具带 `readOnlyHint`。

## Claude Code 插件

```
.claude-plugin/marketplace.json              # 仓库根目录（name: modelshelf）
integrations/claude-code/
  .claude-plugin/plugin.json, icon.png
  skills/modelshelf/SKILL.md                 # 何时用、怎么用
  hooks/hooks.json                           # PreToolUse / PostToolUse / PostToolUseFailure（Bash）
  .mcp.json                                  # modelshelf → bin/modelshelf mcp
  bin/modelshelf                             # 找到应用里的命令行再转交
```

- 安装（应用内自带一份，和应用版本一致，不需要访问仓库）：在 Claude Code 里 `/plugin marketplace add /Applications/ModelShelf.app/Contents/Resources/ClaudeCode`，再 `/plugin install modelshelf@modelshelf`。设置窗口「复制安装命令」复制的就是这两行。仓库公开后也可以 `/plugin install modelshelf --marketplace Super-XiaoChuo/Model_Switch`。
- 插件启用期间 `bin/` 在 Claude 的 Bash PATH 上，skill 里直接写 `modelshelf …`。转交脚本按顺序找 `MODELSHELF_CLI`、钩子索引里记的命令行位置、`/Applications`、`~/Applications`；作为钩子运行时找不到命令行或出错都退出 0、不输出。
- skill 讲的流程：代码要用模型前先 `ensure`；命令因路径不存在失败时先 `where`；下载前先查、下载要用 `--local-dir` 下到库里；空间不够时 `space` 后问用户再 `move --to nas`；实验做完主动问要不要放回 NAS；不自己 `mv`/`cp`/`rsync`，不碰 `.modelshelf-*`；退出码 7 不是错误；遇到 `forbidden` 告诉用户在应用里拖动或改设置。在 Claude Code 里优先用 MCP 工具（不受 Bash 沙箱影响），需要 `ensure … && 运行` 串联时用命令行。
- 发布前用 `claude plugin validate .` 和 `claude plugin validate integrations/claude-code` 检查。

### 钩子

钩子只读应用写的 `<配置目录>/ai-index.json`（0600；两侧根目录、各 NAS 位置的模型名和库内路径、来源记录、正在进行的任务、命令行和应用的位置、权限级别），不连应用、不读完整扫描缓存、不跑 Spotlight，一次约 20 毫秒。应用在每次扫描、任务加入队列和结束后更新它。权限是「关闭」时钩子什么都不做。

**Bash 执行前（`hook pre-bash`）**

1. 命令里本身调用了 `modelshelf` 的一律放行（否则会挡住自己建议的取回）。
2. 按 shell 规则拆词（引号、反斜杠转义、`;` `|` `&` 分隔），找 Mac 文件夹下的路径：绝对路径、`~/`、`$HOME/`、`--x=路径`、代码字符串里嵌着的路径，以及当前目录在库里时的相对路径。
3. 路径在 Mac 上不存在、而模型在 NAS 上（或正在搬回）时：同一会话里**第一次阻止**这条命令（只在记得住的时候：要有会话 id、能写下来；记不住就只附加说明，免得每次都挡），原因里写明模型在哪、要先运行的 `modelshelf ensure '<路径>' --wait`（正在搬回时是 `modelshelf wait <任务号>`；在另一个位置时请用户切换；只能查看时请用户在应用里搬回）；之后同一个模型只附加说明、不再阻止。
4. 下载命令（`hf download`、`huggingface-cli download`、`modelscope download`、从 Hugging Face 或 ModelScope `git clone`）：下载目标文件夹和里面的路径不按第 3 条阻止。`--local-dir` 指向库里、而 NAS 上同一位置有模型，或两侧已有同名模型时，**请用户确认**，原因里写明已有的那份在哪。不识别 `ollama pull`（ModelShelf 不搬 Ollama 共享缓存）。
5. 其他情况放行、不输出。

**Bash 执行后（`hook post-bash`，PostToolUse 和 PostToolUseFailure）**：输出或错误信息里出现 Mac 文件夹下不存在的路径、而模型在 NAS 上时，给 Claude 附加说明（同一会话每个模型一次），不阻止任何东西。

同一会话已说过什么记在系统临时目录的 `modelshelf-hook/` 里（按会话 id 的哈希命名，0600）；并行的几条命令的钩子加锁轮流读写。权限改了、应用退出时，索引马上更新（退出时清空“正在搬”）。

## 升级建议（0.10.0）

设计、规则和评审见 [UPDATES_AND_COPIES.md](UPDATES_AND_COPIES.md)。和 AI 有关的几点：

- `advice` 给的使用情况是摘要（近 30/90 天用了几天、应用开着记录的天数、最后一次、哪些程序、搬回次数），不给逐日记录；硬件是芯片、内存、GPU 核数和 GPU 可用内存。这些会到 AI 工具那里，设置里的说明写明了。
- 更新检查是用户在设置里打开的（默认关闭）。没打开时 `refresh` 回 `updates_off`，skill 要求 Claude 告诉用户怎么打开，不自己上网查。
- 用户让 Claude 帮忙找来源时，skill 要求只用已经公开的名字（模型卡里的仓库名、模型发布名）去查，不发送文件夹名、路径、硬件和使用情况；找到后用 `set_source` 交给应用核对。
- 下载命令只展示，用户同意才运行；命令总是带 `--revision` 和具体文件，不会把整个仓库下到已有文件的文件夹里。
- `/modelshelf:upgrades`：插件里的命令，按上面的规则读建议、分组讲给用户。
- AI 把模型搬到 NAS 时，如果 NAS 上已经有搬回时保留的同一份，确认面板写明「不会复制，核对 NAS 上那份完好后只删除 Mac 上的」；这种情况不再报 `conflict`。

## 设置窗口「AI 工具」

- **允许 AI 工具**：关闭 / 只能查看 / 可以搬回 Mac（默认）/ 两边都可以。接口没能启动时在这里显示原因。
- **命令行工具**：「安装」在 `~/.local/bin/modelshelf` 建一个指向应用内命令行的链接；那里已有不是链接的文件时不覆盖。
- **Claude Code 插件**：「复制安装命令」。

## 不做的事

- 不留标记文件；不做快捷指令（App Intents）和请求文件夹：命令行和 MCP 已经覆盖。
- 不提供删除、登记、改位置、改设置的接口（`set_source` 只是来源备注）；不支持远程访问；不自动切换 NAS 位置。
- 不主动发系统通知：AI 发起的任务在任务列表里标「来自 …」，搬到 NAS 的确认有面板。

## 评审记录

设计初稿交给独立评审后改了这些：钩子永远退出 0、不挡含 `modelshelf` 的命令、同一会话只阻止一次；补上来源记录；任务状态区分“还在进行”和“需要用户”；刚启动时返回可重试的 `not_ready`；搬到 NAS 的确认从阻塞弹窗改为不抢焦点的面板加请求号轮询；加空间下限和同名检查；socket 只删自己的；等待默认 100 秒；自动启动只启动命令行所在的应用、后台启动不自动重连；路径比较不区分大小写；钩子改读小索引并加执行后的提示；去掉 `ollama pull`；MCP 不强制 `initialize`；退出码不用 2。

端到端时发现并修复：只连接不发请求的客户端会让应用因 SIGPIPE 退出（现在忽略 SIGPIPE、用 `send`、空请求直接关闭）。

实现完成后又交给独立评审读了一遍代码，改了：搬到 NAS 的任务已放好、正在删 Mac 原文件时 `ensure` 曾说“已在 Mac 上”；具体路径不在时曾按“模型在”报成功；项目文件夹里的 `./x` 曾被当成库里的路径或模型名；AI 取消“结果待核对”的任务会弹出应用的提示框并卡住回复；确认面板在应用开着别的对话框时不倒计时；换语言重启后应用仍在后台不显示窗口；改权限后钩子索引不更新；钩子在没有会话 id 时每次都阻止；下载目标文件夹里的文件被当成缺失模型阻止；`ensure` 不带 `--wait` 开始取回时退出 0；同一请求里重复的模型、继续暂停任务时不查空间；几个 MCP 调用同时启动应用。

## 验证

- 单元测试（`ControlUnitTests`）：权限顺序、socket 路径回退、路径比较（大小写、Unicode、`/System/Volumes/Data`）、退出码、参数解析、按路径/名字/工作目录/来源记录查找、shell 拆词、下载识别、钩子的阻止一次/附加说明/另一个位置/只能查看/正在搬回/下载确认/执行后提示、MCP 握手和工具。
- 集成测试（`ControlIntegrationTests`）：真实 socket + ControlService + Coordinator，两侧是本地临时文件夹：各级权限、协议版本、取回到原位置及再次请求、钩子索引 0600、找不到和不在管理范围、空间下限、搬到 NAS 的拒绝/超时/允许、目的地同名、不能取消用户的任务、客户端中途断开、路径不在不算已在、正在搬到 NAS 的不算在 Mac、同一模型两个路径只建一个任务。
- 端到端：打包后的应用用独立配置目录在后台启动，命令行逐项跑（含自动启动和残留 socket）、MCP 脚本会话、钩子样例；再用本机的 Claude Code（`--plugin-dir` 临时加载插件，不安装）跑了三次真实会话：MCP 连接成功、10 个工具可用；`wc -c <NAS 上的模型路径>` 被前置钩子阻止并给出取回命令；脚本因模型不在而失败后，执行后钩子附加说明，Claude 用 `ensure_local` 取回再运行成功。
