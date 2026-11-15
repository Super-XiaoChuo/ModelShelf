# 0.1.7 UI专项交付

本轮UI三点优化与实际AppKit六图通过；完整产品仍尚未完成，详见ACCEPTANCE_0.1.7.md。

- 应用：`/Users/user/Projects/Model_Switch/dist/ModelShelf.app`
- 安装：`/Users/user/Projects/Model_Switch/dist/ModelShelf-0.1.7-arm64.zip`
- 完整源码/锁定依赖/证据：`/Users/user/Projects/Model_Switch/dist/ModelShelf-0.1.7-source.zip`
- 六图和几何记录：`/Users/user/Projects/Model_Switch/evidence/ui-0.1.7/`
- 工作区源码：`/Users/user/Projects/Model_Switch/Sources/`
- 构建：`/bin/zsh scripts/build-macos.sh`；合成UI复现：`python3 scripts/ui-appkit-evidence.py`。

本版实际运行App SHA-256：`0e82bdace440e462fa4ff35027fd2e448d6d126404db41b8f4fd7ee5e791405a`。安装/源码归档校验记录见`evidence/delivery-verification-ui-017.json`；最终文件摘要见`dist/SHA256SUMS.txt`。签名为ad-hoc，未Developer ID签名或公证。构建环境macOS27.3、Swift6.4、Xcode27.1，目标arm64/macOS14+，macOS14未实测。

最短安装：解压安装ZIP，将ModelShelf.app拖入自己的应用程序目录。此次自动验证只通过显式隔离参数启动项目副本；未启动默认配置，也未连接真实NAS。需重现本次图像时运行上面的UI脚本，它只创建新合成目录，App采集后自动退出。

顶部、底部、状态色改动与精确三档尺寸见UI_0.1.7.md。图像为真实AppKit视图渲染；真实鼠标和桌面截图仍未验收，NAS项不因本次UI改动变成PASS。原0.1.6 ZIP/源包完整保留，旧App/Probe和清单在dist/releases/0.1.6。

归档解压、arm64/ad-hoc签名、依赖源码完整性与独立源码构建已PASS；干净构建27.49秒。实际运行图来自本项目dist副本，安装解压副本仅核对相同执行文件hash，本轮没有声称其额外桌面操作验收。最终源码包在纳入报告后重新封装，构建输入与独立构建记录逐项核对；最终归档hash见dist/DELIVERY_CHECK.json。
