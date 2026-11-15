# 当前逐项验收（0.2.0 开发中）

**尚未完成：17 PASS / 0 FAIL / 6 BLOCKED。** 更新于 2026-11-15。验收定义见 `03_ACCEPTANCE.txt`。

6 个 BLOCKED 项的代码和引擎级验证已完成，缺的都是同一类证据：在真实挂载的 NAS 上通过界面操作，以及真实断开/重连共享。执行环境目前没有辅助功能和屏幕录制权限，无法驱动或截取应用窗口。

| 编号 | 状态 | 本版本情况 | 证据 |
|---|---|---|---|
| A01 | BLOCKED | 本机（macOS 27.0.1，Swift 6.4）按文档构建 App 和安装 ZIP 通过。默认双击启动、首次选目录的流程未验。 | 构建日志见提交记录 |
| A02 | BLOCKED | 配置持久化和重开恢复有单元测试；NAS 多位置的保存、切换、重启恢复有测试。真实挂载根下重开应用、断开后显示未连接、重新挂载识别未验。 | `Tests/…/RemoteLocationTests.swift` |
| A03 | PASS | 沿用 0.1.6 证据；本版真实 NAS 上 5 种包（大文件目录、单 GGUF、五分片、MLX 目录、长名目录）成员清单和大小核对一致。 | `acceptance-status-0.1.6.json`；`nas-ssd-02.json` |
| A04 | PASS | 沿用；本版真实 NAS 上缺片包被拒绝，两侧无变化。 | `nas-ssd-02.json` |
| A05 | PASS | 沿用 0.1.9/0.1.10 证据。本版 NAS 面板新增“切换位置”按钮，尚未截图复核布局。 | `ACCEPTANCE_0.1.10.md` |
| A06 | PASS | 沿用 0.1.10（APFS 上真实鼠标拖拽）。 | `ACCEPTANCE_0.1.10.md` |
| A07 | PASS | 沿用；本版真实 NAS 往返后路径无嵌套，内容、大小、修改时间一致。 | `nas-ssd-02.json` |
| A08 | BLOCKED | 真实挂载共享上双向整包移动、发布、清源通过（生产代码经 Probe）。界面拖拽到 NAS、重连后状态一致未验。 | `nas-ssd-02.json` |
| A09 | PASS | 沿用 0.1.4 证据。 | `acceptance-status-0.1.6.json` |
| A10 | PASS | 沿用。 | 同上 |
| A11 | PASS | 沿用。 | 同上 |
| A12 | PASS | 沿用；本版真实 NAS 上同名目标不合并不覆盖，另有发布时刻竞争的单元测试（独占建目录路径）。 | `nas-ssd-02.json` |
| A13 | PASS | 沿用；本版真实 NAS 上传中暂停、新进程继续完成。 | `nas-ssd-02.json` |
| A14 | PASS | 沿用 0.1.8 证据。 | `cancel-reconnect-0.1.8/summary.json` |
| A15 | BLOCKED | 传输中真实断开共享、挂载点更名、旧路径假目录在本版未验。 | — |
| A16 | PASS | 沿用；本版真实 NAS 上发布中途退出和发布后退出，新进程恢复完成，源在目标完整前未动。 | `nas-ssd-02.json` |
| A17 | PASS | 沿用；本版真实 NAS 作为源，清理 2 个成员后失败，目标保留，重试完成。 | `nas-ssd-02.json` |
| A18 | BLOCKED | 真实 NAS 永久删除只删所选一侧，通过（经 Probe）。界面上的 NAS 删除确认和本地废纸篓在本版未重新操作。 | `nas-ssd-02.json` |
| A19 | PASS | 沿用 0.1.4 证据。 | `acceptance-status-0.1.6.json` |
| A20 | PASS | 沿用；本版修复了上传到 NAS 后修改时间丢失的问题并实测保留。 | `nas-ssd-02.json` |
| A21 | PASS | 沿用 0.1.10（本地 8 GiB）。真实 NAS（SSD 共享、无线）512 MiB：应用复制 28.4 秒，基础复制 24.1 秒，目标校验 14.3 秒。 | `ACCEPTANCE_0.1.10.md`；`nas-ssd-02.json` |
| A22 | PASS | 沿用。 | `acceptance-status-0.1.6.json` |
| A23 | BLOCKED | 取决于以上各项。 | — |
| B01–B03 | NOT TESTED | 按约定不做。 | — |

## 补齐 BLOCKED 项需要的条件

1. 给运行 Claude Code 的终端授予“辅助功能”和“屏幕录制”权限，由我驱动并截图；或者由你按清单手动操作，我核对文件和任务日志。
2. 允许在测试期间卸载并重新挂载 NAS 共享（A02、A15）。
