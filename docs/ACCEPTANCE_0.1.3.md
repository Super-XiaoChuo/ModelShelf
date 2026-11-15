# ModelShelf 0.1.3 · 外观修复与交付复核

**整体尚未完成。** 本次补拍发现并修复卡片黑底黑字；NAS 安全发布/清源兼容性没有变化，A08/A15/A18 未关闭。

## 本次改动与实际观察

0.1.2 的完整截图显示：窗口采用浅色 Aqua，而卡片初始化时将系统动态背景色固化为深色 CGColor，造成低对比度。0.1.3 在卡片加入窗口后按 effectiveAppearance 解析背景及边框，并在外观变化时重绘。保留选中高亮。

统一160 pt卡片高度、12 pt间距、标题18 pt/两行、正文13 pt、日期及状态12 pt、拖拽代码未改。实际安装副本的默认窗口、最小窗口、放大窗口、长名称滚动及六成员详情均已检查并保存完整原始截图：`evidence/ui-appearance-0.1.3/screenshots.json`。这些是缓存合成模型包的界面证据；两侧离线且禁止搬运/删除，底部完成任务是历史记录，不是本轮传输。没有推理验证。

App从安装ZIP解压后经Finder打开，唯一进程路径/哈希见 `installed-process.json`。启动时旧配置自动发起的系统重连已在Finder停止，没有输入凭据或写入NAS。没有改系统外观、台前调度或安全设置。

## 验证与边界

- Release构建通过，见 `evidence/ui-appearance-0.1.3/build.log`。
- 本轮仅改 CardView 外观处理与 About 版本。Core、Coordinator、Probe、Tests 与0.1.2逐字一致，继续引用0.1.2的58项测试/零失败及实际进程恢复结果；未把它们改写成0.1.3重跑。见 `source-scope.json`。
- 新版源代码独立干净构建（19.23秒）与安装归档验证PASS，见 `evidence/delivery-verification-appearance-013.json`；最终全归档审计见 `dist/DELIVERY_CHECK.json`。构建验证不替代UI或NAS验收。
- A05新版配色、尺寸、文字及窗口边界实际复验PASS。A06真实UI拖拽、A21大文件/306卡性能本轮未重跑；0.1.1对应证据原样保留。
- 本轮补齐主界面和成员详情截图；新版传输中截图仍NOT TESTED，保留旧版本真实传输图及其准确版本身份。

## 必需未闭环项

- A08：真实SMB安全双向整包搬运未通过。系统SMB不支持所需RENAME_EXCL，尚无已验证安全替代。
- A15：真实传输中断连及恢复受A08阻塞。
- A18：NAS永久删除和App直接系统Trash恢复未通过；初次移入Trash成功至路径日志落盘的崩溃间隙未解决。
- A02：当前环境连接/重连未复验，最近检查无SMB挂载。
- A23：新版活动传输截图与所有必需验收尚未齐全，不能宣称完整交付通过。

详细逐项状态见 `evidence/acceptance-status-0.1.3.json`，沿用的安全测试及限制见 `ACCEPTANCE_0.1.2.md`。0.1.1的20 PASS/2 FAIL/1 BLOCKED仅为历史基线。

## 产物与安装

`dist/ModelShelf.app`、`dist/ModelShelf-0.1.3-arm64.zip`、`dist/ModelShelf-0.1.3-source.zip`。解压安装ZIP，双击ModelShelf.app；源码构建 `./scripts/build-macos.sh`。仅ad-hoc签名，未Developer ID签名/公证；Apple Silicon，本机macOS27.2实际运行，其他macOS版本未复验。10GbE/雷电/NFS仍NOT TESTED。

旧0.1.2 App保存在 `dist/releases/0.1.2/`，旧ZIP与证据保留。当前桌面安装副本为 `.test-data/install-check-013/ModelShelf.app`，默认尺寸、0活动任务。后续优先解决有证据的安全SMB接口；不要重新登录来代替兼容性修复，不放宽不覆盖/校验后删源规则。
