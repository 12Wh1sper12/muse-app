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
| 书 | `NovelKind.book` | `scenarios.kind = 'book'`（默认值） | 写作模式的作品；正文在 `manuscript_chapters` |
| 作品里的角色 | `NovelMember`，private card | `character_cards.novel_id = 作品 id`；来源记在 `writing_card_sources` | 加入作品时按角色库当前修订**复制**一份，之后两边各改各的 |
| 故事线（副本里）/ 对话（书里） | session：`Conversation`、`GameSessionSummary` | `conversations`，`novel_id = 作品 id` | 一条故事线就是一个独立对话，消息、记忆、隔离状态都按会话分开 |
| 开场 | `GameChatOpening`（`none` / `firstMes` / `alternate` / `custom`） | 会话第一条 assistant 消息，`provenance.kind = 'game_opening'` | 卡片开场白、备选开场白或自定义文本；AI 生成的开场也按自定义文本落库 |
| （内部）story line | `storyLineId`，`defaultStoryLineId = 'main'` | `conversations.story_lines` | 会话内部分线机制。新界面只用 `main`，不向用户展示，和产品里的“故事线”不是一回事 |
| （遗留）剧本包 | scenario package | `scenarios`，`data.version == 1` | 只剩 `saveScenario` 写入，新界面不使用 |

写作模式不设旁白角色。

## 界面配色

| 产品用语 | 代码名 | 说明 |
| --- | --- | --- |
| 书配色 | `MuseShellPalette.book` | 写作模式的聊天壳 |
| 游戏配色 | `MuseShellPalette.game` | 游戏模式的聊天壳 |

视觉方向参考 SillyTavern（酒馆）和 Denova。配色和界面按服务的模式命名，不用带画面或意象的代号。

## 新界面使用的接口

| 用途 | 接口 |
| --- | --- |
| 列出副本或书 | `listNovelSummaries(kind: NovelKind.game / NovelKind.book)` |
| 新建副本或书并加入角色 | `createNovelFromLibrary(kind:, name:, sourceCardIds:)`：一个事务完成，任何一张卡不可用都整体回滚 |
| 作品里的角色 | `listNovelMembers(novelId)` |
| 作品下的故事线 / 对话 | `listNovelConversations(novelId)`：带最后一条消息摘要 |
| 新建故事线 / 对话 | `createSessionFromNovel(novelId, memberIds:, opening:, openingCardId:, name:)`：不传 `memberIds` 时用作品里的全部角色；一人为单聊，多人为群聊 |

`createSession`、`createGroupSession`、`createGroupFromSingle`、`startGameChat` 只服务旧页面，随旧页面一起删除。
