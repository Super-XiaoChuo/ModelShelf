# 0.1.10 逐项验收

**尚未完成：17 PASS / 2 FAIL / 4 BLOCKED。** 以下是23项必需验收状态，包含明确沿用的历史结果，不是本轮测试执行数量。B01—B03仍NOT TESTED。

本轮补齐A06剩余原生拖拽场景和A21大文件交互；真实运行发现两处清源UI错误并修复。所有主动搬运仅限项目合成APFS目录；0.1.9、第一/第二0.1.10-dev候选与正式0.1.10执行文件分别绑定。详见[A06/A21实测报告](A06_A21_0.1.10.md)及[交付说明](DELIVERY_0.1.10.md)。旧MLX、五分片、连续缩放和协议套件未重跑。

事故披露：CUA退出后查询曾无参数重开旧安装副本，已停止；只读本地状态审计未观察到新增任务/持久修改，但不能排除读取默认配置或扫描旧目录。此事件不是隔离证明或默认配置验收；具体记录见实测报告。

|编号|状态|观察与范围|证据（相对evidence/）|
|---|---|---|---|
|A01|BLOCKED|0.1.10 arm64 App与ZIP构建、ad-hoc验证、29.89秒独立源码干净构建和安装副本主窗/6成员详情实际截图通过；启动显式绑定新合成根。默认双击配置流程仍未验。无参数意外启动不能算默认配置验收，事故已披露。|`delivery-verification-ui-010-final.json`；`ui-a06-a21-0.1.9/build-release-0.1.10.json`；`ui-a06-a21-0.1.9/installed-010-desktop-verification.json`；`ui-a06-a21-0.1.9/21-installed-010-main.jpg`；`ui-a06-a21-0.1.9/22-installed-010-members.jpg`；`ui-a06-a21-0.1.9/cua-quit-relaunch-incident.json`|
|A02|BLOCKED|沿用原版本证据范围；本轮未重跑。新配置/真实新进程重连/GUID更换拒绝通过；实际挂载SMB根重开、系统挂载点变更未测。|`acceptance-status-0.1.6.json`|
|A03|PASS|沿用原版本证据范围；本轮未重跑。真实SMB单GGUF、五分片、MLX完整目录和普通包双向通过，含空目录/附属文件；APFS其他识别边界沿用原证据。|`acceptance-status-0.1.6.json`|
|A04|PASS|沿用原版本证据范围；本轮未重跑。真实最小有效GGUF缺片阻断、零发布；索引缺失/越界的完整覆盖沿用0.1.4。|`acceptance-status-0.1.6.json`|
|A05|PASS|候选主窗11个原生live_resize样本1440×992→1200×780→1521×983，306卡每样本同高160，结束6211项0失败；详情88个原生样本宽720–929/高594–798，双轴增减，结束53项及独立69项0失败，表头前后12pt半粗、文字/列宽/四边稳定。三档6张AppKit渲染18699项0失败，明确不是屏幕截图；中间样本仅尺寸，不能宣称每帧完整字体审计或手动到达详情最小高度560。普通/选中/传输/错误状态的其余历史范围沿用前版，不冒充本轮重跑；旧0.1.8字体FAIL不改写。 正式0.1.9解压安装版另补默认主窗1440×992/详情800×712原生截图及6211/53项零失败审计；没有把候选连续缩放写成正式安装版重新执行。 本轮candidate2暂停记录卡、恢复状态和详情默认窗口实拍通过：303显示卡同为676×160，原日期/字号/对齐布局审计无失败。未重复连续缩放。 正式0.1.10解压安装副本另补2张实际截图，主窗2卡同尺寸、详情6成员，未重跑缩放。|`ui-native-0.1.9/manual-resize-verification.json`；`ui-native-0.1.9/member-manual-resize-verification.json`；`ui-mouse-0.1.8-resumed/header-font-verification.json`；`ui-mouse-0.1.8-resumed/header-font-render/ui-evidence.json`；`acceptance-status-0.1.7.json`；`ui-native-0.1.9/installed-desktop-verification.json`；`ui-native-0.1.9/15-installed-main.jpg`；`ui-native-0.1.9/16-installed-members.jpg`；`ui-a06-a21-0.1.9/candidate2-ui-verification.json`；`ui-a06-a21-0.1.9/installed-010-desktop-verification.json`|
|A06|PASS|新增图标/正文/留白真实鼠标整包搬运及同侧/缺片阻断，42项独立核验无失败；316成员精确变换，4移动、312未变，3任务completed/published/cleaned1/2/1。落在目标卡不嵌套；拒绝后零任务和文件变化。结合已绑定的历史标题、五分片和MLX往返关闭剩余范围。|`ui-native-0.1.9/mlx-outbound-check.json`；`ui-native-0.1.9/mlx-roundtrip-check.json`；`ui-mouse-0.1.8-resumed/final-files-and-jobs.json`；`ui-mouse-0.1.8-resumed/native-drag-verification.json`；`ui-a06-a21-0.1.9/a06-verification.json`；`ui-a06-a21-0.1.9/a06-results.md`|
|A07|PASS|沿用原版本证据范围；本轮未重跑。本版真实SMB协议双向复制、hash、无重复嵌套通过；同一Mac回环不冒充不同物理设备，跨APFS卷仍引用0.1.4证据。|`acceptance-status-0.1.6.json`|
|A08|FAIL|沿用原版本证据范围；本轮未重跑。生产SMB后端/身份/恢复已接入，20个真实隔离回环场景PASS。仅modelshelf-isolated-v3身份profile资格化；普通挂载NAS的ENOTSUP与通用NAS兼容性缺口仍未关闭。|`acceptance-status-0.1.6.json`|
|A09|PASS|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。空间不足、注入I/O、实际文件权限失败；逐项核对源和目标状态。|`acceptance-status-0.1.6.json`|
|A10|PASS|沿用原版本证据范围；本轮未重跑。真实SMB发布前保持inode/size/mtime不变篡改临时成员，SHA-256拦截，源完整、零发布。|`acceptance-status-0.1.6.json`|
|A11|PASS|沿用原版本证据范围；本轮未重跑。复制期间源同inode/size/mtime内容变化触发sourceChanged、零发布；清理时源内容变化保留两端。其余APFS额外文件/链接边界沿用旧证据。|`acceptance-status-0.1.6.json`|
|A12|PASS|沿用原版本证据范围；本轮未重跑。两个独立生产进程实际竞争同一目标，仅一方完成，另一方明确拒绝且源保留；预存冲突也不覆盖不合并。|`acceptance-status-0.1.6.json`|
|A13|PASS|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：新增第二成员中断测试：首个完成成员重新哈希后复用，未完成成员从零重传。真实Probe退出99/新进程恢复后在发布前暂停，源完整；GUI暂停和成功清源沿用0.1.4历史范围。|`acceptance-status-0.1.6.json`|
|A14|PASS|旧发布前取消/UNKNOWN拒绝范围保留。新增有界真实127.0.0.1 SMB补证1项：第二成员写到65536/524288字节断socket，离线取消持久化，新进程核对同GUID/卷/根后refresh/schedule没有新WRITE/create/rename/disposition，不自动重搬。修复无发布意图却被离线误写UNKNOWN的问题；显式重试仅1次暂存disposition被拒，成功删除/发布0、源与暂存完整。该组合已在独立scratch通过，本轮UI会话未重跑；不等于全部取消矩阵或成功临时清理复验。|`acceptance-status-0.1.6.json`；`cancel-reconnect-0.1.8/summary.json`；`cancel-reconnect-0.1.8/independent-review.json`|
|A15|BLOCKED|历史真实socket断连、延迟提交、同端口服务重启、新GUID/身份失效证据保留；另有离线取消后新进程同身份重连不自动重搬的1项补证。本轮未重跑后端。实际系统挂载更名/旧路径假目录及真实NAS断连仍未验证，缺口未关闭。|`acceptance-status-0.1.6.json`；`cancel-reconnect-0.1.8/summary.json`|
|A16|PASS|沿用原版本证据范围；本轮未重跑。真实进程在发布后日志前退出87，新的Coordinator/Probe只读核对到cleanupPending，再明确继续清源，无重复发布。|`acceptance-status-0.1.6.json`|
|A17|PASS|沿用原版本证据范围；本轮未重跑。真实SMB清理拒绝、已删1成员后进程退出恢复通过；同长度目标损坏/源变化均停止继续清源。|`acceptance-status-0.1.6.json`|
|A18|FAIL|沿用原版本证据范围；本轮未重跑。direct-SMB独立手动删除/恢复未接入并明确禁用，防虚拟路径进入POSIX。NAS永久删除和系统Trash/TCC缺口仍FAIL。|`acceptance-status-0.1.6.json`|
|A19|PASS|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。中文/空格路径、重叠根、外链接、共享缓存和索引越界阻止危险操作。|`acceptance-status-0.1.6.json`|
|A20|PASS|沿用原版本证据范围；本轮未重跑。真实FS空间、成员大小/mtime读取通过，未知总容量显示未提供；新SMB路径修改时间保留有限制。旧APFS日期/搜索PASS范围保留。|`acceptance-status-0.1.6.json`|
|A21|PASS|实际8GiB文件/4成员、300辅助卡。复制中滚动/搜索/源成员详情/暂停真实完成，2.58GB未发布暂停后从头重传；修复恢复清源误显排队、原整包卡误显0成员两处展示缺陷并真实复验。最终331项文件检查无失败，306成员hash/size/mtime一致。RSS峰值544.125MiB，基础复制9.327秒，完整恢复复制6.133秒，累计校验31.691秒含多次恢复重验。单机APFS热缓存，不是NAS/带宽/推理验证，单一大小不证明所有规模内存曲线。|`ui-a06-a21-0.1.9/first-run-review.json`；`ui-a06-a21-0.1.9/candidate-interaction-review.json`；`ui-a06-a21-0.1.9/candidate2-ui-verification.json`；`ui-a06-a21-0.1.9/a21-final-candidate-files.json`；`ui-a06-a21-0.1.9/a21-cleanup-display-focused.json`；`ui-a06-a21-0.1.9/a21-cleanup-manifest-focused.json`|
|A22|PASS|历史配置/journal/newprocess/Coordinator恢复范围保留，本轮未重跑完整项目。清源暂停3/4后新候选重开、显式继续并完成，文件最终正确。另有一次CUA退出后查询无参数重开事故：默认状态无新增写入观察，但不能排除读默认配置/旧目录；不把此事故算持久化PASS证据。|`acceptance-status-0.1.6.json`；`ui-a06-a21-0.1.9/candidate2-launch.json`；`ui-a06-a21-0.1.9/default-state-local-audit.json`|
|A23|BLOCKED|0.1.10正式App/安装ZIP/完整源码及证据已交付；独立解压源码29.89秒构建、签名、安装副本实际主窗/详情通过。归档完整性见dist/DELIVERY_CHECK.json，最终归档只补报告/证据，132项构建输入与独立构建一致。整体仍有A01/A02/A08/A15/A18缺口，不能以交付子项通过声称完成。|`ui-a06-a21-0.1.9/release-source-binding-0.1.10.json`；`delivery-verification-ui-010-final.json`；`ui-a06-a21-0.1.9/installed-010-desktop-verification.json`；`FINAL_EVIDENCE.json`|
|B01|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实10GbE链路实测|`acceptance-status-0.1.6.json`|
|B02|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实雷电链路/卷实测|`acceptance-status-0.1.6.json`|
|B03|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。NFS及其他挂载协议未测试|`acceptance-status-0.1.6.json`|

A08通用真实挂载NAS兼容、A15实际挂载/断连、A18独立删除恢复缺口没有因UI通过而关闭。当前授权仍禁止主动连接真实NAS、系统共享或已有模型。
