# Muse

> 本地优先（Local-First）的多模型角色演绎与长文写作 Flutter 客户端，内置纯 Dart 业务与推理引擎。

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Muse 将**多角色沉浸式演绎（RP / 群像故事）**与**独立长文写作台**整合在同一个离线优先的移动应用中。所有作品、角色卡、世界书、会话记录与记忆均存储在本地 SQLite 数据库中，无需搭建任何远程后端；接入你自己的 OpenAI、Anthropic 或任意 OpenAI 兼容模型服务即可使用。

---

## 核心特性

### 1. 多角色演绎与群像会话
- **单人 / 群聊与多开场预览**：支持多开场白预览与切换，发送首句时才落库创建正式会话。
- **全宽阅读轴与中文排印**：17sp / 1.7 行高中文长文排版，引号对白与旁白清晰区分，支持消息多版本（Swipe / 重写 / 续写 / 编辑）、多故事线分支管理、草稿持久化与中断恢复。
- **导演与状态系统**：内置角色状态模板、检定机制、关系与怀疑台账、剧情钩子与行动建议（Choices），并按「作者视角 · 角色不可见」强隔离作者后台与正文阅读。

### 2. Strict 模式与角色信息隔离
- **逐角色独立上下文投影**：按 `sessionId + storyLineId + characterId` 隔离角色私有记忆、私有摘要与授权信息，避免群像对话中角色串记忆或提前知晓他人秘密。
- **流式隔离闸门与人工复核**：Strict 模式在流式生成与提交阶段校验私密信息边界，命中隔离的候选回复仅对玩家可见，可选择「编辑后公开」「仍要公开」或「丢弃」。
- **原子回合提交与并发保护**：通过回合协调器（Turn Coordinator）与工作副本机制保障消息、摘要、状态与用量的原子提交与崩溃恢复。

### 3. 独立长文写作台与写作助手
- **书架与作品空间**：无边框书架网格、自定义插画封面或按作品 ID 生成的 6 色布面精装封面，作品详情内并列管理手稿章节、演绎存档、本书角色与世界书。
- **专注写作体验**：贴键盘中文标点配件条、章节修订管理与全屏冲突对照视图。
- **写作助手（Agent）**：可挂载作品私有世界书与上下文参考资料，支持「只读建议」约束、逐段对照审阅整章修改提案以及应用后的段落高亮定位。

### 4. 角色卡与世界书引擎
- **角色卡兼容**：支持本地文件（PNG / JSON）与 URL 预览导入（兼容 Character Card V2/V3 常见字段），作品内以固定修订副本引用角色卡，支持立绘与封面本地管理。
- **世界书触发引擎**：支持关键词扫描、选择性逻辑（selectiveLogic）、递归触发、Sticky / Cooldown 状态、Token 预算裁剪与 AI 辅助条目生成。

### 5. 多模型服务与本地安全存储
- **协议与预设**：原生支持 **Anthropic** 协议与 **OpenAI 兼容**协议；内置 **OpenAI、Anthropic、DeepSeek、OpenRouter、SiliconFlow、本地 Ollama** 预设，并支持任意自定义兼容 Provider 与远程拉取模型列表。
- **细粒度路由**：支持全局默认模型、会话级模型覆盖、单角色模型绑定与全局采样参数配置，并统计 Token 用量。
- **本地加密与离线体验**：API Key 经系统安全存储（`flutter_secure_storage` / Android Keystore）加密保存；未配置外部模型时内置 Mock 通道，可直接体验交互流程。

### 6. 无边框双主题设计与便携备份
- **V3.1 视觉体系**：提供「夜读墨色（深色）」与「晨雾稿纸（浅色）」双主题，全色板经 WCAG ≥ 4.5:1 对比度校准，适配 150% 系统字号与减动画模式。
- **完整数据备份**：支持 JSON 快照（格式 v6）与便携资源包（封装 v1，含封面/立绘）导出、导入预检校验与原子全库恢复（API 密钥不随备份导出）。

---

## 架构概览

```text
app/lib/ui/             Flutter 界面层（V3.1 视觉系统，theme/ 与 components/ 为纯展示组件）
    │
    ▼
app/lib/business.dart   应用流程统一导出
app/lib/application/    页面状态编排、草稿/恢复、工作区查询、设置与写作会话（零 Flutter UI 依赖）
    │
    ▼
app/lib/api.dart        本地业务访问边界
app/lib/api/            作品、角色、世界书、会话、写作、备份与隔离接口
    │
    ▼
app/lib/core/           纯 Dart 核心引擎（零 Flutter UI 导入）
                        ├── db/       Drift + SQLite（schema v30）与 POSIX EINTR 并发写重试
                        ├── llm/      OpenAI 兼容 / Anthropic 原生 SSE 与工具调用
                        ├── chat/     导演、世界书作用域、叙事解析、Strict 隔离与评审
                        ├── agent/    Agent 能力投影、工具网关与循环
                        ├── state/    角色状态与检定
                        └── services/ 安全凭据存储与本地偏好存储
```

---

## 目录结构

```text
.
├── app/                      Flutter 应用与纯 Dart 本地引擎
│   ├── lib/
│   │   ├── core/             纯 Dart 引擎（数据库、LLM、世界书、记忆、隔离、写作）
│   │   ├── api/              本地数据与业务边界
│   │   ├── application/      应用层编排与状态管理
│   │   └── ui/               Flutter 界面（对话、书架、角色、世界书、写作台、设置）
│   ├── test/                 单元测试、Widget 测试、Golden 与集成验收测试
│   ├── assets/fonts/         内置 Noto Sans SC / Noto Sans Mono 字体与 OFL 许可
│   └── android/ & ios/       移动端工程壳
├── docs/                     架构、设计规范与核心协议文档
├── .github/workflows/        GitHub Actions CI（边界检查、analyze、全量测试）
├── AGENTS.md                 仓库边界与开发验证约定
└── LICENSE                   MIT License
```

---

## 快速开始

### 环境要求
- Flutter SDK（stable 渠道）
- Dart SDK `>=3.4.0 <4.0.0`
- Android / iOS 运行环境（或模拟器）

### 安装依赖并运行

```bash
cd app
flutter pub get
flutter run
```

> 首次启动后若暂未填写外部 API Key，应用会通过内置 Mock 通道响应以便体验完整界面；接入真实模型请前往 **设置 → 模型服务设置** 配置 Provider、API Key 与默认模型。

### 运行静态分析与测试

```bash
cd app

# 静态分析（与 CI 一致）
flutter analyze --no-pub --no-fatal-infos

# 运行全量测试
flutter test --no-pub --concurrency=4 --enable-vmservice --no-dds

# 运行单个测试文件
flutter test --no-pub test/chat_workspace_test.dart
```

### 数据库代码生成（修改 Drift 表结构后）

`app/lib/core/db/app_database.g.dart` 为生成文件，请勿手动编辑。修改数据库表定义后执行：

```bash
cd app
dart run build_runner build --delete-conflicting-outputs
```

---

## 文档导航

- [docs/DESIGN.md](docs/DESIGN.md) — V3.1 全应用无边框设计规范、色彩 Token、状态阶梯与交互约束
- [docs/PROJECT_MAP.md](docs/PROJECT_MAP.md) — 模块分层架构与边界约束
- [docs/CONTEXT_INDEX.md](docs/CONTEXT_INDEX.md) — 当前仓库快照与按任务查找模块/测试的索引
- [docs/TURN_COMMIT_CONTRACT.md](docs/TURN_COMMIT_CONTRACT.md) — 回合提交、记忆派生、备份证明与输出隔离契约
- [docs/CHARACTER_AGENT_ISOLATION_DESIGN.md](docs/CHARACTER_AGENT_ISOLATION_DESIGN.md) — 每角色独立 Agent 与信息隔离设计文档
- [docs/V26_PHYSICAL_SCHEMA.md](docs/V26_PHYSICAL_SCHEMA.md) — 物理 Schema 演进与约束说明

---

## 许可与第三方声明

- 本项目源代码基于 [MIT License](LICENSE) 开源。
- 内置字体 **Noto Sans SC** 与 **Noto Sans Mono** 遵循 **SIL Open Font License 1.1**，许可文本位于 `app/assets/fonts/`。
- 世界书拼音检索数据遵循 **Unicode License**，许可文本位于 [app/lib/application/UNICODE_LICENSE.txt](app/lib/application/UNICODE_LICENSE.txt)。
