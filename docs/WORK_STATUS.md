# 当前：A06 / A21 已通过，0.1.10 安装副本已验证 · 2026-11-15

本轮指定剩余工作已实测：A06五场景42项核对通过；A21实际8GiB复制中浏览/搜索/源成员详情/暂停与恢复通过。发现并修复“清源恢复误显排队”和“源清理暂停卡0成员”两处纯展示缺陷，两项新聚焦测试各一次通过。最终331项文件核对/23项UI核对通过；306成员hash/size/mtime一致、302无关成员不变、清源完成。候选2只接续原暂停现场，无重复复制或连续缩放。细节见A06_A21_0.1.10.md和ACCEPTANCE_0.1.10.md。

整体仍尚未完成：17 PASS / 2 FAIL / 4 BLOCKED。A01默认配置、A02实际挂载、A15实际挂载断连、A23完整交付仍BLOCKED；A08通用挂载NAS安全发布和A18独立删除/恢复仍FAIL。不要主动连接真实NAS、系统共享或已有模型，不重跑已过A06/A21/MLX/分片/缩放/20协议项。

0.1.10 App/安装ZIP构建20.63秒，独立源码干净构建29.89秒；正式安装副本主窗/6成员详情完整截图已验证，8成员未变、0任务。最终归档核验由dist/DELIVERY_CHECK.json记录；132项构建输入与独立构建一致。旧0.1.9在dist/releases/0.1.9保留且两旧ZIP未变。当前正式安装副本PID14095，显式新合成根run-79abe88516064739b6304974a463af93，App hashb32f874d…；精确路径/参数见installed-010-launch.json。上一A21大文件根run-77cb60b621844ef18a3955921afd895b全部任务completed，保留现场，不再重跑。换实例先精确核对argv、停止自己的实例，再显式合成启动，不查询已退出App。

隔离事故必须保留披露：CUA退出后查询曾无参数重开PID88023，已立即停止；本地默认状态审计无新增任务/持久写入，但不能排除读默认配置或扫旧目录。不可写“全程未访问默认配置”。详见本轮报告与incident/audit证据。

|P0工作项|关联验收|当前状态|
|---|---|---|
|P0-01 Mac产物|A01/A23|BLOCKED，安装副本已验；默认配置及整体交付未闭环|
|P0-02 配置/NAS|A02/A08/A15/A19|FAIL，通用NAS兼容及实际挂载未闭环|
|P0-03 双栏统一卡片|A05/A06|PASS，历史缩放与本轮卡片原清单修复|
|P0-04 整包识别|A03/A04|PASS，保留历史范围|
|P0-05 元数据/详情|A03/A05/A20|PASS，本轮清源原清单及详情补证|
|P0-06 双向拖拽|A06/A08/A13|FAIL，A06已PASS，A08仍FAIL|
|P0-07 发布后清源|A04/A07–A12/A16/A17|FAIL，实际NAS兼容缺口|
|P0-08 暂停取消恢复|A09/A13–A17/A22|BLOCKED，A15实际挂载缺口|
|P0-09 删除恢复|A12/A18|FAIL，独立删除恢复未完成|
|P0-10 性能响应|A13/A20/A21|PASS，本地8GiB/300卡范围|
|P0-11 路径持久化|A02/A15/A19/A22|BLOCKED，实际挂载范围|
|P0-12 可复核交付|A01/A05/A08/A21/A23|BLOCKED，整体必需项未全通过|

下一步只处理未验收缺口，不再重复本轮已过项：A08通用NAS安全能力与身份资格化、A18独立删除/恢复仍需实现和隔离协议验证；A01默认配置、A02/A15实际挂载路径与断连、A23完整验收仍缺证。当前授权禁止真实NAS/系统共享/已有模型，后续依然用隔离合成数据；需要真实挂载或新权限时明确最小补齐动作，不冒充PASS。

以下旧检查点为历史，不作为当前继续动作。

# 当前：A06 补证通过，A21 发现状态显示缺陷 · 2026-11-15

A06 五个剩余真实鼠标场景已完成，独立42项核验无失败：3个新任务完成，316成员精确变换（4移动、312未变），同侧和缺片拒绝后零任务/零文件变化。证据 `evidence/ui-a06-a21-0.1.9/a06-verification.json`。不要重跑原MLX/五分片/连续缩放。

A21 首轮实际8GiB合成包已完整移动，306成员hash/size/mtime核对通过，RSS峰值约337MiB。基础复制9.327秒，应用复制7.736秒；校验累计22.659秒包含暂停后的重验。复制阶段只拍到进度；搜索/滚动/详情实际发生在恢复后的清源核验阶段，不能宣称复制中交互全通过。恢复清源时标题仍显示“排队”是已观察缺陷，正在最小修复展示状态；0.1.9已发布文件原样保留，下一步独立0.1.10-dev候选真实复验此缺陷与复制中交互，后通过才更新安装包。

当前唯一测试实例PID94407，精确路径/显式合成参数在 `a21-launch.json`；根run-77cb60b621844ef18a3955921afd895b，任务已completed。本轮严格不主动访问真实NAS/已有模型。另有CUA退出后查询意外无参数启动PID88023的隔离事故：已停止，局部默认状态审计无新任务/写入，但不能排除读取默认配置或扫描旧目录；见cua-quit-relaunch-incident.json与default-state-local-audit.json。以后先核对PID并显式启动，再绑定CUA；禁止查询已退出应用。

整体尚未完成，A08/A18 FAIL与A01/A02/A15/A23 BLOCKED保留；A21暂FAIL，等待修复后证据再更新逐项总表。以下旧检查点仅为历史，不是当前继续动作。

# 最新：0.1.9安装版已验证 · 2026-11-15

本轮指定的候选MLX鼠标往返、主/详情连续双轴缩放已通过，详情表头真实12pt半粗稳定。第二次详情手动回执产生88个resize样本，53项结束检查及69项独立核对无失败。之后才制作0.1.9；独立解压源码28.07秒构建、签名及安装副本实际主/详情截图通过。当前唯一安装副本PID84424，启动参数及hash见evidence/ui-native-0.1.9/installed-launch.json。原316个合成成员未变，四任务仍completed；不要再重跑已通过MLX或要求用户重复缩放。

先读DELIVERY_0.1.9.md、ACCEPTANCE_0.1.9.md和UI_NATIVE_0.1.9.md。整体仍15 PASS / 2 FAIL / 6 BLOCKED；A01默认双击/配置、A02/A15实际挂载、A06独立其他起点/同侧/缺片、A21大文件交互、A23完整交付未全部关，A08/A18仍FAIL。当前用户只授权合成数据；不得自动连接真实NAS、默认配置、系统共享或已有模型。0.1.8旧App/Probe/清单已归档dist/releases/0.1.8，两份旧ZIP未变。候选与正式版只About不同，但原生事件不冒充正式版重跑；这轮没有重跑mock/旧20协议项。

以下为历史接续记录，旧的“等待详情/未打包”状态已被上述结果取代。

# 最新原生候选接续 · 2026-11-15

用户首次“已缩放”回执后，主窗口连续双轴缩放已PASS：11个实际live_resize样本，最低1200×780、最终1521×983，306卡高160统一，结束6211检查0失败。详情仅800×712激活记录，尚无resize，已重新打开并仅请求详情补证。后续倾斜缩略截图排除；安装包保持不变。当前阻塞收窄为详情实际缩放及合格截图，不再把主窗口列为待做。详见manual-resize-verification.json。

**尚未完成。** 排除并行同bundle实例后，唯一候选PID65828准确路径绑定成功，已完成MLX六成员真实鼠标往返，两job completed/published/cleaned6，316成员精确恢复基线。固定800×712详情实际审计53项0失败、表头12pt半粗稳定。工具4次短边缘拖动没有实际尺寸变化；已请求用户慢拖两窗口大/小，等待原生日志和回复。安装包依用户要求维持不变，连续缩放通过前不打包。见 `UI_NATIVE_0.1.9.md`、`evidence/ui-native-0.1.9/`；多实例是有证据的排查方向，不宣称工具根因永久修复。

# 最新原生 UI 补证 · 2026-11-15

**尚未完成。** 用户置前后，安装版0.1.8实际窗口/成员详情可见，五分片标题鼠标往返完成；两任务清源各5片，SHA/size/mtime一致，无嵌套，311无关成员不变。默认/紧凑306卡稳定审计各6167项无失败；详情实际鼠标宽800→850 pt。但独立复核发现表头12pt半粗→11pt常规，旧50项审计漏检。已固定真实底层表头字体并补绘制前后断言，独立0.1.9-dev候选三档6图/18699检查0失败，28项独立绑定核对通过。MLX往返、其他起点/同侧/缺片和连续双轴缩放尚未完成；工具再次noWindowsAvailable/cgWindowNotFound，新候选全新合成根也在绑定前失败，不将其解释为已确认锁屏。详见 `UI_MOUSE_0.1.8_RESUMED.md` 与 `evidence/ui-mouse-0.1.8-resumed/`。

本次没有NAS/系统共享/已有模型操作。旧0.1.8安装包不变，也不含下述离线取消修复。新候选包含字体及取消修复，但不是新正式发布，旧图不改绑新版本。旧0.1.8验收据实为14 PASS / 3 FAIL / 6 BLOCKED（A05新增已观察字体缺陷）；候选修复后实际鼠标仍BLOCKED，新候选PID59765已结束，19合成成员不变。

# 最新有界补证：离线取消后同身份重连 · 2026-11-15

**本批1个新增组合修复后PASS，产品尚未完成。** 旧20项只审查、不重跑；真实第二成员65,536字节时断socket→离线取消→新进程同GUID/卷/根身份重连、refresh/schedule不自动重搬已验证。发现并最小修复Transfer.swift无发布意图却因离线误写UNKNOWN的问题；真正UNKNOWN守卫保留。显式重试仅一次暂存disposition被拒绝，成功删除/发布为0，源暂存全部保留。见 `A14_CANCEL_RECONNECT_0.1.8.md`、`evidence/cancel-reconnect-0.1.8/summary.json`。

修复在当前工作树及独立scratch候选，**现有0.1.8 App/安装ZIP/源码ZIP未改且不含此修复**。旧干净构建和协议证据保留原输入边界，不能冒充当前修复全量通过。A08 FAIL/A15 BLOCKED/A18 FAIL不变。此次未操作桌面、真实NAS、默认配置、系统共享、已有模型或GitHub；fixture/Probe均已退出，失败现场留存。本有界批次结束，不自动扩展测试。

# 当前鼠标验收修复 0.1.8 · 2026-11-15

**尚未完成。** 0.1.7 真实窗口截图/鼠标尝试已补：右边缘拖动有一次宽度变化，但连续双轴缩放未完成；标题拖动选中文字，零任务/316 原文件全不变。0.1.8 已修复卡片 hitTest/文字选择和误导拒绝提示，arm64 构建通过；真实鼠标复验仍受 `cgWindowNotFound` 阻塞。不能把构建/代码核对写成拖拽 PASS。详见 `UI_MOUSE_0.1.8.md` 和 `evidence/ui-mouse-0.1.7/summary.json`。

当前仅合成授权；真实 NAS/系统共享/已有模型未触碰。0.1.7 App及清单已存 dist/releases/0.1.7，旧ZIP不变。下一步先取得完整前台窗口，沿同一新建合成根做 MLX/五分片鼠标往返、连续缩放和详情按钮复验。当前产品仍 14 PASS / 2 FAIL / 7 BLOCKED，A08/A15/A18 缺口没有被 UI 修复关闭。

# 当前 UI 0.1.7 · 2026-11-15

本轮三点UI优化已通过实际.app渲染：库头136→108pt、单任务区124pt/空任务48pt、页脚和详情按钮底20pt、详情动态测高、普通暂停灰色。模型卡160pt及文字起点/字号不变。主6图307卡18,789检查0失败，空任务补证306卡18,681检查0失败；不是鼠标/屏幕验收。宽档是当前屏幕实际内容1728×962，不能写成1800×1100。

App/安装ZIP/源码ZIP已生成，解压/签名/27.49秒独立源码构建通过；实际运行与安装解压执行文件hash一致。证据 `evidence/ui-0.1.7/summary.json`，说明 `docs/UI_0.1.7.md`。所有数据仅新建项目合成根，原成员哈希不变；无NAS/系统共享/已有模型操作。119个核心、协调器、Probe与依赖文件相对0.1.6源码不变，未重跑协议测试。旧0.1.6 App/Probe/清单在dist/releases/0.1.6，旧ZIP与失败记录保留。

完整产品仍14 PASS / 2 FAIL / 7 BLOCKED，尚未完成；见ACCEPTANCE_0.1.7.md。P0-03/05/10的布局子项有新证据；其余P0映射与缺口沿用下一节0.1.6，不能因UI子项PASS改写A08/A15/A18等状态。下一步仍是用户指定UI反馈和具备授权/工具后的真实交互验收；不得自动接触真实NAS。

# 当前 0.1.6 · 2026-11-15

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED。** 已完成这轮生产 SMB 路由、跨重连强身份和 UNKNOWN/清理恢复接入；20 个不同真实隔离回环场景在同一 release Probe 上 PASS。不是 mock，不是 NAS 设备/系统挂载实测，不叠加 debug 重跑数量。先读 `ACCEPTANCE_0.1.6.md`、`A08_PRODUCTION_0.1.6.md`、`evidence/smb-loopback-v3/a08-production-0.1.6-summary.json`。

代码路径是 App/Coordinator/TransferEngine → SMBTransferEngine → CSMBTransport → 项目锁定 libsmb2。身份 profile 仅资格化 `modelshelf-isolated-v3`；未知发布只读核对不重发，服务重启/身份失效/同内容外国对象拒绝清源。源清理逐成员保持同 DELETE handle 验证内容，拒绝并发写入。独立手动删除/恢复尚未接入新后端。真实NAS/系统共享/已有模型仍禁止本轮操作。

UI已改进未知发布、待清源与未知容量的文字及安全按钮，模型卡160pt/任务行124pt同类尺寸保持。实际.app三档6张AppKit视图渲染已通过，306张卡与真实暂停任务已核对；见UI_0.1.6.md。安装解压/签名/独立源码重建与安装副本实际打开已验证；精确路径见DELIVERY_0.1.6.md；渲染不冒充屏幕截图/真实鼠标操作。旧两轮透明背景渲染已判无效并保留，新CGContext合成通过独立bitmap验证，最终run-80eff81ea88743c7876ce5077e8fe1bc已通过0失败检查。

P0映射：P0-01/12→A01/A23 构建归档中、完整交付BLOCKED；P0-02/06/07→A02/A06/A08 生产协议范围通过、真实NAS/拖拽未验；P0-03/05→A05/A20 UI三档复核；P0-04→A03/A04 完整清单/缺片真实协议通过；P0-08/11→A13—A17/A22 新重连/恢复范围通过，挂载更名未测；P0-09→A18 独立删除仍FAIL；P0-10→A21 大文件/实际交互仍BLOCKED。

以下为保留的历史检查点，不代表当前版本的新增结果或授权边界。

# 正在接续：生产 SMB 路径 0.1.6 · 2026-11-15

用户最新授权已扩展为生产后端接入、跨重连身份与恢复状态实现，数据操作仍仅限项目新建隔离回环和合成夹具。旧的“不得接入生产”边界已被本次明确授权替代；真实 NAS、系统共享、已有模型仍禁止操作。旧 0.1.5 App/Probe/清单保存在 dist/releases/0.1.5，旧 ZIP 保留。

正在实现实际 TransferEngine → SMBTransferEngine → CSMBTransport → vendored libsmb2 路径及 Coordinator/App/Probe 接入；新代码尚在构建与真实协议验收中，不能记 PASS。身份限定为 modelshelf-isolated-v3 的真实 ServerGUID、卷 serial、FileInternalInformation 和创建时间；跨服务 epoch 或身份能力失效保留 UNKNOWN。当前阶段之后优先处理 UI。

# 最新真实 SMB 回环 · 2026-11-15（生产仍为 0.1.5）

用户已明确允许在本项目搭建可写隔离回环服务；旧段落的“本轮不得启动任何服务”已被该授权限定更新。**8 个聚焦真实协议场景通过，产品尚未完成：14 PASS / 2 FAIL / 7 BLOCKED，A08仍FAIL。** 最终 C build `20261115T031342Z-ee150b3fae3c4dbeb8691bb9c7859215`；完整 run `68be354165ce4829b256f07e87edb951`，并发补证 run `6bb9cb9f6b8944edad9def4ac0043f69`。9 个真实 SET_INFO、5 commit、4拒绝、0恢复重发；源保留，8 个服务正常退出。不是 mock，不是 NAS，也没有接入生产/清源。

先读 `docs/A08_LOOPBACK_20261115.md`、`experiments/smb_loopback_v2/README.md`、`evidence/smb-loopback-v2/DELIVERY.json`。默认沙箱 bind EPERM后按授权执行，服务始终只绑定127.0.0.1。实际发现并修复测试服务Darwin select ABI问题，旧失败保留。客户端持久对象身份和生产pending/UNKNOWN适配仍未完成，不允许把backing inode取证当产品能力。

下一优先级UI已做静态核对，未发现明确的布局缺陷；当前无可用桌面控制工具，实际运行与截图NOT RUN。见 `docs/UI_NEXT_REVIEW_20261115.md`。不重新要求解锁，不启动旧默认NAS配置。真实NAS/系统共享/已有模型仍不在此次授权范围。

# 最新候选 API 工具 · 2026-11-15（生产仍为 0.1.5）

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED。** 新增 `experiments/smb_candidate_api_v1`，以现有获准工作树编译真实 libsmb2 API 离线探针，10 项二进制门禁通过；17 项新的输入/源码锁边界测试通过。55 C + 38 headers 前后锁定，最终构建 `20261115T024929Z-266e531f5c144a19bbeb716e6983b4e2`，最终输入测试 `offline-vz9zpp8u`。没有执行任何 SMB API、启动服务或接入生产，旧 27 项 mock 未重跑。

已收到根会话转交的固定提交连接器证据摘要；本机实际构建仍是 LOCAL_WORKTREE_HASHED，不是该固定提交的运行验证。先读 `docs/SMB_CANDIDATE_API_V1.md` 和实验目录 `README.md`。16 项真实协议用例全 NOT RUN；当前会话无可用桌面控制工具，未启动 App/读默认配置或请求解锁。后续需精确源码绑定、获准的可写 loopback runner 与可靠身份/阶段观测适配器；缺失时保留 UNKNOWN，禁止清源或盲目重发。新工具与旧产物/证据分别归档。

# 最新隔离实验 · 2026-11-15（生产仍为 0.1.5）

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED，未改变。** 新增 `experiments/smb_candidate` 独立 mock，统一运行 `run-a8d_hekq` 为 27 tests / 0 failures / 0 errors；不是生产测试或真实 SMB 验收。固定候选提交本地不可读取，现有回环夹具缺 WRITE/SET_INFO；源码语义未验证，协议测试未执行。可信提交回执、稳定对象代次等是显式模型假设，不能据此接入生产或将 A08/A15/A18 改为 PASS。

先读 `docs/SMB_CANDIDATE_20261115.md` 与 `experiments/smb_candidate/README.md`，新证据在 `evidence/smb-candidate-20261115/`。本次不访问 NAS、桌面、凭据/私密配置或真实模型，不删除源、不改权限、不安装服务；根 README、既有 ZIP、0.1.5 验收与构建记录保持原状。下一步先取得准确固定源码并核查真实协议与身份合同，不能用工作树替代指定提交，也不能重跑旧测试冒充进展。

# 当前检查点 · 0.1.5 / 2026-11-14

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED。** 先读`ACCEPTANCE_0.1.5.md`、`evidence/acceptance-status-0.1.5.json`与`evidence/resume-v015/local-scope.json`。本轮严格只做本地安全开发：无NAS、桌面、凭据/私密配置、权限变化、系统Trash或永久删除；不请求解锁。本轮30项selected安全测试全PASS；0.1.4的100项仍是历史全量记录，不能相加宣称130项全通过。

新实现：supported/unsupported/unknown能力分类、明确拒绝错误；当前成员真实进度和从头重传说明；恢复问题持久化、按完整ID选择待恢复记录、区分应用移动与原路径已存在核验。审查发现的同名菜单错配、取消后队列停滞、历史记录误称本次核验均已修复，safe-v2回归通过。

当前App SHA-256：`dbe337eb2d1b9240fc8ace40e59b16148f21805ab3319ea9581f7157b91360ee`。实际release Probe第二成员写入4MiB后退出99，新进程重新hash首成员并复用，第二成员从零重传，完整payload与源hash一致；在发布前暂停、全部源保留。证据`resume-v015/member-process-recovery.json`；这是本地进程失败，不是SMB断连或已发布整包测试。新增夹具`.test-data/resume-v015`约83MiB保留，不清历史数据。没有新挂载或仓库。

A08安全兼容后备仍无证明，保留fail closed，不普通rename回退；A15真实SMB断连与A18真实NAS/Trash仍未关闭。卡片尺寸/字体代码未改，新恢复选择器和状态文字未做桌面实测。下一轮若仍限定本地，就只执行安全入口`/bin/zsh scripts/test-local-preserving.sh`，不要默认跑包含永久删除/权限变更的完整suite。源码重现可用`python3 scripts/member-recovery-acceptance.py`；fixture仅允许当前项目.test-data内固定标记/布局的APFS目录，状态停止于发布前。

本版产物`dist/ModelShelf.app`、`dist/ModelShelf-0.1.5-arm64.zip`、`dist/ModelShelf-0.1.5-source.zip`。旧0.1.4 App/清单在`dist/releases/0.1.4`，旧ZIP和证据完整保留。独立源码构建/解压使用run-name `local-015`，19.10秒干净构建、签名、源码SHA及安装解压已PASS，见`evidence/delivery-verification-local-015.json`和`dist/DELIVERY_CHECK.json`；不能把archive PASS当桌面PASS。后续真实环境和人工步骤独立列在本版验收报告，本轮不要求执行。

## 0.1.5 P0 映射

| 工作项 | 关联验收 | 状态 | 当前进展/缺口 |
|---|---|---|---|
| P0-01 Mac产物 | A01/A23 | BLOCKED | 已构建；本轮不操作桌面 |
| P0-02 配置/NAS | A02/A08/A15/A19 | FAIL | 能力分类与拒绝通过；真实SMB兼容未解决 |
| P0-03 双栏卡片 | A05/A06 | BLOCKED | 布局代码保持；新版运行验收缺 |
| P0-04 完整包 | A03/A04/A19 | PASS | 明确继承0.1.4扫描/成员证据 |
| P0-05 元数据/详情 | A03/A05/A20 | BLOCKED | 逻辑旧证据保留，新截图缺 |
| P0-06 双向拖拽 | A06/A08/A13 | FAIL | 本轮不操作UI，SMB缺口仍在 |
| P0-07 完整发布后清源 | A04/A07—A12/A16/A17 | FAIL | 不弱化原检查；仅新增发布前源保留恢复，SMB失败 |
| P0-08 暂停取消恢复 | A09/A13—A17/A22 | BLOCKED | 第二成员中断/替物/重传通过；真实断连未验 |
| P0-09 冲突/删除 | A12/A18 | FAIL | 恢复状态/ID选择已补齐；真实NAS/Trash未通过 |
| P0-10 性能/响应 | A13/A20/A21 | BLOCKED | 本轮小夹具，不复验大文件或UI |
| P0-11 路径/持久化 | A02/A15/A19/A22 | BLOCKED | 本地假挂载/身份变化拒绝通过，真实重连缺 |
| P0-12 可复核交付 | A01/A05/A08/A21/A23 | BLOCKED | ZIP/源码/证据归档；实际运行和NAS验收仍缺 |

以下为历史检查点，后续授权以最新本地限制为准；不要照旧段落自动操作NAS、桌面、删除或权限。

# 当前检查点 · 0.1.4 / 2026-11-14

**尚未完成：14 PASS / 2 FAIL / 7 BLOCKED。** 先读`ACCEPTANCE_0.1.4.md`和`evidence/acceptance-status-0.1.4.json`。发布状态对账、晚到冲突改名/取消、删除前书签意图及恢复已修复；100 tests/0 failures、13个C边界用例、五阶段实际Probe崩溃恢复、三种离线/替物模拟及真实APFS跨卷双向通过。不存在本轮真实SMB搬运通过。

当前release App SHA-256：`3e5b4654c3b828092d6201a24a7f2a8bd89dd87c2a99cca3064a66fe5ff92752`。0.1.4桌面打开、真实拖拽、三状态截图、306卡交互仍受锁屏阻塞，已请求手动解锁。0.1.3截图不可改写成0.1.4。此前完整卡片外观/大小/字体/边界布局修复保留，四个UI源文件字节一致。

安全SMB接口缺口仍在；A08/A18的已知失败未修复，A15受阻。新接口边界见`evidence/resume-v014/SMB_INTERFACE_BOUNDARY.md`。不要重复登录来代替兼容性修复，不准普通rename回退。真实Trash/TCC恢复也未通过。不要删除真实模型或修改全局权限。

隔离APFS测试镜像已卸载；`.test-data/cross-v014.sparseimage`保留。新UI合成根为`.test-data/ui-v014/local`和`remote`（后者只是本地APFS，不是NAS）。它含306张本地卡及512MiB文件；未在UI配置。解锁后先通过CUA把正在运行的旧0.1.3实例切到这两个目录并正常退出，再打开0.1.4安装副本，避免旧NAS配置自动重连。最后一次核实的旧实例位置是`.test-data/install-check-013/ModelShelf.app`，锁屏后未再次证明当前进程身份，必须重新核实。0.1.4干净构建/解压复核用唯一run-name `recovery-014`，桌面打开应指向`.test-data/install-check-recovery-014/ModelShelf.app`；安装ZIP解压、签名、源码哈希与17.12秒独立干净构建已PASS，见`evidence/delivery-verification-recovery-014.json`；该副本尚未实际打开。

下一步：解锁后用实际UI完成目录包和五分片双向拖拽，核验独立hash/无嵌套/源清理，记录复制或校验中的真实截图、成员详情、最小/默认/放大窗口、306卡及搜索/暂停。512MiB本机复制很快；如无法持续观察，允许在项目测试根用已有合成夹具调整规模，不模拟进度。随后补真实Trash合成恢复；NAS仅在安全接口与已授权隔离挂载均确认后测试。完成新证据后重新封源码ZIP和全归档审计，不必无故重跑未变核心测试。

旧版本产物/截图/失败日志全部保留；下文历史表不代表当前版本已经执行。

## 0.1.4 P0 工作清单

| 工作项 | 关联验收 | 当前状态 | 对应实现与证据入口 |
|---|---|---|---|
| P0-01 Mac产物 | A01/A23 | BLOCKED | 已构建App/ZIP；实际打开锁屏受阻 |
| P0-02 配置与NAS | A02/A08/A15/A19 | FAIL | LibraryRoot；真实SMB安全能力未补齐 |
| P0-03 双栏统一卡片 | A05/A06 | BLOCKED | 四个UI文件同0.1.3；本版截图/拖拽待验 |
| P0-04 完整包识别 | A03/A04/A19 | PASS | Scanner；tests-v3.log |
| P0-05 详情与元数据 | A03/A05/A20 | BLOCKED | 扫描逻辑通过；本版详情实拍待验 |
| P0-06 双向整包拖拽 | A06/A08/A13 | FAIL | APFS引擎双向通过；本版UI受阻，SMB失败 |
| P0-07 完整目标后清源 | A04/A07—A12/A16/A17 | FAIL | Transfer；本地/跨卷/恢复通过，SMB缺口仍在 |
| P0-08 暂停取消恢复 | A09/A13—A17/A22 | BLOCKED | 100测试和实际进程恢复通过，真实SMB断连未验 |
| P0-09 冲突及删除 | A12/A18 | FAIL | 晚到冲突修复；删除书签恢复通过holding测试，真实NAS/Trash未闭环 |
| P0-10 性能与响应 | A13/A20/A21 | BLOCKED | 512MiB I/O已记录；本版306卡交互待验 |
| P0-11 路径与持久数据 | A02/A15/A19/A22 | BLOCKED | 源离线/替物安全对账通过；真实重连待验 |
| P0-12 可复核交付 | A01/A05/A08/A21/A23 | BLOCKED | 本版实际运行截图及SMB验收仍缺 |

# 最新接续 · 0.1.3 / 2026-11-14

整体尚未完成。本次已修复完整截图暴露的卡片黑底黑字；安装版默认/紧凑/放大/长名/成员详情实际截图通过。先读 ACCEPTANCE_0.1.3.md 和 evidence/ui-appearance-0.1.3/screenshots.json。NAS A08/A15/A18仍未关闭；本版传输中截图及A06/A21复测尚未执行，不重写历史证据。旧0.1.2产物保存在dist/releases/0.1.2；当前安装副本.test-data/install-check-013/ModelShelf.app。

# 当前续作 · 2026-11-14

0.1.2 已实现恢复安全修复，58 tests / 0 failures，真实 Probe 发布后退出99恢复与APFS双向小夹具通过。App/ZIP 构建和实际打开通过；完整截图仍受台前调度影响待补。当前无SMB挂载；安全系统挂载后备未找到，A08/A15/A18未关闭。详见 ACCEPTANCE_0.1.2.md。以下保留历史版本状态，不代表本轮重新执行。

# 工作状态

**当前 UI 优化已实际验证：UI-01/02/03 与操作回归 PASS。** 0.1.1 使用统一卡片和字体布局，真实窗口缩放、306 卡、成员表、六成员/五分片双向拖拽及 2 GiB 暂停/取消通过。最终安装 ZIP 解压、签名核对、独立源码构建及 Finder 打开通过；当前 App SHA-256 为 8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b。新验收入口 ACCEPTANCE_0.1.1.md / UI_REFINEMENT.md。以下 0.1.0 核心基线保留原版本身份，SMB 未通过项保持。

**尚未完成。** 2026-11-01 下午收尾：A01—A23 为 **20 PASS / 2 FAIL / 1 BLOCKED**。实际 Mac 桌面、APFS 文件流程及完整交付证据已验证；真实 SMB 搬运和永久删除未通过，传输中断连仍受阻。详见 ACCEPTANCE_REPORT.md；不得用下列局部通过宣称产品完成。

项目 /Users/user/Projects/Model_Switch，最初为空，无适用 AGENTS.md、无无关修改和 Git 提交。选择已具备工具链的 Swift/AppKit + Foundation/CryptoKit + C，arm64、macOS 14+、零第三方依赖。文字需求优先，未扩展聊天、推理、下载市场或自动冷热调度。

| 工作项 | 实现 | 验收映射与证据入口 | 状态 |
|---|---|---|---|
| P0-01 可运行 Mac 应用 | Sources/ModelShelf；scripts/build-macos.sh | A01/A23；ui-installed-final.json，delivery-verification-final-ui-v4.json | PASS |
| P0-02 本地/NAS 配置 | Models.LibraryRoot；Coordinator.configure/refresh/rebound | A02/A08/A15/A19；ui-smb-offline-final.json，smb-safety-v2.json | FAIL：配置、扫描、重绑定通过；当前 SMB 搬运失败 |
| P0-03 双栏统一卡片 | Views.CardView/LibraryPanel；MainWindow | A05/A06；screenshots.json，实际双向拖拽记录 | PASS |
| P0-04 完整模型包 | Scanner、PackageSpec、人工登记 | A03/A04/A19；tests-final-ui-v4.log，成员截图 | PASS |
| P0-05 元数据与详情 | Scanner；MainWindow.details/search | A03/A05/A20；ui-305-*.txt、截图 16 | PASS |
| P0-06 双向拖拽整包移动 | CardView/LibraryPanel；Coordinator 队列 | A06/A08/A13；ui-mlx-*.json，ui-shards-*.json | FAIL：APFS 双向 UI 通过；SMB 双向失败 |
| P0-07 完整目标后清源 | Transfer；CSafeFS | A04/A06—A12/A16/A17；跨卷、hash、故障及安全门禁 | FAIL：APFS 安全流程通过；SMB 发布/清源能力不足 |
| P0-08 暂停/取消/断连/重启 | Transfer；Store；Coordinator | A09/A11/A13—A17/A22；ui-app-crash-final.json、ui-cancel-copying-final.json | BLOCKED：除真实 SMB 传输中断连外已验证 |
| P0-09 冲突与整包删除 | MainWindow；Deletion | A12/A18；ui-conflict-files.json、trash-finder-restoration.json | FAIL：本地 Trash/确认/范围通过；NAS 永久删除失败，应用直接 Trash 恢复受 TCC 限制 |
| P0-10 性能与界面响应 | 4 MiB I/O；后台队列 | A13/A20/A21；performance-final-v4.json、305 卡及传输交互 | PASS：限已测 APFS 场景 |
| P0-11 路径与持久数据 | LibraryRoot；CSafeFS；Store | A02/A15/A19/A22；根身份、实际强退和重绑定 | BLOCKED：真实 SMB 传输中断连仍待验 |
| P0-12 可复核交付与验证 | dist、docs、evidence、源码/锁记录 | A01/A05/A08/A21/A23 | FAIL：交付文件与截图齐备，必需 SMB 验收未通过 |

以上表格为 0.1.0 基线，证据路径相对 evidence/。43 XCTest / 0 失败；五阶段真实 Probe 退出/重启；实际桌面 App SIGKILL 后恢复；真实不同 APFS 卷双向；真实 UI 目录/五分片双向、冲突改名、暂停/取消/重开、源部分清理失败恢复、305 卡及最小窗口；系统 Trash 和 Finder 恢复均已实际执行。该基线源码 ZIP 在独立目录干净构建，安装 ZIP 解压后通过 Finder 打开，App hash 为 c4de0f2c2aaa2d7b1f517b12ee64ea0fc0119ea8253d0687ec6bf7a1150fb089。0.1.1 未重跑未改动的核心测试，新增 UI 操作及其二进制身份独立记录。

## 本轮关键修复

- 根枚举不共享游标，修复重复扫描和未分配 projector 检查；分片头一致性、缺片/索引/共享缓存拦截不允许人工忽略。
- 目标/源目录身份、临时目录 owner token、源 hash、完整正式目标及剩余成员均重新核对；发布竞争、日志失败和目录同步失败停止危险操作。
- 未完成任务同时锁源/目标；取消排队竞争和旧按钮快照不能改写完成任务。
- 真实 SMB ENOTSUP 后增加源/目标卷不覆盖改名能力预检；绝不回退普通覆盖 rename。
- 离线取消先持久化取消意图，重开及重绑定后的按钮只重试暂存清理，不能重新复制；新增回归测试通过。
- 历史任务保存源侧方向，改变库配置不颠倒历史方向。标准窗口/编辑菜单、详情 Command-W、最小窗口入口已实测。

## 剩余条件与安全收尾

A08/A18 的实际挂载安全能力不足是当前产品兼容性缺口。已做 syscall 探测和官方接口调查，不能再让用户重复登录。A15 的传输中断连依赖它。需先证明一条符合原发布合同的真实 SMB 路径，再继续验收；完整调查见 evidence/SMB_LIMITATION.md。

用户 /Volumes/Share 保留；本任务三个专用挂载均已卸载。NAS 仅留下三个合成目录共 16 个文件、490 字节内容（含失败暂存/探针），精确清单在 nas-synthetic-retained-final.json。三个废纸篓合成条目均已恢复，无待用户处理垃圾。未删除真实模型、公开发布、购买、发消息或修改系统安全设置。

早晨一次性 modelshelf 提醒已删除，不新增重复唤醒。平台旧 goal 仍显示 paused，工具不能设置 active；本轮依照明确续作授权继续，未标记 complete。当前需具体 SMB 能力条件改变后继续，准确恢复入口在 NEXT_SESSION.md。

## 安装版截图补齐 · 2026-11-01 16:08

用户解锁并置前后，最终 ZIP 解压实例的主界面和六成员详情补拍通过；运行进程唯一且二进制 SHA-256 仍为 8c37870a0f72727c963712ac8454f826484350ed290cfd900a9fee34ffcc6d6b。证据见 ui-layout-0.1.1/run-3/34、35 和 installed-process-after-unlock.json，旧空白图 32/33 仍排除。只补证据和归档，没有更改实现或执行新的 NAS 写入，A08/A18 FAIL、A15 BLOCKED 保持。
