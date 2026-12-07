# muse：每角色独立 Agent 与信息隔离改造设计

> 状态：设计提案，未实施
> 代码核对基线：`818ad624e7363857ac83fce9eebdd9845e56dff5`
> 目标平台：Flutter 手机应用，本地 Dart 引擎；不建设远程服务端
> 本文范围：角色正文生成、导演、Reviewer、公共历史、角色私密上下文、记忆、模型绑定、恢复与备份

## 0. 执行摘要

当前代码已经具备“逐角色独立调用”“本人私密卡注入”“他人私密文本前缀断言”“按知情者注入真相”和“角色级跨会话记忆检索”。这些是有价值的基础。

但当前实现还不能称为“每角色一个独立 Agent”，主要原因是：

1. 所有角色共享同一个 `turnHistory`。
2. 构造模型消息时丢弃 `character_id`，所有角色的历史回复统一成为当前模型的 `assistant`。
3. 会话摘要、会话向量记忆和会话世界书仍共享，没有完整的公共/私有分层。
4. 角色正文生成没有接入 `AgentLoop` 和 `AgentProjection`；该能力投影目前主要服务于导演和 Reviewer。
5. 正式聊天默认走 legacy，而不是已有 TurnCoordinator。
6. 摘要每轮覆盖、消息窗口先 LIMIT 后过滤选中版本、便携备份键名不一致，会进一步破坏上下文与恢复的正确性。

推荐目标不是“为每个角色复制一份数据库并长期运行一个进程”，而是：

> **保留单一、可信的公共事件源；为每个角色生成独立、默认拒绝的能力投影；私有状态按角色持久化；所有生成通过同一个可恢复提交边界。**

改造应分阶段完成。第一阶段只修正 Prompt 投影和消息角色映射，就能消除最明显的人格串联；随后再引入私有记忆、模型绑定和持久 Agent 运行时。不要一次性重写整个生成引擎。

---

## 1. 目标与非目标

### 1.1 目标

- G1：每个 `sessionId + storyLineId + characterId` 对应一个稳定的逻辑 Agent。
- G2：每个 Agent 只读取自己的完整角色卡、自己的私有记忆、获授权的真相和公共剧情。
- G3：其他角色的公开回复以“外部公开事件”进入当前 Agent，不能冒充当前 Agent 自己的历史发言。
- G4：模型、采样参数和角色卡修订在回合快照中固定，重试不漂移。
- G5：资源访问默认拒绝；未知可见性、越权 ID、跨故事线引用在任何模型 HTTP 前失败。
- G6：消息、私有状态、记忆、用量和角色状态的提交可恢复、可核对，不新增第三条写入路径。
- G7：保留现有世界书快照、固定角色修订、导演公开投影和备份安全机制。
- G8：适配手机生命周期、进程重启、后台暂停、费用与耗电约束。

### 1.2 非目标

- 不建设账号体系、多用户权限、远程 API 或多租户服务。
- 不为每个角色启动永久 isolate、进程或长期保活的 HTTP Client。
- 不在第一阶段并行生成多个角色；并行会改变剧情因果顺序和提交顺序。
- 不复制多份公共消息表，避免同一剧情出现多份可修改副本。
- 不承诺检测所有意译、隐喻或改写后的秘密泄漏；字符串扫描只能作为辅助防线。
- 不把“使用了不同模型”误当成“已经隔离”；Agent 身份与模型实例是两件事。
- 不顺手重写退休 Python 后端。

---

## 2. 现状证据与问题清单

| ID | 现状证据 | 判断 | 对本改造的影响 |
| --- | --- | --- | --- |
| A01 | `generation_handler.dart:1189-1268` 遍历发言人并逐次调用 `runCharacterTurn` | 已有逐角色调用 | 可保留顺序调度，不需要重写群聊入口 |
| A02 | `character_turn.dart:287-292` 按当前角色解析模型和 Preset | 已有角色级配置 | 需把配置固化到 Agent 绑定与回合快照 |
| A03 | `prompt.dart:107-115` 仅把当前卡 `private` 注入本人 system | 已有私密卡基础 | 应提升为结构化能力，而非只依赖调用方自律 |
| A04 | `character_turn.dart:449-469` 对他人私密前缀执行 `assertNoLeak` | 有兜底，但非完整隔离 | 保留为第二层防线，不能替代权限投影 |
| A05 | `generation_handler.dart:656-672` 全员消息进入同一 `turnHistory` | 公共与私有历史未分层 | 必须改为按角色生成观察者投影 |
| A06 | `prompt.dart:245-247` 只保留 `role/content`，丢弃 `character_id` | 其他角色回复也变成自己的 `assistant` | 是当前最直接的人格串联与认知越权来源 |
| A07 | `character_turn.dart:329-360` 角色全局记忆按 `sp` 检索；会话摘要和会话向量块共享 | 记忆仅部分隔离 | 需要公共、角色私有、角色跨会话三类命名空间 |
| A08 | `AgentProjection` 已支持 `writer/privateScoped`，但角色正文未使用 | 基础设施已有、主链未接入 | 应复用，不另造权限框架 |
| A09 | `ChatController.coordinator` 默认 false，正式 `ChatWorkspace` 未传 true | 高可靠提交机制不在正式默认路径 | 严格隔离模式不得再新增平行提交协议 |
| A10 | `messages.dart` 先对原始行 LIMIT，再过滤 `isSelected` | 大量分支后有效历史可能缺失 | 投影前必须先确定有效公共事件集，再分页 |
| A11 | 达阈值后每轮摘要，最近 tail 生成新摘要并覆盖旧摘要 | 费用、耗电与长期记忆连续性均有问题 | 私有记忆必须采用游标和增量摘要 |
| A12 | 便携映射读取 `character_cards`，实际导出键为 `cards` | 受管世界书角色卡便携恢复存在条件性失败 | 新 Agent 状态进入备份前应先修复此基础问题 |
| A13 | `GenerationWorldbookScope`、回合世界书快照、固定角色修订已存在 | 现有强项 | 新 Agent 必须消费同一快照，不能重新实时读取 |
| A14 | `isolation.dart` 只检查 system 的秘密前缀，不识别改写，公共历史视为公开 | 不能作语义级安全保证 | 输出公开化需要独立策略和明确用户预期 |

### 2.1 证据口径

以下证据均来自基线 `818ad624e7363857ac83fce9eebdd9845e56dff5` 的当前工作树。行号指向该基线；后续源码变化后应重新定位。

- **源码事实**：可以直接由控制流、参数或查询条件证明。
- **静态推导**：由源码可推出触发条件，但本次没有动态复现。
- **设计建议**：针对证据提出的改造，不表示当前已经实现。
- 本轮没有运行 Flutter 测试、真实模型请求或设备验证；既有测试文件和历史报告不能替代新鲜运行结果。

### 2.2 A01：逐角色独立生成调用已经存在

**证据位置**

- `app/lib/core/chat/generation_handler.dart:1184-1192`：遍历 `plan.speakers` 并取 `cards[sp]`。
- 同文件 `:1234-1272`：以当前 `sp/card` 调用 `runCharacterTurn`。
- `app/lib/core/chat/character_turn.dart:474-496`：当前角色独立 `resolveLlm` 并流式生成。

**关键摘录**

```dart
for (final sp in plan.speakers) {
  final card = cards[sp];
  final result = await runCharacterTurn(
    CharacterTurnInput(characterId: sp, card: card, /* ... */),
  );
}
```

**证据链与结论**

`plan.speakers → cards[sp] → CharacterTurnInput(characterId/card) → resolveLlm → streamWithResult`，足以证明“每个角色分别执行一次生成调用”是**源码事实**。

**边界**

同一输入仍携带共享 `ctx`、`turnHistory`、`vecBlock` 和 `allCards`（`generation_handler.dart:1248-1266`）。所以该证据不能推出“每个角色已有独立上下文或持久 Agent”。

### 2.3 A02：角色级模型配置存在，但会话覆盖优先

**证据位置**

- `app/lib/core/chat/character_turn.dart:281-292`：从当前 `card` 解析模型与 Preset。
- 同文件 `:963-970`：完整模型选择优先级。
- 同文件 `:474-496`：每个角色调用自己的 `llm.streamWithResult`。

**关键摘录**

```dart
if (ctx.modelOverride != null && ctx.modelOverride!.isNotEmpty) {
  return ctx.modelOverride!;
}
final modelId = card?['default_model_id']?.toString();
if (modelId != null && modelId.isNotEmpty) return modelId;
return defaultProvider;
```

**证据链与结论**

`cards[sp] → runCharacterTurn(card) → _resolveModelName(card.default_model_id)` 证明角色卡模型绑定是**源码事实**；`ctx.modelOverride` 位于最前面，证明会话覆盖可以压过角色卡绑定也是**源码事实**。

**边界**

代码没有持久 `CharacterAgentBinding` 实体。本文提出“每 Agent 独立模型绑定与快照”是设计建议，不是现状描述。

### 2.4 A03：只有当前角色卡的 `private` 被注入本人 system

**证据位置**

- `app/lib/core/chat/character_turn.dart:281-284`：`card = input.card`，即调度器传入的当前角色卡。
- `app/lib/core/prompt.dart:88-115`：story string 只读取该卡的字段。
- `app/lib/core/chat/character_turn.dart:453-468`：本人私密和本人已知真相被显式豁免。

**关键摘录**

```dart
final privateText = card['private'];
if (privateText is String && privateText.trim().isNotEmpty) {
  parts.add('[Private Card · 仅 $name 本人可见]\n'
      '……\n$privateText');
}
```

**证据链与结论**

`buildMessages` 的 `card` 是单卡，不是 `allCards`；`renderStoryString(card)` 只从这张卡读取 `private`，所以“本人私密卡注入本人”是**源码事实**。

**边界**

该结论只覆盖由这条 `renderStoryString` 路径处理的卡 `private`。它不自动证明其他扩展字段、会话记忆、工具结果或模型输出也具有同等隔离。

### 2.5 A04：发前存在针对他人私密的硬失败 tripwire

**证据位置**

- `app/lib/core/chat/character_turn.dart:449-469`：发 HTTP 前调用 `assertNoLeak`。
- `app/lib/core/chat/isolation.dart:18-56`：needle 的生成规则。
- 同文件 `:59-70`：从 `allCards` 收集他人秘密并排除本人。

**关键摘录**

```dart
final secretNeedles = collectSecretNeedles(input.allCards, excludeId: sp);
assertNoLeak(
  messages.where((m) => m['role'] == 'system')
      .map((m) => m['content']?.toString() ?? '').toList(),
  secretNeedles,
  label: 'character:$sp',
);
```

`isolation.dart:19` 另定义 `leakPrefixLen = 12`，`:44-45` 截取秘密前缀并转为小写。

**证据链与结论**

“他人私密 → 前缀 needle → 仅 system 段扫描 → 命中抛 `LeakException`”是**源码事实**，证明现有实现不只是注释，而具有实际阻断调用。

**边界**

它只保证对特定原文前缀的构造期检测；不能证明任意长度、改写或语义等价内容都能被识别。`allCards` 的存在也是为了外部断言，不代表应该继续传给未来的角色运行时。

### 2.6 A05：所有角色共享 `turnHistory`，前序输出会追加回去

**证据位置**

- `app/lib/core/chat/generation_handler.dart:649-675`：统一读取会话消息并构造 `turnHistory`。
- 同文件 `:1250-1255`：把同一历史、会话世界书和向量块传给当前角色。
- `app/lib/core/chat/character_turn.dart:937-946`：当前角色完成后追加自己的公开输出。

**关键摘录**

```dart
final turnHistory = hist.map((m) => {
  'role': m.role,
  'content': m.content,
  if (m.characterId != null) 'character_id': m.characterId,
}).toList();

// 每个角色完成后：
turnHistory.add({'role': 'assistant', 'content': full, 'character_id': sp});
```

**证据链与结论**

“统一消息查询 → 同一 `turnHistory` 实例 → 每角色输入 → 前序角色输出追加”证明共享公共历史及同轮前序可见性是**源码事实**。这也是本文保留“公共 Overlay”而不是完全隔离公共剧情的依据。

**边界**

公共历史共享本身不等于私密泄漏；它可以是群聊产品的明确语义。真正导致自我认知混淆的是下一条 A06 的角色映射。

### 2.7 A06：最终模型消息丢弃 `character_id`，全员回复都映射为 assistant

**证据位置**

- `app/lib/core/chat/generation_handler.dart:666-671`：此时仍保留 `character_id`。
- `app/lib/core/prompt.dart:233-247`：历史裁剪后重新映射，仅保留 `role/content`。
- `app/lib/core/chat/character_turn.dart:940`：所有角色输出的原始 `role` 都是 `assistant`。

**关键摘录**

```dart
final chatMessages = trimmed
    .map((m) => {'role': m['role'], 'content': m['content']})
    .toList();
```

**证据链与结论**

`character_id` 在进入 `chatMessages` 前存在，经过上述 `map` 后不存在；而所有角色的 `role` 都已写成 `assistant`。因此“当前模型无法从最终消息字段区分这句话是自己还是其他角色说的”是**源码事实**。

**边界**

本次没有捕获真实 HTTP body；结论来自直接序列化前的最终消息构造。要形成端到端回归证据，仍应按阶段 0 增加 provider `MockClient` 请求体测试。

### 2.8 A07：跨会话记忆按角色隔离，会话摘要和会话向量块共享

**证据位置**

- `app/lib/core/chat/character_turn.dart:329-337`：跨会话检索传 `characterId: sp`。
- `app/lib/core/memory_vec.dart:193-215`：`characterId` 非空时进入 SQL 查询条件。
- `app/lib/core/chat/generation_handler.dart:1170-1176`：会话向量检索没有 `characterId`。
- `app/lib/core/chat/character_turn.dart:339-360`：`ctx.memory`、`vecBlock`、`globalBlock` 分别进入 Registry。

**关键摘录**

```dart
// 跨会话：限定当前角色
retrieve(db, null, input.chatText, input.emb,
    characterId: sp, excludeSessionId: sessionId);

// 会话内：限定 sessionId，但没有 characterId
final retrievedRows = await retrieve(db, sessionId, vecQuery, emb);
```

**证据链与结论**

“角色全局记忆有 owner 过滤”和“会话向量检索只有 session 维度”都是**源码事实**。`ctx.memory` 与 `vecBlock` 又在每个角色调用中按相同 Registry 键注入，证明会话级上下文共享。

**边界**

不能简化成“所有记忆都共享”：跨会话角色记忆已经按 `sp` 过滤；也不能说会话检索完全无作用域，它仍限定 `sessionId` 和 `isSuperseded=false`。缺口是角色私有维度，而非所有权限都不存在。

### 2.9 A08：AgentProjection 基础设施存在，角色正文没有接入

**证据位置**

- `app/lib/core/agent/projection.dart:11-28`：已有 `director/writer/reviewer` 与三级可见性。
- 同文件 `:40-75`：资源白名单与不可变集合。
- `app/lib/core/chat/generation_handler.dart:944-960`：导演创建 Projection。
- 同文件 `:1305-1320`：Reviewer 创建 Projection。
- `app/lib/core/chat/character_turn.dart:474-496`：角色正文直接流式请求。

**搜索证据**

在基线的 `app/lib` 全量搜索 `AgentProjection(|runAgentLoop(`，生产调用点只有：

- `generation_handler.dart:944` 的 directorProjection；
- `generation_handler.dart:1305` 的 reviewerProjection；
- `director_agent.dart:450` 与 `reviewer.dart:274` 的 AgentLoop；
- 其余命中为类或函数定义。

**证据链与结论**

“权限投影已经实现”和“角色正文仍走 `resolveLlm → streamWithResult`，未创建 writer Projection、未运行 AgentLoop”是**源码事实**。

**边界**

该“未找到其他调用点”的结论只覆盖当前基线的 `app/lib`，不声称测试、历史 handoff 或未来提交也没有其他实现。

### 2.10 A09：正式 Controller 默认未启用 TurnCoordinator

**证据位置**

- `app/lib/application/chat_session.dart:155-172`：`coordinator = false`。
- `app/lib/application/chat_workspace.dart:400-415`：正式 `_controller` 构造未传 `coordinator`。
- `app/lib/core/chat/generation_handler.dart:167-193`：`turnCoordinator == null` 时进入 `_handleUserLegacy`。

**搜索证据**

对当前 `app/lib` 搜索 `coordinator:\s*true`，没有生产调用点命中。

**证据链与结论**

`ChatWorkspace._controller → ChatController(coordinator 默认 false) → handleUser(turnCoordinator == null) → _handleUserLegacy`，足以证明所核对的正式构造路径默认使用 legacy，是**源码事实**。

**边界**

测试可以显式启用 Coordinator；本证据不表示 Coordinator 不存在或不可用，也不表示所有未来构造路径都必然走 legacy。

### 2.11 A10：消息 API 先 LIMIT 原始版本，再过滤选中版本

**证据位置**

- `app/lib/api/messages.dart:27-53`：数据库查询先按 `createdAt/rowid` 排序并执行 `limit`。
- 同文件 `:54-65`：返回前才在内存中处理 `groupId/isSelected`。

**关键摘录**

```dart
final desc = _db.select(_db.messages)
  ..where((t) => t.sessionId.equals(sid) & t.storyLineId.equals(storyLineId))
  ..orderBy([/* createdAt, rowid */])
  ..limit(limit);
raw = await desc.get();

for (final m in raw) {
  final g = m.groupId;
  if (g == null || g.isEmpty || m.isSelected) result.add(m);
}
```

**静态推导**

若 `limit=100`，同一 group 有超过 100 个较新的未选版本，而选中版本落在原始窗口之外，则选中版本不会进入 `raw`，后面的内存过滤无法把它找回。这是**静态可推导的条件风险**，本次未构造该数据量动态复现。

**边界**

该证据直接属于 `ApiMessages.getMessages` 的窗口语义。`generation_handler.dart:656-665` 另有先过滤选中版本且不 LIMIT 的查询，因此不能声称所有生成入口都通过这条 API；本文要求统一有效事件投影，正是为了避免不同消费者继续漂移。

### 2.12 A11：达到阈值后每轮摘要，输入是最近 tail 而非旧摘要加增量

**证据位置**

- `app/lib/core/chat/generation_handler.dart:1381-1409`：阈值判断、摘要调用和 `conversations.memory` 覆盖。
- 同文件 `:1792-1828`：`summarize` 只取最后 `tailN` 条，并构造模型消息。

**关键摘录**

```dart
if (total >= summaryThreshold && !cancelled) {
  final summary = await summarize(db, turnHistory, tailN: summaryTail, /* ... */);
  await (db.update(db.conversations)
          ..where((t) => t.id.equals(sessionId)))
      .write(ConversationsCompanion(memory: Value(summary)));
}

final tail = messages.length > tailN
    ? messages.sublist(messages.length - tailN)
    : messages;
```

`complete` 收到的正文只有 `_summarySystemPrompt` 与 `convText`，没有读取并传入旧 `conversations.memory`。

**证据链与结论**

“只要总数仍在阈值以上且未取消，每个完成回合都会再次摘要”和“摘要请求以最近 tail 为输入、成功后覆盖会话 memory”是**源码事实**。因此本文提出游标和“旧摘要 + 新增事件”有直接代码依据。

**边界**

取消时会跳过；mock 和空摘要也有特殊分支。费用、耗电增加是由重复模型调用产生的合理推导，本次没有测量真实金额或设备功耗。

### 2.13 A12：便携映射键名与导出键不一致，存在条件性恢复失败

**证据位置**

- `app/lib/api/backup.dart:177-187`：角色卡导出键为 `cards`。
- `app/lib/api/backup_package.dart:24-36`：修订经过 `preserveCharacterBook` 后，代码尝试更新 `snapshot['character_cards']`。
- `app/lib/api/backup.dart:548-553`：导入要求当前卡数据与当前修订完全一致，否则抛出异常。

**关键摘录**

```dart
// 导出
'cards': cards.map((r) => {'id': r.id, 'data': r.data, /* ... */}),

// 便携映射；键不存在时得到空列表
for (final row in (snapshot['character_cards'] as List? ?? const [])) {
  final data = preserved[row['current_revision_id']];
  if (data != null) row['data'] = data;
}

// 导入一致性检查
if (revision.length != 1 || revision.single.data != card.data) {
  throw const FormatException('card projection/revision mismatch');
}
```

**静态推导**

当便携资源映射/受管角色书保留逻辑使修订 `data` 发生变化时，`character_cards` 空循环不会同步当前卡 `data`，后续精确比较可能失败。这是**静态可推导的条件风险**，不是所有备份都会失败，也未在本次动态复现。

**边界**

隔离验证和临时库流程降低了直接破坏原库的风险；这里讨论的是恢复失败与数据映射正确性，不是任意代码执行或原库必然损坏。

### 2.14 A13：世界书授权、角色修订和回合扫描快照是可复用强项

**证据位置**

- `app/lib/core/session_contract.dart:84-109`：`boundCard` 按会话绑定读取角色修订，不直接读取最新卡。
- `app/lib/core/chat/worldbook_scope.dart:58-74`：Scope 从会话、来源策略和绑定卡解析。
- 同文件 `:224-241`：按 `characterId` 返回角色内嵌和关联世界书。
- `app/lib/core/chat/generation_handler.dart:724-749`：逐角色预扫描并保存 `stateAfter`。
- 同文件 `:778-804`：以 operationId 创建快照，已有快照时幂等复用。
- `app/lib/core/chat/character_turn.dart:300-319`：存在冻结扫描时直接消费，否则才实时扫描。

**证据链与结论**

`会话绑定修订 → GenerationWorldbookScope → 每角色扫描 → operationId 快照 → frozenCharacterScan` 证明当前生成主链已有“固定资料版本、固定命中与扫描状态、重试复用”的实现，是**源码事实**。

**边界**

该证据不自动覆盖写作 Agent、编剧台或所有历史入口，也不证明世界书条目已经有 public/director_only 可见性字段。本文是复用这条主链，而不是宣称全项目已经完成统一隔离。

### 2.15 A14：现有机制明确不承诺语义级或输出级绝对防泄漏

**证据位置**

- `app/lib/core/chat/isolation.dart:5-11`：注释明确“只扫 system”“历史与用户输入视为公开流”“意译/改写检测不到”。
- `app/lib/core/chat/character_turn.dart:449-452`：发前扫描范围与硬失败语义。
- 同文件 `:710-727`：产出后检测只记录 warning，不打断回合。

**关键摘录**

```dart
// 产出后泄漏 warn（非阻断）
leakWarnings = leakWarningIds(findLeakHits(full, effectiveNeedles).length);
developer.log('privacy_leak category=character_output count=${leakWarnings.length}');
```

**证据链与结论**

“原文前缀 system 断言 + 输出 warning + 公共历史不扫描”共同证明：当前设计是纵深防御，而不是语义级访问控制或公开发布前阻断。这既是源码事实，也是源码明确写出的设计边界。

**设计含义**

本文提出 `quarantine_on_hit` 是新增产品策略，不是对现有行为的误述；同时保留“意译无法由该字符串机制保证”的限制，避免把严格模式包装成绝对安全。

### 2.16 主要设计决策的证据回链

| 设计决策 | 直接证据 | 为什么不是凭空重写 |
| --- | --- | --- |
| 自己=assistant，他人=公开观察事件 | A05、A06 | 修正最终消息映射，同时保留群聊公共剧情 |
| BaseHistorySnapshot + TurnPublicOverlay | A05、A13 | 保留同轮前序可见性，又复用现有快照思想 |
| 公共/角色私有/跨会话三类记忆 | A07、A11 | 保留已隔离的角色全局记忆，补会话角色维度与增量游标 |
| 复用 AgentProjection，不另造权限框架 | A08 | 当前已有 writer/privateScoped 与资源白名单，只差角色正文接入 |
| `allCards` 移出角色运行时 | A01、A04 | 它当前服务于外部隔离断言；未来运行时无需持有他卡 |
| 严格模式显式使用 Coordinator | A09、A13 | 解决默认 legacy 与新增私有状态提交之间的恢复要求 |
| 有效事件过滤后再 LIMIT | A10 | 直接消除原始版本窗口吞掉选中版本的条件风险 |
| 增量摘要而非每轮覆盖 | A11 | 直接针对 tail-only 请求和 memory 覆盖 |
| 新 Agent 数据接入备份前先修键名 | A12 | 避免把新绑定与私有状态建立在已知映射断点上 |
| 复用世界书 Scope 与 frozen scan | A13 | 保留已实现的固定修订、命中和概率状态 |
| quarantine 只是辅助，不承诺语义绝对安全 | A04、A14 | 与现有检测能力边界一致 |
| LLM 按需创建，Agent 状态持久化 | A01、A02 | 当前已是逐角色按需解析模型，无需为隔离引入常驻进程 |

---

## 3. 核心设计原则

### 3.1 单一公共事件源，按角色生成视图

公共剧情只在 `messages` 中保存一份。不要在数据库中为 A、B、C 各复制一份完整对话。

每个 Agent 在生成前获得不同的**只读视图**：

- 公共消息内容可以相同；
- 消息角色和叙述视角必须按当前 Agent 转换；
- 私有上下文只能来自当前 Agent 的授权资源；
- 视图由同一个可信快照生成，不能由每个 Agent 自行查询实时数据库。

### 3.2 先授权，再读取；不要先读全量，再过滤

当前 `allCards` 被传入角色回合，用于收集他人秘密并执行断言。目标实现应改为：

- 隔离断言器位于 Agent 外部，可以读取全场秘密用于检测；
- `CharacterAgentRuntime` 内部只接收当前角色卡及授权投影；
- 工具、记忆、世界书和Prompt构造均不能通过 `allCards` 或未受控 DB 句柄扩大权限。

### 3.3 Agent 是稳定逻辑身份，不是永久运行进程

逻辑身份由以下三元组确定：

```text
AgentId = sessionId + storyLineId + characterId
```

运行时对象可以按需创建和释放；需要长期保留的是：

- 固定角色卡修订；
- 模型绑定；
- 私有摘要与摘要游标；
- 私有记忆命名空间；
- 状态修订和恢复身份。

这比每角色常驻 isolate 更适合手机端，也避免长期 socket、内存和电量开销。

### 3.4 群聊继续顺序执行

第一版严格隔离仍按 `plan.speakers` 顺序执行：

1. A 读取此前公共事件并生成；
2. A 的公开输出按提交策略进入公共事件流；
3. B 再读取包含 A 新输出的公共投影；
4. B 生成并提交。

“每角色一个 Agent”不等于“所有角色同时生成”。并行化应作为以后单独的产品与一致性决策。

---

## 4. 目标架构

```text
ChatController / ApiChatGateway
              │
              ▼
       GenerationHandler
              │
              ▼
       TurnSnapshot（每逻辑操作一份）
       ├─ 会话/故事线/操作身份
       ├─ 有效公共历史 ID 与顺序
       ├─ 固定角色卡修订
       ├─ 世界书授权、内容、命中与 scanner 状态
       ├─ 每角色模型绑定
       ├─ 每角色私有摘要游标
       └─ 基础 revision / digest
              │
              ▼
       CharacterAgentFactory
          ├─ Agent A + Projection A
          ├─ Agent B + Projection B
          └─ Agent C + Projection C
              │
              ▼
       AgentPromptBuilder（逐角色视角）
              │
              ▼
       LLMModel.streamWithResult（token 级流式）
              │
              ▼
       TurnCommitBuffer / TurnCoordinator
       ├─ 公共消息或隔离 quarantine
       ├─ 角色私有状态与记忆
       ├─ 用量、Actor State、导演状态
       └─ committed / cancelled / failed / unknown
```

### 4.1 新增或收敛的组件

| 组件 | 责任 | 明确禁止 |
| --- | --- | --- |
| `CharacterAgentId` | 标识会话、故事线和角色 | 使用角色名作为身份 |
| `CharacterAgentRuntime` | 消费投影、构造上下文、执行生成 | 持有 `allCards`、自行跨域查询 |
| `CharacterAgentFactory` | 从回合快照创建运行时 | 在 UI 或 Widget 中组装权限 |
| `AgentPromptBuilder` | 公共事件视角转换、私有段组装 | 丢失发言人身份后再判断视角 |
| `CharacterAgentMemoryService` | 私有摘要、游标、命名空间检索 | 先全表读取后再假装隔离 |
| `AgentTurnSnapshot` | 固定本角色回合输入 | 把完整秘密写入普通日志或消息 provenance |
| `AgentCommitWriter` | 把角色结果交给统一提交边界 | 在网络 await 期间持有数据库事务 |

---

## 5. 信息分类与可见性契约

### 5.1 默认分类

| 信息 | 当前角色可见性 | 其他角色可见性 | 备注 |
| --- | --- | --- | --- |
| 用户消息 | 公共 | 公共 | 用户在全知位置，但模型角色不因此获得其他私密卡 |
| 已公开的角色回复 | 公共事件 | 公共事件 | 一旦公开发布，就不再视为秘密 |
| 自己的完整角色卡 | 允许 | 禁止 | 包括 `private`、私有扩展和自有作者注记 |
| 其他角色显示名/头像 | 允许 | 允许 | 仅公开显示字段，不包含完整卡 JSON |
| 其他角色 `private` | 禁止 | 仅本人 | 隔离断言器在 Agent 外部处理 |
| 公共世界书 | 按会话授权 | 按同一会话授权 | 必须来自回合快照 |
| 角色内嵌/关联世界书 | 仅本人及获授权导演 | 默认禁止 | 条目级隐藏规则需另增显式字段 |
| 公共会话摘要 | 公共 | 公共 | 只能由公共事件生成 |
| 角色私有摘要/向量记忆 | 仅本人 | 禁止 | 独立命名空间和游标 |
| 已揭示真相 | 仅知情者 | 非知情者禁止 | 沿用 `truthsKnownBy` 思路 |
| 导演 `agentBrief` | 仅公开投影 | 仅公开投影 | 不得包含 plan/suspicion/私密卡 |
| 导演 plan、怀疑台账 | 禁止 | 禁止 | 仅导演授权域使用 |
| Reviewer 输出 | 按用途决定 | 默认不自动公开 | Reviewer 本身不能扩大角色权限 |
| 工具结果 | 继承来源可见性 | 不得提升 | 工具不能成为绕权通道 |
| 日志与 provenance | 只存 ID、digest、计数 | 同左 | 不写私密正文或完整 Prompt |

### 5.2 未知数据默认拒绝

- 新增 `visibility` 时，非法值必须抛出作用域异常，不能回退为 public。
- 新会话默认使用严格隔离。
- 旧会话中的共享摘要和历史记忆可能包含过去混入的私密内容，不能无标记地宣布为公共。
- 建议将旧摘要和旧会话记忆标为 `legacy_unclassified`：严格模式下不直接注入；兼容模式保持原行为，并在 UI 明示其边界。
- 公共摘要可从可信公共消息重新构建，避免依赖无法证明来源的旧摘要。

---

## 6. 公共历史的角色视角投影

### 6.1 先确定有效事件，再 LIMIT

有效公共事件查询必须在一个统一函数中完成：

1. 限定 `sessionId` 和当前 `storyLineId`。
2. 排除 `variant` 旁路、导演台账、quarantine 和其他非公开行。
3. 对 `groupId` 仅保留 `isSelected=true`；独立消息按既有规则处理。
4. 只保留 `visibility=public` 或明确授权给当前 Agent 的事件。
5. 按 `createdAt + rowid` 确定顺序。
6. **完成上述过滤后再执行 LIMIT/OFFSET。**

不能在取最近 100 条原始版本后才过滤选中版本，否则选择旧分支时可能丢失有效历史。

### 6.2 消息角色转换规则

| 原始公共事件 | 当前 Agent 自己 | 其他 Agent |
| --- | --- | --- |
| 用户消息 | `user` | `user` |
| 当前 Agent 自己的公开回复 | `assistant` | 不适用 |
| 其他角色的公开回复 | 不适用 | `user` 类型的“公开观察事件” |
| 公共导演简报 | 独立、明确标记的公共系统段 | 同左 |
| 私密、quarantine、未知类型 | 不进入 | 不进入 |

其他角色回复建议使用确定性信封：

```text
[公开剧情事件｜发言人：艾拉｜消息：m_01J...]
……正文……
```

- 显示名只来自公开字段。
- 若 provider 原生支持稳定的 `name`/speaker 字段，可以使用；不能依赖所有 OpenAI 兼容供应商都支持。
- 不要把其他角色正文直接伪装成真实用户的新指令；信封必须说明这是公开剧情事件。
- 中间数据结构必须保留 `characterId` 到最终映射阶段，不能提前丢弃。

### 6.3 示例

公共事件源：

```text
用户：你们准备怎么做？
艾拉：我先检查门锁。
库恩：我负责警戒。
```

艾拉的模型输入：

```text
system：艾拉自己的角色卡、艾拉私密、获授权世界书与记忆
user：你们准备怎么做？
assistant：我先检查门锁。
user：[公开剧情事件｜发言人：库恩] 我负责警戒。
```

库恩的模型输入：

```text
system：库恩自己的角色卡、库恩私密、获授权世界书与记忆
user：你们准备怎么做？
user：[公开剧情事件｜发言人：艾拉] 我先检查门锁。
assistant：我负责警戒。
```

这样，双方都知道公开剧情，但不会把对方的发言当成自己的历史。

### 6.4 同轮前序角色输出：基础快照 + 公共 Overlay

“历史在回合开始固定”与“B 能看到 A 刚公开的话”需要同时成立。建议拆成两层：

- `BaseHistorySnapshot`：回合开始时已存在的有效公共事件，整个操作不变。
- `TurnPublicOverlay`：本操作内，前序角色已经成功生成且获准公开的新事件，按发言人顺序追加。

因此 B 的输入为：

```text
BaseHistorySnapshot + 本操作中 B 之前的 TurnPublicOverlay
```

约束如下：

- A 的输出只有通过发布策略后才进入 Overlay；quarantine、失败和未确认结果不进入。
- Overlay 只追加当前 operationId 的事件，不能夹带其他会话、其他故事线或恢复期间新到的消息。
- 每个 Overlay 事件保存稳定 `messageId + speakerSequence`，重试和进程恢复从同一回合日志重建。
- B 已经开始生成后，不能静默修改其基础输入；若用户重新生成 A，应创建新操作，或显式作废旧 B 及后续角色结果。
- Overlay 的暂存与角色候选结果必须具有同一提交语义，避免“B 已使用 A 的内容，但 A 的消息后来消失”。

---

## 7. 私有上下文与记忆设计

### 7.1 三类记忆命名空间

```text
public:{sessionId}:{storyLineId}
agent:{sessionId}:{storyLineId}:{characterId}
global:{characterId}
```

| 命名空间 | 内容 | 可读者 |
| --- | --- | --- |
| public | 公共剧情摘要、公共事实 | 会话内所有获授权 Agent |
| agent | 本角色私有摘要、观察、秘密、心理活动 | 当前角色及明确授权导演 |
| global | 本角色跨会话长期事实 | 同一 characterId 的 Agent |

权限检查必须发生在 SQL/存储查询条件中，而不是把全部记忆读出后再在 Dart 中丢弃。

### 7.2 增量摘要替代每轮覆盖

每个角色持久化：

- `privateSummary`；
- `summaryCursorMessageId`；
- `summaryCursorRowId`；
- `summaryRevision`；
- 可选 `lastSummaryAt`。

触发条件应为“游标后新增至少 N 条有效事件”，而不是“总消息数达到阈值后的每一轮”。

摘要输入：

```text
旧私有摘要 + 游标后的新增授权事件 + 本角色旧状态约束
```

摘要提交：

- 使用 revision/CAS，防止旧请求覆盖新状态；
- 与游标推进处于同一事务；
- 重试同一操作不能重复推进游标；
- 取消时不提交未完成的摘要；
- 失败保留旧摘要和旧游标；
- 动态记忆管理使用独立节奏，不与每轮正文生成强绑定。

### 7.3 记忆摄入边界

- 公共记忆只从公共事件生成。
- 私有记忆可读取当前 Agent 自己的输出、自己的私密材料和已授权事件。
- 其他角色的私密材料不能因为“用于帮助总结”而进入当前角色的摘要请求。
- 当前 Agent 的私有摘要请求本身也受同一 `AgentProjection` 限制。
- 旧 `conversations.memory` 不应继续同时注入所有角色；严格模式下由公共摘要和私有摘要替代。

---

## 8. 模型与角色绑定

### 8.1 绑定内容

每个 Agent 的持久绑定至少包含：

- `characterId`；
- `cardRevisionId`；
- `modelId`；
- `presetJson`；
- 创建与更新 revision。

回合快照保存该绑定的不可变副本。普通失败重试使用原绑定，不因用户在设置页修改模型而漂移。

### 8.2 覆盖顺序

建议严格模式采用：

```text
全局默认 < 角色卡 default_model_id < Agent 显式绑定 < 针对该 Agent 的会话覆盖
```

当前会话级 `modelOverride` 会覆盖全部角色。严格模式下不能静默沿用，应在 UI 区分：

- “只修改当前角色”；
- “明确统一覆盖所有角色”。

统一覆盖也必须写入每个 Agent 的回合快照，使授权行为可见、可恢复。

### 8.3 LLM 生命周期

- Agent 身份长期存在，LLMModel 实例按需创建。
- 不在每角色运行时中永久保存 socket 或 HTTP Client。
- 自有 Client 在请求结束、异常和取消时关闭，沿用现有 provider 生命周期。
- token 流仍携带 `characterId`，UI 只更新对应角色气泡。

---

## 9. 世界书、导演、真相与 Reviewer

### 9.1 世界书

- 继续以 `GenerationWorldbookScope` 为唯一授权来源。
- 角色只能调用 `characterScanEntries(selfCharacterId)` 及获授权的公共会话书。
- 新回合解析实时授权；失败重试使用原快照。
- 工具 `read_lore` 读取同一冻结 payload，不回查 live DB。
- 作用域异常必须终止当前回合，不能降级为“无世界书”或可继续的工具错误。

当前世界书没有完整条目级隐藏契约。若产品需要“导演可见、角色不可见”的条目，应显式增加：

```text
visibility: public | director_only | agent_only
audienceCharacterIds: [...]
```

旧条目可在迁移时标为 public 以保持行为；新增非法可见性必须拒绝。不要根据条目内容或名称猜测是否隐藏。

### 9.2 导演

- 角色仅接收 `buildDirectorVisiblePrompt` 的公开结果。
- `directorPlan`、私密规划、怀疑台账不进入角色 Prompt。
- 导演可见性必须独立于角色权限；导演 omniscient 不能向下传染。
- 导演工具返回内容也必须有可见性标签，公开简报生成前执行投影，而不是直接序列化全部规划。

### 9.3 真相

沿用现有按知情者注入：

- `allowedTruthIds` 进入 AgentProjection；
- 不知情者整段省略；
- 私有记忆不得把未授权真相保存到当前角色命名空间；
- 一旦真相通过公开剧情被角色亲口说出，它按“已公开事件”处理，这是产品语义而非系统漏洞。

### 9.4 Reviewer

- Reviewer 只读取当前审查角色及同轮快照。
- 不得读取其他角色私密卡或未授权记忆。
- 作用域失败不能捕获后降级为 pass；应明确失败或跳过并记录原因。
- Reviewer 的建议不能自动扩大角色上下文或权限。

---

## 10. AgentProjection 与工具权限

### 10.1 建议扩展字段

在现有 `AgentProjection` 上增加或明确：

```text
ownerCharacterId
allowedMemoryNamespaces
allowedTruthIds
allowedHistoryIds（含顺序快照引用）
allowedWorldbookIds
allowedCardIds（writer 严格模式只能等于本人）
includePrivate
baseRevision
```

`writer + privateScoped` 必须满足：

```text
ownerCharacterId 非空
allowedCardIds == {ownerCharacterId}
```

违反时 `requireWellFormed()` 直接失败。

### 10.2 工具边界

- `CharacterAgentRuntime` 只接收 `ToolContext.scoped`。
- 不把未受控 DB、`allCards` 或完整 `GenerationContext` 暴露给工具。
- `read_card(otherId)`、`read_history(privateId)`、跨命名空间记忆读取均抛出 `CapabilityScopeViolation`。
- 作用域异常不可作为普通工具错误回灌后继续执行，因为模型可能通过反复调用探测权限。
- 工具结果标记来源与可见性；后续 Prompt 段不得提升其级别。

### 10.3 隔离断言的新位置

现有 `assertNoLeak` 保留在 Agent 外部：

- 主防线：运行时根本无法读取他人秘密。
- 第二防线：发 HTTP 前检查实际请求体中的 system/私有段。
- 第三防线：公开提交前检查输出。
- 断言只记录命中数量和位置，不记录秘密正文。

---

## 11. 输出公开化与 quarantine

角色输出在写入公共消息前，必须明确经过“发布”语义，而不是天然所有 Agent 立即可见。

建议提供两种策略：

| 策略 | 行为 | 适用 |
| --- | --- | --- |
| `warn_and_publish` | 命中疑似秘密仍公开并记录警告 | 兼容当前体验 |
| `quarantine_on_hit` | 命中的输出进入隔离态，不进入其他 Agent 历史；等待用户处理 | 严格隔离模式 |

严格模式推荐 `quarantine_on_hit`，但要明确：

- 只命中精确前缀时有效，不能保证识别意译泄漏；
- token 已经流给全知的用户，quarantine 的目的是阻止其进入其他 Agent 的后续上下文；
- 被拒绝公开的内容仍可作为当前角色私有候选保存，避免正文丢失；
- 用户选择“编辑后公开”“仍要公开”或“丢弃”都必须产生明确操作记录。

---

## 12. 提交、恢复与手机生命周期

### 12.1 不新增第三条提交路径

严格隔离模式应在现有 legacy/coordinator 之间做出明确选择，推荐：

- 第一阶段 Prompt 投影可继续兼容 legacy，因为只改只读上下文；
- 引入私有状态、游标和 quarantine 后，严格模式使用 TurnCoordinator；
- 不在 `CharacterAgentRuntime` 内直接散落写消息、记忆和状态；
- 所有写操作汇总到 `TurnCommitBuffer`，由现有协调器短事务提交。

长期目标应是正式严格模式显式启用 coordinator，而不是依赖默认 false 的隐式行为。

### 12.2 回合快照必须新增的内容

除现有世界书快照外，还需固定：

- AgentId 与角色卡修订；
- AgentProjection；
- 有效公共历史 ID 及顺序；
- 模型绑定和采样参数；
- 私有摘要游标与状态 revision；
- 输出公开化策略；
- 操作 ID、attempt ID 和基础会话/故事线 revision。

完整私密内容不写入普通消息 `provenance`。若现有世界书快照不适合承载，应增加独立的窄 Agent 快照表，而不是混用字段。

### 12.3 失败语义

- 模型请求期间不持有数据库事务。
- A 已完成、B 未开始：取消后不得调用 B。
- A 部分流式内容按既有取消策略提交或隔离，状态必须可识别。
- HTTP 结果已返回但提交结果未知：先按 operationId 只读核实，不自动重新调用模型。
- 重试使用同一快照、同一操作身份；不同用户意图才新建操作。
- 私有摘要、消息、记忆、用量与 Actor State 的提交边界必须明确，不允许“消息回滚但私有状态已推进”。

### 12.4 手机场景验收

至少覆盖：

- 生成中切后台、锁屏和进程被杀；
- 恢复后重复点击发送/重试；
- 低存储空间与数据库写失败；
- 模型配置修改后恢复原回合；
- 备份、卸载重装和恢复；
- 长会话下内存、耗电和 UI isolate 卡顿。

---

## 13. 数据模型与迁移建议

当前 schema 为 v25。若实施完整私有状态和绑定，建议升级为 **v26**。以下是逻辑最小模型，最终字段可在实施前合同评审中收敛。

### 13.1 `character_agent_bindings`

```text
session_id
story_line_id
character_id
card_revision_id
model_id
preset_json
revision
created_at
updated_at
PRIMARY KEY (session_id, story_line_id, character_id)
```

### 13.2 `character_agent_states`

```text
session_id
story_line_id
character_id
private_summary
summary_cursor_message_id NULL
summary_cursor_rowid NULL
summary_revision
state_json（仅版本化、可迁移的私有状态）
revision
created_at
updated_at
PRIMARY KEY (session_id, story_line_id, character_id)
```

### 13.3 现有表的建议扩展

`memories`：

- `visibility`: public / private / legacy_unclassified；
- `source_message_id` 可空；
- 复用现有 `characterId` 作为私有属主，不再另建重复 owner 字段。

`messages`（仅在启用 quarantine 时需要）：

- `visibility`: public / quarantined；
- `quarantine_reason` 可空，禁止保存秘密正文。

### 13.4 关系与删除

- 会话/故事线/角色删除时，绑定、状态、私有记忆和快照的清理必须在明确事务中处理。
- 当前数据库没有全面物理外键，不能仅执行 `PRAGMA foreign_keys=ON` 就声称有级联保证。
- 新表需要逻辑外键校验、事务清理和备份引用验证；是否全面引入物理 FK 应另立迁移方案，不在本改造中顺手混做。

### 13.5 强制配套工作

任何 schema 变化必须同时更新：

1. migration chain；
2. backup export/import；
3. portable backup 资源映射；
4. v25→v26 迁移测试；
5. 全量与便携往返测试；
6. `docs/CONTEXT_INDEX.md` 当前快照。

不得手改 `app_database.g.dart`。

---

## 14. 备份与隐私要求

### 14.1 前置修复

在新 Agent 数据进入备份前，先修复：

- `_mappedPortableSnapshot` 使用 `character_cards` 而实际导出为 `cards` 的不一致；
- 为“受管世界书角色卡 + 非规范化原始 JSON + 头像路径重映射”增加便携恢复测试。

### 14.2 新数据备份契约

备份必须包含或明确排除并说明：

- Agent 绑定；
- 私有摘要与游标；
- 私有记忆及可见性；
- quarantine 消息；
- Agent 回合快照；
- revision 与操作身份。

恢复后必须验证：

- 没有跨会话/故事线绑定；
- 没有指向缺失角色的私有状态；
- 私有记忆 namespace 与 owner 一致；
- 快照 operationId、会话和 digest 一致；
- 便携恢复不破坏角色卡 projection/revision 等价关系。

备份包含角色秘密和剧情，应按敏感个人数据处理；日志、错误提示和测试快照不得输出完整私密 Prompt。备份加密可以作为独立产品增强，不在本文假装现有 JSON 备份已经加密。

---

## 15. 对现有代码的具体改造点

### 15.1 `generation_handler.dart`

- 在角色循环前生成统一 `TurnSnapshot`。
- 通过 `CharacterAgentFactory` 为每个 `sp` 创建运行时。
- 删除角色运行时的 `allCards` 依赖；将其留在隔离断言层。
- 不再向所有角色传同一份未投影的 `turnHistory/ctx.memory/vecBlock`。
- 保持顺序调度、取消和 token 回调协议。
- 严格模式的私有状态写入统一交给协调器。

### 15.2 `character_turn.dart`

将当前过大的输入拆为：

```text
PublicTurnContext
CharacterAgentContext
ModelBinding
TurnWriteBoundary
```

`CharacterTurnInput` 不再同时承载全场卡、共享记忆、游戏状态和写库细节。

### 15.3 `prompt.dart`

- 新增 `AgentPromptBuilder`，不要继续让通用 `buildMessages` 猜测发言人。
- 在角色映射前保留 `characterId`。
- 自己消息映射为 assistant，他人公开消息映射为观察事件。
- PromptRegistry 的每个片段带来源和可见性，未授权私有段直接拒绝。

### 15.4 `messages.dart`

- 将选中版本、故事线、variant、visibility 过滤前移到 SQL。
- 过滤后再分页。
- 与生成、UI、预览共享同一有效事件投影，避免三套语义。

### 15.5 `AgentProjection` 与工具

- 将 writer/privateScoped 接入角色正文。
- 增加记忆、真相和 owner 约束。
- `read_lore/read_history/read_card` 使用同轮冻结投影。
- 作用域错误不再被 Reviewer 或 AgentLoop 普通容错吞掉。

### 15.6 `chat_workspace.dart` / `chat_session.dart`

- 显式声明 strictIsolation 与 coordinator 状态，不能依赖构造函数默认值。
- 把模式、恢复身份和公开化策略纳入 `ChatTurnRequest`。
- Widget 重建不得新建业务 operationId。

---

## 16. 参考伪代码

```dart
for (final speakerId in plan.speakers) {
  if (cancelToken.isCancelled) break;

  final agentSnapshot = turnSnapshot.agent(
    speakerId,
    publicOverlay: commitBuffer.publicOverlay,
  );
  final projection = AgentProjection.writerScoped(
    sessionId: sessionId,
    storyLineId: storyLineId,
    ownerCharacterId: speakerId,
    allowedCardIds: {speakerId},
    allowedHistoryIds: agentSnapshot.publicHistoryIds,
    allowedWorldbookIds: agentSnapshot.authorizedWorldbookIds,
    allowedMemoryNamespaces: {
      agentSnapshot.publicMemoryNamespace,
      agentSnapshot.privateMemoryNamespace,
      agentSnapshot.globalCharacterNamespace,
    },
    allowedTruthIds: agentSnapshot.knownTruthIds,
    baseRevision: turnSnapshot.baseRevision,
  )..requireWellFormed();

  final agent = CharacterAgentRuntime(
    id: CharacterAgentId(sessionId, storyLineId, speakerId),
    cardRevision: agentSnapshot.cardRevision,
    modelBinding: agentSnapshot.modelBinding,
    memory: CharacterAgentMemoryService.scoped(projection),
    projection: projection,
  );

  final prompt = AgentPromptBuilder.build(
    agent: agent,
    publicEvents: agentSnapshot.publicEvents,
    ownPrivateContext: agentSnapshot.privateContext,
    publicDirectorBrief: agentSnapshot.publicDirectorBrief,
  );

  // 在 Agent 外读取秘密做断言；运行时不持有 allCards。
  await promptLeakGuard.check(prompt, speakerId);

  final candidate = await agent.generate(
    prompt,
    onToken: (token) => events.onToken(speakerId, token),
    cancelToken: cancelToken,
  );

  final publication = publicationPolicy.evaluate(candidate);
  await commitBuffer.stageCharacterResult(
    speakerId,
    candidate,
    publication,
    agent.nextStateRevision,
  );
}
```

伪代码表达边界，不要求按相同命名机械实现。

---

## 17. 分阶段实施计划

### 阶段 0：先锁定回归证据（无 schema）

- 用注入 `MockClient` 捕获两个角色的真实 HTTP body。
- 固化 A/B 私密卡、三人连续发言、共享摘要和工具读取用例。
- 修复有效消息先 LIMIT 后过滤。
- 修复便携备份 `cards` 键名。
- 增加同时间戳 rowid 与选中旧版本组合测试。

**回滚方式：**仅还原测试和小范围修复，不影响数据格式。

### 阶段 1：只读 Prompt 投影（无 schema）

- 实现 `AgentPromptBuilder`。
- 自己=assistant，他人=公开观察事件。
- 私有卡继续只传本人；`allCards` 移出角色运行时。
- 将 writer/privateScoped 接入 Prompt 构造。
- 以 feature flag 支持 legacy/strict 对比，不改变存储。

**收益：**立即消除最明显的人格串联。
**风险：**模型对“他人消息作为观察事件”的叙事质量需要真实模型评估。

### 阶段 2：私有记忆与模型绑定（schema v26）

- 增加 Agent 绑定、状态、记忆可见性和摘要游标。
- 公共摘要与私有摘要分离。
- 摘要改为增量触发。
- 旧共享记忆进入 `legacy_unclassified` 迁移策略。
- 同步备份和迁移。

**回滚方式：**保留旧字段，strict 关闭时按兼容模式读取；不得 destructive 删除旧摘要。

### 阶段 3：运行时、quarantine 与统一提交

- `CharacterAgentRuntime` 正式接入。
- 工具权限和作用域异常全面 fail closed。
- quarantine 进入公共历史前的发布流程。
- 严格模式显式使用 TurnCoordinator。
- 完成取消、未知结果、进程重启和重复操作恢复。

### 阶段 4：灰度与收敛

- 新会话默认 strict，旧会话提供一次明确迁移选择。
- 对真实模型做人格一致性和剧情连贯性对照。
- 观察 token 增量、延迟、内存和耗电。
- 在严格模式稳定前保留 legacy 回退，不立即删除旧路径。
- 最终再决定是否将 coordinator 提升为全部聊天默认路径。

---

## 18. 验收测试矩阵

| ID | 场景 | 必须断言 |
| --- | --- | --- |
| ISO-01 | A、B 各有私密卡 | A 请求不含 B 私密，B 请求不含 A 私密；检查真实 HTTP body |
| ISO-02 | 构造层故意混入他人私密 | HTTP 前抛出 `LeakException`，无请求发出 |
| ISO-03 | 私密文本被意译 | 不宣称字符串防线可保证；记录为人工/语义评估限制 |
| HIST-01 | A 说完后 B 生成 | B 的历史中 A 是带姓名的公开观察事件，不是 B 的 assistant |
| HIST-02 | A→B→C 连续生成 | 每个 Agent 只把自己的历史回复视为 assistant |
| HIST-03 | 超过 100 个未选版本后选择旧版本 | 最近有效公共事件仍包含该选中版本 |
| HIST-04 | 同时间戳、多故事线、旁路消息 | rowid 顺序正确，不串线，旁路不进入正文历史 |
| HIST-05 | A 公开、A quarantine、恢复后 B 生成 | B 只获得 Base + 已公开 Overlay；恢复顺序一致，无消失或重复事件 |
| MEM-01 | A、B 私有记忆相似 | SQL 查询层即不能跨 namespace，不只检查最终 Prompt |
| MEM-02 | 游标后不足 N 条 | 不调用摘要模型，不覆盖旧摘要 |
| MEM-03 | 达到 N 条并重试 | 旧摘要参与新增摘要，游标只推进一次 |
| MEM-04 | 旧共享摘要迁移 | strict 下未分类内容不被注入所有角色 |
| MODEL-01 | A、B 使用不同模型 | 各请求使用自己的绑定；重试不随设置页变化 |
| MODEL-02 | 明确统一覆盖 | 所有绑定快照均记录此次显式覆盖 |
| WB-01 | A 私有书、B 私有书、公共书 | 各自只读授权书；公共书来自同一快照 |
| WB-02 | 缺书、跨小说、非法 visibility | 任何模型 HTTP 前失败，不静默跳过 |
| DIR-01 | 导演含私密 plan 和 suspicion | 角色请求只有公开 brief，无 plan/台账 |
| TRUTH-01 | 仅 A 知道真相 | B 的 system、记忆和工具结果均无该真相 |
| TOOL-01 | A 调 `read_card(B)` | 抛出作用域异常，不能作为普通错误继续探测 |
| TOOL-02 | Reviewer 越权/快照失效 | 不得降级 pass 并伪装审查成功 |
| OUT-01 | A 输出精确包含自身秘密 | strict 下进入 quarantine，不进入 B 后续公共历史 |
| OUT-02 | 用户选择仍要公开 | 有明确操作记录，之后按公共事件处理 |
| CANCEL-01 | A 部分生成后取消 | A 状态符合取消契约，B 未发 HTTP、未推进记忆 |
| RETRY-01 | 提交结果未知后重试 | 先只读核实；不重复模型请求、不重复消息/游标 |
| SNAP-01 | 修改角色卡、模型、世界书后重试 | 使用原回合快照，不读取新版本 |
| MIG-01 | v25→v26 | 旧数据保留，新字段默认值和未分类语义正确 |
| BAK-01 | 受管世界书卡便携恢复 | projection/revision 一致，Agent 绑定和私有状态完整 |
| BAK-02 | quarantine 与私有记忆往返 | 可见性、owner、游标和 digest 不变 |
| LIFE-01 | 生成中杀进程再恢复 | 不串 Agent、不重复提交、不自动盲重试 |
| LOG-01 | 断言失败与日志导出 | 日志只有 ID/digest/count，无秘密正文 |
| PERF-01 | 长会话、多角色 | 无每角色永久 Client；上下文和记忆查询有界，UI 无新增明显卡顿 |

**SNAP-01 自动化补项**：strict 已确认失败操作恢复原世界书 `content`、扫描及概率命中；首发前在同一 preparation 事务保存物料和原 model journal，失败材料不是成功业务。原 journal 的 source/scan 摘要绑定恢复内容；live 授权、归属/挂载/policy、固定卡、成员、历史、私态及路由仍须有效。其他条目/扫描配置变化保守拒绝，不对任意配置编辑作无限恢复承诺。新操作用当前资料；未知结果先查 journal；重开/导入不自动授予 UI 重试权。具体契约见 [提交契约](TURN_COMMIT_CONTRACT.md)。

**SNAP-01 Round2审核拒收修复（2026-11-25，等待再审）**：以上第一轮未检查持续存在的live持久证据，故不能据此签收。首发/恢复的每次HTTP门及同事务commit门均须重读真实snapshot与原model journal，绑定整行、信封、source/scan摘要和真实run/attempt；所有历史preparation归属也需可核实。只有新操作preparation可创建，retry/strict apply/通用事件重放禁止复活丢失物料或journal；在途证据失效撤回业务及staged effects。普通文本编辑OLD恢复和新操作NEW保留，非strict W2不受此额外strict要求影响。源码新增46场景、旧25保留，最终全量3674/3674；外部设备/Provider/发布未验，需独立再审。

---

## 19. 验收指标

### 19.1 必须机器验证

- 捕获请求中，其他角色私密原文出现次数为 0。
- 其他角色回复被映射为当前 Agent 自身 assistant 的次数为 0。
- 跨记忆命名空间读取次数为 0。
- 越权世界书、历史、真相和工具读取在首次 HTTP 前阻断。
- 同一 operationId 重试不产生重复消息、重复用量或重复游标推进。
- 备份恢复后 Agent 身份、可见性、游标和角色修订保持一致。
- 全量测试、迁移测试、便携恢复测试及 `flutter analyze` 有新鲜结果。

### 19.2 需要真实模型与设备验证

- 群聊中人格是否仍串联；
- 公开观察事件的自然度与剧情连贯性；
- token 增量、响应时延和耗电是否可接受；
- 后台、锁屏、杀进程、重装恢复；
- 用户对 quarantine 的理解与接受度。

不能把字符串断言通过等同于“模型永远不会泄密”，也不能把 Widget 测试等同于真实手机验收。

---

## 20. 主要权衡与决策建议

| 权衡 | 风险 | 建议 |
| --- | --- | --- |
| 公共剧情共享与私有认知隔离 | 完全隔离历史会破坏群聊合作 | 共享公共事件，但按观察者视角转换 |
| 他人消息转 user 的模型兼容性 | 部分模型可能把观察事件当指令 | 使用明确信封，并做真实模型 A/B 评估 |
| 旧共享记忆兼容 | 直接全部私有或全部公共都会改变旧会话 | 标记未分类，提供显式迁移选择 |
| 严格 quarantine | 可能打断生成体验 | strict 默认启用，兼容模式保留 warn |
| TurnCoordinator 启用 | 涉及取消、失败与恢复语义 | 先让 strict 使用，完成验收后再扩大 |
| 每角色独立 Agent | 容易误解为并行和常驻进程 | 保持顺序执行、按需创建、状态持久化 |
| 隔离与性能 | 每角色重复公共上下文增加 token | 复用快照、稳定 system 前缀，测量后再优化缓存 |
| 字符串防泄漏 | 意译无法可靠识别 | 结构隔离优先，扫描仅兜底，不作绝对承诺 |

---

## 21. 最终建议

本改造最有价值的不是新增一个名为 Agent 的类，而是建立以下不变量：

1. **角色运行时只能读取自己的私密资源。**
2. **公共历史只有一份，但每个角色看到的发言视角不同。**
3. **其他角色的回复永远不会被映射成当前角色自己的 assistant。**
4. **公共记忆与私有记忆从存储查询开始就隔离。**
5. **角色卡、模型、世界书、历史、记忆游标在同一回合快照中固定。**
6. **消息、私有状态、记忆和恢复记录经过同一提交边界。**
7. **字符串扫描只是兜底，结构权限才是主防线。**

推荐先完成阶段 0 和阶段 1：它们不改变数据库，能直接修复当前最明确的“全员 assistant”问题，并用真实 HTTP body 证明隔离效果。随后再做私有记忆和 schema，避免一开始把改造扩大成难以验收的大重写。
