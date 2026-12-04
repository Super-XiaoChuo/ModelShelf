# 开发与验证

## 架构和决策

原目录为空，无适用 AGENTS.md 或既有框架约束；已安装 Xcode/Swift，没有 Go。选择原生 AppKit + Swift Package，利用系统窗口、文件选择、拖拽及废纸篓接口。没有第三方依赖、网络下载或模型推理服务。任务目标和 P0 未改变。

- `Sources/ModelShelf/`：原生窗口、固定卡片、拖拽、搜索、成员详情和操作确认。1440×960 初始内容区域；主窗口最小 1200×780，卡片统一 160 pt、间距 12 pt。0.1.0 的真实窗口证据见 evidence/screenshots.json；0.1.1 使用 ShelfStyle、TaskRowView 和 MemberDetailsView 集中尺寸/字号/布局，实际最小/默认/放大、主窗口拖边、306 卡和 APFS 传输回归通过，见 UI_REFINEMENT.md。
- `Sources/ModelShelfDesktop/Coordinator.swift`：后台扫描、持久队列、单任务调度、界面快照及操作互斥。未完成任务同时锁定源包和目标包，取消排队任务立即退出可调度状态；按钮用最新任务记录处理旧快照。
- `Sources/ModelShelfCore/Scanner.swift`：一级目录、普通文件、标准分片与手动添加的清单。递归收集全部普通成员、空目录；解析有界 GGUF v2/v3 元数据和可识别权重索引；输出具体阻止原因。对完整性和推理有效性作明确区分。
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

发布方式按目标卷的能力选择（`SafeRoot.publishStrategy`）。卷声明支持 `VOL_CAP_INT_RENAME_EXCL` 时，整个 payload 目录一次不覆盖改名发布。macOS smbfs 不支持（实测 errno 45），这类卷走“独占建目录发布”：`mkdirat` 独占创建正式包目录（已存在即 EEXIST）→ 把目录身份存入任务的 `claimStamp` 并落盘 → `completeClaimed` 把 payload 里已校验的成员逐个移入 → 整包重新校验后才标记已发布。`completeClaimed` 可重复执行：成员只在暂存或只在正式目标是正常状态，两处都有或都没有则停止。占位身份落盘前退出会留下空目录，按同名冲突处理，不自动接管。能力查询因权限或 I/O 失败时仍然停止，不回退。

任务自有目录内的改名（`.part` → 成员、源成员 → 清源暂存、payload 成员 → 已占位目录）用 `renameOwned`：有 `RENAME_EXCL` 就用，没有则确认目标名不存在后普通改名。放回用户目录的单个文件用 `renameClaimingFile`：没有 `RENAME_EXCL` 时先 `O_CREAT|O_EXCL` 占位，再替换自己的空占位。

设备号（`st_dev`）只在一次挂载内有效：重启、系统更新、重新插拔、重新连接共享都可能变（macOS 27.0 → 27.2 实际遇到）。所以保存下来的东西（配置、任务、删除记录、缓存）一律不比设备号：库的身份由 `LibraryRoot.identifies` 判断（类型、来源、挂载点、目录 inode，本机磁盘再加卷 UUID），库里的文件由 `Stamp.sameFile`/`sameIdentity` 比 inode、类型、大小、修改时间。外接磁盘的节点名（`/dev/diskNsM`）同样是接上时分配的，有卷 UUID 时可以换成另一个节点名。这条规则成立的前提是扫描器不认库里挂载的别的卷（同一次扫描里比设备号），任务临时目录的递归删除也不进入挂载点。只有同一时刻读到的两个 stamp 可以比设备号；「正在使用」的检查用库根此刻的设备号加 inode。

真实 NAS 上观察到的两个行为已在代码里处理：刚写入的文件改名时修改时间会被重盖（`keepModified` 在最终路径重设并核对）；inode 由路径派生，改名后变化（`Stamp.sameMovedFile` 在 SMB 上只比大小和类型，调用处都紧跟 SHA-256 比对）。

单元测试用 `SafeRoot.noExclusiveRenamePrefixes`（或环境变量 `MODELSHELF_SIMULATE_NO_EXCL`）让本地 APFS 目录走无 `RENAME_EXCL` 的路径。真实共享的验收用 `scripts/nas-acceptance.py --nas-dir <共享内专用的 ModelShelf-Synthetic-* 目录>`。

NAS 侧可保存多个位置：`Configuration.remoteLocations` 是已保存列表，`remote` 是当前显示并接收新搬运的那个；`Coordinator.selectRemote` / `removeRemote` 切换和移除。任务记录自带源和目标根，切换位置不影响已有任务。

Coordinator 将取消意图先持久化为 temporaryCleanupPending；初始化保留该状态，继续按钮只运行清理。重新选择同一 SMB 根后的绑定规则也用于取消。任务 sourceSide 保存创建时方向，旧日志只在端点匹配时推断，防止更换库后把历史方向倒置。

应用主线程只负责 UI 与较小的任务记录提交，扫描/哈希/复制/删除在后台。源库应为没有其他程序写入的存量模型；不承诺对抗所有恶意并发外部写入、系统断电或 NAS 不遵守持久化语义。

## 构建和普通测试

```sh
./scripts/build-macos.sh
./scripts/test.sh          # 需要已安装 Xcode（XCTest）；脚本会自动选用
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

见 `docs/ACCEPTANCE.md`。应用直接从系统废纸篓恢复受 TCC 限制，界面给出原路径由用户在访达放回。

## 提交前清理私人信息

测试和交付脚本写出的日志、证据里有本机的绝对路径。提交前运行：

```sh
NAS_HOST=<NAS 主机名> NAS_USER=<SMB 账号> python3 scripts/scrub-private.py
```

它把登录名换成 `user`，把 NAS 主机名和 SMB 账号换成 `my-nas`、`user`；本机时区名和 ISO 时间末尾的时区偏移、每个用户独有的临时目录编号、挂载清单里其他应用的名字、处理器型号也一并替换。这些值都在运行时从本机读取，脚本里不写任何私人信息。`Vendor/` 不动。截图里的路径不会被处理，所以证据截图不入库。

提交时用 `TZ=UTC git commit …`，提交时间就不带本地时区。
