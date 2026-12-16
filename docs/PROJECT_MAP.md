# muse 架构图与模块边界

改动跨多个子系统或涉及架构规则时先读本文件，按任务查找具体模块与测试见 [CONTEXT_INDEX.md](CONTEXT_INDEX.md)。

```text
Flutter UI（app/lib/ui/）
  ├── theme/ & components/   纯展示主题与组件（严禁导入业务/数据层）
  └── library/ chat/ writing/ characters/ worldbooks/ settings/ narrative/
          │
          ▼
应用编排层（app/lib/business.dart + app/lib/application/）
  工作区查询、会话/写作编排、草稿与恢复、Provider/偏好设置（零 Flutter UI 导入）
          │
          ▼
本地业务边界（app/lib/api.dart + app/lib/api/）
  作品、角色卡、世界书、会话/故事线、写作与提案、隔离管理、便携备份
          │
          ▼
纯 Dart 核心引擎（app/lib/core/）
  Drift SQLite（v31）、LLM SSE/协议、导演与状态、世界书、记忆与摘要、
  Strict 隔离闸门、Turn Coordinator、Agent 投影与工具网关、KeyStore 抽象
          │
          ▼
本机存储与外部服务（SQLite / 本地媒体资源 / 系统安全存储 / LLM HTTP API）
```

## 关键分层边界（由 CI 强制门禁）

1. **纯 Dart 核心层（`app/lib/core/`）**
   - 严禁导入 `package:flutter/`（CI `git grep` 门禁检查）。
   - 负责数据持久化、迁移链、LLM 协议、世界书触发、记忆/摘要验源、回合协调、隔离与备份校验。
   - `db/` 连接与 `services/key_store.dart` 通过平台插件适配系统目录和安全存储，业务测试支持纯内存数据库与可注入的 `KeyStoreBackend`（非敏感偏好已拆分至 `muse_prefs.json`）。

2. **纯展示 UI 基础层（`app/lib/ui/theme/`、`app/lib/ui/components/`）**
   - 严禁导入 `api.dart`、`api/`、`business.dart`、`models.dart`、`application/` 或 `core/`（CI 门禁检查）。
   - 只消费值对象、枚举与回调，承载 V3.1 色彩/字阶/间距/动效 Token 与无边框基础原语。
   - 新界面的配色、字阶与动效在 `muse_shell_tokens.dart`：`MuseShellPalette.book`（书配色）、`MuseShellPalette.game`（游戏配色）与 `MuseShellPalette.library`（角色库配色）。动效件（淡入上移、折叠、抖动、交叉淡化）与滑动换版本组件只依赖 `package:flutter/widgets.dart`。
   - `muse_shell_theme_data.dart` 把配色变成 Material 主题：`MuseShellScope` 包住一栏或一页，`museShellRoute` 让推入的页面沿用打开它的配色。`MuseShellTheme` 是 `InheritedTheme`，对话框、底部弹层与菜单会带上它。

3. **应用编排层（`app/lib/application/`，经 `app/lib/business.dart` 导出）**
   - 承接跨 API 流程、串行保存、取消/中断恢复、工作区变更监听（`WorkspaceQueries`）与页面视图投影。
   - 不持有 Widget、BuildContext、滚动控制器、焦点或视觉样式。

4. **本地业务边界（`app/lib/api.dart` + `app/lib/api/`）**
   - 对外提供强类型数据契约与事务操作，所有写入经数据库事务与并发写重试（`runSqliteWriteTransaction`）保护。

## 聊天界面结构

- `ChatHost`（`app/lib/ui/chat/chat_host.dart`）持有并负责释放 `ChatWorkspace`，统一处理前后台与路由生命周期、草稿呈现、反馈提示、当前模型、场景摘要、阅读偏好、跟随到底部，以及所有聊天面板和对话框。
- 旧 `ChatPage` 与新的写作 / 游戏聊天壳只负责布局：经 `builder` 拿到 `ChatHostState` 接线，不各自复制这些逻辑；消息列表必须经 `instrumentReader` 包一层，跟随到底部才能工作。
- 写作模式的对话页 `BookChatPage`（`ui/book/book_chat_page.dart`）就是这样的聊天壳：书配色，阅读区用 `ChatReadingView(look: ChatReadingLook.book)`（开头是书名、对话名和"角色与你 · 第N回合"，玩家的话是一行行"› …"），菜单里有收进章节、阅读外观、作者注、对话设置和玩家设定。旧聊天组件靠 `museReadingPalette` 拿到同一套颜色。`LibraryNavigation.openChat(page: …)` 决定打开哪种聊天页。
- 滑动换版本用 `ChatVersionSwipe`（`ui/chat/chat_version_swipe.dart`），列表项按回复的 group id 加 key。新建故事线 / 对话时预览里的各个开场存成第一条消息的版本，同样能滑。
- 游戏聊天页 `GameChatPage`（`ui/game/game_chat_page.dart`）同样套 `museReadingPalette`（游戏配色），阅读区用 `pagePalette: true` 按页面配色画正文。
- 视觉方向：新聊天壳的界面与交互参考 SillyTavern（酒馆）和 Denova。配色按服务的模式命名（书配色、游戏配色），不用带画面或意象的代号，以免设计往代号的联想上偏。

## 数据与协议不变量

- **持久化版本**：SQLite physical schema **v31**、JSON 快照格式 **7**、便携资源封装 **1**。
- **作品类型**：`scenarios.kind` 为 `game`（副本）或 `book`（书），由触发器拒绝其他值；接口不提供改类型；术语对照见 [GLOSSARY.md](GLOSSARY.md)。
- **生成代码**：`app/lib/core/db/app_database.g.dart` 由 `build_runner` 生成，禁止手改；任何 schema 改动须同步维护迁移链、备份往返与迁移测试。
- **启动链路**：`main.dart` → `initializeBusinessRuntime()`（`application/bootstrap.dart`）→ `MuseStartup` / `MuseApp`（`ui/muse_app.dart`），负责数据库初始化、偏好迁移、资源恢复与错误重试界面。首页是 `MuseHome`（`ui/home/muse_home.dart`，底部导航 游戏 | 写作 | 角色）；旧首页 `WorkspaceTabs` 只在 `MuseApp(legacyHome: true)` 下出现，阶段 7 删除。
- **卡片进提示词**（`core/prompt.dart`，与酒馆一致）：
  - 卡片的系统提示放最前，不顶掉描述、性格、场景；
  - 玩家设定紧跟角色设定；
  - 示例对话去掉 `<START>` 分隔；
  - 角色注释（`extensions.depth_prompt`）按深度和身份插进聊天记录；
  - 后置指令放在聊天记录之后；
  - 全局附加指令（和玩家设定同一条偏好）每轮按深度插进聊天记录。
  - 卡片、世界书、作者注和玩家输入里的 `{{char}}`、`{{user}}` 等宏，按本轮发言角色和玩家设定展开（`core/macro.dart`）。
  - 变量宏（`{{getvar}}`、`{{setvar}}` 等）读写本故事线 `actor_state` 里保留的演员 `story_vars`；写入和回复里的 MVU 更新命令在回复存下时和模型的状态更新一起落库（`core/state/story_variables.dart`），只有一套状态。
- **正则脚本**（`core/regex.dart`，与酒馆一致）：卡里的脚本在 `extensions.regex_scripts`（平铺旧卡在顶层 `regex_scripts`），导入后默认生效，角色详情里可逐条关掉（改脚本自己的 `disabled`，存为新修订）。按开关分三层：
  - 都不勾：改写保存的原文。玩家消息在 `handleUser` 保存前改，AI 回复在 `runCharacterTurn` 保存前改，开场在 `GreetingPreview` 里改；
  - `promptOnly`：只改发给模型的历史，按离最新一条的距离过滤 `minDepth` / `maxDepth`；
  - `markdownOnly`：只改显示，`ChatController.displayContent` 给聊天正文，`GreetingPreview.displayText` 给开场预览；复制和编辑仍用原文。
  - 世界书只进提示词，改写层和提示词层的脚本都作用在它上面。
- **消息里的 HTML 面板**（`core/chat/html_panel.dart`）：卡片让模型输出的状态栏、表格、`<details>` 折叠块，在 `NarrativeParser` 里变成 `BlockKind.panel`，界面画成原生卡片（`ui/narrative/narrative_panel.dart`），可折叠、可看源码；`<style>`、`<script>` 整块丢掉，行内标签转成粗体 / 斜体或去掉。代码围栏里的 HTML 仍按代码显示。不执行任何脚本，网页模式另做。
- **写作模式（书）**：写作页签打开书页 `BookPage`（`ui/book/book_page.dart`，状态在 `application/book_workspace.dart`），副本到阶段 5 前仍用旧作品页。书页列出对话、正文章节、角色和设定（世界书、玩家设定），章节和"写作台"进入现有写作台。
  - 角色都从角色库来：从库里选，或导入文件（先存进角色库，再复制进书，并提示"已同时存入角色库"）。书里放的是副本，库里的原卡不变。
  - 新对话走 `createSessionFromNovel`，开场白用 `GreetingPreview` 渲染（改写层正则已作用）后原样存成第一条消息；角色自带世界书时沿用现有的私有书选择框。
  - 收进章节（`application/chapter_collect.dart`）：把对话的保存原文整理成正文（不收 HTML 面板、代码块、检定记录和被拦截的消息，玩家的话可选），写成新的一章或接在已有章节末尾；接在后面时按章节修订号乐观锁，期间被写作台改过就不写并提示重试。
  - 写作模式不设旁白。
- **角色卡导入**：只从角色库（`ui/roster/roster_import_page.dart`）进入。导入时按规则初筛多角色卡（标签、设定里的“扮演所有 NPC / 旁白”等说法、列出的多个角色名），不调用 AI；标记写进卡片 JSON 的 `extensions.muse`（`multi_character`、`seat`），随卡片修订和备份一起保存，不改 schema。拆分交给导演（阶段 6）。
- **视觉规范**：不设视觉契约。[DESIGN.md](DESIGN.md)（V3.1）已废弃，仅作历史参考；UI 测试只断言行为，不锁定颜色、尺寸、字阶与动效。
- **核心协议文档**：
  - 回合提交、记忆派生、备份证明与输出隔离见 [TURN_COMMIT_CONTRACT.md](TURN_COMMIT_CONTRACT.md)
  - 每角色独立 Agent 与信息隔离设计见 [CHARACTER_AGENT_ISOLATION_DESIGN.md](CHARACTER_AGENT_ISOLATION_DESIGN.md)
  - 物理 Schema 演进说明见 [V26_PHYSICAL_SCHEMA.md](V26_PHYSICAL_SCHEMA.md)
