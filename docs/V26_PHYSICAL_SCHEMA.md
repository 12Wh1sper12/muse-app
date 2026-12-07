# Muse v26 物理 Schema 冻结（Phase 2a 阶段一）

状态：**文档冻结，未实施**。批准窗口：2026-11-17，用户批准 Phase 2a 阶段一；设计依据为 `CHARACTER_AGENT_ISOLATION_DESIGN.md` §13/§14/§17 与 `TURN_COMMIT_CONTRACT.md`。基线为 schema v25、`f28a3aa`。

本文把 §13 的逻辑最小模型落成 SQLite/Drift 物理契约。本文只冻结列、约束、索引、迁移和备份语义；不改变生产数据库，不修改 `schemaVersion`，不生成 `app_database.g.dart`。

## 1. SQLite 类型与通用约定

- `TEXT` 表示 UTF-8 字符串；JSON 列仍以合法 JSON 文本保存，不能把任意 Dart 对象序列化后直接落库。
- `INTEGER` 表示整数；Drift `DateTimeColumn` 继续按现有 SQLite 时间整数存储，使用 UTC 语义。
- `PRIMARY KEY` 与 `UNIQUE` 是 SQLite 约束；业务引用仍必须在应用事务中显式校验，因为当前数据库不依赖全面物理外键级联。
- 所有新 digest 使用小写十六进制 SHA-256；空 digest 只表示“没有已确认的 scope/prefix”，不得表示未知内容已经安全。
- 所有 revision 从 `0` 开始，成功提交只允许单调递增；失败、取消和未知结果不得推进 revision。

## 2. 新表：`character_agent_bindings`

每个会话/故事线/角色一个冻结的角色 Agent 绑定。没有一行不代表可以猜测绑定；strict/projected 读取必须 fail-closed。

| 列 | SQLite 类型 | NULL/默认 | 约束与语义 |
|---|---|---|---|
| `session_id` | TEXT | NOT NULL | `conversations.id` 的逻辑引用 |
| `story_line_id` | TEXT | NOT NULL | 故事线标识；不得空字符串 |
| `character_id` | TEXT | NOT NULL | `character_cards.id` 的逻辑引用；不得空字符串 |
| `card_revision_id` | TEXT | NOT NULL | 冻结的 `card_revisions.id`；不得回退到 current projection |
| `model_id` | TEXT | NOT NULL | 已解析的 provider:model 身份；不得为空 |
| `preset_json` | TEXT | NOT NULL DEFAULT `'{}'` | 已解析的采样/Preset 快照，必须是 JSON object |
| `revision` | INTEGER | NOT NULL DEFAULT `0` | 绑定 CAS 版本 |
| `created_at` | INTEGER | NOT NULL | UTC 创建时间 |
| `updated_at` | INTEGER | NOT NULL | UTC 最近修改时间，不能早于 `created_at` |

主键：`(session_id, story_line_id, character_id)`。
索引：`(session_id, story_line_id)`；`(card_revision_id)`。
逻辑校验：会话、故事线和角色必须存在；卡修订必须属于该角色；绑定变更不得静默改写既有 turn snapshot。

## 3. 新表：`character_agent_states`

每个绑定的私有摘要、私有状态、游标和 C4 前缀证据。表内不保存“公共摘要 sentinel 行”；公共摘要使用第 4 节的窄表。

| 列 | SQLite 类型 | NULL/默认 | 约束与语义 |
|---|---|---|---|
| `session_id` | TEXT | NOT NULL | 会话作用域 |
| `story_line_id` | TEXT | NOT NULL | 故事线作用域 |
| `character_id` | TEXT | NOT NULL | 私有 owner；必须与 binding 对应 |
| `private_summary` | TEXT | NOT NULL DEFAULT `''` | 角色私有摘要；正文不进入普通 message provenance |
| `summary_cursor_message_id` | TEXT | NULL | 已摘要前缀末端的稳定 message ID |
| `summary_cursor_rowid` | INTEGER | NULL | 同一前缀末端的 SQLite rowid 证据；只作 prefix 证据，不作跨备份身份 |
| `summary_revision` | INTEGER | NOT NULL DEFAULT `0` | 私有摘要版本 |
| `state_json` | TEXT | NOT NULL DEFAULT `'{}'` | 版本化私有状态 JSON object |
| `revision` | INTEGER | NOT NULL DEFAULT `0` | 状态 CAS 版本 |
| `effective_history_revision` | INTEGER | NOT NULL DEFAULT `0` | 当前有效公共历史 revision |
| `effective_history_digest` | TEXT | NOT NULL DEFAULT `''` | 当前有效公共历史 digest |
| `summary_prefix_message_id` | TEXT | NULL | C4：已摘要前缀身份的稳定末端 message ID |
| `summary_prefix_rowid` | INTEGER | NULL | C4：已摘要前缀身份的 rowid 证据；备份导入后必须重映射 |
| `summary_prefix_digest` | TEXT | NULL | C4：从有效历史起点到 prefix cursor 的 digest |
| `created_at` | INTEGER | NOT NULL | UTC 创建时间 |
| `updated_at` | INTEGER | NOT NULL | UTC 最近修改时间 |

主键：`(session_id, story_line_id, character_id)`。
索引：`(session_id, story_line_id, effective_history_revision)`；`(session_id, story_line_id, character_id, revision)`。
检查约束：cursor 的 message ID 与 rowid 必须成对出现；prefix 的 message ID、rowid、digest 必须成对出现；`state_json` 和 `private_summary` 不能由旧未分类内容自动填充。
逻辑校验：没有对应 binding、卡修订或 scope key 不匹配时，状态行不可注入 Prompt，也不可由重试自动推进。

### 3.1 C4 增量摘要准入

旧摘要只有同时满足以下条件才可参与增量：

1. `(session_id, story_line_id)` 相同；
2. 新有效历史是旧已摘要 prefix 的**纯追加**，没有改选版本、改正文、改顺序或切换故事线；
3. `summary_prefix_message_id` 与 `summary_prefix_rowid` 仍指向同一 prefix 末端；
4. 重新计算的 prefix digest 等于 `summary_prefix_digest`；
5. 新 scope revision 单调前进，且新增事件只出现在 prefix 之后。

任一条件失败，旧摘要只能保留为历史数据，必须从新的有效公共事件投影重建。

## 4. 补充窄表：`conversation_public_summaries`

`conversations.memory` 继续保留 legacy 兼容读写；为了让新 public summary 拥有独立 scope/revision/C4 证据，v26 增加一张按会话/故事线存储的窄表。这样不会把 v25 的未知旧摘要误宣称为 public。

| 列 | SQLite 类型 | NULL/默认 | 约束与语义 |
|---|---|---|---|
| `session_id` | TEXT | NOT NULL | 会话作用域 |
| `story_line_id` | TEXT | NOT NULL | 故事线作用域 |
| `summary` | TEXT | NOT NULL DEFAULT `''` | 只允许由公共有效事件生成 |
| `summary_cursor_message_id` | TEXT | NULL | 公共摘要 cursor |
| `summary_cursor_rowid` | INTEGER | NULL | cursor 的物理证据，导入后重映射 |
| `summary_revision` | INTEGER | NOT NULL DEFAULT `0` | 公共摘要版本 |
| `effective_history_revision` | INTEGER | NOT NULL DEFAULT `0` | 当前 scope revision |
| `effective_history_digest` | TEXT | NOT NULL DEFAULT `''` | 当前 scope digest |
| `summary_prefix_message_id` | TEXT | NULL | C4 prefix 末端 ID |
| `summary_prefix_rowid` | INTEGER | NULL | C4 prefix 末端 rowid |
| `summary_prefix_digest` | TEXT | NULL | C4 prefix digest |
| `revision` | INTEGER | NOT NULL DEFAULT `0` | CAS 版本 |
| `created_at` | INTEGER | NOT NULL | UTC 创建时间 |
| `updated_at` | INTEGER | NOT NULL | UTC 最近修改时间 |

主键：`(session_id, story_line_id)`。
索引：`(session_id, effective_history_revision)`。
旧 `conversations.memory` 不在迁移时自动复制到本表；旧摘要没有可证明的公共来源时，strict 模式不得读取它。legacy 路径继续写 `conversations.memory`，直到后续双写切换完成。

## 5. `memories` v26 扩展

保留现有列和主键 `id`，新增/冻结以下物理列：

| 列 | SQLite 类型 | NULL/默认 | 约束与语义 |
|---|---|---|---|
| `story_line_id` | TEXT | NOT NULL DEFAULT `'main'` | 记忆的故事线 scope |
| `visibility` | TEXT | NOT NULL DEFAULT `'legacy_unclassified'` | 仅允许 `public` / `private` / `legacy_unclassified` |
| `source_message_id` | TEXT | NULL | 可选来源消息 ID；缺失不代表可删除 |
| `effective_history_revision` | INTEGER | NOT NULL DEFAULT `0` | 生成该记忆时的公共有效历史 revision |
| `effective_history_digest` | TEXT | NOT NULL DEFAULT `''` | 生成该记忆时的公共有效历史 digest |

检查约束：`visibility='private'` 时 `character_id IS NOT NULL`；未知 visibility 拒绝写入。
索引：`(session_id, story_line_id, visibility, character_id)`；`(session_id, story_line_id, source_message_id)`；`(session_id, story_line_id, effective_history_revision)`。
命名空间：`public` 不按角色私有注入；`private` 的 owner 是既有 `character_id`；`legacy_unclassified` 兼容读可见，但 strict/projected 永不注入给任何角色。

## 6. 摘要与旧字段的物理关系

- **Public 新路径**：`conversation_public_summaries.summary` + 同行 scope/revision/digest/cursor/prefix 字段。
- **Private 新路径**：`character_agent_states.private_summary` + 同行 scope/revision/digest/cursor/prefix 字段。
- **Legacy 路径**：`conversations.memory` 原样保留，legacy 继续读写；v26 不把它强行搬进 public 表。
- **旧向量记忆**：迁移到 `memories.visibility='legacy_unclassified'`，保留正文、embedding、importance、链字段和原 ID；不猜测 public/private，不静默丢弃。

## 7. v26 回合快照结构

不新增另一条提交 journal。回合快照沿用现有 `turn_events.payload_json`，以 `kind='turn_snapshot'` 的 committed/provisional 事件保存窄快照；`turn_runs` 继续保存 run/attempt/base revision，私有正文仍从状态表按 scope 读取。

`payload_json` 必须是以下结构的 JSON object（字段缺失或 digest 不匹配 fail-closed）：

```json
{
  "snapshot_schema": 1,
  "run_id": "...",
  "attempt_id": "...",
  "session_id": "...",
  "story_line_id": "...",
  "base_session_revision": 0,
  "base_story_revision": 0,
  "effective_history_revision": 0,
  "effective_history_digest": "sha256",
  "public_history_ids": ["message-id"],
  "agents": [{
    "character_id": "...",
    "card_revision_id": "...",
    "model_id": "...",
    "preset_digest": "sha256",
    "private_state_revision": 0,
    "summary_cursor_message_id": null,
    "summary_cursor_rowid": null,
    "summary_prefix_digest": null,
    "publication_policy": "public|private|quarantine"
  }]
}
```

快照只放身份、ID、revision、digest、公开历史 ID 和策略；不把完整私有摘要、秘密 Prompt 或 provider 响应塞进普通 `provenance`。同一 `(run_id, attempt_id, snapshot_schema)` 必须内容一致；不同 digest 是硬冲突。

## 8. v25 → v26 迁移映射

迁移必须在一个 SQLite 迁移事务中完成；任何异常回滚整次迁移。

| v25 来源 | v26 结果 |
|---|---|
| `conversations` | 保留全部旧列；新 public summary 表不自动填充；`memory` 保持 legacy 兼容语义 |
| `conversations.member_revisions` | 只有在角色、修订、模型和 preset 都能确定且通过绑定校验时才创建 binding；否则不造假行，strict 读取阻断并记录可诊断原因 |
| `memories` | 原行 ID/正文/embedding/链/重要度全部保留；`story_line_id='main'`（v25 无该列）；`visibility='legacy_unclassified'`；scope revision/digest 置为 `0/''`；source message 置 NULL |
| `messages` | 不改现有 `id/group_id/version/is_selected/story_line_id`；有效历史 scope 由 v26 重建计算 |
| `card_revisions` / `character_cards` | 不改 projection/revision 关系；bindings 只引用已存在的修订 |
| `turn_*` | 不改既有列；v26 新快照只写 `turn_events.payload_json`，旧 run 保持原 phase 语义 |

迁移不得删除 `conversations.memory`、旧 memories、卡档案或 turn journal。迁移后如果存在 `legacy_unclassified`，strict 模式保持关闭，直到显式重建 public/private summary 并建立 binding。

### 8.1 三类回滚口径

- **功能回滚**：保留 v26 物理列/表，关闭 strict/projected 新写入；legacy 继续读写 `conversations.memory`，未分类记忆只走兼容读。
- **迁移事务回滚**：任一 DDL、回填或校验失败，SQLite 事务整体回滚，数据库保持可打开的 v25 形状；禁止留下半套 bindings/states/visibility 列。
- **应用版本回滚**：v25 app 打开 v26 库**明确不支持**。发布前必须阻止降级启动或恢复 v25 数据副本；不承诺 v25 app 忽略未知表/列后安全运行。

## 9. 备份契约（BAK-01 / BAK-02）

### BAK-01：v25 便携包导入 v26 app

- v26 app 接受现有 v25 package/snapshot version；缺少 v26 表/列时按本文件默认值解码。
- v25 `memories` 全部导入为 `legacy_unclassified`，不生成 private/public binding、state 或 public summary；旧 `conversations.memory` 只进入 legacy 兼容路径。
- v25 package 仍必须保持卡 projection/revision、受管世界书映射、消息分支/选中版本和 turn journal 的既有校验。
- v25 包导入后 strict 模式因缺少可信 Agent 状态而保持 fail-closed，不把空值当成已初始化状态。

### BAK-02：v26 数据的导出与 cursor 重映射

- v26 portable snapshot 必须包含 bindings、states、public summary、memories.visibility/scope 字段和 committed turn snapshot；日志只留 ID/digest/count。
- SQLite rowid 不是跨库身份。导入时先按稳定 `summary_cursor_message_id` + `story_line_id` 找到新库 message，再记录新的 rowid；旧 rowid 只用于校验，不直接写回。
- cursor ID 缺失、重复、故事线不符或 prefix digest 不匹配时，导入必须 fail-closed；不得按 rowid 猜测，也不得把摘要推进到新位置。
- 空 prefix 只有在 cursor ID、cursor rowid、prefix digest 同时为 NULL/空值且 scope 明确为空时才合法。
- 导入完成后必须复核 `(session_id, story_line_id, effective_history_revision, effective_history_digest)`、owner、card revision、visibility 和 committed snapshot digest；任一不符回滚整次业务导入。

## 10. §13.5 配套落点

1. migration chain：v25→v26 单事务 DDL/回填/校验；禁止手改 `app_database.g.dart`。
2. backup export/import：覆盖四类新物理对象、legacy defaults、cursor rowid remap 和 fail-closed。
3. portable resource mapping：沿用已有 operation-owned path/digest；A12 card projection/revision 不得被 v26 字段打破。
4. v25→v26 migration tests：空库、旧 summary、旧 vector、绑定缺失、坏 digest、事务崩溃两态。
5. full/portable round trip：public/private/legacy_unclassified、branch/revision、turn snapshot 和重复导入。
6. `docs/CONTEXT_INDEX.md`：schemaVersion、迁移、备份版本、测试计数和未验证边界在实现收尾后更新。

本文件完成的是物理冻结，不代表阶段二/三放行。
