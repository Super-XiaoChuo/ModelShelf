# 0.1.9 原生缩放修复交付

**本轮UI补证及安装包更新已完成，完整产品尚未完成：15 PASS / 2 FAIL / 6 BLOCKED。** 逐项见ACCEPTANCE_0.1.9.md；不能将这些UI子项通过等同通用NAS工具完成。

项目根：`/Users/user/Projects/Model_Switch`。

|交付|准确位置（相对项目根）|
|---|---|
|Apple Silicon应用|dist/ModelShelf.app|
|安装ZIP|dist/ModelShelf-0.1.9-arm64.zip|
|完整源码、锁定依赖、构建脚本、文档和证据|dist/ModelShelf-0.1.9-source.zip|
|校验清单/归档核验|dist/SHA256SUMS.txt；dist/DELIVERY_CHECK.json|
|实际打开的解压安装副本|.test-data/install-check-ui-019-final/ModelShelf.app|
|主界面实际截图|evidence/ui-native-0.1.9/15-installed-main.jpg|
|成员详情实际截图|evidence/ui-native-0.1.9/16-installed-members.jpg|
|主窗口/详情连续缩放记录|evidence/ui-native-0.1.9/manual-resize-verification.json；member-manual-resize-verification.json|
|MLX真实鼠标往返/内容验证|evidence/ui-native-0.1.9/mlx-roundtrip-check.json|
|独立干净构建|evidence/source-clean-build-ui-019-final.log|
|解压、源码、签名验证|evidence/delivery-verification-ui-019-final.json|
|安装版真实运行绑定|evidence/ui-native-0.1.9/installed-desktop-verification.json|
|旧版保留|dist/releases/0.1.8/；两份0.1.8 ZIP保持原样|

最短安装：解压安装ZIP取得.app，可将其放入自己的应用程序目录。当前仅合成数据验收边界下，直接使用已打开的安装副本，或按`evidence/ui-native-0.1.9/installed-launch.json`的argv重开；先退出现有实例。不要普通双击读取可能指向真实NAS的旧默认配置。本轮没有改默认配置或用户模型库。日常安装和构建说明在docs/INSTALL.txt；源码解压后在ModelShelf目录执行`/bin/zsh scripts/build-macos.sh`。

实际环境：Apple Silicon arm64、macOS27.3(26C5035r)、Swift6.4、Xcode27.1；最低声明macOS14，未在14上实测。最终App SHA-256：`af5c20dd07030867dbece19e4af044ed7d64ba4f6549c3431ac6837873381265`。ad-hoc签名校验通过，无Developer ID签名/公证。未修改全局安全设置。

独立解压源码构建28.07秒通过；这不是传输速度。安装版PID84424、主窗1440×992/306卡、详情800×712分别6211/53检查0失败。主15图2880×1984、详情16图1600×1424为CUA真实完整窗口截图。09/10/12/13/14均为台前调度缩略图，已明确排除。主窗与详情连续缩放在候选0.1.9-dev执行：主11个尺寸样本，详情88个，字体/布局结束审计通过；中间样本仅尺寸，不声明每一帧完整像素检查。

候选`ddb8f145…`到正式版的28个产品源逐项比较，仅About版本字符串变化；字体/布局/传输代码相同，见release-source-binding.json。原生缩放和MLX任务证据仍绑定候选，未改写为正式版重跑。五分片往返是原0.1.8证据。独立同侧/缺片/其他拖拽起点以及大文件持续交互仍有未补项。

0.1.9包含详情真实底层表头字体固定、绘制前后字体断言，以及先前已单独通过真实隔离回环的离线取消状态修复。旧20个后端场景本轮未重跑，未跑mock。合成模型布局不代表真实模型推理。没有NAS/10GbE/雷电性能声明。

真实NAS安全发布兼容A08仍FAIL，实际NAS断连/挂载重绑定A15仍BLOCKED，独立删除与应用恢复A18仍FAIL；其余缺口详见逐项表。没有连接真实NAS、修改系统共享或触碰已有模型。实验目录中的cancel_reconnect_v018、ui_header_font_v019保留历史复验脚本身份，部分依赖历史固定路径；包含源码不代表它们在任意解压路径可直接重跑。正式构建脚本不依赖这些实验路径。
