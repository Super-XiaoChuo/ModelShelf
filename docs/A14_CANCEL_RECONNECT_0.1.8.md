# A14/A15：第二成员断连后离线取消补证

**本次有界批次已完成：1 个新增组合修复后 PASS；完整产品尚未完成。** 这是 0.1.8 发布后的工作树修复与独立测试二进制证据，现存 0.1.8 App/安装 ZIP/源码 ZIP 均未改，尚未包含本修复。旧20场景只做覆盖和历史哈希审查，重跑数量为0；不相加成当前候选21场景全通过。

## 缺口与最小修复

旧V3-05是在复制/校验完成后、发布前取消；未覆盖第二成员复制中途断连后离线取消、新进程同身份重连。此次真实执行发现：`TransferEngine.reconcilePublication` 在没有任何发布意图时也先连接SMB，离线异常把取消任务误写为 `publicationUnknown`。修复仅在 `Sources/ModelShelfCore/Transfer.swift:325` 增加发布证据前置判断；没有发布证据就不做发布核对，后续暂存清理离线失败仍保留 `temporaryCleanupPending`。真实 publishIntent/published/publicationUnknown/unknown/intentPersisted 均保留原只读保护。旧失败journal没有改写或自动迁移。

## 实际协议证据

仅使用本项目小型合成上传包：第一成员64KiB，第二成员512KiB。派生fixture绑定127.0.0.1:58387，非特权临时端口，无系统共享。第二成员真实WRITE并fsync 65,536字节后关闭socket；服务同进程拒绝离线窗口内的新连接，然后通过SIGUSR1重新接收连接，ServerGUID、卷和根身份不变。

|阶段|客户端PID|持久状态/协议结果|
|---|---:|---|
|复制中断|34562|第一成员完整；第二成员仅65,536字节且等于源前缀；未发布|
|离线取消|34564|两次新连接实际被关闭；temporaryCleanupPending落盘，所有修改请求0|
|新进程重连、刷新和调度|34566|两侧online=true；相同完整namespace；WRITE/新建/rename/disposition均0，未重新排队|
|显式重试暂存清理|34569|仅1条本任务第二暂存成员disposition请求，被真正删除前拒绝；仍temporaryCleanupPending|

服务PID34560受控退出，进程exit0、stderr空，最终backing_objects_deleted=0。源和暂存独立整树hash、大小与对象身份在各阶段及停服后均不变，正式目标不存在。所有发布rename、disposition和delete-on-close均在实际文件修改前硬拒绝；因此这不是成功发布、成功取消清理或源删除验收。

修复前FAIL：`evidence/cancel-reconnect-0.1.8/run-167aadc5623f41ec8314a8a9655ec31a.json`。修复后PASS：`run-8f096e0ce3fa4d2cbfe4d11e4d7e5e8e.json`。原始失败、预检失败和合成现场全部保留。旧FAIL引用的可变run.py在随后加强runner时改变了指纹；原始失败journal/log和其余81项引用仍可核验，不声称旧FAIL全部引用均与当前工作树一致。

## 输入、复核与产物边界

- 完整入口：`evidence/cancel-reconnect-0.1.8/summary.json`；覆盖审查：`coverage-review.json`；差异：`product-fix.diff`。
- 新Probe SHA-256：`0d307f6210e6a92eca45e559db9f4c8dad6d809b8a51bbafe2d62bf05ecc6d41`。
- 新fixture SHA-256：`4372302203ee4ddcbe3178874f9a8626b213772f8f6502cc6ea577e5fc219e61`。
- Transfer.swift SHA-256：`3fb1c242a84f7a1e31f7f51f33b555a531cb294d4d4519fa3294d7eb733d80ce`。
- 根会话独立重算协议分阶段请求与停服后现场：`parent-readonly-verification.json`；第二审查：`independent-review.json`。只读复核不是新增测试次数。
- 最终脚本/修改源码冻结副本：`final-source-snapshot/` 与 `source-snapshot-index.json`。
- 旧0.1.8五个交付/验证文件哈希前后不变；原dist和干净构建记录仅证明旧候选，不证明本修复已打包。

## 验收映射与剩余边界

|范围|本批结论|仍未覆盖|
|---|---|---|
|A14 取消|本上传组合PASS，修复前FAIL保留|下载方向、其他中断偏移、全部取消矩阵、成功清理未复验|
|A15 恢复|新进程同隔离身份重连后不自动重搬PASS|真实NAS/系统挂载点变化、设备断连整项仍BLOCKED|
|A08|保持FAIL|通用真实NAS安全发布/身份资格化未补齐|
|A18|保持FAIL|独立真实NAS删除/恢复及成功删除未验|
|UI|本批NOT RUN|cgWindowNotFound未有条件变化；未重试或再次询问置前|
|交付|旧0.1.8原样保留|修复候选尚无新版安装包/桌面验收；旧20项不迁移为新候选全量PASS|

未访问真实NAS、模型、账户/凭据或默认配置；未改权限/系统设置，未安装软件、建真实共享或写入GitHub。真实模型推理、网络带宽和大文件性能均未测试。23/23必需验收未通过，不创建仓库或公开发布。
