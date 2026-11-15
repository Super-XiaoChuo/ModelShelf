# 0.1.8 原生鼠标复验补证 · 2026-11-15

**尚未完成。** 用户确认解锁并置前后，五分片双向鼠标搬运及独立文件核验通过；发现详情表头跨缩放字体变化，已最小修复到独立候选并完成AppKit渲染回归。主窗口和详情连续双轴缩放、MLX 双向鼠标搬运仍受桌面控制工具阻塞。仅项目内合成 APFS 数据，没有访问真实 NAS、系统共享、默认配置或已有模型。

## 绑定的安装版

实际运行 `.test-data/install-check-ui-018-final/ModelShelf.app` 0.1.8，执行文件 SHA-256 `6f44c91a1bb10903ae1dc375ba562006c5c5a3f5e2de7053a45847a7b4c53570`。原 PID 25426 正常退出后，以相同隔离参数启动 PID 50296，见 `evidence/ui-mouse-0.1.8-resumed/relaunch.json`。

根为 `.test-data/ui-mouse-v017/run-ae2f42989a3e4a658b5f2bb5bbd3c1d1`，显式 `--state …/state --local …/local --remote …/remote --ui-input-evidence`。原始 316 个成员、6583 字节，左 305 包、右 1 包。“NAS”栏指本地 APFS 合成目录，不能算 NAS 实测。当前工作树另有离线取消修复，本次运行的旧 0.1.8 不含该修复；旧包没有覆盖。

## 实测子项

|子项|状态|观察|
|---|---|---|
|实际安装版主界面、成员详情可见|PASS|取得原生屏幕截图，实际扫描 306 包，MLX 详情列出 6 成员。|
|五分片标题起点双向鼠标搬运|PASS|两次原生 drop_accepted 目标为 1/0，两次 drag_session_end operation=16，对应两个 completed/published 任务，各 cleaned=5。|
|五分片文件与最终路径|PASS|五片 size/SHA-256/mtime 一致，其他 311 成员不变；出站 remote/02-Q4-模型.gguf/<原片名>，回程 local/02-Q4-模型.gguf/<原片名>，没有重复包名嵌套。原散片回程放入一层包目录是预期行为。|
|主窗口默认/紧凑稳定卡片布局|PASS|外框1440×992及1200×780 pt，各稳定 audit 为6167项、0失败；306卡高160 pt，宽分别676/556 pt。紧凑尺寸来自菜单，不是连续鼠标缩放。|
|详情一次原生横向尺寸改变|PASS|外框800×712→850×712 pt；实际live_resize=true及结束通知，原50项检查无失败。|
|详情表头跨缩放字体恒定|FAIL|初始12pt semibold，拖宽后11pt regular。三列彼此相同，数据单元格均12pt，但旧审计没有检查表头的固定字号/字重；不能用50项绿灯掩盖此问题。|
|后续详情角落/底边拖动|NOT TESTED|鼠标事件到达，但尺寸未改变；两个结束通知及截图文件名不代表成功缩放。|
|主窗口/详情连续双轴缩放|BLOCKED|未完成整个尺寸区间的原生鼠标验证，最终工具返回noWindowsAvailable/cgWindowNotFound。|
|MLX双向；图标/正文/留白拖拽起点|BLOCKED|后续MLX输入前返回noWindowsAvailable，没有对应任务。|
|独立同侧及缺片拖放场景|NOT TESTED|回程过程出现一次同侧拒绝且没有额外job，但未执行完整独立场景。|

CUA `drag` 返回后仍有系统拖拽预览，又在目标坐标执行鼠标点击后完成了原生拖放。保留两个输入步骤；没有调用移动按钮、菜单搬运或后端入口。不宣称一次工具调用就完成正常连续手势。

## 证据索引

目录 `evidence/ui-mouse-0.1.8-resumed/`：

- `baseline.json`、`checkpoint-shards-outbound.json`、`final-files-and-jobs.json`：前、中、后独立文件和任务核验。
- `native-drag-verification.json`：原生输入、拖放、布局和字体观察；`native-logs/`、`jobs/`是固定快照，`snapshot-hashes.json`列出哈希。
- `01-main-default.png`、`07-main-compact-setup.png`：实际默认/紧凑主界面；后者通过菜单设定。
- `03-members-default.png`、`04-members-mouse-resize.png`：详情默认与真实横向拖宽结果。
- `05-members-wide.png`、`06-members-height-shrink.png`：尺寸未变的失败尝试，排除成功统计。
- `10-relaunched-shards-drag.png`、`11-main-drag-state.png`：尚未释放的拖拽预览。
- `12-shards-release.png`、`13-shards-return.png`：双向任务完成截图。
- `operations.json`是部分实时操作记录；未写入的失败调用在此文补充，不作为完整输入追踪。

## 阻塞边界

主窗口初期可AX/截图，但坐标输入失败；成员详情可以接收鼠标。重开同一安装版后完成五分片往返，下一次MLX输入再次失败。应用清单仍报告ModelShelf运行，AX和准确安装路径重绑定返回cgWindowNotFound。bundle ID还对应多个历史副本，不能不加区分地启动。工具错误不证明再次锁屏或应用崩溃；不修改系统设置、不反复要求解锁。

下一步在可操作完整窗口中验证修复候选，补MLX往返、其余起点/同侧/缺片及两个窗口连续横纵缩放。无需重跑已通过五分片或无关后端场景。A05/A06全项仍未通过，A08/A15/A18不变。

## 表头修复与独立候选

`MemberDetailsView.swift` 的 `MemberHeaderCell.font` setter 将所有后续字体写入固定到真实底层 `super.font = 12pt semibold`；getter仍读取真实底层值，没有只改变测量结果。`UIEvidence.swift` 对三个表头逐列检查字号/字重，并在实际cacheDisplay之后再检查一遍，保留绘制前后两份测量。

独立scratch构建首次26.41秒、补绘制后断言后6.17秒，均exit0。构建日志保留sandbox-exec/deprecated build-system警告，不把警告隐去。候选：`.test-data/header-font-candidate/f68c1d023494473bb69bed62a05e50eb/ModelShelf.app`，bundle标签`0.1.9-dev`，执行文件SHA-256 `ddb8f14535536cc22d81032af918905182a65227550ff222e1419983baab7394`。这不是新的正式发布包，源码About文字/打包版本尚未升级；旧dist产物未改。候选也包含此前工作树离线取消修复，但本次没有重新跑后端验收。

实际AppKit渲染根 `.test-data/ui-v017/run-empty-1659856f5c6d4c1c88153739e21c3179`：306卡、三档主界面与三档详情共6图、18,699检查、0失败；合成原成员不变。三个表头在各尺寸绘制前后均12pt半粗。`header-font-verification.json`为独立复核，`header-font-render-postrender.log`、`header-font-candidate-f68c1d023494473bb69bed62a05e50eb.json`记录二进制、源码和runner绑定。这是AppKit视图渲染，不是屏幕截图或鼠标复验。

首次受限执行在`RegisterApplication → NSApplication init`阶段SIGABRT（-6），尚未进入产品视图逻辑；失败root `run-empty-7660115da6f64de7b41d4349b4e4619e`及日志保留。随后通过已授权的正常应用执行环境完成上述渲染，不修改任何系统安全设置。

为了验证修复后的原生鼠标，另建小型合成根并启动候选PID59765；准确路径CUA绑定立即返回cgWindowNotFound。零原生鼠标输入、零任务、19个成员完全不变；仅结束该新测试进程，旧0.1.8进程不动。见`header-font-native-launch.json`、`header-font-native-blocked.json`。没有继续无限重试或再要求用户解锁。

最终机器索引为 `evidence/ui-mouse-0.1.8-resumed/summary.json`，记录16张图的尺寸/哈希和版本。修复候选6张渲染原图及报告另按字节复制到该目录的 `header-font-render/`，保留原始根。三档主界面分别是 `main-minimum-appkit-view.png`、`main-default-appkit-view.png`、`main-wide-appkit-view.png`；详情对应 `members-minimum-appkit-view.png`、`members-default-appkit-view.png`、`members-wide-appkit-view.png`。这些图不标为原生屏幕截图。
