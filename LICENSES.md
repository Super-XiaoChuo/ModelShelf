# 运行依赖与授权说明

ModelShelf 自身的源码以 PolyForm Noncommercial License 1.0.0 发布，见根目录的 `LICENSE`：可免费用于个人和非商业用途，商业使用需另行取得作者授权。下面是随附依赖 libsmb2 的授权说明，它不受该许可覆盖。

ModelShelf 0.1.6 使用项目内的 C 依赖 libsmb2，不使用网络解析的第三方 SwiftPM 软件包。本开发交付提供完整应用源码、实际使用的依赖源码、输入哈希、构建脚本与重链接说明；没有公开发布，也没有把整个 ModelShelf 项目改为 LGPL 授权。安装包不含真实模型、他人的权重/配置、Swift 编译器或 Python 运行环境。合成夹具只用于文件与协议行为验证，不声称验证模型推理。

## libsmb2

- 路径：`Vendor/libsmb2`。主要版权归 Ronnie Sahlberg 及各源文件注明的贡献者，包括 Primary Data Inc. 等。
- `lib` 和 `include` 的授权依据为 **LGPL 2.1 或任意后续版本**，具体说明见 `Vendor/libsmb2/COPYING`，完整文本见 `Vendor/libsmb2/LICENCE-LGPL-2.1.txt`。各文件原有版权、许可与补充通知均保留。
- 实际交付来源是另一个本地项目中的 libsmb2 **本地工作树文件**，带有既存修改。精确边界是 `Vendor/libsmb2/SOURCE_LOCK.json` 中逐文件字节数及 SHA-256；`source_binding` 为 `LOCAL_WORKTREE_HASHED`。
- 请求的修订号 `d23682238913fb822bdc6229639d9f570a5bc5d1` **未在本地核验**，`requested_revision_verified` 为 `false`。锁文件中的 upstream attribution 仅说明来源，不把本构建冒充该提交的精确检出。
- 发布应用通过 SwiftPM 的 `CLibsmb2` 目标静态链接实际库源码。完整源码 ZIP 包含构建应用所需的 `Sources`、`Vendor`、`Package.swift` 和脚本，允许收件人替换/修改库后重新编译、重新链接。交付不增加禁止为调试所修改库而进行逆向工程的限制。
- `Sources/CSMBTransport` 是 ModelShelf 的桥接层，身份与恢复规则见其 `IDENTITY_CONTRACT.md`。测试服务构建脚本仅在项目临时副本中修正服务端 preauth reply 生命周期；这项测试服务补丁不修改已锁定的生产客户端库。

App 的 `Contents/Resources/ThirdParty` 同时包含原始 COPYING、完整 LGPL 文本、本归属说明和实际依赖 SOURCE_LOCK。源码 ZIP 中的版本与 App 一致；仅交付 App 时应一并提供同版本源码 ZIP。

### 库内补充归属

`lib/md4c.c` 使用 **RSA Data Security, Inc. MD4 Message-Digest Algorithm**，原通知如下；原文件与相关头文件的完整通知仍在源码包中：

> Copyright (C) 1990-2, RSA Data Security, Inc. All rights reserved.
>
> License to copy and use this software is granted provided that it is identified as the "RSA Data Security, Inc. MD4 Message-Digest Algorithm" in all material mentioning or referencing this software or this function.
>
> License is also granted to make and use derivative works provided that such works are identified as "derived from the RSA Data Security, Inc. MD4 Message-Digest Algorithm" in all material mentioning or referencing the derived work.
>
> RSA Data Security, Inc. makes no representations concerning either the merchantability of this software or the suitability of this software for any particular purpose. It is provided "as is" without express or implied warranty of any kind.
>
> These notices must be retained in any copies of any part of this documentation and/or software.

`lib/md5.c` 注明实现由 Colin Plumb 于 1993 年编写、属于公有领域，并保留 Ian Jackson 的修改说明。SHA/HMAC 实现保留 RFC 4634 来源说明；其他库文件的许可与归属以各文件内保留的原通知为准。

## 离线构建与修改库后重链接

安装已有的 Xcode/Command Line Tools，解压同版本源码 ZIP，在 `ModelShelf` 目录运行：

```sh
/bin/zsh scripts/build-macos.sh
```

该命令先校验锁定的全部 C/header 输入及许可文本，再构建 arm64 App。SwiftPM 自动解析与远程更新被禁用；没有安装器或网络下载步骤。生成的 `dist/ModelShelf.app` 使用 ad-hoc 签名，未做 Developer ID 签名或公证。

如需使用自行修改的 libsmb2，先修改 `Vendor/libsmb2` 源码，再主动更新自己的本地锁文件。以下示例仅更新已有锁记录的实际字节数/哈希；新增/删除源码文件须同步调整记录列表，构建校验会拒绝遗漏：

```sh
python3 - <<'PY'
import hashlib, json
from pathlib import Path
root = Path('Vendor/libsmb2')
path = root / 'SOURCE_LOCK.json'
lock = json.loads(path.read_text())
for entry in lock['files']:
    data = (root / entry['path']).read_bytes()
    entry['bytes'] = len(data)
    entry['sha256'] = hashlib.sha256(data).hexdigest()
lock['source_binding'] = 'LOCAL_WORKTREE_HASHED'
lock['requested_revision_verified'] = False
lock['recipient_modified'] = True
lock['license_sha256'] = hashlib.sha256((root / 'COPYING').read_bytes()).hexdigest()
path.write_text(json.dumps(lock, indent=2) + '\n')
PY
/bin/zsh scripts/build-macos.sh
```

这是使用修改后的库重建应用的方式，不将新哈希冒充原交付验收版本。重新构建的库或应用需要重新验证行为。

## 系统组件

AppKit、Foundation、CryptoKit、Darwin/POSIX 与 Apple 平台密码学组件来自现有 Apple 系统 SDK/系统库。本交付不复制 Apple SDK、Xcode 或 macOS 框架。构建工具和系统框架按用户已有授权使用。测试脚本使用 Python 标准库。

依赖边界见 `Dependency.lock.json`。当前没有外部 SwiftPM 软件包，因此不伪造 `Package.resolved`；vendored C 源码由独立 SOURCE_LOCK 约束。
