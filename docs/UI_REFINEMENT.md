# UI 一致性与窗口缩放验收 · 0.1.1

**用户提出的三个 UI 要求已实际验证通过。产品整体尚未完成：A08/A18 FAIL、A15 BLOCKED 保持。** 2026-11-01，本机真实 AppKit 窗口执行，全部模型文件为项目合成夹具，不代表模型推理验证。

App 二进制 SHA-256：`8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b`。构建日志 `evidence/build-ui-layout-0.1.1-repair2.log`。新证据入口 `evidence/UI_LAYOUT_STATUS.json`、`evidence/ui-layout-0.1.1/screenshots.json`。原 0.1.0 产物/截图和失败过程保留版本身份。

## 结果

| 编号 | 状态 | 实际结果与证据 |
|---|---|---|
| UI-01 模型卡尺寸统一 | PASS | 单 GGUF、五分片、MLX、普通包、长名、缺片、选中、复制、暂停/接收状态都为 160 pt 高、12 pt 间距，左右同宽；run-3/02、04、06、21、23、31 截图及 geometry-samples.json |
| UI-02 同类文字对齐/字号 | PASS | 标题 18 pt、元数据 13 pt、日期/状态 12 pt，共享文本起点；标题两行末行省略且 tooltip 保留全名。成员表 12 pt、28 pt 行高，大小右对齐、日期等宽数字，表头/内容各 8 pt 内边距；run-3/07—10、23、31 |
| UI-03 四边和缩放布局 | PASS | 主窗口最小、默认、放大及实际拖边到中间尺寸，成员窗口最小/默认/放大；搜索、左右操作区、任务标题、底部说明可见，正文单独滚动；run-3/02—05、08—10、13 |
| UI-R1 真实操作回归 | PASS | 六成员 MLX 与五分片均双向真实拖拽、独立 SHA-256 一致、源清理、无包名重复嵌套；2 GiB 复制中暂停、继续、取消，源不变，正式目标不存在，自有暂存清理；transfer-regression.json、mlx-forward.json、shards-forward.json、shards-return.json |
| UI-R2 306 卡与成员操作 | PASS | 实际扫描 306 包，最小窗口滚动、搜索第 299 项、成员详情和删除确认后取消。未删除该夹具；run-3/27—29 截图、30-delete-confirm-ax.txt |
| 最终安装归档 | PASS | 当前二进制安装 ZIP 解压、签名/arm64、独立源码构建 17.81 秒、Finder 打开及准确进程路径通过；evidence/delivery-verification-ui-layout-011-final.json、installed-open.json。用户解锁后已补拍实际安装版主界面和六成员详情（run-3/34、35），准确进程身份另有记录 |

证据文件均相对 `evidence/ui-layout-0.1.1/`，除特别列明的全路径。

## 尺寸与实现

| 主窗口外框（pt） | 两侧每张卡（pt） | 触发方式 |
|---|---|---|
| 1200 × 780 | 556 × 160 | 紧凑窗口菜单 |
| 1362 × 902 | 637 × 160 | 真实拖动右下边缘 |
| 1440 × 992 | 676 × 160 | 默认窗口菜单；内容高 960 |
| 2560 × 1320 | 1236 × 160 | macOS 缩放菜单 |

原始截图为 2× 像素，边框像素抽样与布局参数一致；没有生成或修改截图。成员窗口外框验证 720×560、800×712、2560×1320 pt，列宽随空间变化而字号不变。成员窗口的首次拖边尝试未改变大小，run-3/11、12 仅证明最小尺寸；放大使用 13，未把尝试当成成功。

ShelfStyle 集中尺寸、字体和按钮；所有卡片共用 CardView，overlay 滚动条不挤窄单侧。MainWindow 保留 28 pt 主外沿和等宽双栏，任务标题及底部说明固定。TaskRowView 的名称、进度、路径独立排布，操作按固定槽位对齐，已结束任务的详情靠右。MemberDetailsView 使用原生三列表格，内容滚动，底部操作固定。紧凑/默认菜单作用于当前主窗口或成员窗口。

拖拽预览代码改为当前卡片自身 bitmap 快照，使用同一 bounds，实际双向拖拽已通过；工具的应用窗口截图没有捕获系统浮动预览窗口，因此**不宣称浮动预览已由截图独立验证**。这不影响已经实际验证的模型卡尺寸和整包操作结果。

## 真实传输和范围

操作仅在 `.test-data/smb-ui-v1/local` 与 `.test-data/ui-native-v2/target` 两个 APFS 合成目录，**不是 NAS 搬运测试**。六成员和五分片返回原左库。2 GiB 包仍在右侧 APFS 测试目录；暂停后未完成的大文件重传，恢复后在约 860 MB 时取消。源两成员哈希与事前完全相同，临时任务目录不存在。空的 `.modelshelf-incoming` / `.modelshelf-cleanup` 公共父目录正常保留；第一次核对误把空父目录算成残留，原始记录保留并注明更正，不是产品清理失败。

最后恢复左库为五包 APFS 夹具、右库为真实 `/Volumes/Share/ModelShelf-Synthetic-20261101-safety-v2`，右侧真实 SMB 只读取目录，不重新尝试已知不支持的危险操作。无活动任务，无新的 NAS 文件写入。

## 修复与验证边界

run-1 实际发现长标题末尾没有省略号和成员表头内边距不一致；run-2 的直接尾部截断又将标题变成单行。最终依据本机 AppKit SDK 的 `maximumNumberOfLines` / `truncatesLastVisibleLine` 说明使用换行加末行省略，run-3 实际复验通过。run-3/30-delete-confirm.jpg 为工具返回的白色空图，排除视觉证据；AX 记录保留实际确认文本。

最终安装校验发现旧测试进程残留，关闭前确认 16 个完成、4 个取消、无活动任务；随后仅保留从最终 ZIP 解压的安装实例。CUA 在同 bundle ID 的多副本间可能绑定到其他路径，因此单独核对实际进程为 `.test-data/install-check-ui-layout-011-final/ModelShelf.app`。追加截图 32/33 为纯白，重置工具后明确返回锁屏，均不算视觉证据。实际 Finder 打开、主窗口 AX（左右 5/2 包）与单一进程身份已经核对。用户随后解锁并置前，成功补拍完整安装版主界面 34（2880×1984 px）和六成员详情 35（1600×1424 px）；该截图阻塞已解除。当前主界面/传输/成员三图为 34、21、35，都是同一 8c3787… 版本。原 32/33 空白图仍排除，原状态另存 installed-open-before-unlock.json。

扫描、成员身份、Transfer、Deletion、Store、Coordinator 和 C 文件操作的九个文件，与 0.1.0 源码包逐字节相同。此前 43 XCTest、跨卷、故障/重启及 Trash/Finder 恢复结果按原版本保留，本轮没有重跑也没有冒称新测试通过。当前 UI 的窗口、截图和 APFS 操作均为新二进制实际执行。

整体 A 项仍 20 PASS / 2 FAIL / 1 BLOCKED。真实 SMB 的不覆盖发布/清源能力缺口及传输中断连未解决；应用直接恢复 Trash 的 TCC 限制、未公证及未测 10GbE/雷电/NFS 仍有效。详见 ACCEPTANCE_REPORT.md 和 evidence/SMB_LIMITATION.md。
