# ModelShelf 0.1.5 · 本地恢复与能力门禁

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED。** 此计数包含明确列出的0.1.4历史证据；本轮执行的是**30项安全本地测试**，不是130项全量通过。真实NAS与桌面缺口保持。本轮按最新授权不连接/访问NAS、不操作桌面、不索要解锁、不读取凭据或默认私密配置、不修改权限、不执行永久删除或成功清源用例。

## 当前实现

- **A08能力与错误**：只把明确的supported结果视为可执行；unsupported、查询unknown、权限拒绝分别给稳定代码和原因。未知能力不会开始临时复制，已发布完整目标仍保留。仍使用唯一RENAME_EXCL，没有普通rename回退。
- **A15成员恢复**：当前成员和实际已写字节作为可选显示字段持久化；它们不授权复用或字节偏移续传。恢复先核对目录/卷身份，已完成成员重新核对源和目标SHA-256，未完成成员从零重传。旧JSON兼容；即使显示字段和总进度被改成UInt64.max，仍按实际文件重新核验。
- **A18恢复状态**：权限拒绝、不支持、位置失效、身份/内容待核对及日志失败均持久化；保存失败仍抛错，不伪称成功，不丢失最后已提交的部分进度。恢复记录逐项区分应用移动与原路径已有内容核验。
- **恢复入口**：设置可选择具体待恢复记录；操作前从磁盘按完整ID重新读取，过期ID不能退回另一条记录。同名记录的菜单项以representedObject存完整ID，不能按去重后菜单下标误选。取消列表或读取/恢复失败都会释放队列调度。
- **卡片**：统一尺寸/字号代码和C不覆盖实现与0.1.4字节相同。修改了任务说明及恢复选择器，新UI没有实际运行，不能据此将A05标通过。

## 已执行的本地证据

| 证据 | 结果与边界 |
|---|---|
| `evidence/resume-v015/tests-safe-v2.log` | 30项通过：能力6、成员中断7、恢复状态12、入口5。全部夹具保留；不调用系统Trash或永久删除，不改权限。 |
| `evidence/resume-v015/tests-safe-v1.log` | 前一轮27项通过；审查后新增3项回归，最新30项覆盖它们。不是两轮相加57项。 |
| `evidence/resume-v015/member-process-recovery.json` | 当前Release Probe在第二成员写入4MiB后真实退出99，新进程恢复。首成员目标inode保留并重新hash后复用；第二成员重新写4MiB与128KiB尾块；完整源与payload独立SHA相同、空目录保留。发布前暂停，正式目标未创建、源未清理。不是网络断连。 |
| `evidence/resume-v015/capability-and-probe-review.md` | 兼容候选与新Probe边界审查。源包布局/volume/spec/targetName收紧，子进程只传PATH/LANG/TMPDIR。 |
| `evidence/resume-v015/deletion-status-review.md` | 发现并修复历史已完成记录被误说成本次核验的问题；新测试通过。 |
| `evidence/resume-v015/recovery-entry-review.md` | 发现并修复同名菜单错配及取消/失败后队列停滞；选择ID及三种队列分支测试通过。原发现保留。 |
| `evidence/resume-v015/build-final-reviewed.log` | 原生arm64 Release构建和ad-hoc签名通过。不能替代桌面打开。 |
| `evidence/resume-v015/unchanged-safety-and-card-code.json` | Views、MemberDetails、生产C/H与0.1.4字节相同；静态证据，不是本版运行截图。 |

新夹具仅`.test-data/resume-v015/`，全部是合成数据、无推理验证。保留源、完整暂存、持久记录及替物哨兵，合计约82.6MiB。仅本任务生成的未完成part会按重传规则重建；未清理历史夹具。未创建或发布仓库。测试/构建显式子进程使用最小必要环境，不执行环境转储诊断。

0.1.4的100项全量结果仍是历史基线。本轮未运行包含永久删除、权限变化或成功清源的旧用例；修改的一条旧DeletionIntent断言只编译，不声称重跑。需要全量验收时须另遵守届时授权。

## A08为何仍失败

当前系统挂载接口没有已证明等价的安全目录发布后备。预检查不存在后普通rename存在竞争窗口；占位最终目录再填入会暴露未完整包；将payload再嵌套进去改变最终结构；目录不能采用普通文件硬链接发布办法。没有放行这些方案，也没有以本地支持RENAME_EXCL证明SMB支持。固定源码证据和协议/系统接口区别在`evidence/resume-v014/SMB_INTERFACE_BOUNDARY.md`。

本次可运行的改进是能力分类与安全拒绝，而不是SMB兼容性修复。需要系统提供可调用且有明确不覆盖语义的原语，或在确认传输/认证/身份合同后另行实现安全后端；真实验证前A08保持FAIL，A15保持BLOCKED，A18的NAS部分保持FAIL。重新登录本身不能解决这些语义缺口。

## 逐项验收

| 编号 | 状态 | 本轮或继承范围 | 证据（相对evidence/） |
|---|---|---|---|
| A01 | BLOCKED | 0.1.5原生arm64 App/ZIP、安装解压、签名、源码SHA及19.10秒独立干净构建通过；本轮不操作桌面，实际打开未验证。 | `resume-v015/build-final-reviewed.log`、`resume-v015/local-scope.json`、`delivery-verification-local-015.json` |
| A02 | BLOCKED | 本轮明确不访问NAS或私密配置，首次配置/重新打开/真实重连未验证。 | `resume-v015/local-scope.json` |
| A03 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。实际小型合成GGUF/五分片/MLX/普通包扫描，成员与附属文件清单通过；不验证推理。 | `resume-v014/tests-v3.log` |
| A04 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。实际最小有效头部的缺片/头不一致/索引缺失与越界阻止移动。 | `resume-v014/tests-v3.log` |
| A05 | BLOCKED | 卡片布局和成员窗口代码保留；新增恢复选择器与逐成员状态文字。未进行新版桌面截图或布局运行验收。 | `resume-v015/recovery-entry-review.md`、`resume-v015/local-scope.json` |
| A06 | BLOCKED | 按本轮授权不操作UI；新版双向真实拖拽仍待验，后端合成恢复不替代它。 | `resume-v015/local-scope.json` |
| A07 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。当前release Probe在内部APFS和独立APFS磁盘镜像卷间真实双向复制/校验/发布/清源；哈希、空目录、无重复嵌套通过。 | `cross-v014.json`、`resume-v014/tests-v3.log` |
| A08 | FAIL | 未证明符合完整发布/不覆盖规则的SMB兼容后备。新typed能力查询和6项门禁测试明确unsupported/unknown/权限原因，保持fail closed；没有连接真实SMB。 | `resume-v015/tests-safe-v2.log`、`resume-v015/capability-and-probe-review.md`、`resume-v014/SMB_INTERFACE_BOUNDARY.md`、`smb-safety-v2.json` |
| A09 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。空间不足、注入I/O、实际文件权限失败；逐项核对源和目标状态。 | `resume-v014/tests-v3.log` |
| A10 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。同长度内容损坏经SHA发现，未发布目标且源完整。 | `resume-v014/tests-v3.log` |
| A11 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。源修改、替换、额外文件以及清理重试中的变化均拒绝危险操作。 | `resume-v014/tests-v3.log` |
| A12 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。预有/发布前晚到同名目标保持不变；新异步Coordinator改名/取消入口通过。16进程同名发布仅一赢家，15个失败源保留。 | `resume-v014/tests-v3.log`、`resume-v014/smb-rename-contract-xaqqkb9o.json`、`resume-v014/publication-review.md` |
| A13 | PASS | 新增第二成员中断测试：首个完成成员重新哈希后复用，未完成成员从零重传。真实Probe退出99/新进程恢复后在发布前暂停，源完整；GUI暂停和成功清源沿用0.1.4历史范围。 | `resume-v015/tests-safe-v2.log`、`resume-v015/member-process-recovery.json` |
| A14 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。当前暂存取消、离线/排队/重复按钮恢复和发布后取消对账测试通过；真实SMB离线取消沿用0.1.0历史记录，不宣称本轮网络测试。 | `resume-v014/tests-v3.log` |
| A15 | BLOCKED | 本地7项中断/根替物/伪SMB元数据/共享身份测试通过，真实第二成员进程中断恢复通过。全部为APFS模拟或本地进程退出；真实SMB断连与重挂仍未测试且依赖A08。 | `resume-v015/tests-safe-v2.log`、`resume-v015/member-process-recovery.json` |
| A16 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。release Probe发布后日志前退出99，新进程证明目标完整后只标待清源；源离线仍可只读对账，日志失败不开始清源。 | `process-v014.json`、`resume-v014/offline-publication-process.json`、`resume-v014/tests-v3.log` |
| A17 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。部分源已清理后退出/恢复、目标损坏/源替换与失败重试通过；完整目标保留。 | `process-v014.json`、`resume-v014/tests-v3.log` |
| A18 | FAIL | 本地12项恢复状态和5项入口测试通过：权限/不支持/日志失败持久化、具体ID选择、手动放回核验不算App移动恢复。系统Trash/TCC与NAS永久删除仍未通过，本轮没有执行删除。 | `resume-v015/tests-safe-v2.log`、`resume-v015/deletion-status-review.md`、`resume-v015/recovery-entry-review.md`、`smb-safety-v2.json` |
| A19 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。中文/空格路径、重叠根、外链接、共享缓存和索引越界阻止危险操作。 | `resume-v014/tests-v3.log`、`cross-v014.json` |
| A20 | PASS | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。大小、日期、容量和搜索扫描逻辑回归通过；不把逻辑大小或缓存吞吐当物理释放/设备带宽。 | `resume-v014/tests-v3.log` |
| A21 | BLOCKED | 本轮仅小型合成夹具，不跑大文件性能或UI响应；0.1.4的512MiB数据保持历史身份。每成员新增日志写入后的大规模性能未测。 | `resume-v015/local-scope.json`、`performance-v014.json` |
| A22 | PASS | 当前测试覆盖中断成员日志、旧JSON兼容、恢复问题持久化/部分进度、过期记录ID和队列解除busy；真实Probe重启通过。桌面强退沿用历史，未读取默认私密配置。 | `resume-v015/tests-safe-v2.log`、`resume-v015/member-process-recovery.json` |
| A23 | BLOCKED | 新版App/ZIP/源码/说明与本地证据归档完成；独立构建与归档核验通过。新版运行三状态截图和安装打开未验证，不能称完整交付。 | `resume-v015/local-scope.json`、`delivery-verification-local-015.json` |
| B01 | NOT TESTED | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实10GbE链路实测 |  |
| B02 | NOT TESTED | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实雷电链路/卷实测 |  |
| B03 | NOT TESTED | 沿用明确标注的0.1.4证据，本轮未重跑该完整验收。NFS及其他挂载协议未测试 |  |

## 后续人工/真实环境验收清单（本轮不执行）

1. **桌面A01/A05/A06/A21/A23**：具备可用桌面且获准继续后，从准确0.1.5安装副本打开；只选专用合成库。验证新恢复选择器（含同名记录）、逐成员状态、最小/默认/放大窗口、306卡、目录包/五分片双向拖拽与真实传输/主界面/成员截图。旧NAS配置可能启动系统重连，未获准时不打开该配置实例。
2. **NAS A02/A08/A15/A18**：先解决并证明安全发布/隔离能力，再确认真实SMB及专用可写合成根；双方向目录和分片、并发同名冲突、传输中断连/换挂载点/假本地路径、部分清源恢复、隔离NAS删除分别验收。当前本地测试不得替代它们。
3. **系统Trash/TCC A18**：仅在获准的可丢弃夹具上验证系统Trash与应用直接恢复；权限拒绝保留记录。Finder手工放回只能计作原路径核验，不算应用移动恢复。本轮无此实测。
4. **完整回归**：本轮30项与0.1.4历史100项分开。后续如需执行包含永久删除/权限用例的全量suite，按当时明确范围进行，不能把当前selected结果标成all-tests。

## 环境、性能和交付

本机Apple Silicon、macOS27.2，Swift6.4、Xcode27.1，目标macOS14+。无外部依赖；`Dependency.lock.json`锁定工具链记录。仅ad-hoc签名，未Developer ID签名/公证；macOS14运行未实测。本轮小夹具不做性能结论；0.1.4的512MiB缓存I/O数据留在原证据中。新增每成员状态会多写一次本地日志，大规模性能尚未复验。10GbE/雷电/NFS为NOT TESTED。

- App：`dist/ModelShelf.app`；安装ZIP：`dist/ModelShelf-0.1.5-arm64.zip`；源码ZIP：`dist/ModelShelf-0.1.5-source.zip`。
- 最短安装：解压安装ZIP、双击App。当前是未完成验收的开发版；本轮没有实际打开。
- 安全本地测试：`/bin/zsh scripts/test-local-preserving.sh`，只选择本轮允许的suite，保留夹具。
- 构建：`./scripts/build-macos.sh`；真实本地成员退出/恢复：`python3 scripts/member-recovery-acceptance.py`，仅新建小夹具并在发布前暂停。
- 安装ZIP解压、源码SHA、签名及19.10秒独立干净构建PASS，见`evidence/delivery-verification-local-015.json`；后续仅文档/证据更新，18个构建输入与独立构建完全一致。最终全归档CRC/SHA见`dist/DELIVERY_CHECK.json`。
- 当前截图：无。0.1.3和0.1.1真实截图保留各自版本身份。旧App/清单存`dist/releases/0.1.4/`，旧ZIP不覆盖。
