# 术语表：产品用语 ↔ 代码名

界面用产品用语，代码与存储沿用已有命名。新代码按本表取名，不再引入第三套说法。
改动作品、角色或对话的创建路径时同步更新本表。

## 产品结构

应用分两个模式，共用同一个角色库和同一套聊天底座：

- **游戏（角色扮演）**：从角色库选角色建立 **副本**，副本里可以开多条 **故事线**。
- **写作**：建立 **书**，书里可以开多个 **对话**，正文按章节写。

## 对照表

| 产品用语 | 代码名 | 存储 | 说明 |
| --- | --- | --- | --- |
| 角色库 / 角色 | library card | `character_cards`，`novel_id IS NULL` | 导入的酒馆卡（PNG / JSON V2·V3）落在这里；每次编辑产生一条 `card_revisions` |
| 作品 | novel：`NovelSummary`、`api/novels.dart` | `scenarios`，`data.version == 2` | 副本和书的统称；表名是历史遗留 |
| 副本 | `NovelKind.game` | `scenarios.kind = 'game'` | 游戏模式的作品 |
| 书 | `NovelKind.book` | `scenarios.kind = 'book'`（默认值） | 写作模式的作品；正文在 `manuscript_chapters`，在书页 `BookPage` 里打开 |
| 收进章节 | `collectIntoChapter`（`application/chapter_collect.dart`） | 写进 `manuscript_chapters`（新章或接在已有章节末尾） | 把书里一段对话整理成正文；原对话不变 |
| 作品里的角色 | `NovelMember`，private card | `character_cards.novel_id = 作品 id`；来源记在 `writing_card_sources` | 加入作品时按角色库当前修订**复制**一份，之后两边各改各的 |
| 故事线（副本里）/ 对话（书里） | session：`Conversation`、`GameSessionSummary` | `conversations`，`novel_id = 作品 id` | 一条故事线就是一个独立对话，消息、记忆、隔离状态都按会话分开 |
| 开场 | `GameChatOpening`（`none` / `firstMes` / `alternate` / `custom`） | 会话第一条 assistant 消息，`provenance.kind = 'game_opening'` | 卡片开场白、备选开场白或自定义文本；AI 生成的开场也按自定义文本落库。预览里有几个开场时，它们存成第一条消息的同一组版本（`groupId`，选中预览里那条），聊天里只要开场还是最新一条就能左右滑着换；用自定义开场时只存那一条 |
| （内部）story line | `storyLineId`，`defaultStoryLineId = 'main'` | `conversations.story_lines` | 会话内部分线机制。新界面只用 `main`，不向用户展示，和产品里的“故事线”不是一回事 |
| （遗留）剧本包 | scenario package | `scenarios`，`data.version == 1` | 只剩 `saveScenario` 写入，新界面不使用 |
| 多角色卡 | `MultiCharacterMark`（`core/multi_character.dart`） | 卡片 JSON 的 `extensions.muse.multi_character`（bool）与 `seat` | 一张卡里写了好几个角色（世界卡、旁白卡、群像卡）。导入时按规则初筛并预选，用户可改；拆分留给导演（阶段 6） |
| 主持 / 普通角色 | `CardSeat.host` / `CardSeat.member`；副本里的 `NovelMember.isHost` | `extensions.muse.seat` | 多角色卡在副本里的位置：主持负责旁白和配角，普通角色只演自己。一个副本最多一个主持：已有主持时再加进来的多角色卡按普通角色坐，在副本页换主持只改副本里的复制品。群聊里：主持的提示列出由其他 Agent 扮演的角色（`hostSeatPrompt`），自然发言时没人被点名就由主持先说、手动发言默认主持（`planSpeakers(hostId:)`），导演回合上下文写明谁是主持（`directorCastBlockFor`）。内置的旁白 / GM 模板也坐主持 |
| 游戏聊天页 / 幕后 | `GameChatPage`、`GameBackstageSheet`（`ui/game/`）；`GameBackstageController`（`application/game_backstage.dart`） | 导演指令存在 `runtime.director.author_notes`；其余读自导演运行时、`actor_state` 列和角色卡的 `private` | 游戏模式的聊天页是对话流（群聊）。幕后是导演视角：导演开关、导演指令、导演的安排（地点、事件、局面、计划）、角色心事（秘密、状态、被怀疑、已揭示的真相与知情者）。只给玩家看，不进角色提示 |
| 网页模式 / 前端卡 | `WebCardSettings`、`WebCardSignals`（`core/web/web_card.dart`） | 卡片 JSON 的 `extensions.muse.web`：`enabled`、`network`、`hosts`、`interactive` | 前端卡是带网页（显示层正则换出的整页 HTML）或酒馆助手脚本的卡。每张卡单独打开网页模式；页面在隔离容器里跑，默认断网。“允许联网资源”只放行卡里出现过的域名（`hosts`），只许 GET |
| 网页块 | `BlockKind.web`（`core/chat/narrative_parser.dart`） | 不存储，渲染时解析 | 消息里一个已闭合、内容是完整网页（有 `<html>`、`<head>` 或 `<body>`）的代码块 |
| 状态快照 / 这一层的状态 | `stateSnapshotOf`、`stateSnapshotAt`（`core/state_snapshot.dart`） | 消息 `provenance` 的 `state_snapshot`：提交后 `actor_state` 列的原文 | 每条消息的每个版本存一份它之后的状态。重新生成、滑版本、删消息后，状态跟着有效历史的最后一条走；某一层的状态是这条消息的快照，没有就往前找最近一条 |
| 发言方式 | `speakerStrategy`（`gameSpeakerStrategies`，`application/game_workspace.dart`） | `conversations.speaker_strategy` | 群聊每轮谁说：自然（`natural`，副本群聊的默认）、轮流、全员、手动。单人故事线固定为手动 |
| 正则脚本 | `CardRegexScript`（`core/regex.dart`） | 卡片 JSON 的 `extensions.regex_scripts`（旧卡在顶层 `regex_scripts`） | 酒馆的 regex 扩展。三层：改写保存的原文、只改发给模型的内容（`promptOnly`）、只改显示（`markdownOnly`）。导入后默认生效，在角色详情里逐条关掉 |
| HTML 面板 | `BlockKind.panel`、`PanelNode`（`core/chat/html_panel.dart`） | 不落库，按消息原文现解析 | 消息里卡片要求的状态栏、表格、折叠块，画成原生卡片；不跑脚本 |
| 继续写 / 续写 | `ChatController.continueMessage`（`extendMessage`）/ `resumePartialReply`（`resumePartial`） | 最后一条 AI 消息的新版本：原文 + 接着写的部分 | 继续写接任何一条最新的 AI 回复；续写只接被截断的回复。输入栏的"继续"（`continueConversation`）是另说一条新消息 |
| 昵称 | `macroCharName`（`core/prompt.dart`） | 卡 JSON 的 `nickname`（V3） | 有昵称时 `{{char}}` 读作昵称（提示词和开场白里），列表和标题仍用卡名 |
| 仅群聊开场白 | `GreetingPreview.load(group: true)` | 卡 JSON 的 `group_only_greetings`（V3） | 只在多人的故事线 / 对话里作为备选开场出现，排在普通开场白之后，按自定义开场保存 |
| 只对指定角色生效 | `worldbookEntryAppliesTo` / `worldbookEntriesFor`（`core/worldbook.dart`） | 世界书条目的 `characterFilter`（卡内世界书为 `extensions.character_filter`） | 酒馆的角色过滤：按卡名、昵称、标签匹配，可设为排除。会话书命中按每个发言角色再筛一次 |
| 玩家设定 | `PlayerPersona`（`core/persona.dart`） | 本机偏好 `pref_player_persona`（不进数据库和备份） | 酒馆的 persona：`{{user}}` 的名字和发给模型的自我介绍。没起名时提示词里叫"玩家"，开场白里叫"你"。在设置、书页和书里的对话页菜单里都能改（`ui/settings/player_persona_page.dart`） |
| 附加指令 | `GlobalInstruction`（`core/persona.dart`）；提示词里的 `global_instruction` 片段 | 和玩家设定同一条偏好记录（`pref_player_persona` 的 `global_instruction` 字段） | 酒馆的全局作者注：每一轮按设定的深度插进聊天记录，所有书和副本共用。和玩家设定在同一页编辑、同一次读取；用 Claude 模型时按用户身份就地发送 |
| 玩法 | `GameRules`、`GameRulesController`（`application/game_rules.dart`）；`GameRulesPage`（`ui/game/`） | 副本的 `scenarios.data.gameEngineConfig` | 副本级的导演、独立导演、角色状态、回合选项、检定、内心独白开关。故事线默认跟着副本走；在故事线里单独改过的项（`config_overrides`）以故事线为准 |
| 故事变量 | `StoryVariables`（`core/state/story_variables.dart`） | `conversations.actor_state` 里保留的演员 `story_vars` 的 `state` | 酒馆变量（`{{getvar}}`、`{{setvar}}`、`addvar`、`incvar`、`decvar`）和不属于任何角色的 MVU 值。写宏和 MVU 更新命令（`_.set(...)` 等）在回复存下时和模型的状态更新一起落库；MVU 路径第一段是角色名时落到那个角色。幕后显示为"故事变量"。全局变量不支持 |

写作模式不设旁白角色。

## 首页

底部导航三栏：**游戏 | 写作 | 角色**（`ui/home/muse_home.dart` 的 `MuseHome`）。

- **游戏 / 写作**（`ui/home/works_tab.dart`）：列出该类作品，可新建（名字 + 简介）。书在书页 `BookPage` 里打开，副本在副本页 `GamePage`（`ui/game/`）里打开。
- **角色**（`ui/roster/`）：角色库，**唯一的导入入口**。卡片墙、搜索、多角色筛选、详情页；第二栏是全局世界书（暂用旧页面）。
- 旧首页 `WorkspaceTabs`（对话 | 作品 | 资料库）只留给旧页面的测试，经 `MuseApp(legacyHome: true)` 打开，阶段 7 删除。

## 界面配色

| 产品用语 | 代码名 | 说明 |
| --- | --- | --- |
| 书配色 | `MuseShellPalette.book` | 写作模式的聊天壳与写作栏 |
| 游戏配色 | `MuseShellPalette.game` | 游戏模式的副本页与游戏栏 |
| 游戏聊天配色 | `MuseShellPalette.gameChat` | 游戏聊天页（暖墨底、琥珀色对白），其它页面还没跟着换 |
| 头像栏排版 | `ChatReadingLook.portrait`（`ui/chat/chat_reading_view.dart`） | 游戏聊天页照酒馆的排法：没有气泡和竖线，左边一栏竖长小头像，名字和正文对齐在旁边一栏；旁白斜体灰、对白琥珀色加粗；照酒馆把操作收起来：输入栏左边的 ☰ 菜单按酒馆的分组和顺序放关闭聊天、作者注、管理故事线、重写/继续写，最后一条回复右侧 ‹ › 切版本（也能左右滑，`ChatVersionSwipe`），每条消息右上角铅笔（编辑）和“…”（复制、删除）；输入栏是一整条扁平底（`ChatComposer.flat`） |
| 网页块收起 | `WebRuntime.fold`、`web_block_view.dart` 里的收起条 | 没在运行的网页块只显示一条「网页界面 · 源码 · 展开」；玩家点「收起」的网页不再自动运行，点「展开」才重开 |
| 角色库配色 | `MuseShellPalette.library` | 角色栏、角色详情与导入页 |

新配色目前只有深色。页面经 `MuseShellScope` 套上配色和对应的 Material 主题，推入的新页面用 `museShellRoute` 带上打开它的那一栏的配色。

视觉方向参考 SillyTavern（酒馆）和 Denova。配色和界面按服务的模式命名，不用带画面或意象的代号。

## 新界面使用的接口

| 用途 | 接口 |
| --- | --- |
| 列出副本或书 | `listNovelSummaries(kind: NovelKind.game / NovelKind.book)` |
| 新建空的副本或书 | `createNovel(name:, description:, kind:)` |
| 导入角色卡并打多角色标记 | `CardImportOperation.preview` → `GameCardImportView.multiCharacter`（规则初筛的依据）与 `suggestedMark`（文件自带的标记优先，否则按初筛预选主持）→ `confirm(mark:)` |
| 改角色库卡片的多角色标记 | `setCardMultiCharacterMark(cardId, mark)`：存成新修订，已复制进作品的角色不受影响 |
| 读写玩家设定 | `playerPersona()` / `savePlayerPersona(persona)`：保存时去掉首尾空白，名字最多 40 字、自我介绍最多 4000 字，全空即清除；`promptPreferences()` / `savePromptPreferences(…)` 连同附加指令（最多 4000 字，深度 0–100）一起读写 |
| 副本的玩法 | `getNovelGameEngineConfig(novelId)` / `updateNovelGameEngineConfig(novelId, patch)`（顶层键整键替换）；`GameRulesController` 包了一层，保存时保留导演的事件和事件包 |
| 新建副本或书并加入角色 | `createNovelFromLibrary(kind:, name:, sourceCardIds:)`：一个事务完成，任何一张卡不可用都整体回滚 |
| 作品里的角色 | `listNovelMembers(novelId)`：带复制品自己的多角色标记（`multiCharacter`、`isHost`） |
| 幕后的读写 | `getAuthorDeskContext(sid)` + `getGameEngineConfig(sid)` 读；`saveAuthorNotes`（导演指令）、`updateDirector(sid, {'enabled': …})`（导演开关）写 |
| 副本页的状态和操作 | `GameWorkspaceController`（`application/game_workspace.dart`）：加角色（`addFromLibrary`）、换席位（`setSeat`）、新故事线（`createStoryLine`） |
| 作品下的故事线 / 对话 | `listNovelConversations(novelId)`：带最后一条消息摘要 |
| 新建故事线 / 对话 | `createSessionFromNovel(novelId, memberIds:, opening:, openingVersions:, initialVariables:, openingCardId:, name:)`：不传 `memberIds` 时用作品里的全部角色；一人为单聊，多人为群聊。`openingVersions` 是预览里的全部开场（存成第一条消息的版本），`initialVariables` 是所选开场里 `{{setvar}}` 写下的故事变量 |

`createSession`、`createGroupSession`、`createGroupFromSingle`、`startGameChat` 只服务旧页面，随旧页面一起删除。
