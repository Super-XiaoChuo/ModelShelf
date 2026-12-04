# 当前：0.10.2 不再比较保存下来的设备号（含评审修改） · 2026-12-04

规则：设备号只在一次挂载内有效，保存下来的东西（配置、任务、删除记录、缓存）一律不比设备号。库的身份由 `LibraryRoot.identifies` 判断（本机卷 UUID、SMB 共享地址、挂载点、类型、文件夹编号）；库里的文件比编号、类型、大小、修改时间（`Stamp.sameFile`/`sameIdentity` 不含设备号，`ignoreDevice` 参数已删）。这条规则成立靠扫描器：`Scanner.scan` 的 `collect` 和 `inspect` 的 `walk` 用同一次读到的设备号，不认库里挂载的别的卷。只有同一时刻读到的两个 stamp 才可以比设备号（`validatePair`、InUse 的 `lsof` 对照，后者只用本次运行扫描到的包）。不要再把设备号加回比较里。

- 外接磁盘的节点名（`/dev/diskNsM`）也是接上时分配的：有 UUID 时一个节点名可以换成另一个，换成别的来源（如 SMB 地址）仍不认（`InterruptedMemberRecoveryTests` 的 A15 测试守着这一点）。没有 UUID 的旧记录仍比节点名。只在记录缺 UUID 时回写配置。
- 正在使用：`InUseScanner.keys(of:device:)` 用库根此刻的设备号加 inode；Coordinator 的 `usageDevices` 与 `usage` 同一次读出，`usersNow` 现读。
- `SafeRoot.removeOwnedTree` 遇到设备号与所在目录不同的（挂载点）就停下保留；`Scanner.shape` 不读挂载进来的卷。
- 测试：`RenumberedDiskTests` 12 项：库身份、外接盘换节点名、`Stamp ==`；四个阶段中断后所有设备号改变再继续（两种校验模式、有无 UUID）；删除记录恢复；正在使用（`tail -f` 占用、包里的设备号是旧的）；用 `hdiutil` 挂载磁盘映像到库里和任务临时目录里。把设备号加回 `sameFile` 和 InUse 时 4 项失败（已确认）。
- 独立评审：没有发现数据安全漏洞；提出的外接盘节点名、InUse 仍用保存的设备号、`Stamp ==`、注释与代码不符、递归删除可能进入挂载点、配置每次重启都回写，均已处理。接受的：没有 UUID 的旧记录只比类型、来源、挂载点和 inode（一次性迁移，内容仍有 SHA-256 把关）；废纸篓恢复时比对的是废纸篓里的文件（有 SHA-256 和跨卷改名失败兜底）。

以下为旧版本的检查点。

# 当前：0.10.1 本机磁盘换了设备号 · 2026-12-04

用户升级到 macOS 27.2 后打开应用，Mac 一栏变灰，显示「未连接或库身份已变化」。保存的库和现在的文件夹相比，只有设备号变了（同一个 `/dev/disk3s5`、挂载点、文件夹编号）：macOS 开机挂载时分配设备号，系统更新后会变。

- 修复：`VolumeInfo.uuid`（`ms_volume_uuid`，`fgetattrlist` 读 `ATTR_VOL_UUID`，SMB 不读）；`LibraryRoot.identifies` 统一 `openVerified` 和 `canRebind` 的判断：本机磁盘有 UUID 时比 UUID，旧记录没有 UUID 时不比设备号；`LibraryRoot.current()`；Coordinator 扫描成功后 `adoptIdentity` 把现在的设备号和 UUID 存回配置，库 id 不变。
- 测试：`RenumberedDiskTests`（UUID 记录、换号仍认、UUID 不同不认、应用启动后上线并存回）。
- 没改：任务里记着的文件 stamp 仍比设备号（`Transfer.swift` 里 `ignoreDevice: job.source.isSMB` 等）。重启前没做完的本机任务，重启后设备号变了会停在「源变化」等状态，不删文件。要改的话应在核对过库 UUID 后对这些比较忽略设备号，需要单独评审。（0.10.2 已解决，见上。）

# 当前：0.10.0 NAS 副本保留与升级建议 · 2026-11-28

范围见 `PROJECT_SPEC.md`，逐项状态见 `ACCEPTANCE.md`，本轮改动见 `../CHANGELOG.md`，设计、规则和评审见 `UPDATES_AND_COPIES.md`。

- 保留副本：任务字段 `keptSource`/`keptStamps`/`keptRecorded`/`release`（`ModelShelfCore/Models.swift`）；引擎 `keepSource`、`cancelRelease`（`Transfer.swift`）；记录 `KeptCopy`（`ModelShelfCore/Copies.swift`，存 `copies.json`）；Coordinator 的 `keepsNASCopy`、`releaseJob`、`twin`/`staleCopy`、`recheckCopy`、`deleteNASCopies`、`pruneCopies`。释放任务一定先读一遍 NAS 上的那份，不要改回只看大小和时间。
- 更新检查：`ModelShelfDesktop/HuggingFace.swift`（本地下载记录、名字解析、HF 客户端）、`UpdateCheck.swift`（识别、比对、建议规则、下载命令）、`UpdateService.swift`（定时、合并结果、设置来源）、`UsageLog.swift`（`usage.json`，含采样日）、`Hardware.swift`。界面 `Sources/ModelShelf/UpdatesView.swift`。文件夹名不能发出去（`HFLocal.candidates` 只用模型卡里的名字）。
- 测试：`CopiesTests`（真实文件的保留、释放、损坏、取消、改名、崩溃恢复、核对两边）、`UpdateTests`（HF 回答用表格模拟）、`ControlIntegrationTests` 末尾两项。
- 端到端：打包后的应用用独立配置目录，`ensure` 取回后 NAS 上的文件保留、`copies.json` 有记录；`advice` 关闭时回 `updates_off`（退出码 5）；打开后用公开仓库 `openai-community/gpt2` 作为手动来源真实请求了一次 huggingface.co，解析和建议正常。
- 没做：界面（更新窗口、设置两节、卡片标记、NAS 一栏的重复按钮、详情里的按钮）没有在屏幕上看过（会占用用户屏幕）；释放和删除重复没有在真实 NAS 上跑；对用户自己的模型没有联网检查过（要用户自己打开）。

以下为旧版本的检查点。

# 当前：0.9.0 AI 工具接口 · 2026-11-28

范围和规范见 `PROJECT_SPEC.md`，逐项状态见 `ACCEPTANCE.md`，本轮改动见 `../CHANGELOG.md`，接口设计与验证见 `AI_INTEGRATION.md`。

0.9.0 让 Claude Code 等 AI 工具通过本机 socket 使用 ModelShelf：`modelshelf` 命令（`Contents/Helpers/modelshelf`）、MCP 服务（`modelshelf mcp`）、Claude Code 插件（`integrations/claude-code/`，应用内 `Contents/Resources/ClaudeCode` 带一份 marketplace）。代码：`Sources/ModelShelfControl`（协议、socket、路径比较）、`Sources/ModelShelfDesktop/Control*.swift` 和 `ModelLocator.swift`、`Sources/ModelShelfCLIKit`、`Sources/ModelShelf/ApprovalPanels.swift`。

- 测试要用 `scripts/test.sh`；直接 `swift test` 找不到 XCTest。
- 端到端：测试库放在 `.test-data/` 下（放 `/tmp` 会因为链接被拒，应用弹“无法启动”）；`MODELSHELF_STATE=<测试配置目录> dist/ModelShelf.app/Contents/Helpers/modelshelf …` 会用 `open -n` 在后台启动一个独立实例，不影响正在用的应用。用完 `pkill -f <测试配置目录>`。
- 真实 Claude Code：`claude -p … --plugin-dir integrations/claude-code`，钩子日志用 `--debug hooks`，写在 `~/.claude/debug/`。
- 改 ControlServer 时保留 `testClientsThatHangUpDoNotHurt`：只连接不发请求的客户端曾让应用因 SIGPIPE 退出。
- 没做：确认面板在真实屏幕上的检查、AI 取回在真实 NAS 上的单独回归、插件装进用户自己的 Claude Code（等用户决定）。

以下为旧版本的检查点。

# 0.8.11 已完成必需验收 · 2026-11-25

范围和规范见 `PROJECT_SPEC.md`，逐项状态见 `ACCEPTANCE.md`，本轮改动见 `../CHANGELOG.md`。

A01–A23 全部 PASS（B01–B03 按约定不做）。0.4.0 把界面换成用户选定的“模块架”：上层 Mac、下层 NAS，每个模型包是一块带封面图案的模块，拖到另一层即移动；设置里可选底色。界面代码在 `Sources/ModelShelf/ShelfViews.swift`（模块、封面、层板、底色），传输引擎未改。方案预览页是用户选型时看的网页示意，不在仓库里。

真实 NAS 的测试只在 SSD 共享的 `ModelShelf-Synthetic-…` 目录里做，不要在 HDD 共享操作；测试目录用完要删（删共享顶层目录需要用户在场确认）。界面验收和引擎回归的做法同 0.3.1 一节。

已知限制：

1. 有线或万兆链路没测（B01）。
2. 只有 ad-hoc 签名，没有 Developer ID 和公证；macOS 14 没有实测。
3. 服务器端直接改坏文件的场景做不了。
4. 应用不能直接从系统废纸篓恢复，由用户在访达里放回。
5. 新界面上没有重做的界面项（同名冲突改名、界面取消、换挂载点、假目录、Mac 侧删除）沿用 0.3.x 的记录；雾蓝、石墨、墨绿三种底色没有在应用里逐个截图。
6. 悬停按钮盖住封面最下面一条，按住那一条拖不动模块。
7. 0.4.0 的真实 NAS 引擎回归第一遍有一次校验读回报 “SHA-256 读取：Bad file descriptor (9)”（`evidence/nas-040-first-run.json`），任务安全失败，随后的重跑全过。发生在强制卸载并重挂共享之后不久，推测是 smbfs 连接的偶发问题，没有证实；`ReadAhead` 和 `SafeRoot.hash` 复查过，句柄在读取线程结束前不会被关闭。再出现时先看是否与重挂共享有关。
8. 0.4.1 加了“使用中”检测（`Sources/ModelShelfCore/InUse.swift`，libproc 查打开的描述符和文件映射）：只能看到当前用户的进程，NAS 上被别的电脑使用的检测不到；没有用真实推理程序验证过；真实 NAS 引擎回归 0.4.1 没重跑。
9. NAS 开着回收站：应用里“永久删除”和测试时 `rm` 掉的东西实际进了共享的 `#recycle`，仍占空间，要在 NAS 上清空。
10. 0.5.0 加了皮肤（`Skin`，`Sources/ModelShelf/ShelfViews.swift`）：书架和卡带。只在本地合成夹具上看过浅色底色；深色底色、数百个包、最小窗口没有检查。
11. 0.6.0 加了开场动画（`Launch.swift`）、仪表页和读数（`Stats.swift`、`ModelShelfCore/SystemStats.swift`）、菜单栏项目。默认关闭窗口后应用继续在菜单栏运行。`evidence/ui-0.6.0/README.md` 列了没有确认到的项目（冷启动动画、菜单栏菜单、通知等）。
12. 0.6.4：NAS 回收站（`#recycle`，按原路径镜像）里应用自己的残留由 `NASRecycleBin`（`RecycleBin.swift`）清理，开关是 `Configuration.nasRecycle`。真实 NAS 回归用 `scripts/nas-acceptance.py --probe $(swift build -c release --show-bin-path)/ModelShelfProbe`，默认路径下的 probe 可能是旧的。刚用别的工具拷到 NAS 的文件，应用第一次删除可能报“源变化”，重新扫描后正常（原因未查）。NAS 端哈希未做。
13. 0.6.5：`Loaded.swift` 的 `FileCache`（mmap + mincore 看文件缓存，msync(MS_INVALIDATE) 清缓存）和 `RuntimeScanner`（加载了推理库的大内存进程）合起来给出“可能已载入内存”的提示，`Coordinator.loaded`。只读核对用 `ModelShelfProbe loaded <目录>`。macOS 上要确切知道谁读过文件需要 Endpoint Security（要苹果授权和 root），所以没走那条路；APFS 默认不是每次读都更新访问时间，也不能用。
14. 0.8.11：复制时每个文件的耗时（等源、写入、等哈希、落盘、改名）以 notice 级别写进系统日志，用 `log show --info --predicate 'subsystem == "local.modelshelf.app"'` 查。2026-11-25 用 5.9 GB 合成包在 SSD 共享的测试目录实测（Wi-Fi）：上传每 2 秒的实际速度在 115–230 MB/s 之间起伏，每个大文件结束时落盘那一下会掉速；下载稳定在约 225 MB/s；冷缓存、热缓存都没有出现开头慢的情况。用户一次 107 GB 上传平均 139 MB/s，开头约两分钟只有不到 20 MB/s，原因没有查到（当时没有 Time Machine 备份）。

以下为旧版本的历史检查点，不作为当前继续动作。

# 当前：0.3.1 已完成必需验收 · 2026-11-16

范围和规范见 `PROJECT_SPEC.md`，逐项状态见 `ACCEPTANCE.md`，本轮改动见 `../CHANGELOG.md`。

A01–A23 全部 PASS（B01–B03 按约定不做）。0.3.1 在 0.3.0 上修了独立代码审查指出的引擎问题和一批界面缺陷。真实 NAS 的测试只在 SSD 共享的 `ModelShelf-Synthetic-…` 目录里做，不要在 HDD 共享操作；测试目录用完要删（删共享顶层目录需要用户当轮明确同意）。

做界面验收的方法：`scripts/build-macos.sh` 后用 `open dist/ModelShelf.app` 启动（从后台 shell 直接运行可执行文件不会出窗口），`scripts/ui-drive.swift` 发真实鼠标事件，`screencapture -l <窗口号>` 截图；屏幕锁定时截图和点击都会失败。引擎回归：先 `scripts/build-macos.sh`，再 `python3 scripts/nas-acceptance.py --nas-dir /Volumes/Models/ModelShelf-Synthetic-…`；加环境变量 `MODELSHELF_RECHECK=full` 跑严格模式。

已知限制，都不是代码能在本机解决的：

1. 有线或万兆链路没测（B01）。上传复制阶段已接近链路上限，剩余开销是一次读回校验。
2. 只有 ad-hoc 签名，没有 Developer ID 和公证；macOS 14 没有实测（构建机是 macOS 27）。
3. 服务器端直接改坏文件的场景做不了：同一共享不能用另一个主机名再挂一次。等长损坏是通过同一挂载注入的。
4. 应用不能直接从系统废纸篓恢复（TCC 限制），由用户在访达里放回。
5. “对侧未连接时禁用移到按钮”这处改动没有截图确认。

以下为旧版本的历史检查点，不作为当前继续动作。

# 当前：0.2.0 已完成必需验收 · 2026-11-15

范围和规范见 `PROJECT_SPEC.md`，逐项状态见 `ACCEPTANCE.md`，本轮改动见 `../CHANGELOG.md`。此前“禁止连接真实 NAS”“不得变更发布合同”的限制已被 `PROJECT_SPEC.md` 取代。

A01–A23 全部 PASS（B01–B03 按约定不做）。真实 NAS 的测试只在 SSD 共享的 `ModelShelf-Synthetic-…` 目录里做，不要在 HDD 共享操作。

可选的后续工作：

1. 有线或万兆链路上复测上传速度（B01）。无线下发布版与基础复制差约 18%，属于哈希和同步的正常开销。
2. 在 `/Volumes` 原路径上复现“假目录”场景需要管理员权限，目前在自定义挂载点上验证。

以下为 0.1.x 的历史检查点，不作为当前继续动作。

# 当前：A06 / A21 已通过，0.1.10 安装副本已验证 · 2026-11-15

本轮指定剩余工作已实测：A06五场景42项核对通过；A21实际8GiB复制中浏览/搜索/源成员详情/暂停与恢复通过。发现并修复“清源恢复误显排队”和“源清理暂停卡0成员”两处纯展示缺陷，两项新聚焦测试各一次通过。最终331项文件核对/23项UI核对通过；306成员hash/size/mtime一致、302无关成员不变、清源完成。候选2只接续原暂停现场，无重复复制或连续缩放。细节见A06_A21_0.1.10.md和ACCEPTANCE_0.1.10.md。

整体仍尚未完成：17 PASS / 2 FAIL / 4 BLOCKED。A01默认配置、A02实际挂载、A15实际挂载断连、A23完整交付仍BLOCKED；A08通用挂载NAS安全发布和A18独立删除/恢复仍FAIL。不要主动连接真实NAS、系统共享或已有模型，不重跑已过A06/A21/MLX/分片/缩放/20协议项。

0.1.10 App/安装ZIP构建20.63秒，独立源码干净构建29.89秒；正式安装副本主窗/6成员详情完整截图已验证，8成员未变、0任务。最终归档核验由dist/DELIVERY_CHECK.json记录；132项构建输入与独立构建一致。旧0.1.9在dist/releases/0.1.9保留且两旧ZIP未变。当前正式安装副本PID14095，显式新合成根run-79abe88516064739b6304974a463af93，App hashb32f874d…；精确路径/参数见installed-010-launch.json。上一A21大文件根run-77cb60b621844ef18a3955921afd895b全部任务completed，保留现场，不再重跑。换实例先精确核对argv、停止自己的实例，再显式合成启动，不查询已退出App。

隔离事故必须保留披露：CUA退出后查询曾无参数重开PID88023，已立即停止；本地默认状态审计无新增任务/持久写入，但不能排除读默认配置或扫旧目录。不可写“全程未访问默认配置”。详见本轮报告与incident/audit证据。

|P0工作项|关联验收|当前状态|
|---|---|---|
|P0-01 Mac产物|A01/A23|BLOCKED，安装副本已验；默认配置及整体交付未闭环|
|P0-02 配置/NAS|A02/A08/A15/A19|FAIL，通用NAS兼容及实际挂载未闭环|
|P0-03 双栏统一卡片|A05/A06|PASS，历史缩放与本轮卡片原清单修复|
|P0-04 整包识别|A03/A04|PASS，保留历史范围|
|P0-05 元数据/详情|A03/A05/A20|PASS，本轮清源原清单及详情补证|
|P0-06 双向拖拽|A06/A08/A13|FAIL，A06已PASS，A08仍FAIL|
|P0-07 发布后清源|A04/A07–A12/A16/A17|FAIL，实际NAS兼容缺口|
|P0-08 暂停取消恢复|A09/A13–A17/A22|BLOCKED，A15实际挂载缺口|
|P0-09 删除恢复|A12/A18|FAIL，独立删除恢复未完成|
|P0-10 性能响应|A13/A20/A21|PASS，本地8GiB/300卡范围|
|P0-11 路径持久化|A02/A15/A19/A22|BLOCKED，实际挂载范围|
|P0-12 可复核交付|A01/A05/A08/A21/A23|BLOCKED，整体必需项未全通过|

下一步只处理未验收缺口，不再重复本轮已过项：A08通用NAS安全能力与身份资格化、A18独立删除/恢复仍需实现和隔离协议验证；A01默认配置、A02/A15实际挂载路径与断连、A23完整验收仍缺证。当前授权禁止真实NAS/系统共享/已有模型，后续依然用隔离合成数据；需要真实挂载或新权限时明确最小补齐动作，不冒充PASS。

以下旧检查点为历史，不作为当前继续动作。

# 当前：A06 补证通过，A21 发现状态显示缺陷 · 2026-11-15

A06 五个剩余真实鼠标场景已完成，独立42项核验无失败：3个新任务完成，316成员精确变换（4移动、312未变），同侧和缺片拒绝后零任务/零文件变化。证据 `evidence/ui-a06-a21-0.1.9/a06-verification.json`。不要重跑原MLX/五分片/连续缩放。

A21 首轮实际8GiB合成包已完整移动，306成员hash/size/mtime核对通过，RSS峰值约337MiB。基础复制9.327秒，应用复制7.736秒；校验累计22.659秒包含暂停后的重验。复制阶段只拍到进度；搜索/滚动/详情实际发生在恢复后的清源核验阶段，不能宣称复制中交互全通过。恢复清源时标题仍显示“排队”是已观察缺陷，正在最小修复展示状态；0.1.9已发布文件原样保留，下一步独立0.1.10-dev候选真实复验此缺陷与复制中交互，后通过才更新安装包。

当前唯一测试实例PID94407，精确路径/显式合成参数在 `a21-launch.json`；根run-77cb60b621844ef18a3955921afd895b，任务已completed。本轮严格不主动访问真实NAS/已有模型。另有CUA退出后查询意外无参数启动PID88023的隔离事故：已停止，局部默认状态审计无新任务/写入，但不能排除读取默认配置或扫描旧目录；见cua-quit-relaunch-incident.json与default-state-local-audit.json。以后先核对PID并显式启动，再绑定CUA；禁止查询已退出应用。

整体尚未完成，A08/A18 FAIL与A01/A02/A15/A23 BLOCKED保留；A21暂FAIL，等待修复后证据再更新逐项总表。以下旧检查点仅为历史，不是当前继续动作。

# 最新：0.1.9安装版已验证 · 2026-11-15

本轮指定的候选MLX鼠标往返、主/详情连续双轴缩放已通过，详情表头真实12pt半粗稳定。第二次详情手动回执产生88个resize样本，53项结束检查及69项独立核对无失败。之后才制作0.1.9；独立解压源码28.07秒构建、签名及安装副本实际主/详情截图通过。当前唯一安装副本PID84424，启动参数及hash见evidence/ui-native-0.1.9/installed-launch.json。原316个合成成员未变，四任务仍completed；不要再重跑已通过MLX或要求用户重复缩放。

先读DELIVERY_0.1.9.md、ACCEPTANCE_0.1.9.md和UI_NATIVE_0.1.9.md。整体仍15 PASS / 2 FAIL / 6 BLOCKED；A01默认双击/配置、A02/A15实际挂载、A06独立其他起点/同侧/缺片、A21大文件交互、A23完整交付未全部关，A08/A18仍FAIL。当前用户只授权合成数据；不得自动连接真实NAS、默认配置、系统共享或已有模型。0.1.8旧App/Probe/清单已归档dist/releases/0.1.8，两份旧ZIP未变。候选与正式版只About不同，但原生事件不冒充正式版重跑；这轮没有重跑mock/旧20协议项。

以下为历史接续记录，旧的“等待详情/未打包”状态已被上述结果取代。

# 最新接续：主窗口连续缩放通过，仅详情补证待回执

用户已回复第一次“已缩放”。原生日志08:23:39—40主窗口11个live_resize样本1440×992→1200×780→1521×983，306卡统一高160，结束6211检查0失败；独立证据manual-resize-verification.json已固定。详情1406没有任何尺寸变化，只激活/顶栏点击，不能全项PASS。已重新打开“模型成员 · 03-MLX 完整目录”，异步请求只将此独立窗口从最外侧右下角缓慢大/小、宽高都变化并保持打开，回复“详情已缩放”。当前等待该回执及日志；handoff期间不注入GUI输入。

后续09/10/12/13截屏只有倾斜缩略图，Raise和app-switch未恢复，点缩略图windowNotFoundAtPosition；全部排除有效布局截图。不要再要求重复主窗口操作或重跑MLX。更新安装包仍以详情真实缩放稳定为门槛；dist和正式版本继续不变。

## 详情通过后的打包边界（只读核对，尚未执行）

下一版需先保留 `dist/ModelShelf.app` 与通用清单/校验/报告到独立 `dist/releases/0.1.8`；当前该旧版归档目录尚不存在，旧0.1.8安装ZIP和源码ZIP保持原样。版本更新需要同步构建脚本、源归档/独立验证脚本、Dependency.lock.json、About和安装说明。`package-source.py` 与 `verify-delivery.py` 的 experiments allowlist及source_hashes范围要同步纳入 `cancel_reconnect_v018`、`ui_header_font_v019` 的源码/脚本，排除__pycache__和生成物。`audit-delivery.py` 的desktop_open_status是硬编码BLOCKED，不能作为新安装已打开的证据；必须记录准确解压执行文件身份和实际运行结果。未通过详情真实缩放门槛前不改正式版本、不覆盖dist。

# 之前接续：唯一候选实例已完成MLX往返，等待真实连续缩放

先读 `UI_NATIVE_0.1.9.md`。旧PID50296已通过CUA正常退出，确认零ModelShelf进程后仅启动候选PID65828；准确路径绑定和MLX原生鼠标往返成功，316成员路径/size/hash/mtime恢复原样。候选仍0.1.9-dev/ddb8f145…，根仍ae2f429…，原生日志990A2B7F…，主窗口1354/详情1406。不要再次启动并行同bundle实例。

工具边缘拖动只有2–9ms、1–2样本，虽命中窗口但没有实际改尺寸。已异步请求用户手动慢拖详情右下角大/小并关闭详情后对主窗同样操作，当前等待回复/原生日志；不要把结束通知或固定尺寸53项通过算连续缩放。此handoff未结束前避免GUI输入干扰。用户回复后读取新日志，保存实际截图并验字体/306卡/四边，失败直接修复。依用户明确顺序，真实缩放稳定前不能更新安装包；本轮dist、正式版本锁均未动。只用合成数据，不触真实NAS/模型/系统共享。

# 之前接续：0.1.8 鼠标部分通过与表头修复

先读 `UI_MOUSE_0.1.8_RESUMED.md`。用户本轮已置前，完成安装版五分片双向原生鼠标搬运；最终两任务completed/published/cleaned5，316成员内容保留、311无关成员不变，原散片回程位于local/02-Q4-模型.gguf。PID50296，精确安装hash/路径与参数见resumed证据/relaunch.json。不要重复此已通过部分。

详情表头真实拖宽后12pt semibold变11pt regular已最小修复：MemberHeaderCell.font固定真实super字体，UIEvidence增加绘制前后3列断言。独立0.1.9-dev候选 `.test-data/header-font-candidate/f68c1d023494473bb69bed62a05e50eb/ModelShelf.app` hash `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`，三档AppKit6图/18699检查0失败，独立28项核对通过。其源码还包含先前取消修复；未改正式版本/安装zip。不要将旧0.1.8鼠标证据改绑该候选。

候选在全新小合成根 `.test-data/ui-mouse-v017/run-7cfa66cab69740579707ed06317361e4`尝试CUA绑定即cgWindowNotFound，零输入/零job/19成员不变；PID59765已停止。MLX/其他起点/独立同侧缺片及连续横纵缩放仍未完成。准确路径重绑失败尚未证明原因，不反复请求解锁或使用其他输入技术绕过。出现可操作窗口的新条件后再用CUA补剩余真实输入和字体修复后的800→850缩放；显式合成参数，不读默认配置、不访问真实NAS/系统共享/已有模型。若打包新正式候选须升级版本并保留现存0.1.8绑定。

# 之前接续：有界取消回归已结束

先读 WORK_STATUS.md、A14_CANCEL_RECONNECT_0.1.8.md、evidence/cancel-reconnect-0.1.8/summary.json。新组合仅1项PASS，旧20项重跑0；实际发现Transfer.swift离线取消误写UNKNOWN，工作树已最小修复并经独立真实协议复验。不要重复这次有界批次或把它扩展为新的后端工程。

当前工作树与已发布到本地的0.1.8安装包不同：只有Transfer.swift产品源码改变，现存0.1.8包/源码ZIP均原样保留、不含新修复。后续若制作新候选应使用新版本，先保留旧绑定并做必要回归；不能覆盖0.1.8证据。全部真实NAS与A18缺口仍保留。两处新run现场均不清理；详细路径由summary索引。

桌面cgWindowNotFound没有条件变化，用户已经收到置前请求。本批未重试GUI或再次询问；没有新授权/条件变化时继续保持该边界。仍禁止真实NAS、模型、默认配置、系统共享、权限/安全设置和GitHub写入。23/23未通过。

以下保留之前的UI续测位置，仅在用户提供可操作窗口等条件变化后使用：

# 0.1.8 接续入口

先读 WORK_STATUS.md、UI_MOUSE_0.1.8.md、ACCEPTANCE_0.1.8.md。用户本轮明确要 0.1.7 真实窗口连续缩放和鼠标双向拖拽；发现标题选中文字，已最小修复到 0.1.8，但未完成真实复验。不要回退为重复 AppKit 六图或 mock。

桌面工具先成功后返回 noWindowsAvailable/cgWindowNotFound；不是已确认锁屏。已经请用户完整窗口置前。恢复后使用 cua_repl；不要使用 osascript/CGEvent 替代控制。不得默认启动应用读取旧 NAS 配置。

隔离根 `.test-data/ui-mouse-v017/run-ae2f42989a3e4a658b5f2bb5bbd3c1d1`，316 原成员全保持。最终启动位置/哈希见 evidence/ui-mouse-0.1.7/final-launch.json；最终PID 25426，安装副本 .test-data/install-check-ui-018-final/ModelShelf.app，未取得窗口。明确 --state root/state --local root/local --remote root/remote --ui-input-evidence，先核对无活动任务，再换进程。只用项目合成数据，不访问 NAS/系统共享/已有模型。

先完成标题、图标、正文、留白起点的鼠标拖拽；MLX6成员与5分片分别往返，检查实际jobs和hash、无嵌套。再连续横纵缩放主窗口和成员详情，检查鼠标结束审计和真实截图。输入诊断不生成输入、不自动搬运/缩放。完整产品仍未完成。
