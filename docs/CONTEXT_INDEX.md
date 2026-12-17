# 仓库快照与模块索引

动手改代码前按任务打开对应模块切片即可，跨模块或改动架构边界时同步阅读 [PROJECT_MAP.md](PROJECT_MAP.md)。产品用语（副本、书、故事线、对话）与代码名的对照见 [GLOSSARY.md](GLOSSARY.md)。[DESIGN.md](DESIGN.md) 已废弃，不再约束 UI。改版的整体方案、已定的决定、下一步和已知的坑见 [HANDOFF.md](HANDOFF.md)。

## 当前技术快照

| 项目 | 当前状态 |
| --- | --- |
| 应用版本 | `0.1.0+1`（`app/pubspec.yaml`、`app/lib/ui/settings/app_version.dart`） |
| 持久化契约 | SQLite schema **v31** · JSON 备份格式 **7** · 便携资源封装 **1** · 有效历史 digest **v2** |
| UI 视觉基线 | 不设视觉契约；现有 `ui/` 实现为 V3.1 深浅双主题（`DESIGN.md` 已废弃，仅作参考），UI 测试只断言行为 |
| 生产入口 | `app/lib/main.dart` → `initializeBusinessRuntime()` → `MuseStartup` / `MuseApp`；`lib/` 只放这一个入口，测试夹具在 `app/test/support/`，性能探针在 `app/benchmark/` |
| 核心防护 | 纯 Dart `core/` 门禁、纯展示 `ui/theme/` + `ui/components/` 门禁、POSIX `EINTR` SQLite 并发写重试 |
| CI 工作流 | `.github/workflows/flutter_ci.yml`（whitespace 检查、架构边界检查、analyze、全量测试） |

## 按任务最小读取路径

源码位于 `app/lib/`，测试位于 `app/test/`。

| 任务领域 | 核心源码入口 | 常用聚焦测试 |
| --- | --- | --- |
| 主题与纯展示组件 | `ui/theme/muse_tokens.dart`（旧页面）、`ui/theme/muse_shell_tokens.dart`（新界面的配色、字阶与动效）、`ui/theme/muse_shell_theme_data.dart`（`MuseShellScope`、`museShellRoute`）、`ui/muse_theme.dart`、`ui/components/`（含 `muse_motion.dart`、`muse_swipe_switcher.dart`、`muse_tab_bar.dart`、`muse_page_header.dart`） | `muse_components_test.dart`、`muse_motion_test.dart` |
| 启动、根壳与冷启动引导 | `main.dart`、`application/bootstrap.dart`、`application/workspace_queries.dart`、`application/cold_start_checklist.dart`、`ui/muse_app.dart`、`ui/home/`（新首页 `MuseHome`：游戏 / 写作 / 角色）；旧首页 `ui/library/workspace_tabs.dart`、`ui/library/cold_start_checklist_card.dart` 只在 `MuseApp(legacyHome: true)` 下使用 | `muse_home_roster_test.dart`、`workspace_queries_test.dart`、`cold_start_onboarding_f1_test.dart`、`v21_workspace_widget_test.dart` |
| 作品（副本 / 书）、书架与作品详情 | `api/novels.dart`、`api/library_contract.dart`、`application/novel_workspace.dart`、`application/book_workspace.dart` + `application/chapter_collect.dart` + `ui/book/`（写作模式：书页、书里的对话页、新对话、添加角色、收进章节）、`application/game_workspace.dart` + `application/game_backstage.dart` + `application/game_rules.dart` + `ui/game/`（游戏模式：副本页、新故事线、主持席位、玩法设置、游戏聊天页和幕后）、`ui/library/bookshelf_candidate_page.dart`、`ui/library/novel_detail_page.dart`、`ui/library/new_novel_page.dart` | `book_mode_test.dart`、`game_mode_test.dart`、`novel_kind_test.dart`、`library_media_flow_test.dart`、`library_character_phase2_test.dart`、`library_frontend_test.dart`、`bookshelf_candidate_test.dart` |
| 角色卡、角色库与导入 | `core/cards.dart`、`core/card_art.dart`、`core/multi_character.dart`（多角色初筛与标记）、`core/prompt.dart` + `core/macro.dart` + `core/persona.dart` + `core/regex.dart`（卡片内容怎么进提示词、宏、玩家设定、正则脚本三层）、`api/cards.dart`、`api/game.dart`（导入预览）、`application/character_detail.dart`、`application/novel_characters.dart`、`ui/roster/`（新角色库、导入页、详情页）、`ui/characters/`（旧页面，编辑器与选文件仍被复用） | `card_prompt_compat_test.dart`、`regex_layers_test.dart`、`multi_character_card_test.dart`、`host_seat_test.dart`、`muse_home_roster_test.dart`、`card_foundation_test.dart`、`st_export_card_test.dart`、`characters_frontend_test.dart`、`worldbooks_characters_widget_test.dart` |
| 世界书与条目编辑/生成 | `core/worldbook.dart`、`core/worldbook_generation_protocol.dart`、`api/worldbooks.dart`、`api/worldbook_management.dart`、`api/worldbook_entry_editing.dart`、`application/worldbook_*.dart`、`ui/worldbooks/` | `worldbook_library_test.dart`、`st_world_import_test.dart`、`st_export_card_test.dart`（角色卡内嵌世界书的递归开关）、`worldbook_entry_editing_test.dart`、`worldbook_management_widget_test.dart`、`worldbooks_characters_widget_test.dart` |
| 聊天主链、排印与微交互 | `core/chat/narrative_parser.dart`、`core/chat/html_panel.dart`（消息里的 HTML 面板）、`application/chat_workspace.dart`、`application/chat_session.dart`、`ui/narrative/`、`ui/chat/chat_host.dart`（新旧聊天页共用的宿主；游戏聊天页用头像栏排版 `ChatReadingLook.portrait`）、`ui/chat/{chat_page,chat_header,chat_reading_view,chat_composer,chat_message_actions,chat_version_swipe,chat_story_lines_sheet,chat_tools_sheets}.dart` | `chat_host_test.dart`、`html_panel_test.dart`、`chat_page_flow_test.dart`、`chat_perf_structure_a2_b1_test.dart`、`chat_page_m1_test.dart`、`chat_workspace_test.dart`、`chat_version_swipe_test.dart` |
| 网页模式（前端卡） | `core/web/`：`web_block.dart`（哪些代码块是网页）、`web_card.dart`（卡片的网页开关 `extensions.muse.web`、导入时的前端卡识别、卡里出现的资源域名）、`web_origin.dart`（每张卡的独立 origin 与 `/~lib/`、`/~net/` 路径）、`web_library.dart`（离线库清单）、`web_resources.dart`（请求放行规则）、`web_bridge.dart`（受限桥的消息）、`web_document.dart`（入口页：CSP、import map、桥脚本、网址改写、`vh` 替换）；解析器里的 `BlockKind.web`；`core/regex.dart` 显示层的放宽长度。`application/web_resource_cache.dart`（按卡缓存联网资源、检查更新）、`application/web_page_server.dart`（回答网页的请求）、`application/web_mode.dart`（清单、缓存目录、每次打开的 nonce）；`ui/web/`（`flutter_inappwebview` 视图、网页块外壳、同时最多 3 个运行）、`ui/roster/web_mode_panel.dart`（导入页和角色详情的开关）；离线库 `assets/web_libs/` 由 `tool/web_libs/build.mjs` 生成，不要手改。方案和进度见 [WEB_MODE_PLAN.md](WEB_MODE_PLAN.md)；第 1 步已完成（1a、1b），等真机核对 | `web_mode_core_test.dart`、`web_libs_manifest_test.dart`、`web_page_server_test.dart`、`web_mode_card_test.dart`、`web_block_view_test.dart`、`narrative_parser_test.dart`、`regex_layers_test.dart` |
| 聊天草稿、恢复与消息操作 | `core/chat/chat_recovery_identity.dart`、`core/chat/message_version_history.dart`、`application/chat_draft_*.dart`、`application/chat_recovery_store.dart`、`ui/chat/chat_draft_editor.dart`、`ui/chat/chat_message_editor.dart` | `chat_draft_persistence_test.dart`、`chat_restart_recovery_test.dart`、`chat_message_operations_test.dart`、`chat_swipe_test.dart`、`chat_ime_test.dart` |
| 会话配置、故事线与群聊 | `api/sessions.dart`、`api/group_chat.dart`、`api/story_lines.dart`、`api/session_worldbooks.dart`、`application/chat_configuration.dart`、`ui/chat/chat_configuration_sheet.dart` | `chat_configuration_test.dart`、`chat_configuration_widget_test.dart`、`chat_story_line_switch_test.dart`、`group_versions_memory_test.dart` |
| 作者后台、导演与状态 | `core/game_engine.dart`、`core/chat/{author_desk,director*,relationships,suspicion}.dart`、`core/state/`（含 `story_variables.dart`：酒馆变量与 MVU）、`core/state_snapshot.dart`（状态随楼层：每条消息每个版本的状态快照，由 `core/effective_history.dart` 在同一事务里存和设回）、`api/desk.dart`、`application/author_desk.dart`、`ui/chat/{chat_author_desk_page,chat_author_notes_sheet,chat_agent_summary_sheet}.dart` | `actor_state_test.dart`、`story_variables_test.dart`、`state_follows_history_test.dart`、`backstage_settings_widget_test.dart`、`chat_author_notes_test.dart` |
| Strict 隔离、Agent 绑定与回合协调 | `core/agent/`、`core/agent_binding.dart`、`core/session_contract.dart`、`core/session_model_overrides.dart`、`core/scoped_summary.dart`、`core/effective_history.dart`、`core/turn_*.dart`、`core/chat/{isolation,quarantine,strict_turn_models,reviewer}.dart`、`api/session_isolation.dart`、`api/agent_bindings.dart` | `acceptance/phase4a_session_isolation_test.dart`、`acceptance/phase2c_1_agent_binding_test.dart`、`acceptance/phase2c_2_model_turn_test.dart`、`agent_projection_acceptance_test.dart`、`effective_history_write_guard_test.dart` |
| 独立写作台与写作助手 | `core/writing.dart`、`core/writing_agent*.dart`、`core/manuscript.dart`、`api/writing*.dart`、`application/writing_*.dart`、`ui/writing/` | `writing_editor_flow_test.dart`、`writing_workbench_phase1_test.dart`、`writing_body_api_test.dart`、`writing_agent_execution_test.dart`、`v21_writing_proposal_widget_test.dart` |
| 模型服务、偏好与设置中心 | `core/llm/`、`core/services/`、`application/provider_settings.dart`、`application/{reading,theme}_preferences.dart`、`ui/settings/`（含玩家设定与附加指令页 `player_persona_page.dart`，存储见 `core/services/persona_store.dart`） | `provider_contract_test.dart`、`provider_settings_widget_test.dart`、`chat_settings_phase3_test.dart`、`settings_hub_test.dart`、`backstage_settings_widget_test.dart` |
| 备份、迁移与 SQLite 并发写 | `core/db/{app_database,tables,v26_schema,sqlite_busy_retry}.dart`、`core/backup_package.dart`、`api/backup*.dart`、`application/backup_transfer.dart`、`ui/settings/backup_page.dart` | `sqlite_busy_retry_test.dart`、`backup_test.dart`、`backup_package_test.dart`、`schema_batch_test.dart`、`acceptance/phase2c_3_migration_test.dart` |

## 常用验证命令

在 `app/` 目录下执行：

```bash
# 迭代期定向测试
flutter test --no-pub test/<focused_file>.dart

# 全量测试（含 VM service，用于导演日志相关用例）
flutter test --no-pub --concurrency=4 --enable-vmservice --no-dds

# 静态分析
flutter analyze --no-pub --no-fatal-infos
```

在仓库根目录执行边界检查：

```bash
# core/ 零 Flutter 导入
git grep -n "package:flutter/" -- app/lib/core/

# ui/theme/ 与 ui/components/ 零业务层导入
git grep -n -E "import ['\"](package:muse_app/|(\.\./)+)(api(\.dart|/)|business\.dart|models\.dart|application/|core/)" -- app/lib/ui/theme/ app/lib/ui/components/

# 空白与冲突标记检查
git diff --check
```
