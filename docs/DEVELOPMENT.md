# 开发与验证

## 架构和决策

原目录为空，无适用 AGENTS.md 或既有框架约束；已安装 Xcode/Swift，没有 Go。选择原生 AppKit + Swift Package，利用系统窗口、文件选择、拖拽及废纸篓接口。没有第三方依赖、网络下载或模型推理服务。任务目标和 P0 未改变。

- `Sources/ModelShelf/`：原生窗口、固定卡片、拖拽、搜索、成员详情和操作确认。1440×960 初始内容区域；主窗口最小 1200×780，卡片统一 160 pt、间距 12 pt。0.1.0 的真实窗口证据见 evidence/screenshots.json；0.1.1 使用 ShelfStyle、TaskRowView 和 MemberDetailsView 集中尺寸/字号/布局，实际最小/默认/放大、主窗口拖边、306 卡和 APFS 传输回归通过，见 UI_REFINEMENT.md。
- `Sources/ModelShelfDesktop/Coordinator.swift`：后台扫描、持久队列、单任务调度、界面快照及操作互斥。未完成任务同时锁定源包和目标包，取消排队任务立即退出可调度状态；按钮用最新任务记录处理旧快照。
- `Sources/ModelShelfCore/Scanner.swift`：一级目录、普通文件、标准分片与人工登记清单。递归收集全部普通成员、空目录；解析有界 GGUF v2/v3 元数据和可识别权重索引；输出具体阻止原因。对完整性和推理有效性作明确区分。
- `Sources/ModelShelfCore/Transfer.swift`：强制复制路径，不用同卷 rename 源包作为成功捷径。4 MiB 缓冲，源读取时生成 SHA-256，独立读目标验证。任务拥有的暂存目录发布为完整目标后才清源。
- `Sources/ModelShelfCore/Deletion.swift`：系统废纸篓、经确认的永久删除、部分失败记录、暂存/废纸篓恢复。Trash 失败没有永久删除回退。当前系统直接恢复废纸篓被 TCC 阻止，Finder 恢复已实测；真实 SMB 永久删除因卷能力不足停止。
- `Sources/ModelShelfCore/Store.swift`：本地 JSON 配置与任务日志，临时文件 fsync、原子替换、实际父目录 fsync；只有应用记录允许替换，模型发布不允许覆盖。
- `Sources/CSafeFS/`：逐级 `openat` + `O_NOFOLLOW`、真实卷/目录身份、独占创建、`renameatx_np(RENAME_EXCL)`、限定成员 unlink。根目录枚举独立打开描述符，避免 dup 共享游标；rename/unlink 后目录同步失败向上返回。
- `Sources/ModelShelfProbe/`：验收专用可执行程序，复用生产扫描/搬运/删除代码；仅提供明确故障注入入口，不随 App 安装，也不替代真实 UI 操作验收。

## 状态和恢复协议

`queued → preflight → copying → verifying → publishing → cleaning → completed`；另有 `paused / failed / sourceChanged / cancelled / cleanupPending / temporaryCleanupPending`。

预检保存全部成员路径、身份、大小、mtime 及目录身份。临时目录为目标根 `.modelshelf-incoming/JOB_UUID/payload`，UUID/token 所属验证失败不接管。完整内容和精确目录清单校验通过后，持久保存发布意图及 payload inode，再以不覆盖 rename 发布。重启时识别 rename 成功但日志尚未写入的间隙；不能只凭同名目标接管。

清源前重新验证整个正式目标；每成员在删除前还核对目标对应内容和源 hash/身份。源成员先移入源库 `.modelshelf-cleanup/JOB_UUID/member-N`，再核验后 unlink。只删除已知且确实为空的源目录，遇到新增内容保留。部分清理后的日志恢复以真实剩余路径、暂存和完整目标重新判断。

复制中暂停在读写边界停止，已校验完整文件可以复用；当前不完整文件重传。发布后取消只停止源清理，不撤销目标。copySeconds 包括真实复制、源 SHA-256 与目标 fsync；verifySeconds 累计全部独立复验（包括恢复及清源前的源/目标重验），不是只记录首次目标 hash。速度仅由新复制字节计算，ETA 不保证稳定。

NAS 根除了路径还保存 smbfs 类型、去除用户名的共享来源、挂载点及目录 inode。每个操作重新检查实际挂载；同名普通本地目录不能冒充 NAS。挂载点改名后可以在设置重新选择；只有相同共享、相同库内相对路径和相同目录身份可重绑定任务，恢复仍重新核验真实根及成员。服务器重建文件身份或共享改名时保留两端并拒绝自动接管。实际 SMB 离线、假路径拒绝、换挂载点和取消清理已验证；传输中断连因无法开始安全复制未验。

复制及永久删除前检查 `VOL_CAP_INT_RENAME_EXCL`。本机实际 smbfs 文件和目录独占改名均 errno 45；不回退到“检查不存在后普通 rename”。该能力门禁不是 NAS 搬运通过，A08/A18 为 FAIL。调查与后续条件见 evidence/SMB_LIMITATION.md。

Coordinator 将取消意图先持久化为 temporaryCleanupPending；初始化保留该状态，继续按钮只运行清理。重新选择同一 SMB 根后的绑定规则也用于取消。任务 sourceSide 保存创建时方向，旧日志只在端点匹配时推断，防止更换库后把历史方向倒置。

应用主线程只负责 UI 与较小的任务记录提交，扫描/哈希/复制/删除在后台。源库应为没有其他程序写入的存量模型；不承诺对抗所有恶意并发外部写入、系统断电或 NAS 不遵守持久化语义。

## 构建和普通测试

```sh
./scripts/build-macos.sh
./scripts/test.sh
python3 scripts/package-source.py
python3 scripts/verify-delivery.py --run-name new-check
```

verify-delivery 在新的 `.test-data/install-check-<run-name>` / `.test-data/source-install-check-<run-name>` 下解压、校验 SHA 和签名并从源码干净构建，不声称打开了桌面窗口。已有目录拒绝覆盖。0.1.0 实际 Finder 打开见 evidence/ui-installed-final.json；0.1.1 当前验证见 evidence/UI_LAYOUT_STATUS.json。

本机验证工具链见 `Dependency.lock.json`。build 脚本将所有缓存留在 `.build`，生成 arm64 App、ad-hoc 签名、签名核对与安装 ZIP。Swift 6.4 默认 SwiftBuild 在当前执行沙箱的 dsymutil 阶段失败，所以 release 选择原生 SwiftPM 构建系统及不生成调试符号；编译器提示该构建系统未来会移除，需跟随之后的工具链维护。本版本已真实构建。`--disable-sandbox` 只关闭 SwiftPM 包构建子进程沙箱，不更改系统 Gatekeeper/SIP/TCC。

核心/队列 XCTest 写入项目 `.test-data`，不会操作用户模型。最终 43 个测试、0 失败，覆盖识别、缺片/索引、复制、冲突、损坏、源变化、取消、故障、日志恢复、清源、永久删除范围、安全路径、元数据、队列竞争；少数模拟卷身份测试在名称中明确标 `SIMULATED`。最终日志 evidence/tests-final-ui-v4.log。

## 可重复夹具和独立验证

Python 3.9+，只用标准库。脚本拒绝覆盖已有运行根；`--run-name` 可指定新的唯一名称，不传时使用时间戳。结果保留在 `evidence/<run-name>.json` 和 `.test-data/<run-name>/`；不要靠删除旧证据来重跑。

```sh
python3 scripts/make-fixtures.py .test-data/ui-new --large-mib 2048 --cards 300
python3 scripts/process-acceptance.py --run-name process-new
python3 scripts/performance-acceptance.py --run-name performance-new --large-file '.test-data/ui-new/local/00-大文件传输夹具/large.bin'
```

夹具明确标为合成数据，GGUF 含满足解析所需的最小头部，没有推理有效性。make-fixtures 写出独立 Python SHA-256 清单；默认不生成大文件。performance 只对传入的项目内合成文件运行，基础复制与应用在同一存储上分别计时，包括所有复验耗时和子进程峰值 RSS。缓存会影响数值，不能当网络链路认证。

process 测试在真实子进程复制块后、完整文件后、发布前后日志间隙、发布后、部分清源后分别 `_exit(99)`，再启动新 probe 恢复并独立检查全部内容。故障边界是注入的，进程退出/新进程恢复是真实执行；这不替代桌面应用重开或 UI 暂停按钮测试。

真实跨卷可用项目自己的 APFS 镜像。示例镜像名和挂载点必须是新路径：

```sh
hdiutil create -size 256m -fs APFS -volname ModelShelfSynthetic -type UDIF .test-data/cross-new.dmg
mkdir .test-data/cross-new-mounted
hdiutil attach .test-data/cross-new.dmg -mountpoint "$PWD/.test-data/cross-new-mounted" -nobrowse
python3 scripts/cross-volume-acceptance.py --run-name cross-new --mount .test-data/cross-new-mounted
hdiutil detach "$PWD/.test-data/cross-new-mounted"
```

脚本要求真实不同设备号，且专用挂载点位于项目 `.test-data`；会新建隔离合成目录。当前 macOS 提示 hdiutil 部分选项已弃用但仍正常执行。镜像只是不同 APFS 卷，不能写成真实 SMB 或雷电测试。

## 桌面验收入口与实际证据

```sh
open -n "$PWD/dist/ModelShelf.app" --args --state "$PWD/.test-data/ui-new/state" --local "$PWD/.test-data/ui-new/local" --remote "$PWD/.test-data/ui-new/remote"
```

这些参数专用于隔离 QA；窗口会标明合成夹具、本地目录不是 SMB。日常用户直接双击 App。每个状态目录只允许一个实例。实际 UI 测试需要已解锁桌面，通过真实拖拽覆盖目录包、五分片、反向、同侧不动、拖到对侧卡片不嵌套，以及搜索/详情/暂停/数百卡响应。用运行中的窗口截取主界面、传输、详情，不用渲染脚本造图。

已通过上述 APFS UI 操作、305 卡滚动/搜索/刷新、2 GiB 实际复制中取消、暂停重开、发布后和部分清源恢复。`scripts/ui-crash-watch.py` 只监控指定项目 App PID 和专用合成大文件，真实部分文件达到阈值后一次 SIGKILL；最终在写入 88,080,384 字节时退出，重开通过 UI 继续并独立校验，见 evidence/ui-app-crash-final.json。第一次监视脚本用日志进度作阈值而未杀进程的失败记录保留，不计通过。

真实 SMB 必须先由用户在系统登录框完成认证，再在确认 `smbfs` 与准确共享身份的已挂载根下创建新的 `ModelShelf-Synthetic-日期-UUID` 测试子目录。此目录外只读，不操作既有模型；不要卸载正在被其他应用使用的共享来模拟断连。若无法安全进行真实断连，单独记 BLOCKED，模拟结果不能替代。

## 当前限制

用户已解锁并完成系统 SMB 认证，旧锁屏/认证阻塞已解除。剩余是实际挂载接口缺少安全发布能力，以及应用直接读取废纸篓受 TCC 限制。专用断连测试挂载 v1/v2/v3 均已卸载，用户 /Volumes/Share 保留；所有合成废纸篓条目已恢复。见 evidence/environment-blockers.md 和 NEXT_SESSION.md。不得把重新登录或再次解锁当作解决 ENOTSUP 的条件。
