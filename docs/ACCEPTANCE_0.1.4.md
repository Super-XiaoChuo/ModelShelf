# ModelShelf 0.1.4 · 恢复加固与当前验收

**尚未完成。** 当前必需项为 **14 PASS / 2 FAIL / 7 BLOCKED**。这是当前版本及明确列出的历史证据范围；不是把全部验收重跑了一遍。A08/A18 的已知产品缺口仍为 FAIL，没有因为本轮 NAS 未挂载而抹成通过。A15 依赖 A08。0.1.4 的实际安装打开、三状态截图及 UI 交互受桌面锁屏阻塞。

## 这次完成的实现

- 发布状态对账先只读核验目标的根身份、载荷身份、全部成员和 SHA-256。源暂时不可访问时仍能识别已发布完整目标并保留待清源状态；任何清源仍先验证两侧和源卷能力。
- 处理发布前晚到的同名目标：拥有的原载荷仍在临时目录时可以确认未发布，再改名或取消；外来目标不覆盖、不合并。Coordinator 在后台对账并锁定重复按钮；已发布或状态不明时不允许改名遗失目标。
- Trash 操作前持久化普通文件书签意图、原身份及完整哈希。系统返回位置或日志更新失败时保留恢复入口；不凭源路径消失认定删除成功。书签不获取隐式安全权限，不弹认证或挂载。
- 已保存的 Trash 路径失效或被替物时，尝试书签定位原对象，仍核验身份、完整目录和哈希；替物不动。最后一个恢复条目的日志同步标记已恢复，避免留下空恢复映射。
- 永久删除在隔离暂存后、unlink 前补充 owner、身份、哈希及身份复核。最终检查与 unlink 仍是独立系统操作，不宣称对任意恶意并发替换具备原子比较删除保证。
- UI 布局文件未改：卡片同高160pt、12pt间距，标题18pt/两行，正文13pt、日期及状态12pt。0.1.3 的外观修复保留。字节对比只证明代码相同，不替代0.1.4运行截图。

## 已执行的验证

| 范围 | 结果与证据 |
|---|---|
| 当前 Swift 测试 | 100项、0失败；`evidence/resume-v014/tests-v3.log`。含29项新删除意图、11项既有删除恢复、12项队列测试。 |
| 两次前序失败 | 首轮编译失败与95项中的1项夹具状态失败分别保留在`tests.log`、`tests-v2.log`。后者修正模拟崩溃快照，并增强在线源也不得清理的断言；集中13项及最终100项通过。 |
| 真实进程退出恢复 | 当前release Probe在复制块、文件完成、发布后日志前、发布后、部分清源后退出99，新进程全部恢复；`evidence/process-v014.json`。 |
| 发布后源离线/路径替物 | 3种场景实际退出99/新进程恢复；APFS目录换名用于模拟离线或替物，保留两端，原根恢复后才清源；`evidence/resume-v014/offline-publication-process.json`。这不是实际SMB断连。 |
| 删除崩溃窗口 | 项目holding后端在移动后、返回路径前退出91，由另一真实进程读取先前持久书签恢复。没有调用系统Trash；`evidence/resume-v014/deletion-intent-final.json`。 |
| 真实不同卷 | 内部APFS与256MiB隔离APFS镜像卷，约9MiB/四成员/空目录双向；独立hash、源清理、无P/P通过；`evidence/cross-v014.json`。完成后已卸载本项目镜像。 |
| C不覆盖边界 | 13项，包括16独立进程竞争同名仅1赢家、晚到文件/目录/链接冲突、注入ENOTSUP无普通rename回退、rename成功后fsync报错；`evidence/resume-v014/smb-rename-contract-xaqqkb9o.json`。C层注入与Swift静态推导不能称为完整跨层fsync注入测试。 |
| 独立审查 | `publication-review.md`、`deletion-review.md`。原书签P2已修复并由5项测试覆盖，未发现新增P0/P1；静态审查不是NAS/TCC验证。 |
| 桌面 | CUA明确返回Mac is locked，已请求手动解锁；无0.1.4新截图，不复用旧图冒充；`evidence/resume-v014/ui-blocker.json`。 |

所有破坏性用例仅在本项目新合成根内执行，没有真实模型推理验证，没有本轮NAS认证或写入，没有改全局系统权限。旧证据和旧产物保留。

## 逐项状态

编号 | 状态 | 实际范围与剩余问题 | 证据（相对evidence/）
---|---|---|---
A01 | BLOCKED | Apple Silicon release构建及签名通过；0.1.4实际安装打开和截图受锁屏阻塞。 | `resume-v014/build.log`、`resume-v014/ui-blocker.json`
A02 | BLOCKED | 本轮没有SMB挂载；不能复验配置/再次打开/重连。根身份与错误路径测试通过不能替代真实共享。 | `resume-v014/tests-v3.log`、`resume-v014/ui-blocker.json`
A03 | PASS | 实际小型合成GGUF/五分片/MLX/普通包扫描，成员与附属文件清单通过；不验证推理。 | `resume-v014/tests-v3.log`
A04 | PASS | 实际最小有效头部的缺片/头不一致/索引缺失与越界阻止移动。 | `resume-v014/tests-v3.log`
A05 | BLOCKED | 统一卡片和字体布局源文件与0.1.3相同，旧版三尺寸/长名/详情实拍保留原身份；0.1.4三状态截图尚未取得。 | `resume-v014/ui-source-scope.json`、`resume-v014/ui-blocker.json`、`ui-appearance-0.1.3/screenshots.json`
A06 | BLOCKED | 0.1.4后端整包双向与队列入口测试通过，但真实UI目录包/五分片双向拖拽仍因锁屏未执行。 | `resume-v014/tests-v3.log`、`resume-v014/ui-blocker.json`
A07 | PASS | 当前release Probe在内部APFS和独立APFS磁盘镜像卷间真实双向复制/校验/发布/清源；哈希、空目录、无重复嵌套通过。 | `cross-v014.json`、`resume-v014/tests-v3.log`
A08 | FAIL | 真实my-nas SMB的RENAME_EXCL不支持问题未修复；当前无SMB挂载、无新增NAS测试。新C边界回归和接口调查不替代NAS搬运。 | `smb-safety-v2.json`、`resume-v014/SMB_INTERFACE_BOUNDARY.md`、`resume-v014/smb-rename-contract-xaqqkb9o.json`
A09 | PASS | 空间不足、注入I/O、实际文件权限失败；逐项核对源和目标状态。 | `resume-v014/tests-v3.log`
A10 | PASS | 同长度内容损坏经SHA发现，未发布目标且源完整。 | `resume-v014/tests-v3.log`
A11 | PASS | 源修改、替换、额外文件以及清理重试中的变化均拒绝危险操作。 | `resume-v014/tests-v3.log`
A12 | PASS | 预有/发布前晚到同名目标保持不变；新异步Coordinator改名/取消入口通过。16进程同名发布仅一赢家，15个失败源保留。 | `resume-v014/tests-v3.log`、`resume-v014/smb-rename-contract-xaqqkb9o.json`、`resume-v014/publication-review.md`
A13 | PASS | 当前引擎暂停/复用/损坏暂存测试与复制中真实Probe退出/重启通过；本版GUI暂停交互未复验，历史0.1.1 UI证据保留。 | `resume-v014/tests-v3.log`、`process-v014.json`
A14 | PASS | 当前暂存取消、离线/排队/重复按钮恢复和发布后取消对账测试通过；真实SMB离线取消沿用0.1.0历史记录，不宣称本轮网络测试。 | `resume-v014/tests-v3.log`
A15 | BLOCKED | 实际SMB传输中断连依赖A08。新增APFS目录换名模拟源离线/原路径替物/目标替物通过，但没有真实断网或重挂验收。 | `resume-v014/offline-publication-process.json`、`resume-v014/tests-v3.log`
A16 | PASS | release Probe发布后日志前退出99，新进程证明目标完整后只标待清源；源离线仍可只读对账，日志失败不开始清源。 | `process-v014.json`、`resume-v014/offline-publication-process.json`、`resume-v014/tests-v3.log`
A17 | PASS | 部分源已清理后退出/恢复、目标损坏/源替换与失败重试通过；完整目标保留。 | `process-v014.json`、`resume-v014/tests-v3.log`
A18 | FAIL | NAS永久删除能力失败未解决，App系统Trash直接恢复仍未通过。29项新intent测试+11项恢复测试及双进程退出91恢复仅证明项目holding后端；不冒称TCC已解决。 | `resume-v014/deletion-intent-final.json`、`resume-v014/deletion-review.md`、`smb-safety-v2.json`
A19 | PASS | 中文/空格路径、重叠根、外链接、共享缓存和索引越界阻止危险操作。 | `resume-v014/tests-v3.log`、`cross-v014.json`
A20 | PASS | 大小、日期、容量和搜索扫描逻辑回归通过；不把逻辑大小或缓存吞吐当物理释放/设备带宽。 | `resume-v014/tests-v3.log`
A21 | BLOCKED | 512MiB真实APFS顺序I/O、基础复制/应用复制/校验/RSS已记录；306卡夹具已准备，当前UI搜索/详情/暂停/滚动未验证。 | `performance-v014.json`、`resume-v014/ui-blocker.json`
A22 | PASS | 当前100项测试含持久配置/队列状态/重启保护，五阶段实际Probe退出重启与新删除双进程恢复通过。GUI实际强退沿用历史证据，非本版重跑。 | `resume-v014/tests-v3.log`、`process-v014.json`、`resume-v014/offline-publication-process.json`、`resume-v014/deletion-intent-final.json`
A23 | BLOCKED | App/安装ZIP/源码/脚本/逐项报告可交付，归档和干净构建复核另记；0.1.4真实运行三状态截图与安装打开仍缺。 | `resume-v014/ui-blocker.json`
B01 | NOT TESTED | 无真实10GbE链路实测 | 
B02 | NOT TESTED | 无真实雷电链路/卷实测 | 
B03 | NOT TESTED | NFS及其他挂载协议未测试 | 

## 性能与环境

Apple Silicon，macOS27.2（26B5091g），Swift6.4、Xcode27.1、macOS27.0 SDK；目标macOS14+，14系统未实测。无第三方包；依赖锁定在`Dependency.lock.json`。

512MiB合成文件，内部APFS两目录、文件缓存已热：基础复制+fsync 0.097s；基础复制+SHA+fsync 0.277s；应用复制+源hash 0.257s；全部独立校验 1.073s；总墙钟 1.350s；Probe峰值RSS 16.1MiB。应用复制比不做hash的基线慢约2.65倍，与含hash的基线相近（0.93倍）。额外时间主要是必须的多阶段内容复验；单一大小样本不能证明所有规模的内存规律。未执行本版GUI响应测试，不把这些缓存结果称为物理盘、SMB、万兆或雷电带宽。

## 阻塞与最小接续条件

1. **A08、A15、A18 NAS部分**：当前系统SMB挂载不提供已验证的不覆盖目录发布/安全隔离原语。此前真实文件与目录`RENAME_EXCL`均errno45。新增官方接口核对仍未找到应用可用的安全后备；不能使用预检查+普通rename。完整边界与固定源码证据在`evidence/resume-v014/SMB_INTERFACE_BOUNDARY.md`。单纯重新登录不能修复它。要继续原系统挂载方案，需要可调用且有明确不覆盖语义的系统接口；改为独立SMB客户端则须先明确传输/认证/身份合同的范围变更，不能假定可复用系统秘密。安全路径证明后再在授权隔离共享验证双向、竞争、断连及删除。
2. **A18系统Trash直接恢复**：书签意图和本地holding恢复已实现并验证，但本机真实Trash/TCC仍未通过。待可用桌面，仅使用新合成夹具验证；权限拒绝必须保留记录并如实报告，不改全局安全设置。Finder放回不算应用直接恢复成功。
3. **A01/A05/A06/A21/A23**：手动解锁并保持桌面可用即可继续当前安装版的打开、三状态截图、目录包/五分片双向拖拽、306卡与大文件交互。无需为这些本地测试登录NAS。新夹具为`.test-data/ui-v014`，尚未在UI选择；先在旧实例配置这两个项目目录后退出，以避免旧离线SMB配置自动触发系统重连。
4. **A02**：只有具备当前真实SMB挂载后才能复验配置与重连；目前未要求反复登录，先解决上述安全兼容性。

## 产物与最短使用步骤

- `.app`：`dist/ModelShelf.app`。
- 安装ZIP：`dist/ModelShelf-0.1.4-arm64.zip`；源码ZIP：`dist/ModelShelf-0.1.4-source.zip`。
- 源码构建：`./scripts/build-macos.sh`；测试：`MODELSHELF_TEST_LOG=evidence/new-test.log ./scripts/test.sh`。
- 完整归档核验：`dist/DELIVERY_CHECK.json`。当前版本安装ZIP解压、源码SHA、arm64/ad-hoc签名及17.12秒独立干净构建均PASS，见`evidence/delivery-verification-recovery-014.json`。随后文档/证据更新不改变18个构建输入；最终源码全文件校验见`dist/DELIVERY_CHECK.json`。
- 本版截图：尚无。保留的0.1.3主界面/最小/放大/成员详情在`evidence/ui-appearance-0.1.3/`；旧0.1.1传输中图保持原身份。

安装时解压安装ZIP，双击ModelShelf.app；选择两侧库，先核对成员详情，再拖整张卡。此开发验收版在已知不支持安全改名的SMB卷上会拒绝搬运。仅ad-hoc签名，未Developer ID签名/公证，不要求购买或关闭系统保护。0.1.3产物备份在`dist/releases/0.1.3/`，旧ZIP不覆盖。当前0.1.4尚未实际打开，不把编译成功当作完整交付。
