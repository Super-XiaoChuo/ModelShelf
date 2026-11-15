# ModelShelf 0.1.1 当前验收与交付

**尚未完成。必需项：20 PASS / 2 FAIL / 1 BLOCKED。** 用户的 UI 三项要求与新增 APFS 操作回归通过；实际 NAS 双向搬运 A08、永久删除 A18 失败，传输中断连 A15 受阻。

2026-11-01，Apple Silicon Mac、macOS 27.2 (26B5091g)、Xcode 27.1、Swift 6.4。App arm64、最低声明 macOS 14（只实测本机系统）。零第三方依赖，ad-hoc 签名，未 Developer ID 签名/公证。

当前 App SHA-256：`8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b`。

## 证据沿用规则

0.1.1 只改原生 UI、版本及文档。核心、队列协调与 C 文件操作九个文件与 0.1.0 源码包逐字节相同；原 43 XCTest、真实跨卷、进程故障与强退恢复证据保留原版本，本轮未重新执行。下表逐项区分新增运行验证；完整原始观察及证据列表见 [0.1.0 基线](ACCEPTANCE_REPORT.md) 和 `evidence/acceptance-status-0.1.1.json`。PASS 不表示本轮重新执行了该项全部历史测试。

## 逐项结果

| 编号 | 状态 | 0.1.1 新增验证或沿用范围 |
|---|---|---|
| A01 | PASS | 最终 0.1.1 安装 ZIP 解压、arm64/ad-hoc 检查、17.81 秒干净源码构建、Finder 打开和单一进程路径核对通过。 |
| A02 | PASS | 重开最终安装版保留左右库，实际扫描本地 5 包和 SMB 2 包；本轮 SMB 只读。 |
| A03 | PASS | 六成员 MLX 和五分片双向 APFS 拖拽后逐成员独立 hash 一致；原生成员表列出完整清单。 |
| A04 | PASS | 实际缺片卡显示明确错误且维持统一尺寸；未重跑未变核心拒绝路径测试。 |
| A05 | PASS | UI-01/02/03 全 PASS：所有模型卡 160 pt，同窗左右等宽；统一字体/对齐，主窗四尺寸、成员窗三尺寸。 |
| A06 | PASS | 当前二进制六成员 MLX 和五 GGUF 分片均实际 UI 双向移动，完整 hash、源清理、无重复包名嵌套；仅 APFS。 |
| A07 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A08 | FAIL | 本轮未重跑；原状态与剩余条件保持。 |
| A09 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A10 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A11 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A12 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A13 | PASS | 实际 2 GiB 复制中暂停、继续；未完成大文件重新复制；窗口和任务按钮布局通过。 |
| A14 | PASS | 实际继续后约 860 MB 时取消，两源文件 hash 不变、正式目标不存在、任务自有暂存清除。 |
| A15 | BLOCKED | 本轮未重跑；原状态与剩余条件保持。 |
| A16 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A17 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A18 | FAIL | 新增 306 包界面中的删除确认后取消，未删除该夹具。原 NAS 删除 FAIL 和直接 Trash 恢复 TCC 限制均保持。 |
| A19 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A20 | PASS | 306 卡实际滚动/搜索第 299 项、成员详情；最终安装版读实库容量。 |
| A21 | PASS | 306 卡交互和 2 GiB 复制中的暂停/继续/取消实际执行；性能数值仍沿用未变引擎基线，未声称 NAS 或硬件带宽实测。 |
| A22 | PASS | 本轮未重跑；原状态与剩余条件保持。 |
| A23 | PASS | 当前 App/安装包/源码、构建、真实三图与逐项版本化证据齐备；安装版主界面/成员详情 34/35 已补拍通过，旧空白 32/33 保留并排除。 |
| B01 | NOT TESTED | 本轮未重跑；原状态与剩余条件保持。 |
| B02 | NOT TESTED | 本轮未重跑；原状态与剩余条件保持。 |
| B03 | NOT TESTED | 本轮未重跑；原状态与剩余条件保持。 |

## 当前交付与最短使用

- 应用：`dist/ModelShelf.app`；安装：`dist/ModelShelf-0.1.1-arm64.zip`；完整源码/依赖记录/脚本/证据：`dist/ModelShelf-0.1.1-source.zip`。
- 解压安装 ZIP，将 App 放入自己的应用程序目录并双击；选择左右库，先核对成员再拖整卡。当前 my-nas 的 SMB 只能浏览/扫描，安全能力预检会拒绝移动和永久删除。
- 在项目独立安装目录解压并通过 Finder 打开，当前唯一运行实例为 `.test-data/install-check-ui-layout-011-final/ModelShelf.app`；未安装到 `/Applications`。安装打开由实际主窗口 AX、准确进程路径与 ZIP 二进制一致性证明。
- 源码 ZIP 已独立干净构建 17.81 秒通过，最后仅补文档和证据，18 个构建输入仍逐项一致。记录在 `evidence/delivery-verification-ui-layout-011-final.json`、`evidence/ui-layout-0.1.1/installed-open.json` 和 `dist/DELIVERY_CHECK.json`。

## 实际运行截图

- 最终安装版主界面：`evidence/ui-layout-0.1.1/run-3/34-installed-main-after-unlock.jpg`。
- 真实传输：`evidence/ui-layout-0.1.1/run-3/21-transfer-copying.jpg`，2 GiB APFS 合成夹具，非 NAS。
- 最终安装版六成员详情：`evidence/ui-layout-0.1.1/run-3/35-installed-members-after-unlock.jpg`。
- 全部尺寸、长名、缺片、306 卡和暂停状态见 [UI_REFINEMENT.md](UI_REFINEMENT.md)。图像为未编辑原生截图，SHA 与有效性见 `evidence/ui-layout-0.1.1/screenshots.json`。
- 追加安装截图 32/33 是空白图，工具随后明确报告锁屏，原失败记录保留并排除。用户解锁后已成功补拍 34/35，当前截图状态 PASS；准确运行路径和哈希见 `evidence/ui-layout-0.1.1/installed-process-after-unlock.json`。

## 性能、限制与下一步

性能保留未变引擎的基线：2 GiB 内置 APFS 热缓存，复制 2.088 秒、累计复验 4.501 秒、总计 6.962 秒、Probe 峰值 RSS 约 16 MiB；详见基线报告和 `evidence/performance-final-v4.json`。没有成功 NAS 吞吐数据，未测 10GbE、雷电或 NFS，不代表真实模型推理。

SMB 文件/目录不覆盖改名实测 errno 45（ENOTSUP）；不允许退化成先检查不存在再普通 rename。下个必要条件是验证满足原不覆盖发布和安全清源合同的真实 SMB 接口，再完成 A08/A15/A18；见 `evidence/SMB_LIMITATION.md`。用户的登录和解锁不是该兼容性缺口的修复方法。应用直接恢复废纸篓另受 TCC 限制，三份合成条目已实际通过 Finder 恢复；没有修改系统安全设置。

没有删除用户真实模型、公开发布、购买、发消息或新增提醒。NAS 留存的合成文件范围及继续执行位置见 NEXT_SESSION.md。
