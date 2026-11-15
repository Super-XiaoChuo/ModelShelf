# 当前逐项验收（0.2.0）

**23 PASS / 0 FAIL / 0 BLOCKED；B01–B03 NOT TESTED（按约定不做）。** 更新于 2026-11-15。验收定义见 `03_ACCEPTANCE.txt`。

“沿用”表示该项逻辑本版未改动，引用 0.1.x 的证据；本版新做的验证在真实 NAS 的 SSD 共享上完成，全部使用合成数据。链路是无线，未测有线或万兆。

| 编号 | 状态 | 本版本情况 | 证据 |
|---|---|---|---|
| A01 | PASS | 本机（macOS 27.0.1，Swift 6.4）按文档构建。从安装 ZIP 解压、默认配置首次启动、通过系统选择框选 Mac 库和 NAS 库，两侧正常列出。干净源码构建和归档核验见 A23。 | `ui-0.2.0/README.md`（截图 01、02） |
| A02 | PASS | 真实挂载的 NAS 上：退出重开恢复两侧目录和暂停任务；共享卸载时显示未连接、离线缓存禁止操作；重新挂载后恢复。NAS 多位置的保存、切换、重启恢复另有单元测试。 | `ui-0.2.0/README.md`（14、21、23）；`RemoteLocationTests.swift` |
| A03 | PASS | 沿用 0.1.6 证据；本版真实 NAS 上 5 种包（大文件目录、单 GGUF、五分片、MLX 目录、长名目录）成员清单和大小核对一致。 | `acceptance-status-0.1.6.json`；`nas-ssd-02.json` |
| A04 | PASS | 沿用；本版真实 NAS 上缺片包被拒绝，两侧无变化。 | `nas-ssd-02.json` |
| A05 | PASS | 沿用 0.1.9/0.1.10 证据。本版 NAS 面板新增“切换位置”按钮和标题里的位置名，真实窗口截图中布局正常、卡片尺寸一致。 | `ACCEPTANCE_0.1.10.md`；`ui-0.2.0/` |
| A06 | PASS | 沿用 0.1.10（APFS 上真实鼠标拖拽）。 | `ACCEPTANCE_0.1.10.md` |
| A07 | PASS | 沿用；本版真实 NAS 往返后路径无嵌套，内容、大小、修改时间一致。 | `nas-ssd-02.json` |
| A08 | PASS | 真实挂载共享上双向整包移动、发布、清源通过（引擎经 Probe 20 项）。界面鼠标拖拽 Mac→NAS（五分片、MLX 目录、1 GiB）和 NAS→Mac 完成，目标哈希、大小、修改时间独立核对一致；断开重连后任务和两侧状态一致。 | `nas-ssd-02.json`；`ui-0.2.0/README.md`（06、07、16） |
| A09 | PASS | 沿用 0.1.4 证据。 | `acceptance-status-0.1.6.json` |
| A10 | PASS | 沿用。 | 同上 |
| A11 | PASS | 沿用。 | 同上 |
| A12 | PASS | 沿用；本版真实 NAS 上同名目标不合并不覆盖，另有发布时刻竞争的单元测试（独占建目录路径）。 | `nas-ssd-02.json` |
| A13 | PASS | 沿用；本版真实 NAS 上传中暂停、新进程继续完成。 | `nas-ssd-02.json` |
| A14 | PASS | 沿用 0.1.8 证据。 | `cancel-reconnect-0.1.8/summary.json` |
| A15 | PASS | 真实 NAS：传输中强制卸载，任务失败可重试、源完整；同一共享换挂载点后重试被拒、重新选择后识别为同一库并续传完成；原路径换成本地假目录时显示未连接、拒绝操作、无写入。假目录场景在自定义挂载点上做（普通用户不能在 `/Volumes` 下建目录）。 | `ui-0.2.0/README.md`（09、11、13、30、31） |
| A16 | PASS | 沿用；本版真实 NAS 上发布中途退出和发布后退出，新进程恢复完成，源在目标完整前未动。 | `nas-ssd-02.json` |
| A17 | PASS | 沿用；本版真实 NAS 作为源，清理 2 个成员后失败，目标保留，重试完成。 | `nas-ssd-02.json` |
| A18 | PASS | 界面上 NAS 永久删除（确认框后）只删所选包；Mac 侧删除进入系统废纸篓。引擎级真实 NAS 删除见 Probe 结果。从废纸篓放回由用户在访达操作。 | `ui-0.2.0/README.md`（18、19、20）；`nas-ssd-02.json` |
| A19 | PASS | 沿用 0.1.4 证据。 | `acceptance-status-0.1.6.json` |
| A20 | PASS | 沿用；本版修复了上传到 NAS 后修改时间丢失的问题并实测保留。 | `nas-ssd-02.json` |
| A21 | PASS | 沿用 0.1.10（本地 8 GiB）。真实 NAS（SSD 共享、无线）512 MiB：应用复制 28.4 秒，基础复制 24.1 秒，目标校验 14.3 秒。 | `ACCEPTANCE_0.1.10.md`；`nas-ssd-02.json` |
| A22 | PASS | 沿用。 | `acceptance-status-0.1.6.json` |
| A23 | PASS | A01–A22 全部 PASS；0.2.0 安装包和源码包的归档核验、离线干净构建、签名与许可检查通过；单元测试 150 项全过。 | `delivery-verification-020-final.json` |
| B01–B03 | NOT TESTED | 按约定不做。 | — |
