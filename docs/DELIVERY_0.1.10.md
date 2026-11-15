# ModelShelf 0.1.10 交付

**整体尚未完成：17 PASS / 2 FAIL / 4 BLOCKED。** A06/A21本轮补证已通过；A08/A18仍FAIL，A01/A02/A15/A23仍BLOCKED。逐项范围见[验收表](ACCEPTANCE_0.1.10.md)，真实UI/文件/性能与事故说明见[本轮实测报告](A06_A21_0.1.10.md)。

## 文件位置

项目根 `/Users/user/Projects/Model_Switch`。

- `dist/ModelShelf.app`：Apple Silicon应用。
- `dist/ModelShelf-0.1.10-arm64.zip`：安装ZIP，含安装说明。
- `dist/ModelShelf-0.1.10-source.zip`：完整源码、依赖锁、脚本、测试、文档及证据（已生成；最新逐文件身份见SOURCE_MANIFEST）。
- `dist/SOURCE_MANIFEST.json`、`dist/SHA256SUMS.txt`、`dist/DELIVERY_CHECK.json`：逐文件身份、归档校验和实际检查报告。
- `evidence/ui-a06-a21-0.1.9/`：本轮原始截图、日志、候选绑定、文件核验和修复证据。旧目录名保留，不代表所有图片同一二进制。
- `dist/releases/0.1.9/`：旧应用、通用清单/报告和PRESERVATION；两份旧版本ZIP仍在dist原路径，哈希未变。

正式App SHA-256 `b32f874de9b48896f3a6cfee4d25b76c5d3be639c11b68d052e2c2bcc1602681`；安装ZIP SHA-256 `b3b1bf07ce995fa65b883e57d0df7af8e25290ed3aef6ce0d9d9c3e695de0ecc`。候选2→正式28个产品源仅About版本字串变化，证据仍保留原二进制身份。

## 最短安装使用

解压安装ZIP，将ModelShelf.app拖入自己的应用程序目录再打开；选左侧Mac目录与右侧目标目录，先查看成员详情，再拖一张卡搬运整个包。当前普通挂载NAS的安全发布兼容缺口仍未关闭，建议仅使用可丢弃合成数据验收；右侧本地目录不能称NAS实测。暂停后未完成大成员从头重传，已发布任务继续时先核对完整目标再清源。

构建：安装Xcode/命令行工具后在项目根执行 `/bin/zsh scripts/build-macos.sh`；源归档 `python3 scripts/package-source.py`；独立解压源码验证 `python3 scripts/verify-delivery.py --run-name <新的标识>`。依赖版本和vendored libsmb2 SHA锁在Dependency.lock.json与Vendor/libsmb2/SOURCE_LOCK.json；不需要重新下载大模型或运行推理。

## 环境和限制

Apple Silicon Mac，macOS27.3、Swift6.4、Xcode27.1，arm64；最低声明macOS14，未在14真机验证。签名ad-hoc严格验证通过，没有Developer ID或公证，没有改全局安全设置。通用真实NAS身份/profile、实际系统挂载重连、独立NAS删除/恢复和本版真实Trash仍有缺口；不把隔离回环/本地APFS结果替代这些项。无真实10GbE/雷电带宽实测。

正式构建20.63秒，初次源码归档独立解压干净构建29.89秒通过。正式安装副本已以显式新合成根启动，主窗及6成员详情实际截图通过；8成员不变、0传输任务。最终归档核验见dist/DELIVERY_CHECK.json；最终源码包只增补报告和证据，132项构建输入与独立构建保持一致。旧连续缩放结果仍按原版本沿用，本轮只补缺失和受修复影响的验收。

正式安装截图：`evidence/ui-a06-a21-0.1.9/21-installed-010-main.jpg`、`22-installed-010-members.jpg`。桌面核验、启动参数和成员身份在同目录 `installed-010-desktop-verification.json`。复制中实际截图仍属对应候选：`15-candidate-source-members-copying.jpg`；恢复目标核验为`19-candidate2-verifying-target.jpg`，不改绑正式二进制。
