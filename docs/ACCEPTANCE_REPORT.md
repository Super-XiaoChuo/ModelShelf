# ModelShelf 0.1.0 基线验收报告

> 当前版本见[0.1.10验收](ACCEPTANCE_0.1.10.md)和[0.1.10交付](DELIVERY_0.1.10.md)：本轮A06/A21通过并修复两处清源UI问题，完整产品仍17 PASS / 2 FAIL / 4 BLOCKED。以下仅为历史0.1.0基线。

0.1.1 补充：三个 UI 要求及实际 APFS 操作回归已通过，详见 [UI_REFINEMENT.md](UI_REFINEMENT.md) 和 `evidence/UI_LAYOUT_STATUS.json`。本报告以下仍保留 0.1.0 基线的原始版本、截图及测试身份；A08/A18 FAIL、A15 BLOCKED 未改变。

本报告保留 0.1.0 的实际证据。最新 0.1.1 的逐项沿用范围与新增实测见 [ACCEPTANCE_0.1.1.md](ACCEPTANCE_0.1.1.md)；历史 App hash 和截图不替换成新版本身份。

**尚未完成。必需验收 20 PASS / 2 FAIL / 1 BLOCKED。** A08 真实 SMB 双向搬运和 A18 NAS 永久删除失败；A15 传输中真实 SMB 断连受阻。没有删除、降级或推迟这些 P0。B01—B03 均 NOT TESTED，不影响基础验收统计。

2026-11-01，项目 `/Users/user/Projects/Model_Switch`，版本 0.1.0。Apple Silicon Mac、macOS 27.2 (26B5091g)、Xcode 27.1 (27A9275)、Swift 6.4、SDK 27.0。原项目为空，无 Git 提交；精确文件身份在 `dist/releases/0.1.0/SOURCE_MANIFEST.json`。App arm64，最低声明 macOS 14，实际只测本机 27.2。

最终 App SHA-256：`c4de0f2c2aaa2d7b1f517b12ee64ea0fc0119ea8253d0687ec6bf7a1150fb089`。最终 Probe：`7a89f0753e6050f8921f325cfeb2ec820293add0e3448a26850037e9616d660b`。历史测试保留原二进制 hash，不冒充都在最终版本重新执行；最终 43 XCTest / 0 失败覆盖核心及队列回归。新增取消恢复、历史方向和窗口修复均已实际验证。

## 产物和安装

- 应用：`dist/releases/0.1.0/ModelShelf.app`
- 安装 ZIP：`dist/ModelShelf-0.1.0-arm64.zip`
- 完整源码/文档/证据：`dist/ModelShelf-0.1.0-source.zip`
- 依赖：`Dependency.lock.json`，零第三方包；构建：`scripts/build-macos.sh`；运行说明：`README.md`、`docs/INSTALL.txt`。
- 校验：`dist/releases/0.1.0/SHA256SUMS.txt`、`dist/releases/0.1.0/SOURCE_MANIFEST.json`。

最短安装：解压安装 ZIP，将 App 拖入自己的应用程序目录，双击；选择左右库后核对成员并拖动整卡。实际安装验收在新的项目内安装目录解压，通过 Finder 打开并核对运行进程路径；没有仅把编译成功当成启动成功。源包在独立目录干净构建 17.16 秒通过。最终归档只补报告/证据，构建输入与干净构建逐项 hash 相同，见 FINAL_EVIDENCE-0.1.0.json。

签名为 ad-hoc，签名验证通过；没有 Developer ID 签名、没有公证。没有购买服务或全局关闭系统保护。**当前 SMB 挂载只能安全浏览/扫描，移动与永久删除会停止；它不是已完成的 NAS 工具。**

## 证据范围与操作方法

全部模型文件为明确标记的合成数据；GGUF 提供实际解析所需最小有效头部，MLX 布局含 config、tokenizer、index、权重、README 与子目录，不代表可推理模型。所有破坏性测试限项目 `.test-data` 和三个 NAS 专用子目录。没有操作已有用户模型。

- 核心/队列：`./scripts/test.sh`，最终日志 `evidence/tests-final-ui-v4.log`，测试函数按 A 编号命名。模拟身份和错误注入均明确标记。
- 实际 UI：CUA 操作原生窗口；拖拽、按钮、暂停、重开、强退、确认和 Finder 恢复分别保留 AX 原文、照片和独立文件核对。失败的缩略图与未触发强退记录保留，明确排除。
- 跨卷：`scripts/cross-volume-acceptance.py`，真实不同设备号 APFS 镜像，双向 hash、空目录、无嵌套，镜像已卸载。它不是 SMB。
- SMB：macOS 系统已认证挂载 my-nas.local/Share 于 `/Volumes/Share`，类型 smbfs。仅专用合成目录读写。独立测试挂载 v1/v2/v3 用于断连，均已卸载，用户挂载保留。密码未写入日志。
- 五阶段进程故障：`scripts/process-acceptance.py`；Probe 在指定边界真实退出 99，再启动新进程核验。实际桌面 App SIGKILL 另见 A22，不混为一种证据。

下表证据路径相对 `evidence/`。执行命令、操作观察和环境进一步见 DEVELOPMENT.md 与相应 JSON / AX / 日志。

| 编号 | 状态 | 实际观察 | 证据 | 剩余问题或边界 |
|---|---|---|---|---|
| A01 | PASS | 实际 Apple Silicon 构建、ZIP 解压、Finder 打开和运行进程路径核对通过；独立源码目录干净构建通过。 | `build-delivery-final.log`; `delivery-verification-final-ui-v4.json`; `ui-installed-final.json`; `screenshots/22-installed-final.jpg` | 无。 |
| A02 | PASS | 实际 UI 配置 APFS 与 SMB 合成库，关开恢复；独立挂载离线显示未连接，假本地路径被拒，重新选择同一共享目录后取消清理恢复。 | `ui-smb-config-reopened-final-ax.txt`; `ui-smb-offline-final.json`; `ui-installed-final-loaded-ax.txt` | 更名挂载点需要选择同一库；目录身份不一致时不接管。传输中断连另见 A15。 |
| A03 | PASS | 单 GGUF、五分片、MLX 完整目录、普通包和独立目录清单准确；不同量化不混合、登记不重叠。 | `tests-final-ui-v4.log`; `ui-mlx-inbound-completed.json`; `ui-shards-outbound-files.json`; `screenshots/16-members-final.jpg` | 全部为合成模型布局，不代表模型推理验证。 |
| A04 | PASS | 解析最小有效 GGUF 头与权重索引，具体缺片、头不一致、缺索引依赖、附件归属不明均阻止操作；人工登记不能绕过。 | `tests-final-ui-v4.log`; `screenshots/21-long-error-final.jpg` | 无。 |
| A05 | PASS | 实际主界面、复制、独立成员窗口；正常/长名/错误/选中/接收卡均固定 160 pt、12 pt 间距、左右等宽。实际最小 1200×780 窗口可滚动和操作。 | `screenshots.json`; `screenshots/15-main-final.jpg`; `screenshots/18-transfer-final.jpg`; `screenshots/16-members-final.jpg`; `screenshots/20-minimum-long-error-final.jpg`; `screenshots/21-long-error-final.jpg` | 不同界面状态分图核对；缩略图失败记录不计通过。 |
| A06 | PASS | 真实 UI 双向拖拽 MLX 六成员和 GGUF 五分片，独立 hash 一致、源清理、无 P/P；拖到对侧现有卡仍落库根，同侧不创建移动任务。 | `ui-mlx-outbound-completed.json`; `ui-mlx-inbound-completed.json`; `ui-shards-outbound-files.json`; `ui-shards-inbound-and-large-outbound.json`; `ui-same-side-final-ax.txt` | 这些成功 UI 移动发生于 APFS 两目录，不冒充 SMB。 |
| A07 | PASS | 始终走 copy→逐文件 SHA-256→publish→clean；真实不同 APFS 设备号双向四成员及空目录通过，路径无额外嵌套。 | `cross-final-morning.json`; `run-logs/cross-final-morning`; `tests-final-ui-v4.log`; `ui-transfer-final-v4.json` | 跨卷证据来自本轮早期构建，原始 Probe hash 保留；最终 APFS 复制及相关核心测试通过。镜像已卸载。 |
| A08 | FAIL | 真实 my-nas.local/Share smbfs 已认证挂载并实际扫描。文件/目录 RENAME_EXCL 返回 errno 45；首个 UI 尝试停在 39 字节暂存，新增预检后双向都在 0 字节安全停止。源 hash 完整，未完成任何 NAS 整包移动。 | `smb-environment.json`; `smb-capability-probe.json`; `ui-smb-summary.json`; `smb-safety-v2.json`; `SMB_LIMITATION.md` | 需要经实测支持不覆盖发布和安全清源的真实 SMB 挂载接口；重新登录不能解决。不能放宽为覆盖 rename。 |
| A09 | PASS | 空间不足、注入 ENOSPC/EIO/EACCES、真实 chmod 无写权限均核对源完整、未发布目标，保留明确错误。 | `tests-final-ui-v4.log` | 故障注入明确列于 testA09；未声称实际填满 NAS。 |
| A10 | PASS | 实际修改暂存内容且长度相同，SHA-256 检出损坏，源不删、目标不发布。 | `tests-final-ui-v4.log` | 无。 |
| A11 | PASS | 复制中修改/替换源与新增文件会停止；源/目标身份不明不删，新增成员不被递归删除。 | `tests-final-ui-v4.log` | 无。 |
| A12 | PASS | 同名不同内容及发布前竞争均不覆盖/合并；实际 UI 提示冲突并改外层名称成功，内部 member.txt 及既有目标不变。 | `tests-final-ui-v4.log`; `ui-conflict-ax.txt`; `ui-conflict-renamed-ax.txt`; `ui-conflict-files.json` | 无。 |
| A13 | PASS | 实际 2 GiB UI 暂停、退出重开和继续成功；README 复用、大文件未完成部分重传。进度和速度来自真实 I/O，损坏暂存需重验。 | `ui-pause-ax.txt`; `ui-large-reopened-ax.txt`; `ui-large-resume-files.json`; `ui-app-crash-final.json`; `tests-final-ui-v4.log` | 无。 |
| A14 | PASS | 实际 UI 在复制中取消，源两成员 hash 完整，正式目标不存在，任务自有暂存清除。实际 SMB 离线取消持久保留待清理，重开并重绑定后仅清理、不重启复制。 | `ui-cancel-copying-before-ax.txt`; `ui-cancel-copying-final.json`; `ui-smb-offline-final.json`; `ui-cancel-restart-v4-ax.txt`; `tests-final-ui-v4.log` | SMB 离线取消使用已在预检停止的任务；没有冒充复制中的 SMB 断连。 |
| A15 | BLOCKED | 独立 SMB 挂载实际卸载、旧位置假本地目录拒绝、换挂载名身份核对和 UI 重绑定均通过；源 hash 完整。 | `smb-remount-v1.json`; `ui-smb-offline-final.json`; `ui-smb-fake-path-final-ax.txt`; `test-environment-final.json` | 传输中实际断连未测：当前 SMB 安全发布能力不足，复制无法开始。必须先解除 A08 再补此子项。 |
| A16 | PASS | 真实引擎进程在发布后退出 99，桌面重开识别完整目标和待清源，实际 UI 继续清理后 hash 一致；发布与日志间隙、日志失败保护均覆盖。 | `process-final-v2.json`; `ui-cleanup-preparation.json`; `ui-cleanup-pending-ax.txt`; `ui-cleanup-completed.json`; `tests-final-ui-v4.log` | 崩溃点由测试 Probe 注入；实际桌面强退另见 A22。 |
| A17 | PASS | 注入清理一个成员后失败，目标六成员完整、源剩五成员；实际 UI 详情列明剩余五项，重试后完成。源变化及目标损坏/替换不继续删源。 | `ui-remaining-members-ax.txt`; `screenshots/07-partial-cleanup.jpg`; `ui-cleanup-completed.json`; `tests-final-ui-v4.log` | 无。 |
| A18 | FAIL | 实际 UI 确认本地删除的位置/大小/成员/恢复性，系统 Trash 成功且另一侧同名包不变；三个合成条目均通过 Finder 恢复且 hash 一致。项目内永久删除范围和部分失败/暂存恢复通过。真实 NAS 永久删除被能力预检拒绝。 | `ui-trash-confirm-ax.txt`; `ui-trash-restored.json`; `trash-finder-restoration.json`; `smb-safety-v2.json`; `tests-final-ui-v4.log` | NAS 永久删除尚不可用；应用直接读取废纸篓被 TCC 拒绝，Finder 恢复不是应用直接恢复 PASS。没有改全局权限。 |
| A19 | PASS | 中文、空格、括号、长名真实搬运；相同/嵌套/大小写别名根、包外符号链接、目录替换、越界索引及典型共享缓存均拒绝；普通 blobs 文件名不误拒。 | `tests-final-ui-v4.log`; `screenshots/21-long-error-final.jpg` | 无。 |
| A20 | PASS | 固定大小、成员数和 mtime 核对通过；移动保持 mtime，重开显示原日期，卷容量实读，UI 搜索/成员详情/305 包刷新通过。 | `tests-final-ui-v4.log`; `ui-shards-inbound-and-large-outbound.json`; `ui-installed-final-loaded-ax.txt`; `ui-305-search-ax.txt`; `ui-305-details-ax.txt`; `ui-305-refresh-ax.txt` | 逻辑大小不等于物理释放空间，截图和产品均明确说明。 |
| A21 | PASS | 最终引擎实际 2 GiB 文件、4 MiB 缓冲、约 16.0 MiB 子进程峰值 RSS；同环境顺序复制基线和累计独立校验分别记录。实际 UI 复制中搜索/详情/暂停与 305 卡滚动可用。 | `performance-final-v4.json`; `run-logs/performance-final-v4`; `ui-search-during-transfer-ax.txt`; `ui-details-during-transfer-ax.txt`; `ui-pause-ax.txt`; `ui-305-scrolled-ax.txt`; `screenshots/12-many-cards.jpg` | 基线和成功搬运是内置 APFS 热缓存；没有 NAS、万兆或雷电带宽认证。 |
| A22 | PASS | 实际桌面 App 在部分文件写入 88,080,384 字节时 SIGKILL；源 hash 保持、目标未发布。Finder 重开后 UI 继续，复用 README，最终全部 hash 一致再清源。配置、失败原因和取消意图持久化通过。 | `ui-app-crash-final.json`; `run-logs/ui-app-kill-final-v2`; `ui-app-kill-reopened-ax.txt`; `tests-final-ui-v4.log`; `ui-installed-final.json` | 第一次监视脚本未触发强退的记录保留，不计崩溃测试通过；未改系统安全设置。 |
| A23 | PASS | App、含安装说明 ZIP、完整源码与零外部依赖锁记录、构建脚本、实际三图、逐项验收和限制均可定位；安装运行及干净构建已执行。 | `delivery-verification-final-ui-v4.json`; `ui-installed-final.json`; `screenshots.json`; `../dist/releases/0.1.0/SOURCE_MANIFEST.json`; `../dist/releases/0.1.0/SHA256SUMS.txt` | 此项仅表示交付物和证据齐备；A08/A18 FAIL、A15 BLOCKED，所以整个产品仍尚未完成。 |
| B01 | NOT TESTED | 没有实际 10GbE 链路测量。 | — | 不宣称实测万兆或跑满链路。 |
| B02 | NOT TESTED | 没有实际雷电网络或雷电外置盘测量。 | — | 不宣称实测雷电性能。 |
| B03 | NOT TESTED | 未认证 NFS 等其他系统挂载协议。 | — | APFS 镜像结果只计 A07。 |

## 性能记录

最终引擎 `performance-final-v4.json` 使用实际 2,147,483,648 字节文件、内置 APFS 两目录、热文件系统缓存，4 MiB 缓冲。基础顺序复制+fsync 1.849 s；基础复制+源 SHA-256+fsync 1.844 s；单独源 hash 0.813 s。应用复制（含源 hash/fsync）2.088 s，累计独立复验 4.501 s，总墙钟 6.962 s；子进程峰值 RSS 16,760,832 字节，约 16.0 MiB。独立 hash 和源清理通过。

本次应用复制阶段比基线慢约 13%，处于前几次同环境波动范围；完整安全复验的时间另列，不隐入带宽。实际 GUI 拖拽加截图的一次复制为 2.754 s，全部复验 4.578 s（ui-transfer-final-v4.json），不拿它与无 UI 干扰的基线直接等同比较。没有看到整文件载入内存或持续 UI 卡死；305 卡搜索/滚动/详情/刷新以及传输中搜索/详情/暂停已执行。没有 NAS 成功传输性能，也没有万兆/雷电带宽实测。

## 实际运行截图

最终版本的主界面 `screenshots/15-main-final.jpg`（306 个本地合成包、实际 SMB 两包），真实传输 `screenshots/18-transfer-final.jpg`（2 GiB APFS，非 NAS），成员详情 `screenshots/16-members-final.jpg`（MLX 六成员）；安装后打开 `screenshots/22-installed-final.jpg`。

最终最小窗口和长名/错误：`19-minimum-final.jpg`、`20-minimum-long-error-final.jpg`、`21-long-error-final.jpg`。原始 2× 图中卡片约 320 px 高、24 px 间距；默认左右宽约 1344 px，最小窗口约 1104 px，所有状态共用 160 pt/12 pt 布局。详情为独立窗口，不扩张卡片。图像内容、尺寸、SHA 和 App 身份在 screenshots.json；14/17 两张倾斜缩略图明确不合格。截图是原生 JPEG，不是生成图、静态原型或编辑合成。

## 未通过原因及接续条件

实际 SMB 文件和目录的 RENAME_EXCL 均 errno 45，目录 fsync 则成功。已查 macOS 挂载能力、Apple SMB 挂载层与系统 SDK 接口；当前没有可验证的简单设置修复。预检停止符合不删源要求，但不等于 NAS 功能可用。详见 SMB_LIMITATION.md。不得回退到检查不存在后普通 rename；不得把 APFS 通过写成 SMB 通过。

最小继续条件是获得并验证满足不覆盖发布和安全清源的真实 SMB 挂载/系统接口，然后补 A08、A15、A18。若需要独立 SMB 客户端或 NAS 端服务，必须明确处理范围变更；现需求的系统挂载基线不悄悄放宽。用户已经提供解锁和认证，不需再次提供密码或无意义重登。

应用直接恢复系统废纸篓受 TCC 限制；三项合成数据已通过 Finder 恢复，没有遗留待用户处理的测试垃圾。外部 Finder 恢复不会自动清除应用的旧恢复记录；再次点击会安全报同名路径/不存在，不覆盖文件。

其他限制：不保证 ACL/xattr/原权限、稀疏/压缩/硬链接关系保留；内容和可设置 mtime 保留。外部程序并发修改存量模型不属于支持场景；检测到变化停止，不承诺对抗所有恶意并发写入。断电与 NAS 服务端持久化违约未认证。未验证 macOS 14 兼容运行、模型推理、NFS、10GbE 或雷电吞吐。后续位置在 NEXT_SESSION.md，所有必需项通过前都只能报告“尚未完成”。
