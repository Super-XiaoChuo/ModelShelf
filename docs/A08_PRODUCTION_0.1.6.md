# A08 · 0.1.6 生产 SMB 后端与真实协议证据

**A08 整项仍未完成，保留 FAIL。** 本轮完成了生产后端接入、受限服务身份合同、跨连接/进程的发布核对及恢复状态处理。在获准的项目隔离回环服务上，最终 release 候选的 **20 个不同场景全部 PASS**。这些是该后端与该服务合同的证据，不是普通 NAS 兼容性、系统挂载 SMB 修复或整个产品完成的证明。

统计只使用下面三次最终 release 运行：14 项主流程 + 4 项安全补充 + 2 项发布前内容变化。此前 debug、v2、失败后的排查与重复运行不累加为通过数；一个场景内多次命令、多个成员或多项断言也不拆成更多场景。

- [最终 14 项报告](../evidence/smb-loopback-v3/production-run-d8d314eca7fb4953bc7e032e52cebe01.json)，记录时间 2026-11-15 04:28:57 UTC。
- [最终 4 项报告](../evidence/smb-loopback-v3/safety-run-a51dad1e15994ec9b1e53aa5ad8b174d.json)，记录时间 2026-11-15 04:30:34 UTC。
- [发布前内容变化 2 项报告](../evidence/smb-loopback-v3/safety-run-dcf61d7bff68421899b01b0e3ddcbda0.json)，记录时间 2026-11-15 04:33:38 UTC。
- [20 项逐项汇总与文件哈希](../evidence/smb-loopback-v3/a08-production-0.1.6-summary.json)：包含每次命令、退出码、stdout/stderr、任务日志、真实协议日志的位置及 SHA-256。

## 生产实现位置

调用链为实际应用或 Probe → `Coordinator` / `TransferEngine` → `SMBTransferEngine` → `SMBTransportAdapter` → `CSMBTransport` → 项目锁定的 libsmb2 → TCP 回环 SMB 3.0.2 服务。没有把测试传输实现替换进生产协议接口。

| 层 | 实现及作用 |
| --- | --- |
| 显式入口 | `Sources/ModelShelf/main.swift` 的 `--smb-fixture`；`SMBSyntheticSession` 验证项目测试根、APFS 和合成标记。普通启动不发现 NAS 凭据、不自动接入直接 SMB。 |
| 应用调度 | `Sources/ModelShelfDesktop/Coordinator.swift` 保存直接后端绑定；发布未知时，重启、暂停、取消、改名不得绕过保留状态。“继续”先只读核对；确认后再次继续才处理源清理。 |
| 真目录与成员 | `SMBScanner.swift` 使用实际远端枚举、元数据与文件读取，识别整包、索引和 GGUF 分片；拒绝重复相对成员及共享硬链接等不安全输入。 |
| 事务与恢复 | `SMBTransferEngine.swift` 保存每个节点的身份、SHA-256、发布意图、原目标名称及清理进度。完整目标校验与对象归属核验分别执行。 |
| 实际协议 | `SMBTransportAdapter.swift` / `Sources/CSMBTransport` 使用 CREATE、QUERY_INFO、完整 QUERY_DIRECTORY、READ、WRITE、FLUSH、SET_INFO、CLOSE。读写受协商消息上限约束，文件按同一打开句柄流式处理。 |
| 依赖 | `Vendor/libsmb2`，由 `SOURCE_LOCK.json` 逐文件绑定。来源为 `LOCAL_WORKTREE_HASHED`；请求的仓库提交未经本地核验，不冒充该提交精确检出。 |
| 验收执行 | `ModelShelfProbe smb-fixture` 调用生产扫描、传输、调度代码；`experiments/smb_loopback_v3/run_production.py` 与 `run_safety.py` 仅负责隔离服务、合成夹具、故障边界和独立文件核验。 |

## 真实身份与安全发布合同

当前唯一资格化配置为 **`modelshelf-isolated-v3`**，地址限定 `127.0.0.1`。客户端保存真实 NEGOTIATE ServerGuid、共享及库根绑定，并通过同一打开对象读取标准 `FileInternalInformation.IndexNumber`、`FileFsVolumeInformation.VolumeSerialNumber` 和 CREATE 创建时间。

该隔离服务由真实 APFS 文件支撑。在首次向客户端提供对象身份前，服务持有该对象的实际 FD，直到本次 ServerGuid 进程周期结束，以防同周期内已报告 inode 被复用；进程重启生成新的 ServerGuid。客户端不是从测试控制程序取得 inode，也不把文件名、相同内容、owner token 或随机任务号当作对象归属。ServerGuid 是协议命名空间绑定，不是服务器证书。

这项“不复用 + 服务周期”的能力来自明确验证的服务实现，**不能仅凭任意 NAS 返回非零文件 ID 就推断它也满足该合同**。目录 durable handle、伪造的 128 位身份或私有事务回执未用作替代。详细限定见 [身份合同](../Sources/CSMBTransport/IDENTITY_CONTRACT.md) 与 [服务说明](../experiments/smb_loopback_v3/SERVER.md)。

发布前先复制到临时包，校验全部成员，持久化 `intentPersisted`，然后用原对象句柄发送 `FileRenameInformation`，`ReplaceIfExists=false`。同名对象不覆盖、不合并。请求结果不明后保存 `publicationUnknown`，保留原目标和两端文件；源临时名称仍存在也不能证明请求不会延迟提交，所以不会重发发布。

重新连接或新进程恢复时，先核验服务/库根身份，再核对最终对象与全部成员。只有同一已记录对象及完整内容得到确认，才进入待清理状态。服务重启、身份能力不可用、同名同内容异物等均保持 UNKNOWN、保留源。

远端源文件清理在同一 DELETE 句柄内完成元数据核对、SHA-256、再次元数据核对和 disposition。该句柄拒绝共享写入；真实两连接测试验证既有 writer 会阻止此打开，此打开也会阻止新 writer。CLOSE 失败仍为不确定清理结果；操作意图与已清理节点先持久化，恢复不因看见原路径仍存在而重复未确定的删除。该共享约束不声称阻止其他授权本地进程直接修改测试服务的 APFS backing 文件；对此另有实际内容篡改后停止清源的场景。

## 最终 release 的 20 个不同场景

以下 PASS 表示满足该行的预期安全结果。预期保留 `publicationUnknown` 或 `cleanupPending` 的场景，PASS 不等于已移动完成。

| 汇总编号 | 场景 | 状态 | 已观察的结果 |
| --- | --- | --- | --- |
| V3-01 | `roundtrip` | PASS | 六个实际成员、嵌套附件、空目录、零字节文件及约 2 MiB 合成权重完整双向移动；逐边独立比对清单/哈希，最终路径不重复嵌套包名。 |
| V3-02 | `layouts` | PASS | 生产扫描识别单 GGUF、五分片 GGUF、普通文件目录并完成双向移动；缺片包拒绝且发布次数为 0。 |
| V3-03 | `sharing` | PASS | 两个独立实际连接双向验证 deny-write DELETE 共享约束；同 DELETE 句柄可读；关闭后恢复写入；实际观察 65,537 字节分为 65,536 + 1 字节请求。 |
| V3-04 | `conflict` | PASS | 已有非空同名目标保持原样，源保持原样，没有发出发布请求。 |
| V3-05 | `cancel` | PASS | 复制/校验后、发布前停止并取消；仅清理本任务临时对象，源保持，未发布。 |
| V3-06 | `reply-loss-after-commit` | PASS | 服务真实提交后丢失 SET_INFO 回复；先 UNKNOWN，应用调度入口保持保护；重连只读确认后继续源清理，发布请求总计 1 次。 |
| V3-07 | `close-error-after-commit` | PASS | SET_INFO 成功后的 CLOSE 错误不会被当作“没有发布”；通过原对象核对恢复，未重发。 |
| V3-08 | `close-reply-loss-after-commit` | PASS | 发布后的 CLOSE 回复丢失保留源；重连核对完整目标后继续，未重发。 |
| V3-09 | `deferred-commit` | PASS | 请求真实延迟约 8 秒执行；早期恢复仍 UNKNOWN，不因临时名存在而重发；延迟提交后只读确认再继续。 |
| V3-10 | `identity-expired` | PASS | 服务提交后停止提供所需身份能力；保持 UNKNOWN 和完整源，没有重发。这里不是虚构的目录 durable 超时。 |
| V3-11 | `foreign-identical` | PASS | 实际把最终目标替换为同内容的另一对象；内容相同不获归属，保持 UNKNOWN，源保留。 |
| V3-12 | `server-restart` | PASS | 真实服务停启并复用同一端口；新 ServerGuid 被已保存身份绑定拒绝，保持 UNKNOWN，源保留。 |
| V3-13 | `cleanup-failure` | PASS | 下载完成后真实 DELETE disposition 被拒绝；完整本地目标及远端源保留，状态待清理；明确恢复后完成清源。 |
| V3-14 | `process-crash` | PASS | 发布完成、成功状态保存前真实进程退出；新进程只读确认再继续，源未提前删除，发布请求总计 1 次。 |
| V3-15 | `concurrent` | PASS | 两个独立生产进程先持久化发布意图，再同时竞争同一目标；恰有一个完整成功、一个明确拒绝；败者源完整、无合并、无嵌套。 |
| V3-16 | `forward` | PASS | 发布后的远端目标被真实改写，同时保持 inode、大小、mtime 不变；SHA-256 阻止清源，完整原源保留，不再次发布。 |
| V3-17 | `reverse` | PASS | 远端源被真实改写，同时保持 inode、大小、mtime 不变；本地完整目标与已改变远端源都保留，没有发出 DELETE disposition。 |
| V3-18 | `cleanup` | PASS | 实际清理一个源成员后进程退出；已持久化清理进度，重启前后目标完整，恢复剩余源清理且不再次发布。 |
| V3-19 | 发布前目标临时成员内容损坏（runner: `absent`） | PASS | 已复制成员被真实改写，保持 inode、大小、mtime 不变；生产 SHA-256 校验报错，发布次数为 0、正式目标不存在，完整源保留且没有删除请求。 |
| V3-20 | 复制中源成员内容变化（runner: `nonempty`） | PASS | 在实际成员复制后改写源，保持 inode、大小、mtime 不变；生产复核进入 `sourceChanged`，发布次数为 0、正式目标不存在，改变后的源保留且没有删除请求。 |

三份报告共同绑定的协议日志含 16 次 wire SET_INFO rename、15 次提交、1 次明确拒绝。下载方向的本地发布不计入 wire rename 数；`layouts` 的三个不同包各有独立合法发布，不能把 16 次请求理解为 20 个场景都各发了一次请求。所有已发出但结果未知的单一意图场景均检查没有重发。共 21 个服务停止记录包括 `server-restart` 的两代服务；runner 要求受控停止后的进程退出码为 0、服务 sanitizer/stderr 为空。

## 候选与输入绑定

| 证据 | SHA-256 / 位置 |
| --- | --- |
| 实际 release `ModelShelfProbe` | `6e28a6efd977420c083670ee50926b2a32bc36579a367a9bfe55e875c39dacc7` |
| 实际隔离服务二进制 | `d57325a5df7911c1383b8da75af018db87510148624ead2ecdf5fc49e07488d0` |
| 服务构建记录 | [build-20261115T042034Z-0f572162427e48f88c077fcd42791513.json](../evidence/smb-loopback-v3/build-20261115T042034Z-0f572162427e48f88c077fcd42791513.json) |
| release 输入记录 | [release-inputs-0.1.6.json](../evidence/smb-loopback-v3/release-inputs-0.1.6.json)，文件 SHA-256 `0d3e5a6f1810788ef2f644bb1187afcd6483d1208987bbba4ace9596bca45338` |

本页生成时，Core、Coordinator、Probe、C 桥、SafeFS、Vendor 和 Package 共 **120 项**输入逐项匹配上述 release 记录，且三份运行报告使用同一 Probe/服务哈希。服务使用 address/undefined sanitizers，构建记录明确库来源为本地文件哈希，服务专用的两处 preauth 生命周期修正只作用于测试构建副本。

本次只读环境核实为 Apple Silicon `arm64`、macOS **27.3 (26C5035r)**；SMB 服务 backing 为项目隔离 APFS 目录，监听仅回环地址。`Dependency.lock.json` 中更早的主机字段不能当作这次操作系统实测值。

应用的 UIEvidence renderer 后续独立修改不属于本后端证据范围。本页不绑定那次修改后的 App 可执行文件、不把旧 App 哈希冒充最终 App；最终 UI/安装截图与整个 App 的发布输入由其独立报告证明。如果 Core、Probe、C 桥、Vendor 或协议测试相关代码继续改变，应重新判断本页证据能否使用。

原始 stdout/stderr、journals 和协议日志保存在项目内 `.test-data/smb-loopback-v3/run-d8d314eca7fb4953bc7e032e52cebe01` 、`run-a51dad1e15994ec9b1e53aa5ad8b174d` 与 `run-dcf61d7bff68421899b01b0e3ddcbda0`。汇总 JSON 对每个文件记录位置和 SHA-256；源码 ZIP 打包报告、输入记录与复现代码，不把整个测试数据根当作源码依赖。

## 未完成的必需范围

| 编号 / 范围 | 本轮结论与剩余条件 |
| --- | --- |
| **A08：完整安全 SMB 搬运** | **仍 FAIL / 尚未完成。** 普通系统挂载 SMB 的 `RENAME_EXCL` / ENOTSUP 限制仍在；本轮没有建立真实 NAS 的可靠身份合同，也没有对真实 NAS 做双向整包资格化验收。不能把该回环服务的能力推广为 general NAS compatible。 |
| **A15：真实 NAS 中断与恢复** | **仍未完成。** 本轮验证实际协议断连、延迟回复、进程退出与服务身份变化；系统已挂载 NAS 在传输中的断连、重挂、挂载路径改名及恢复仍未在本候选完成。 |
| **A18：独立删除及恢复** | **仍未完成。** 传输事务中的安全源清理已接入；直接 SMB 模式的独立“删除模型包/恢复”入口未接入，应用明确阻止该入口。系统 Trash/TCC 与真实 NAS 删除也没有被本轮替代。 |
| 其他覆盖边界 | 这 20 项不包含最终候选独立“已有空目录目标”场景、复制中每个偏移位置的断连、超过测试服务 8 MiB 文件上限的大模型、4 GiB 边界、长时间吞吐/耗电及物理万兆/雷电带宽。历史测试不静默迁移为本候选通过。 |
| UI 与推理 | 本页不是桌面拖拽/屏幕截图报告，不声称实际模型推理正确。UI 几何、App 运行图片、安装打开及其它必需验收另列。 |

所有读写、冲突、替换、取消、故障和删除都限定在用户授权的项目合成测试根。没有连接真实 NAS、修改系统共享、读取用户凭据、接触已有模型、公开发布或改变全局系统安全设置。整体仍应表述为“尚未完成”。
