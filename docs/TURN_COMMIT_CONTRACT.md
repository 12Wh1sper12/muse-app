# Muse 回合提交与恢复契约（Phase 1.5）

状态为 Phase 4a，物理库 v30，备份快照格式 6，便携封装 1。
范围：角色回合的消息、记忆、状态写入；取消、未知结果、进程重启、重复操作；分支/选中版本变化；legacy/coordinator 路径。

## 1. 单一提交边界

协调器执行由 run、attempt 和作用域标识。Phase 2c-2 在正式 strict 入口另用受信的逻辑操作 ID 关联原始模型快照和后续尝试。

```text
runId + attemptId + (sessionId, storyLineId)
```

生产严格路径的唯一提交边界是 `TurnCoordinator.execute` 调用 `TurnRepository.commit` 的短 CAS 事务：

1. Provider 运行期间只生成 provisional token、事件和 `TurnCommitBuffer` / `TurnBusinessPatch`，不持有数据库事务。
2. `TurnRepository.commit` 在同一短事务内校验租约、session/story revision、已 stage 的 effect、消息/业务 patch，并写入 terminal committed/conflict 事件。
3. 只有该事务成功后，`_GenerationBridge.flushCommitted()` 才向 UI 发布角色完成和消息；事务失败时 provisional 事件不可伪装成持久消息。

因此，Phase 2 的消息、私有摘要、私有向量记忆、角色状态和公开提交策略必须全部成为同一个 `TurnBusinessPatch` 的成员，由同一个 `TurnRepository.commit` 原子应用。禁止在 Agent、工具或 Provider 回调中增加第二条直接写库路径。

默认直连路径由 `generation_handler.dart` 直接写业务库，保留用户行先保存及角色局部失败语义。每次实际 SQLite 持久提交维护自身的有效历史身份。

## 2. 四种恢复语义

### 取消

- durable commit 开始前取消：回合标为 `cancelled`，staged effect 默认丢弃，未有持久业务消息；已流给 UI 的 token 只是 provisional。
- durable commit 已开始后取消：取消不能撤销已提交事务；调用方必须读取 run journal 决定 `committed`、`conflicted` 或未知，不能按取消意图猜测回滚。
- 取消是幂等意图；最终状态只能由持久 run phase 证明。

### 未知结果

- Provider/进程/连接在提交结果返回前消失：状态是 `unknown`，禁止自动重发同一逻辑回合，也禁止把 provisional 输出当成已提交。
- 先按 `runId` 读取持久 journal；若 phase=`committed`，重放 committed events；若 phase=`cancelled`/`conflicted`，结束原回合；若 phase=`failed` 且未进入 durable commit，可用新 attempt 重试；若仍为 active/committing，先走恢复扫描。

### 进程被杀与重启

- 启动恢复扫描只处理租约过期且非 terminal 的 run：标记 `failed/abandoned`，清理未提交 effect，不把 provider 未知输出恢复成消息。
- 已有 `committed` run 不重复应用业务 patch；按 `runId`/effect 查询重放已提交事件即可。
- 当前代码的保守策略是放弃非 terminal run，而不是自动续跑 Provider；Phase 2 若需要恢复私有状态，必须沿用同一 run/effect 身份并新增明确恢复状态，不能隐式重发。

### 重复操作

- `runId` 绑定 session、story line 和 owner；跨作用域重用直接拒绝。
- `effectId` 在 run 内唯一；相同 effectId 且 kind/scope/fingerprint 相同是幂等 duplicate，相同 effectId 搭配不同内容是硬失败。
- 角色消息 effect 的内容指纹必须覆盖 storyLine、characterId 和正文；Phase 2 私有摘要/状态 effect 采用同样的 `(runId, attemptId, effectId, fingerprint)` 键，不使用时间或模型输出顺序作为幂等键。

## 3. 分支与选中版本变化

冻结规则：共享摘要和会话向量块属于**公共有效事件投影**，有效投影键为：

```text
(sessionId, storyLineId, effectiveHistoryRevision, effectiveHistoryDigest)
```

- `effectiveHistoryDigest` 对按 createdAt/rowid 排序的有效消息投影做稳定摘要。按 `(sessionId, storyLineId)` 比较一次实际 SQLite 持久事务前后的规范序列。序列变化时，该线的 `effectiveHistoryRevision` 在同一提交中推进一次。直连用户行与各角色回复分别提交。分组重生成的截断、原版本变更和替换回复共享一次身份推进。coordinator 对整笔业务补丁只比较一次，取消、回滚和已提交重放保持基线身份。
- 同值编辑、未选版本的正文编辑及旁路 variant 保留有效身份。显式切换故事线按既有契约推进目标线 revision。每次持久提交只在最终有效序列发生非追加变化时推进该线的 `non_append_revision`。
- 状态随楼层（`core/state_snapshot.dart`）：每次有效序列变化，`finalizeEffectiveHistoryMutation` 在同一事务里让 `actor_state` 跟着当前线的最后一条有效消息走。新出现的或仍是最后一条的消息把当前状态存成它 `provenance.state_snapshot` 里的快照；较早的消息成为最后一条（删消息、切版本、重生成取消选中）时，状态设回它的快照，没有就往前找最近一条，整段历史都没有快照则不动。重生成和继续写在 coordinator 的工作副本开头由 `rewindStateForVersion` 设回目标之前（继续写为目标自己）的快照，回合失败随副本丢弃，提交时和新版本一起落库；legacy 直写路径没有这一步。非当前线不动，它的状态在故事线快照里。
- 正式 Gateway 和兼容 API 委托同一受作用域约束的消息编辑及删除事务。coordinator 在提交事务内对比应用业务补丁前后的有效 digest，整库恢复在其事务内恢复 revision 并重算声明的 scope digest。删除会话移除活 scope，删除故事线移除活线及其公共摘要、私有摘要和 Agent 状态。删当前线回到 main 时，main 自身的历史保持原身份。
- 普通聊天的消息、分组版本和 Trace 读取只在会话声明的有效故事线上进行。读取与作用域检查使用同一视图，消息修改在写事务内复核有效线。仍存活的非当前线沿用既有读取和编辑规则。退役线的历史数据按归档与备份契约保留。
- 无来源 cursor、只有全量 digest 的记忆必须与当前 `(sessionId, storyLineId, effectiveHistoryRevision, effectiveHistoryDigest)` 完整匹配；任一历史身份变化都使其失效。
- 带可靠来源 cursor + 前缀 digest 的记忆只证明其来源前缀；后续纯追加或 cursor 之后的变化不使其失效，cursor 缺失、cursor 及更早历史被编辑/截断时必须拒绝。详细分级见 §8。
- 向量记忆行沿用 session/story scope，并按 owner + namespace 在候选生成阶段过滤；旧 key 或无证明行不得通过相似度检索重新混入新分支，也不得先取 Top-K 再事后删除。

## 4. legacy 与 coordinator 对照

| 语义 | legacy 默认路径 | coordinator 路径 | 契约状态 |
|---|---|---|---|
| Provider 外不持事务 | 已满足 | 已满足 | 已冻结 |
| 回合租约、run/attempt journal | 无 | `TurnRepository` 已有 | coordinator 满足 |
| 消息/业务 patch 单事务 | 直接写消息/状态 | `TurnBusinessPatch` + CAS | legacy 冲突，Phase 2/3 迁移 |
| provisional 与 committed UI 事件分离 | 部分由现有回调维护 | bridge 明确区分 | coordinator 满足 |
| 取消/未知结果读取 journal | UI/gateway 兼容处理 | run phase/commit result | legacy 仍较弱 |
| 进程重启 | 无统一回合恢复 | 启动 stale sweep/abandon | coordinator 满足保守策略 |
| 重复 effect 幂等 | 依赖业务已有版本/ID | effectId + fingerprint | coordinator 满足 |
| 分支后摘要/向量失效 | 按 §7/§8 来源证明分级；legacy 未分类行仅供非 strict 兼容 | 按 §7/§8 来源证明分级；提交后取得真实 cursor 与 committed 身份 | 2b-3 已落地摘要、读取与拒绝规则 |

## 5. 可测契约

- `TurnRunMachine`：取消进入 terminal cancelled；commit 只接受 base revision 匹配且 committed revision 前进；revision mismatch 进入 terminal conflicted；provisional token 不产生 committed event。
- `TurnRepository`：相同 effectId/fingerprint 重放为 duplicate；不同 fingerprint 拒绝；已 committed run 的 committed events 可读且不重复增长。
- `TurnCommitBuffer`：scope 不匹配、business patch 与 message mutation 混用、重复应用边界均硬失败。
- Phase 2 新增：分支/选中版本变化后的 scope key 不匹配必须拒绝旧摘要/向量块；回放 committed run 不得重复创建私有状态。

## 6. 冲突清单与风险

1. legacy 仍存在直接业务写路径，与“单一提交边界”冲突；本阶段只记录，不改默认 coordinator 或迁移生产路径。
2. `effectiveHistoryRevision/digest` 的唯一实现与事务维护已由 2b-1 落地；向量读取不再以“没有 digest”兜底放行，而是按 §8 分级证明，来源不明者 strict 零注入。
3. D3b MuMu 失败不能证明生产恢复契约已通过：watcher 未启动 restore producer，AVD 对照又因空间不足未执行；详见本批报告。
4. 取消、未知结果和恢复语义在 legacy UI 仍有兼容性分支；新私有状态不得接入 legacy 直接写口。

## 7. C4 摘要与 scoped 写入

`core/scoped_summary.dart` 是公共和私有摘要的 scope、证明、调度和 CAS 写边界。v27 分别存于 `conversation_public_summaries` 和 `character_private_summaries`。opaque Agent 状态存于 `character_agent_states`，其授权和全量来源独立核验。

### 触发与来源

- 工程触发初值为 **12 条新有效消息 OR 约 3000 个未摘要 token**，token 复用 `core/tokens.dart` 的启发式估算。`refreshScopedSummary` 的 `messageTrigger` / `tokenTrigger` 参数允许后续工程调优；它们不是协议安全边界。legacy `conversations.memory` 的 20 条触发与写法保持不变。
- 摘要内容来自调用 key 对应的 `(sessionId, storyLineId)` 当前有效公共事件投影。public 限原会话和故事线。private 和 strict Agent readiness 共用固定授权校验，要求 owner 为当前成员、角色属于该作品或为全局卡、同 owner 的持久卡修订真实存在、该修订与生成使用的会话固定修订一致，并具有合格的 `provider:model` ID。strict 额外检查遗留记忆和 Agent 状态的可用性。
- 摘要精确覆盖当前历史时返回 `unchanged`。仍有有效旧前缀时，用游标后的未覆盖消息判断触发阈值，低于阈值保留旧行和注入资格。旧证明缺失或失效时立即停止注入，并以当前全量历史判断触发阈值。
- 达到阈值后，direct 和 coordinator 都用下述规则选择输入。新 cursor、revision、digest 和非追加计数绑定本次覆盖的完整来源。模型输出为空、生成期间来源变化或行 CAS 冲突时，本次尝试不写入。
- 刷新结果的 `input` 同时携带可用摘要正文、所覆盖的 revision/digest、稳定 cursor 及物理 rowid。`observedHistory` 单独记录本次看到的全量身份。低于阈值、空输出或冲突时只有可重新证明的正文才会随 `input` 返回。授权在生成期间发生变化时结果不携带私有摘要。

### 已存摘要的读取证明

允许读取的旧前缀必须同时满足：

1. 旧行具有非空白正文，稳定 cursor、物理 rowid、prefix digest、全量 effectiveHistoryDigest 均完整。cursor 与 prefix 指向同一消息。空占位的元数据不参与覆盖范围或阈值计算。
2. 旧 `effectiveHistoryDigest == summaryPrefixDigest`，证明旧摘要覆盖了当时的完整有效历史。
3. 当前有效历史仍含该 cursor，稳定 message ID 与物理 rowid 均未变；按当前有效事件顺序重算到 cursor 的 digest 与旧 prefix digest 完全相等。
4. 有后缀时，当前 `effectiveHistoryRevision` 严格大于旧来源 revision。游标为当前尾部时，当前 revision 和全量 digest 均须与存储的值相等。
5. 当前 scope、owner 和固定授权通过校验。私有摘要的授权 digest 必须匹配本次绑定、卡修订与作品归属。便携恢复重映射活 cursor 的 rowid。coordinator 工作副本保留捕获时的 rowid。

任一条件失败即拒绝注入。来源精确匹配或旧前缀通过读取证明时可进入 `[Public Summary]` / `[Private Summary]`，实际请求继续执行 §8 的发送前复验。legacy `[Memory]` 沿用原容器。

### 增量资格

- 在已有可读覆盖证明且存在新增后缀的前提下，摘要行的 `non_append_revision` 必须存在且与故事线计数相等。满足时仅发送旧摘要正文和新增后缀。缺证据或计数失配时发送当前完整有效公共历史。
- 对比每次持久写入前后的规范有效序列。纯追加推进历史 revision。编辑、删除、截断、换选、回填和重排，只要改变有效序列且超出纯追加，同时推进非追加计数。分线隔离。编辑并改回的两次持久操作都会留下证据。
- 整线共用计数。游标后非追加编辑也使下次刷新全量生成，仍可证明的旧覆盖继续用于摘要注入。迁移行的计数字段为 NULL，达到阈值并全量生成后才有增量资格。

### 写入与提交身份

- direct 路径在模型外捕获来源和已验证授权，模型完成后于短事务内重读。来源 revision/digest、尾游标物理身份、授权或摘要行变化时，返回 `conflict`。
- projected 在 public 摘要之后，按成功完成且正文非空的发言角色串行刷新 private 摘要。direct 和 coordinator 共用阈值与冻结授权核验，复用实际角色模型，包括 strict 已冻结的逐角色覆盖。模型输入限当前线的有效公共事件及可证明的同 owner 旧摘要。取消、空输出、授权撤销或来源失配时不保存本次私有摘要。
- opaque Agent 状态有独立授权及全量来源戳。strict 捕获工作副本时核对计划发言角色，并记录其余在役成员中同样通过验源的行。每次请求和提交复核这些行与原授权。没有合格基线的非发言成员不参加推进。一次有效历史变更提交在 `finalizeEffectiveHistoryMutation` 之后用真实 revision 和 digest 更新已验证状态，CAS 按原整行匹配，状态 revision 加一并更新 `updatedAt`。失败、取消、冲突、撤销和已提交重放不会推进这些状态。
- coordinator 将确实重算的摘要、来源及已验证授权纳入冻结业务补丁。冻结时复核正文、完整历史与授权。提交事务先做 live 基线 CAS，在消息变更同一事务中确定非追加计数。复核已提交全量 digest、摘要行、尾游标、授权及续算所用计数，才用真实库的 revision、digest、非追加计数和 cursor rowid 重绑本轮新摘要。任一不符则回滚整笔提交。
- 普通删除按实际删行判断是否改变有效历史。分组重生成在实际删尾时清理旧 public 摘要、在役成员的旧私有摘要和 Agent 状态。工作副本执行同一清理，live 提交时只保存本轮从替换后历史重算并通过复验的摘要，已清理的 Agent 状态需经显式验源。记忆引用和 journal 归档按真实库的实际删行处理。
- 仍存在的会话和故事线保留退员私有摘要和 Agent 状态的原值和身份戳。freeze 允许未变的历史行，拒绝对退员键的新增、更新或删除。角色归队时分别校验当前授权和原历史证明。只写摘要或只写状态时，其授权和身份更新限本表。整线、整会话删除按各自原有规则清理。
- coordinator 在工作副本捕获派生项的来源 ID、正文、角色、owner 和有效前缀 digest。冻结的 business patch 包含这些字段，`turn_business_state` effect 的指纹随之变化。提交事务先应用业务写入并取得真实 revision，再由 `ingestCommittedDerived` 对照已持久化来源。失配项跳过，合法项从真实消息取得向量输入并写入证明。后续事务步骤失败会一起回滚消息、记忆和终态，同 attempt 成功重放只写一次。

## 8. 记忆读取与 namespace 路由

v27 新增独立 `visibility=global` 的写入和备份。召回沿用 §8 的策略。有效历史与 digest 的规范实现为 `core/effective_history.dart`，向量记忆仍沿用下述来源分级。

### 读取与历史证明

1. 会话内召回先限定 `(sessionId, storyLineId)`，再限定 owner 与 namespace。跨会话兼容召回要求同作品、源会话为 legacy、owner 同时是源和目标会话成员，且每条记忆所属的源故事线仍存在。旧会话缺少故事线配置时按现有解码规则识别 main。移除故事线后保留的 legacy 行退出候选。public 限原会话，independent 目标和 strict global 的跨会话候选均为空。
2. `private` 只能由同一 `characterId` owner 读取；`public` 可由同会话、同故事线的授权 Agent 读取；非 strict 的 `legacy_unclassified` 仅作显式兼容，且同样按 session/storyLine 隔离，strict 不读取。
3. `source_message_id != null` 时，`effective_history_digest` 表示到该稳定消息 ID 为止的有效公共历史前缀 digest。cursor 必须仍在同 session/line 的有效历史中，前缀重算相等，且记忆 revision 不得比来源更新。后续纯追加或 cursor 之后的变化不使记忆失效；cursor 缺失或前缀变化即拒绝。
4. `source_message_id == null` 且 digest 非空时，digest 是全量历史身份；session、storyLine、revision、digest 必须完整精确匹配。digest 为空的 public/private 来源不明，不得注入；`legacy_unclassified` 不得借此进入 strict。
5. source cursor 是写入方对“派生只依赖该有效公共历史前缀”的声明。若派生还读取私密卡、旧摘要、其他记忆或运行时状态，前缀相等不充分：该类必须使用全量身份精确匹配；无法证明时拒绝 classified 写入/注入。动态记忆管理器目前消费旧记忆，故继续只写明确的 `legacy_unclassified`，不伪造 cursor。
6. 在同一数据库读取视图内按 scope、owner、namespace 与历史证明生成候选，再进行向量评分、跨会话去重和 Top-K。格式化保留实际注入的记忆行和 scoped 摘要身份，供角色请求准入使用。

### 角色请求准入

- 每次携带向量记忆或 scoped 摘要的角色 `llm.streamWithResult` 调用前，包括自动续写，在同一真实库事务内复核目标会话、故事线和发言成员。按 ID 定位记忆行，比较正文、格式化权重、session/line、owner、可见性和来源证明，并重跑候选授权。私有摘要进入 prompt 时要求其授权修订与本轮角色实际使用的固定修订一致。准入比较摘要正文、存储行、来源戳和格式化时的完整授权。读取事务结束后调用 provider。
- coordinator 的 prompt 可含工作副本中的本轮用户输入与先前发言。被注入的持久记忆、scoped 摘要及其可撤销授权以上述真实库复验为准。复验失败时拒绝本次调用，coordinator 丢弃本轮 provisional 业务补丁，直连已落库的消息沿用现有持久化语义。
- 准入保证覆盖复验读取视图中的变更。调用期间发生的后续编辑、删除或撤销由下一次准入或提交校验处理。已经发出的请求无法撤回。

<a id="strict-会话灰度"></a>

### Strict 会话准入

- `conversations.isolation_mode` 定义持久会话模式，`isolation_revision` 为单调递增的并发栅栏。默认建会采用 Strict，可通过 `--dart-define=MUSE_NEW_STRICT_SESSIONS=false` 暂停新开户。`ApiClient.forDatabase` 的测试覆盖策略可以建立兼容会话或撤销 Strict 运行许可。持久 Strict 会话的许可或验源失效时拒绝生成。
- Strict 强制使用 coordinator、projected 和 `quarantine_on_hit`。每名计划角色先校验基础绑定授权和采样，再选取本线的逐角色覆盖或基础模型，合并会话采样并冻结有效参数与实际路由证明。独立导演、legacy 和非 strict projected 角色继续从旧会话单值解析。Strict 角色只有明确确认后才采用旧值。
- 新会话在创建事务末尾使用最终公开历史建立全员基础绑定和干净状态。模型未配置或无效时，建会、开场和已保存首句仍提交，故事线记录待初始化。玩家配置服务后主动生成，按稳定消息 ID 复用已保存首句。生成前置检查通过且失败回合可重试时，页脚仅提供原回合的重试动作，发送入口也执行同一重试，复用已冻结的 SNAP-01 快照。取消后可为同一条已保存首句发起新尝试。幂等创建重放读取原回执。
- Legacy 会话首次阅读时可以持久记录「保留旧模式」。随后仍可从会话配置预览升级。迁移确认占有 SQLite writer 后重查模式 revision、有效历史、固定卡、世界书来源、覆盖与待归档记忆，原子提交绑定、状态和归档并切换 Strict。会话共享摘要转入仅归档字段，当前线签发干净状态，其他线进入待迁移。在补齐固定卡绑定后的精确绑定范围内，原草稿和恢复身份继续有效。
- Legacy 生成的直接业务写事务在读取写入基线前取得 writer 并核实会话仍是 Legacy。切换到 Strict 后，旧连接持有的回复或副作用会在写入时被拒绝。使用 coordinator 的兼容回合在提交边界同样检查模式。
- 切换故事线在同一事务内推进目标线的历史 revision，并按原授权和原历史证明推进目标线已验源的在役角色状态。过期状态仍需验源。
- 当前活动故事线待迁移时，模型与会话配置页引导通过升级向导完成迁移，模型、绑定、路由核验与采样控件在迁移完成后按该线状态提供。通过备份恢复的待迁线在升级中核验本机路由。
- 活动故事线最后一名成员首次确认合法基础绑定时，配置事务为缺失状态的已授权成员建立 `{"version":1}`、revision 0 的干净状态，并绑定同一事务读取的全量历史和各自授权。旧状态可在配置页逐角色显式重置。确认使用预览时的线、成员、固定授权、历史、原状态和待处置记忆作 CAS。
- 未确认的 `legacy_unclassified` 记忆和非空 `conversations.memory` 均会阻断 Strict readiness。用户可确认将本线未分类行标为 `is_superseded`，在原元数据记录归档版本，并将会话级旧共享摘要转存至 `archived_legacy_memory`。
- v28 的 `conversations.strict_model_overrides` 是可空版本化 JSON。每条活线维护独立 revision、角色覆盖和旧值的处理证明。短写事务核对活动线、成员、固定资料和该线的原设置。统一覆盖一次写入确认名单，为每名成员保存同一动作 ID。单角色修改、清除、成员离开及删线按作用域更新。设置保存与角色绑定、历史 revision、独立 Agent 证明各自独立。
- 首道 gate 在 provider 请求和持久化业务写入前执行。在 live 读取视图内，`requireStrictAgentReady` 核对授权、遗留未分类行，以及每个发言角色的独立状态对原持久全量历史的证明。后续请求继续核对这组冻结来源，角色首发和续写保留实际派生输入复验。工作副本里的用户输入与角色输出只供本轮计算。
- 受控工具和 Reviewer 的 `CapabilityScopeViolation` 终止本次执行。作用域错误不进入工具回灌或 Reviewer 通过结论。导演命中该异常时终止回合，向界面返回 `director_scope_violation`。
- 首个依赖模型计划的请求前，在已有 journal 持久化 `turn_model_snapshot`。schema 2 按计划记录每名角色的 `binding`、`session_agent` 或 `session_all` 来源，后两者含覆盖动作 ID。同一统一覆盖动作的已计划角色须共用实际模型及路由证明。取消时计划条目仍可用于对账。
- SNAP-01：首次 HTTP 前，同一 preparation 短事务保存既有 `generation_worldbook_snapshots` 完整物料/扫描结果及 `turn_model_snapshot`；任一步失败整组回滚。strict 新用户行仍在工作副本，故此类恢复证据用合法 `anchor_type=none`，靠作用域和逻辑 operation ID 定位，不制造尚未提交的消息锚。恢复表行和 preparation journal **不是业务提交凭据**，失败/取消后可以存在，业务行、历史 revision、记忆与 committed receipt 仍为零。
- 已确认失败的显式重试以同作用域操作 ID 和原摘要取得新执行尝试，写入 `turn_model_snapshot_attempt`。先校验既有世界书信封，再以原 journal 的 `worldbook_source_digest` 和 `worldbook_scan_digest` 分别绑定物料（含原 scanner state）和扫描结果，不接受仅重算自摘要的替换包。复用原 session/character 命中、解释、状态推进与概率结果，零新掷骰；模型、路由和采样仍取原快照。缺失/损坏/失配/跨作用域证据均拒绝，绝不实时回退。旧 journal 缺材料时同样拒绝；继续验证 model schema 1/2。当前存储版本见 §9。
- 恢复材料不等于永久授权。每次请求及提交仍检查 live 白名单、固定卡/成员/历史/独立私态和实际路由；世界书另外检查当前作品归属、source policy、挂载、固定修订与条目资格。本补项只放行 lore `content` 文本编辑（书名/说明不是授权）；其他条目/扫描配置变更保守拒绝。strict 不继承 W2 允许源书删除/卸载的放宽。重试不能覆盖用户已更新的世界书配置。已保存截断的续写沿原消息模型参数凭据；取消后主动重发读取当前设置并开启新操作，结果未知先只读核对 run。文件重开可核验恢复证据，但不得凭数据库或导入历史 attempt 铸造 UI 重试许可，沿用 Gateway 现行显式授权。
- SNAP-01 Round2：首发与恢复在每次实际HTTP前的live读取事务、以及reserved commit写事务中，必须重新读取真实持久世界书行（整行/身份/信封）及原model journal，核对原source/scan摘要、准备digest、当前run/attempt与全部历史preparation的实际run/attempt归属。不能以缓存、内存材料或live配置替代持久证据。只有全新操作的preparation短事务可以首次创建物料与original事件；合法显式retry只能在preparation事务追加新的attempt引用，不能补造原物料或journal。strict业务apply与普通journal重放不得补造缺失证据。缺失、损坏、合法自摘要替换、身份/digest/journal失配均fail-closed；HTTP前零新请求，在途失败则业务/历史/记忆/effects/committed receipt零新增。strict准备事件重放冲突按gate failure清除staged effects；不可核实journal时UI保持unknown并先只读核对，不伪造可信失败收据。普通内容编辑仍恢复OLD，授权撤销仍拒绝，非strict W2语义不变。
- 第二道 gate 在 `TurnRepository.commit` 短写事务内复核 live 历史、白名单、固定授权、模型快照引用及恢复证据未变；恢复 strict 的工作副本还须以与发包前相同口径复验 live 世界书归属/policy/挂载/资格，撤销归类为 strict gate failure 并撤回 staged effects。检查通过后原子应用业务补丁和 `turn_model_snapshot_committed`；已存在的相同世界书证据只核对不重插，异值拒绝。准入失效撤回整轮 provisional 业务，保留失败结果和输入。删故事线清理该线（含失败尝试）的世界书恢复材料；删会话清理其全部材料，journal 按原退役规则处理。

### 写入路由

1. `ingestDerived` 与 `ingestCommittedDerived` 共用纯消息来源校验。同一事务内在真实 session/line 的有效历史中定位稳定消息 ID，要求正文、角色和 owner 与来源一致。有 owner 时要求其仍是会话成员。向量、正文和 proof 从校验通过的持久行派生。默认 agent 路由写 `visibility=private` 且要求非空 owner，普通无 owner 的用户消息跳过。
2. `MemoryWriteRoute.publicMemory` / `globalMemory` 只接受 `authorizedSource` 或 `userOperation`。路由由调用方的显式授权决定，模型正文不参与。授权 public 将同源有效消息写入原会话的 `visibility=public`。显式 global 写入将同源有效消息放入 `visibility=global`，要求有效 owner 及作品归属。global 版本链限同会话、故事线、owner 和 visibility。当前的 strict 跨会话召回为空，legacy 跨会话召回只消费合法兼容行。新 global 行也不进入会话内候选。
3. `ingest` 是显式 v25 兼容写口，只写 `legacy_unclassified` 且不伪造来源证明；legacy 与 classified 的版本链候选也按 storyLine/namespace/owner 隔离。

## 9. 备份证明与原子恢复

- JSON、便携包预检和实际恢复共用验证。v30 导出声明 `version=1`、`formatVersion=6`、`physicalSchemaVersion=30`、`v30PhysicalContract=1` 和 `effectiveHistoryDigestVersion=2`。格式 6 保存隔离模式、决定、待迁线和归档摘要。恢复后所有 Strict 活线必须在本机核验角色模型及覆盖路由。便携资源封装为 `packageVersion=1`，模型凭据与本机核验结果留在本机。
- v25、v27、v28、v29 快照恢复为 Legacy 待决定，保留已有授权证明。v29 格式 5 保留隔离候选和审计。v28 格式 4 与 v27 格式 3/4 的消息默认公开，审计为空。v27 的模型覆盖默认为空，schema 1 模型 journal 保留原始载荷和摘要。
- 历史清单精确覆盖每个会话的 `main` 和各活故事线。恢复 journal 后复算有效历史 digest，对照清单中的 revision 和非追加计数。摘要保留原逻辑身份与计数，活游标仅按稳定 ID 重映射目标 rowid。原规则允许保留的退员历史摘要保留其物理戳。
- 私有摘要和 Agent 状态分别验证绑定与来源。活摘要使用覆盖证明。持有授权戳的活 opaque 状态使用当前全量证明。物理 v26 迁入且来源未知的状态保留原内容和历史戳，授权戳为空，strict readiness 拒绝。退员历史状态按原作用域及固定授权规则保留。
- 带来源的 classified 记忆核验真实消息、正文、角色、owner 和 scope。global 必须具备来源证明和 owner，版本链与 private 分开。删掉来源消息时清空引用并将过期 classified 行标为 `is_superseded`，保留历史证据。兼容 legacy 记忆和退役线 public 归档沿用原规则。
- 兼容 pre-v26 快照沿用旧导入路径。已声明的内部 v26 快照拒绝导入。缺声明、不支持的版本及证明与内容失配分别报告。校验失败回滚 SQLite 全库替换，便携包预检通过后才登记操作或发布资源。归档 journal 的原载荷和序号照原协议保留。
- 物理 v26 升级与备份导入是独立路径。原生 SQLite 事务同时完成载体拆分、变更证据、global 约束、数据转换、校验和 `user_version` 发布。物理结构说明见 [V26 物理 Schema](V26_PHYSICAL_SCHEMA.md)。
- v25、v27、v28、v29 与受保护的 v26 中间态沿历史链升级到 v30。文件升级先验证源结构，并用 WAL checkpoint 和 SQLite 一致性备份生成保护副本。同一事务追加列与触发器、验证物理契约并发布 `user_version=30`。历史会话默认回填 Legacy 待决定，保留原绑定、状态与审计。早于 v18 的绑定回填只查询当时存在的列。事务失败保留源版本、行和 journal。
- v27 文件库及格式 3 快照保留旧步长产生的绝对 revision 和非追加计数。新事务从已持久值继续推进。全量证明要求当前来源精确匹配。合法旧前缀继续按稳定 ID、digest 及相应物理游标规则校验，C4 按非追加证据判断增量或全量重建。

## 10. 输出隔离与人工公开

- Strict 回合固定使用 `quarantine_on_hit`。兼容回合默认 `warn_and_publish`，调用方可选择隔离策略。Phase 4b 起聊天工作区默认启用 coordinator。Legacy 会话可通过 `--dart-define=MUSE_TURN_COORDINATOR=false` 回退。
- 发布门扫描最终正文及可能回写剧情运行时的结构化输出。隔离策略查本人卡私密前缀和发言角色尚未合法获知的他卡私密前缀。候选与隔离审计同事务写入。理由只记录命中类别及计数。隔离策略的 provisional 正文只流给玩家，journal 保留顺序与角色 ID。
- 公共有效历史按 `(created_at, rowid)` 查询 `public`、非旁路且有效版本的行。摘要、记忆、公开预览、工具和同轮发言沿用这个口径。工具遇到隔离 ID 或失效版本的授权输入时拒绝读取。digest 字段结构与版本 2 沿用。
- 工作副本冻结消息可见性与作用域内既有审计。新隔离审计与消息、状态、摘要和终态一起提交。审计的历史计数按真实提交前后记录。同轮玩家消息仍可推进公共历史。
- 重新生成命中隔离时保留原公开版本的选中状态与后续历史。独立原消息升为组首版，隔离候选作为组内未选中的新版本入库。公开在同一事务内切换组内公开版本，以原历史验源在役 Agent 状态并按 CAS 推进到新历史。非追加变更清理该线公共与在役私有摘要，末尾追加保留可核实的旧前缀。丢弃隔离候选保留审计，有效历史、Agent 状态和摘要保持原值。公开重生成删尾也保留隔离审计。
- 玩家阅读流展示隔离候选正文与「已隔离 · 仅你可见，未进入其他角色上下文」，提供「编辑后公开」「仍要公开」「丢弃」。编辑后公开预填保存的候选正文，仍要公开使用保存的原文。普通消息编辑拒绝修改隔离行。阅读流和编辑弹窗均隐藏原始隔离原因。测试与验证入口见 [模块索引](CONTEXT_INDEX.md)。
