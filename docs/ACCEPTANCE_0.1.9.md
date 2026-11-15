# 0.1.9 逐项验收

**尚未完成：15 PASS / 2 FAIL / 6 BLOCKED。** 此表将候选原生UI补证与正式安装验收分开；统计是23项验收状态，不是本轮重跑测试数。

本次实际运行的是0.1.9-dev候选，执行文件SHA-256 `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`，PID65828。只用项目内合成APFS目录；没有访问真实NAS、系统共享或已有模型。单实例运行缓解cgWindowNotFound，不宣称已永久查明工具根因。

主窗与详情的连续缩放来自用户接管后的原生鼠标日志，先前CUA尺寸未变化的尝试仍保留、不计成功。MLX搬运来自CUA鼠标拖放；旧0.1.8五分片证据保留原二进制身份。正式0.1.9安装包已解压并以显式合成参数实际打开，App SHA-256 `af5c20dd07030867dbece19e4af044ed7d64ba4f6549c3431ac6837873381265`、PID84424，主窗/详情默认尺寸实拍与审计通过；候选连续缩放未冒充正式版重跑。默认双击配置及完整产品缺口仍在，A01/A23保持BLOCKED。

|编号|状态|观察与范围|证据（相对evidence/）|
|---|---|---|---|
|A01|BLOCKED|正式0.1.9安装ZIP解压、arm64与签名核对、独立源码干净构建28.0697秒通过；确切安装副本PID84424、App SHA-256 af5c20dd07030867dbece19e4af044ed7d64ba4f6549c3431ac6837873381265，以显式合成参数打开，CUA主界面/详情实拍及6211/53项原生审计无失败，316原成员不变。默认双击配置流程未触及，避免读取旧NAS配置；该剩余范围使A01保持BLOCKED。|`delivery-verification-ui-019-final.json`；`ui-native-0.1.9/installed-desktop-verification.json`；`ui-native-0.1.9/15-installed-main.jpg`；`ui-native-0.1.9/16-installed-members.jpg`|
|A02|BLOCKED|沿用原版本证据范围；本轮未重跑。新配置/真实新进程重连/GUID更换拒绝通过；实际挂载SMB根重开、系统挂载点变更未测。|`acceptance-status-0.1.6.json`|
|A03|PASS|沿用原版本证据范围；本轮未重跑。真实SMB单GGUF、五分片、MLX完整目录和普通包双向通过，含空目录/附属文件；APFS其他识别边界沿用原证据。|`acceptance-status-0.1.6.json`|
|A04|PASS|沿用原版本证据范围；本轮未重跑。真实最小有效GGUF缺片阻断、零发布；索引缺失/越界的完整覆盖沿用0.1.4。|`acceptance-status-0.1.6.json`|
|A05|PASS|候选主窗11个原生live_resize样本1440×992→1200×780→1521×983，306卡每样本同高160，结束6211项0失败；详情88个原生样本宽720–929/高594–798，双轴增减，结束53项及独立69项0失败，表头前后12pt半粗、文字/列宽/四边稳定。三档6张AppKit渲染18699项0失败，明确不是屏幕截图；中间样本仅尺寸，不能宣称每帧完整字体审计或手动到达详情最小高度560。普通/选中/传输/错误状态的其余历史范围沿用前版，不冒充本轮重跑；旧0.1.8字体FAIL不改写。 正式0.1.9解压安装版另补默认主窗1440×992/详情800×712原生截图及6211/53项零失败审计；没有把候选连续缩放写成正式安装版重新执行。|`ui-native-0.1.9/manual-resize-verification.json`；`ui-native-0.1.9/member-manual-resize-verification.json`；`ui-mouse-0.1.8-resumed/header-font-verification.json`；`ui-mouse-0.1.8-resumed/header-font-render/ui-evidence.json`；`acceptance-status-0.1.7.json`；`ui-native-0.1.9/installed-desktop-verification.json`；`ui-native-0.1.9/15-installed-main.jpg`；`ui-native-0.1.9/16-installed-members.jpg`|
|A06|BLOCKED|候选MLX六成员真实鼠标双向搬运PASS，两任务completed/published/cleaned6，316成员路径/size/SHA/mtime恢复原样，目标无嵌套；0.1.8五分片标题起点往返已PASS，各cleaned5、311无关成员不变。两版证据独立绑定；同侧/缺片的独立完整拖放场景及图标/正文/留白起点仍未补，不因两条成功链路将整项改PASS。|`ui-native-0.1.9/mlx-outbound-check.json`；`ui-native-0.1.9/mlx-roundtrip-check.json`；`ui-mouse-0.1.8-resumed/final-files-and-jobs.json`；`ui-mouse-0.1.8-resumed/native-drag-verification.json`|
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
|A21|BLOCKED|候选实际306卡、MLX鼠标往返、主窗和详情连续缩放已核对；完整持续交互及大文件传输中搜索/详情/暂停的本版本响应验收仍缺，未新增带宽或性能宣传。|`ui-native-0.1.9/manual-resize-verification.json`；`ui-native-0.1.9/member-manual-resize-verification.json`；`ui-native-0.1.9/mlx-roundtrip-check.json`|
|A22|PASS|沿用原版本证据范围；本轮未重跑。真实journal/newprocess/Coordinator重启、UNKNOWN及逐成员删除意图通过。没有读取默认配置或将密码写入任务日志。|`acceptance-status-0.1.6.json`|
|A23|BLOCKED|正式0.1.9安装ZIP/源码ZIP已有提取、完整源码与依赖哈希、签名和28.0697秒独立干净构建证明；安装副本已显式合成启动并取得两张实际截图。最终证据归档同步由主任务完成；默认双击配置、A06未补场景及A08/A15/A18/A21等完整产品缺口继续保留，整体交付仍BLOCKED，不能仅凭归档/安装子项通过称为完成。|`delivery-verification-ui-019-final.json`；`ui-native-0.1.9/installed-desktop-verification.json`；`ui-native-0.1.9/manual-resize-verification.json`；`ui-native-0.1.9/member-manual-resize-verification.json`|
|B01|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实10GbE链路实测|`acceptance-status-0.1.6.json`|
|B02|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。无真实雷电链路/卷实测|`acceptance-status-0.1.6.json`|
|B03|NOT TESTED|沿用原版本证据范围；本轮未重跑。历史范围保留，本版未重跑完整项目：沿用明确标注的0.1.4证据，本轮未重跑该完整验收。NFS及其他挂载协议未测试|`acceptance-status-0.1.6.json`|

A08、A15、A18没有因UI进展而关闭。本轮未重新运行旧20项SMB场景；A14引用的是先前新增的1个真实回环取消重连组合及其最小修复证据，不把多阶段进程重复计数，也不把成功保留数据写成已成功清理临时数据。

其余PASS均保留明确历史范围；不同版本、真实协议、APFS目录、屏幕截图、AppKit渲染和原生鼠标输入不互相冒名。硬件附加项B01—B03保持NOT TESTED。

机器状态见 [acceptance-status-0.1.9.json](../evidence/acceptance-status-0.1.9.json)。旧版边界见 [ACCEPTANCE_0.1.8.md](ACCEPTANCE_0.1.8.md)，字体缺陷和修复渲染见 [UI_MOUSE_0.1.8_RESUMED.md](UI_MOUSE_0.1.8_RESUMED.md)。
