# 0.1.6 交付位置与边界

**尚未完成。** A01—A23仍为14 PASS / 2 FAIL / 7 BLOCKED；旧APFS通过项保留原版本范围，新20项只代表已资格化隔离SMB服务。详见ACCEPTANCE_0.1.6.md和A08_PRODUCTION_0.1.6.md。

所有路径以 `/Users/user/Projects/Model_Switch/` 为根：

|交付|位置|
|---|---|
|Apple Silicon应用|dist/ModelShelf.app|
|安装ZIP|dist/ModelShelf-0.1.6-arm64.zip|
|完整可重链接源码、依赖、脚本|dist/ModelShelf-0.1.6-source.zip|
|真实协议原始日志、任务记录和视图证据|dist/ModelShelf-0.1.6-protocol-evidence.zip|
|逐项验收|docs/ACCEPTANCE_0.1.6.md、evidence/acceptance-status-0.1.6.json|
|20场景协议证据|evidence/smb-loopback-v3/a08-production-0.1.6-summary.json|
|三档主界面/成员详情视图|evidence/ui-0.1.6/*-appkit-view.png|
|交付核对|dist/DELIVERY_CHECK.json、evidence/delivery-verification-production-016.json|

最短安装步骤：解压安装ZIP，把ModelShelf.app拖到自己的应用程序目录后打开；首次选择模型库。当前实际Mac已从安装ZIP解压并打开同哈希.app。不要把直接SMB实验profile视作普通NAS已支持；传统挂载路径仍可能明确报不支持并保留源。正常使用的移动会在校验和完整发布后清源，只对已确认的包操作。

构建：源码目录运行 `/bin/zsh scripts/build-macos.sh`；测试/隔离服务细节见DEVELOPMENT.md及A08报告。源码包含实际Vendor源码、97项依赖输入锁、完整LGPL和重新链接说明；没有网络SwiftPM依赖。独立解包源码离线重建已通过（约26秒），路径会影响二进制元信息，不声称重建字节完全相同。

签名：ad-hoc，未Developer ID签名、未公证。测试主机Apple Silicon、macOS27.3(26C5035r)、Xcode27.1、Swift6.4；部署下限macOS14，未在14实机验收。没有万兆/雷电/大模型推理或真实NAS设备带宽实测。

UI图片来自实际运行.app的NSView缓存加实际窗口背景，六图通过并已目视检查。它们不是桌面屏幕截图；真实鼠标双向拖拽、连续拖边、传输中屏幕截图/大文件交互仍未完成。当前会话没有可用桌面控制工具，不把这描述成锁屏，也不要求重复解锁。

仍缺：第三方NAS稳定对象身份合同/兼容验证；系统挂载改名与假路径复验；独立NAS永久删除及系统Trash直接恢复；真实屏幕/鼠标/大文件交互验收。用户本轮明确禁止真实NAS、系统共享和已有模型操作；未触碰这些数据。全部失败和历史版本证据保留。
