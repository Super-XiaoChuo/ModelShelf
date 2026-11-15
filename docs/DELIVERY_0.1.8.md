# 0.1.8 鼠标问题修复交付

**尚未完成。** 0.1.7 实际标题拖动选字已复现并修复；0.1.8 真实窗口/鼠标复验受 cgWindowNotFound 阻塞。所有数据仅本项目合成目录。完整状态 14 PASS / 2 FAIL / 7 BLOCKED，见 ACCEPTANCE_0.1.8.md。

交付位置（全部相对 /Users/user/Projects/Model_Switch）：

- App：dist/ModelShelf.app
- 安装 ZIP：dist/ModelShelf-0.1.8-arm64.zip
- 完整源码与锁定依赖：dist/ModelShelf-0.1.8-source.zip
- 安装副本：.test-data/install-check-ui-018-final/ModelShelf.app
- 旧版真实屏幕截图与失败尝试：evidence/ui-mouse-0.1.7/；没有最终0.1.8运行截图
- 安装/源码检查：evidence/delivery-verification-ui-018-final.json
- 独立干净构建：evidence/source-clean-build-ui-018-final.log

Apple Silicon arm64；实际机器 macOS 27.3、Swift 6.4；目标 macOS14+，14尚未实测。ad-hoc 签名，无Developer ID签名/公证。本次独立构建 27.15 秒；不代表传输性能。ZIP解压、全源码哈希、第三方许可证、版本/架构/签名已通过。119个核心/协调器/Probe/依赖文件与0.1.7不变，没有重跑协议或mock。

最短安装：解压安装ZIP即可取得 .app，或拖到自己的应用程序目录。当前合成续测不要普通双击读取旧配置；使用已启动的隔离实例，启动参数和精确hash在 evidence/ui-mouse-0.1.7/final-launch.json。若需重开，应先确认没有活动任务，再执行该记录的 argv；不要启动第二实例。

本轮执行文件 SHA-256：`6f44c91a1bb10903ae1dc375ba562006c5c5a3f5e2de7053a45847a7b4c53570`。实际窗口未取得，进程启动不冒充屏幕/鼠标验收。后续只需让完整 ModelShelf 主窗口处于可操作前台，按 UI_MOUSE_0.1.8.md 接续 MLX/5分片鼠标往返及主窗口/详情连续缩放。
