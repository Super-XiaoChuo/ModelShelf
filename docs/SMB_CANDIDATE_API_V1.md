# 候选 API harness v1 交接 · 2026-11-15

生产 ModelShelf 仍为 **0.1.5，尚未完成：14 PASS / 2 FAIL / 7 BLOCKED**。新增交付是独立离线候选工具，不接入 App，不启动服务器或访问任何 SMB 目标。

## 新证据

| 检查 | 最终结果 | 证据 |
|---|---|---|
| 真实 libsmb2 C API 编译链接 | PASS，当前工作树 55 C + 38 headers；非固定提交运行证明 | `evidence/candidate-api-v1/build-20261115T024929Z-266e531f5c144a19bbeb716e6983b4e2-summary.json` |
| 二进制离线命令行门禁 | 10/10 PASS；无 SMB API 执行 | 同一 build summary 和 raw `.log` |
| 新输入/源码锁边界测试 | 17/17 PASS，0 失败、0 错误 | `evidence/candidate-api-v1/offline-vz9zpp8u/report.json` 和 `tests.log` |
| 实际本地依赖及工具源码锁 | PASS，93 个依赖文件及 probe/builder SHA 匹配 | 同目录 `offline-check.json`；`experiments/smb_candidate_api_v1/source-lock.json` |
| 精确验收与观测 schema | 16 项真实协议场景已定义；JSON 解析通过；Draft meta-schema 自动验证未执行 | `experiments/smb_candidate_api_v1/ACCEPTANCE.md`、三个 `*.schema.json` |
| 真实协议执行 | **NOT RUN，0 项** | 无真实 observation，不产生虚假通过文件 |
| 0.1.5 新桌面验收 | **NOT RUN**；当前会话没有可用桌面控制工具 | 已静态确认隔离启动参数；未启动 App 或读取默认配置 |

17 项输入/锁测试和 10 项 C 命令行测试分别记录。它们不与旧的 27 项内存模型测试相加，也不替代真实 NAS 测试。原构建/测试失败完整保留：SDK 元数据未归入依赖边界导致首轮构建拒绝；深层 JSON 被当前 Python 接受导致首轮单测失败；修复后运行通过。最终构建还移除了 HOME 覆盖，绑定新的工具源码锁，之前结果保持历史身份。

## 源码版本和接口发现

本轮获转交的连接器摘要核对了指定提交 `d23682238913fb822bdc6229639d9f570a5bc5d1`。本机这次不重复失败 Git 读取、不 fetch，读取获准的现有工作树并记录准确哈希。它可验证当前代码，但不能据此声称固定提交已在本机编译运行。

当前工作树确认 Swift moveItem → Context.rename → smb2_rename_async，以及 ReplaceIfExists=0。SET_INFO 成功后 CLOSE 仍可能报错；最终 CLOSE 分配失败还可能触发 callback 后再返回负值。未来适配器必须保持提交歧义、原始分阶段错误和一次完成保护。当前只链接了真实包装函数，命令行不可达该调用；没有虚构一个已经可运行的协议客户端。

## 最小后续条件

1. 能与指定固定源码精确绑定的客户端构建和依赖；现有工作树哈希只是独立来源。
2. 明确获准且已验证的可写 loopback SMB runner，具备 WRITE/SET_INFO、完整枚举与读回。现有只读夹具和系统 smbd 均未启动；未安装其他服务。
3. 可靠对象/服务器/共享连续性、真实提交与错误阶段观测适配器；若真实 API 缺少这些能力，明确 UNKNOWN，不能制造 mock 回执、历史代次或依靠相同 hash/nonce。
4. 随后实际执行 R01–R16，保留源及暂存、原始错误、晚提交观测和重试计数。空目录冲突必须证明原对象身份连续且仍为空；任何歧义均不清源、不盲目重发。

A08 FAIL、A15 BLOCKED、A18 FAIL 保持。即使未来 loopback 通过，也仍需真实 NAS 双向搬运和系统 Trash/TCC 验收。0.1.5 的 UI、安装打开、截图与性能缺口见 `ACCEPTANCE_0.1.5.md`，本次未改状态。

## 使用与文件

入口 `experiments/smb_candidate_api_v1/offline_check.py` 默认离线；`--execute` 永远拒绝。运行和重建说明见同目录 `README.md`。交付索引在 `evidence/candidate-api-v1/DELIVERY.json`；独立 ZIP 在 `dist/ModelShelf-SMB-Candidate-API-v1-20261115.zip`。原 0.1.5 安装 ZIP、源码 ZIP、根 README、全部生产输入和旧实验包保持。

本轮不读取账户凭据/私密配置，不修改 SMB 仓库、系统权限或生产 App，不连接真实 NAS/模型、不删除源、不写 GitHub。这里只完成离线工具及其验证，未完成产品验收。
