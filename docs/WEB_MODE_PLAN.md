# 网页模式（前端卡）方案

草案，等用户确认后再动代码。基于合并了阶段 5e 的 `main`（2489b0d）。已定的思路见
[HANDOFF.md](HANDOFF.md) 第 2 节"网页模式"：分展示型、状态型、交互型三步；隔离容器里运行、
默认断网、只通过受限的桥和 Muse 通信；每张卡单独打开；常用库自带离线副本。

## 0. 现状和几个要先说清的事实

| 现有部件 | 位置 | 和网页模式的关系 |
| --- | --- | --- |
| HTML 面板 | `core/chat/html_panel.dart`、`narrative_parser.dart` 的 `BlockKind.panel`、`ui/narrative/narrative_panel.dart` | 消息里以 `<div>` `<details>` `<table>` 等开头的块画成原生卡片，`<style>` `<script>` 丢掉。**代码围栏里的 HTML 仍按代码显示**——而酒馆前端卡最常见的写法正是"显示层正则把标记换成一整页 HTML，包在 ```` ```html ```` 围栏里"。 |
| 正则三层 | `core/regex.dart`，显示层在 `ChatSession.displayContent` | 前端卡的网页几乎都来自**只改显示**的脚本。但替换文本上限 `_maxReplacement = 4096`，前端卡的替换文本常见 10–60 KB，**现在会被直接跳过**。 |
| 状态引擎 | `core/state/actor_state.dart`、`story_variables.dart`，落在 `conversations.actor_state` 一列 | 酒馆变量 = 演员 `story_vars` 的字段；MVU 路径第一段是角色名时落到那个角色，其余压平成 `a.b.c`。写点只有回合提交（`character_turn.dart` 约 935 行）。 |
| 私密和隔离 | 卡的 `private` 字段、`core/chat/isolation.dart` 的 `secretNeedles`、`suspicion.dart` 的已揭示真相、导演运行时 | 网页绝不能拿到这些。 |
| 依赖 | `pubspec.yaml` 里**没有任何 WebView** | 要新增 `flutter_inappwebview`（已定，见第 5 节）。 |

**一个已有的缺口（影响第二步）**：状态只存一列、不随楼层走。从代码看，重新生成或滑到别的版本时
`actor_state` 不回退（`story_variables_test.dart` 也没有覆盖这种情况），所以 `_.add` 类命令在
重新生成后会被重复计入。酒馆的 MVU 是按楼层存 `stat_data` 的，滑版本会跟着变。状态型网页要显示
"这一层的状态"，得先补上这一块（见第 3 节 2a）。开工前先写个测试确认现状。

## 1. 总体架构

```text
消息原文 ──显示层正则──▶ 显示文本 ──NarrativeParser──▶ BlockKind.web（新增）
                                                         │
                       这张卡没开网页模式 / 不是最新一两层 ──▶ 回退：原生面板或代码块（现状）
                                                         │
                                        开了且是活跃层 ──▶ WebCardView（ui/web/）
                                                              │  WebView：断网、无文件访问、无弹窗
                                                              │  HTML 由 core/web/ 组装：CSP + 内联库 + 桥脚本
                                                              ▼
                                         桥（JavaScriptChannel，JSON 消息，白名单方法）
                                                              ▼
                              application/web_bridge_host.dart：限额、限速、隐私过滤
                                                              ▼
                                  api/（读状态、写状态操作、发起生成）→ core/ 现有写点
```

分层照现有边界：

- **`core/web/`（纯 Dart，新）**：识别网页块、组装沙箱 HTML、桥协议（请求和回复的形状、方法白名单、
  大小上限）、状态视图和隐私过滤、限速器。全部能在纯 Dart 测试里覆盖。
- **`application/web_bridge_host.dart`（新）**：把桥请求落到 api 上，持有每条故事线的限速状态。
- **`ui/web/`（新）**：WebView 外壳、高度同步、活跃层管理。不进 `ui/theme/`、`ui/components/`。
- **原生**：`android/app/src/main/kotlin/…`、`ios/Runner/` 各一小段，用插件提供的外部接口拿到
  WebView 实例后关网络（见第 5 节）。

### 1.1 隔离容器（三步通用）

按第 5 节已定的第 1、4 条（统计后定）重写；原来的"内联 + 不透明源"做法见第 8.4 节为什么不够用。

- **WebView 用 `flutter_inappwebview`**，锁定版本。不给文件、内容提供者、定位、相机、麦克风权限；
  `window.open`、下载、跳转一律拦（只放行页面自己的初次加载）；`alert/confirm/prompt` 改成 Muse 自己的对话框。
- **每张卡一个源**：网页从自定义协议加载，比如 `muse-card://<卡的 id>/index.html`，由 Muse 按请求返回内容。
  这样 localStorage 能用，而且按卡隔开（统计里 11/20 用到）。存储跟着卡走，不进备份。
- **网页框自己永远不联网**，所有请求都交给 Muse：
  1. 原生关网：Android 打开禁网开关（`blockNetworkLoads`），iOS 用内容拦截规则拦掉 `http(s)` / `ws(s)`。
  2. 请求改道：Android 拦截全部请求；iOS 的 WKWebView 拦不了 https，所以 Muse 返回的 HTML / JS / CSS 文本里，
     CDN 和卡里出现过的主机的地址一律改写成自定义协议，再加一份 import map 把这些主机的前缀映射过去，
     桥脚本里再改写 `$.fn.load`、`fetch`、`XMLHttpRequest`，让运行时拼出来的地址也走 Muse。
  3. 注入 CSP，只允许自定义协议、`data:`、`blob:` 和内联脚本，`connect-src` 不放外网。卡自带的 CSP 只会更严。
  4. 桥脚本在卡的脚本之前运行，删掉 `RTCPeerConnection`、`WebSocket`、`EventSource`、`navigator.sendBeacon`
     （CSP 管不到 WebRTC，统计里也没有卡用 WebSocket）。
- **常用库离线副本**：放在 `app/assets/web_libs/`，附 `manifest.json`（地址模式 → 文件 → 版本 → 许可）。
  预置酒馆助手那一套全局对象（jQuery、jQuery UI、lodash、zod、Vue、vue-router、toastr、YAML、Font Awesome、
  Tailwind），另带统计里常见的 ES module 依赖（pinia、async-wait-until、klona、zod、json5、compare-versions、
  jsonrepair、gsap、marked）。请求命中 manifest 的直接从安装包返回，不用开"允许联网资源"。
- **按卡"允许联网资源"**（已定）：一个开关，图片、界面代码、库一起管，默认关。
  - 打开时把这张卡里出现过的主机自动提出来列给用户看；只取这些主机，只允许 GET。
  - 第一次取到就按内容哈希缓存，之后一直用缓存，**不自动更新**；角色详情里有"检查更新"按钮，
    取到新内容时提示有变化，由用户决定用不用。
  - 关着时：网页照常运行，取不到的资源返回失败；远程图片显示占位，旁边一键打开这个开关。
    界面整个要从网上拉的卡显示回退面板，并提示"这张卡的界面要从网上加载"。
  - 缓存不进备份，恢复后重新下载。
- **只让最新一两层真正运行**：最新两条 AI 消息里的网页块是活的；更早的显示回退（原生面板），
  带"运行"按钮，点了临时运行，同时最多 3 个活的 WebView（最久没看的先停）。

### 1.2 每张卡单独打开

- 开关存在卡 JSON 的 `extensions.muse.web`（和 `multi_character`、`seat` 同处），**不改数据库结构**，
  随卡片修订和备份走。形状：`{enabled, network: bool, hosts: [...], interactive: bool}`；`hosts` 是打开"允许联网资源"时列给用户、用户确认过的主机。
- 改开关沿用正则开关的做法（`cardRegexTogglePatch` → 存成新修订）。角色库里改的是原卡；作品里的
  复制品在角色详情里单独改，互不影响（和"角色进作品是复制"一致）。
- 导入页识别前端卡（显示层正则的替换文本里有 `<script>` / `<html>` / `<body>`，或扩展里带酒馆助手
  脚本），提示"这张卡带网页，默认关闭"，给开关和风险说明。

## 2. 第一步：展示型

目标：卡的网页能按原样画出来（样式、动画、卡内脚本做的本地效果），但拿不到 Muse 的任何数据，
也不能改任何东西。

| 改哪里 | 做什么 |
| --- | --- |
| `pubspec.yaml` | 加 `flutter_inappwebview`（锁定版本）；加 `assets/web_libs/`。 |
| `core/regex.dart` | 显示层的替换文本上限放宽到 256 KB（改写层、提示词层保持 4 KB，避免撑大存储和提示词）；`_maxInput`、`_maxOutput` 对显示层相应放宽。显示层结果已经按 (角色, 原文, 深度) 缓存。 |
| `core/chat/narrative_parser.dart` | 新增 `BlockKind.web`：① 代码围栏内容含 `<html` / `<body` / `<!DOCTYPE`（和酒馆助手的判定一致）；② 正文里以 `<!DOCTYPE` / `<html>` 开头的块。块里留原文 `source`，另附回退用的 `panel`（用现有 `parseHtmlPanel` 算好）。流式中（`streamOpen`）只给回退，定稿后才可能变成网页。 |
| `core/web/web_card.dart`（新） | 读写 `extensions.muse.web`；`isFrontendCard(card)` 导入时识别。 |
| `core/web/web_document.dart`（新） | 组装入口页：插 CSP、import map、桥脚本，预置全局库；改写返回文本里的外部地址。纯字符串处理，不读文件。 |
| `core/web/web_resources.dart`（新） | 请求怎么答：命中 manifest 的给安装包里的副本；卡的主机在允许名单里且开关打开的去缓存找，没有再取（只 GET）；其余一律失败。从卡里提主机。纯 Dart，取网和读文件由调用方注入。 |
| `application/web_resource_cache.dart`（新） | 按内容哈希存取远程资源、"检查更新"比对；用 `http` 包取网，存在应用数据目录。 |
| `core/web/web_bridge.dart`（新） | 桥协议的骨架。这一步只有 `ready`、`resize(height)`、`log`（只进调试日志）；每个 WebView 带随机 nonce，不带的消息丢掉。 |
| `ui/narrative/narrative_text.dart` | `BlockKind.web` 交给外面传进来的 `webBlockBuilder`；没传（旧页面、书页、预览）就画回退。 |
| `ui/web/web_card_view.dart`（新） | WebView 外壳：高度跟着 `resize` 走（有上限，超出内部滚动）、加载中占位、出错退回原生面板、"源码"和"全屏"按钮。 |
| `ui/web/web_runtime.dart`（新） | 活跃层判定（离最新的 AI 消息距离 ≤ 1）和最多 3 个活实例的 LRU。 |
| `ui/chat/chat_reading_view.dart` | 只在游戏聊天页（`ChatReadingLook.chat` 且新外壳）传 `webBlockBuilder`；按消息的 `characterId` 找卡、看开关。写作模式的书页先只给回退和"全屏打开"。 |
| `ui/roster/roster_import_page.dart`、角色详情 | 前端卡提示、网页开关、"允许联网资源"开关（打开时列出主机）、"检查更新"、风险说明。 |
| 原生 | 预计不用写：禁网、内容拦截规则、自定义协议都由插件提供。开工时先按锁定的版本核对接口，缺哪样再补一小段 Kotlin / Swift。 |

**进度（1a，纯 Dart 部分，已完成）**

- 已做：`core/regex.dart` 显示层放宽、`core/web/` 下的 `web_block`、`web_card`、`web_origin`、`web_library`、
  `web_resources`、`web_bridge`、`web_document`，以及解析器的 `BlockKind.web`。测试在 `web_mode_core_test.dart`。
  界面上还看不到变化：`BlockKind.web` 暂时照代码块画，章节收录跳过它。
- 和上表不同的地方：
  - 网页块只认**已闭合的代码围栏**，内容里有 `<!DOCTYPE html>`、`<html>`、`<head>` 或 `<body>` 就算，和酒馆助手一致；
    正文里裸写的整页 HTML 先不认，样本里没见到。流式中围栏没闭合，仍是普通代码块。回退面板留到 1b 由界面去算。
  - 显示层上限定为：替换文本和输入 512 KB、输出 1 MB（样本里最大的一段约 212 KB）。只有**单独**跑显示层时才放宽，
    和提示词层一起跑仍按旧上限。
  - 导入识别是 `readWebCardSignals(card)`：显示层正则换出整页或带 `<script>` 的数、酒馆助手脚本数（三种存法都认）、
    卡里出现的域名。域名去掉 IP、`localhost`、保留后缀（`.local`、`.test`、`.invalid` 等）、`example.*` 和 `www.w3.org`。
  - 每张卡的 origin：iOS 用 `muse-card://c<哈希>`，Android 用 `https://c<哈希>.muse.invalid`（Android 的自定义协议没有可用的 origin，localStorage 会失效）。
  - 入口页里 `vh` 换成 `--muse-vh` 的倍数，高度由界面传入。桥脚本在库之前运行，提供
    `getCurrentMessageId`、`getLastMessageId`、`errorCatched`。

**进度（1b，接上 WebView，已完成，待真机核对）**

- 依赖：`flutter_inappwebview` 锁在 6.1.5。没有写原生代码。
- 离线库：`app/tool/web_libs/build.mjs` 从 npm 固定版本生成 `app/assets/web_libs/`（约 3 MB），
  带 `manifest.json` 和 `licenses/`。预载酒馆助手那套全局对象（jQuery、jQuery UI 及 touch-punch、lodash、zod、YAML、
  toastr、Vue 完整版、vue-router、Tailwind 浏览器版、Font Awesome），另备 ES module：vue、pinia、vue-router、zod、yaml、
  klona、async-wait-until、json5、compare-versions、jsonrepair、marked、dexie。jsDelivr 的镜像域名（testingcf 等）按主域名匹配。
  **gsap 没放**：它的许可不是开源许可，能否随 Muse 分发要你定；现在卡里用到 gsap 时按普通联网资源处理。
- 代取和缓存：`application/web_resource_cache.dart`。只走 https 的 GET，只去确认过的域名，跳转每一跳都检查；
  单个资源上限 16 MB、30 秒超时；按卡分目录、按内容哈希存，放在应用支持目录，不进备份。
  "检查更新"只把新内容放在一边，用户点"换成新的"才替换。
- 应答：`application/web_page_server.dart` 按 1a 的放行规则回答网页的每个请求（入口页、库副本、缓存），
  返回的 HTML / CSS / JS 里再改写地址。`application/web_mode.dart` 管清单、缓存目录和每次打开的 nonce。
- 界面：`ui/web/`。游戏聊天页里，卡开了网页模式时网页块显示网页（高度跟着网页，最多屏幕的八成），带"源码""全屏"；
  最新两条 AI 消息里的自动运行，更早的点"运行网页"，同时最多 3 个；打不开时退回代码块并写明原因；
  `alert` / `confirm` / `prompt` 换成 Muse 的对话框。书页、开场预览照旧显示代码块。
- 角色库：导入页对前端卡给出说明和"导入后打开网页模式"；角色详情有"网页模式""允许联网资源"
  （打开时列出卡里的域名请用户确认）、"检查更新""清除已下载的资源"。
- 测试：`web_libs_manifest_test.dart`、`web_page_server_test.dart`、`web_mode_card_test.dart`、
  `web_block_view_test.dart`、`game_mode_test.dart` 里一条。测试里的网页视图是替身，CI 测不到平台行为。
- 和上表不同的地方：回退仍是代码块，没有另算原生面板；聊天页按页面缓存每张卡的开关，在角色详情里改了开关，
  重新打开聊天后生效。
- **要在真机上核对的**（CI 做不了）：
  - Android 开着 `blockNetworkLoads` 时，`shouldInterceptRequest` 的应答还能正常加载；
  - iOS 的拦截规则挡住 http(s) 和 ws(s)；
  - 按 1.1 的清单逐项试 `fetch`、`<img>`、WebSocket、WebRTC、表单提交、跳转、`window.open`，应该全部失败；
  - 同一张卡的 localStorage 重开后还在；
  - 聊天列表里嵌网页时滚动和键盘是否顺畅。
- 第二步（状态型）从 2a 开始，进度见第 3 节。

**和现有部件的衔接**

- **正则**：不改三层语义。前端卡的网页就是显示层的产物，保存的原文和提示词都不含这一大段 HTML，
  这点现在已经成立；只是放宽显示层上限。`regexMayHang` 照旧生效。
- **原生卡片**：网页块关着或不活跃时就是今天的原生面板（或代码块），所以开关关掉时行为和现在一样，
  现有 `html_panel_test.dart` 不受影响。
- **状态引擎**：这一步不碰。网页里看到的数字只能是正则替换时已经写进 HTML 的文本（比如用
  `{{getvar}}`——注意现在正则替换文本里的变量宏还没接，见第 3 节）。

**测试**：解析器识别（围栏、裸文档、流式、关掉时回退）；`web_document` 的 CSP、import map、地址改写、
nonce；`web_resources` 的放行和拒绝（manifest、允许名单、非 GET、开关关着）；缓存命中和"检查更新"；显示层上限只对显示层放宽；导入识别；聊天页用替身 WebView 工厂断言"活跃层才建实例、超过 3 个
会停最旧的、关掉开关显示原生面板"。真机上的断网要人工核对：准备一张测试页，逐项尝试 `fetch`、
`<img src=http…>`、WebSocket、WebRTC、表单提交、跳转、`window.open`，全部应失败。

**工作量**：约 3.5k–5k 行（含测试，含请求拦截、代取和缓存）+ 库副本整理和许可文件；原生代码预计不用写。

**风险**

- 聊天列表里嵌平台视图（Android hybrid composition）滚动可能掉帧、键盘弹起时重排。缓解：只活两层、
  限高、提供全屏打开；真机效果不好时退为"点开全屏看"，列表里只放回退卡片。
- `flutter_inappwebview` 依赖大、版本间接口变过，要锁版本；关网和请求改道只能真机验证，CI 测不到。
- iOS 上运行时拼出来的地址要靠桥脚本改道，漏掉的写法会请求失败（不会联网，只是显示不全）。
- 不同 WebView 内核版本对 CSP 的支持有差异（老 Android System WebView），以原生关网为主、CSP 为辅。
- Tailwind Play CDN 是运行时编译，体积大、首屏慢。

## 3. 第二步：状态型（MVU 等）

目标：网页能读这一层的变量 / MVU 数据并显示，能写回（如网页里的按钮改数值），写入和模型产出的
状态更新走同一个落库点。

### 2a 先补：状态随楼层走

已定按 MVU 的做法存快照，不做操作重放（见第 6.3、6.5 节）：

- 回合提交时，把提交后的整份 `actor_state`（写宏 + MVU 命令 + 模型的状态更新都已落进去）存成这条消息
  这个版本的快照，放在它的 `provenance` 里（JSON 列，已经进备份，**不改数据库结构**）。开场那条消息存故事线
  的初始状态（`[initvar]` + 开场变量）。
- 重新生成、滑版本、删消息之后，把 `actor_state` 设成有效历史里最新一条有快照的消息的快照。
  这同时修掉"重新生成后 `_.add` 重复计入"的问题。
- 这一层的状态 = 这条消息的快照（没有就往前找最近一条），网页读的就是它，和酒馆助手"到这一层为止"的语义一致。
- 要和 [TURN_COMMIT_CONTRACT.md](TURN_COMMIT_CONTRACT.md) 对齐：设回快照必须在回合事务里做，不能另开写点；
  `effective_history_write_guard_test.dart` 的清单可能要加一条。

**进度（2a，已完成）**

- 快照：`core/state_snapshot.dart`。存在消息 `provenance` 的 `state_snapshot` 键里，是 `actor_state` 列的原文；
  数据库结构和备份格式都不变。Trace 读取时去掉这个键。
- 落点只有一个：`finalizeEffectiveHistoryMutation`（所有改有效历史的写都经过它，和写入同一事务）。
  新出现的或仍是最后一条的消息存当前状态；较早的消息成为最后一条（删消息、切版本）时，状态设回它的快照，
  没有就往前找最近一条。没有任何快照的旧对话不动。
- 重新生成：回合在工作副本开头把状态设回目标之前那一层的快照，继续写设回目标自己的快照；
  回合失败随副本丢弃。`_.add`、`incvar` 不再重复计入。
- 和原计划不同的地方：
  - 一次提交只给最后一条存快照，同一回合里的玩家消息没有自己的快照，按"往前找最近一条"取上一层的；
  - 旧的直写路径（关掉 coordinator 时）照常存快照、删消息和切版本时跟着走，但重新生成不回退；
  - 开场有多个版本时只有选中的那个存了快照，滑开场不换变量，和以前一样。
- `effective_history_write_guard_test.dart` 的清单加了一条（只改最后一条消息的快照）。
- 测试：`state_follows_history_test.dart`。改之前先跑过一遍，重新生成后显示"第3回合"，确认了老问题。

### 2b 桥接口（读）

- `getVariables()` → `story_vars` 的字段；`getMvuData()` → 把压平的字段还原成嵌套的 `stat_data`
  （第一段换回角色的卡名）。两者都按"这条消息那一层"给。
- **隐私过滤**（`core/web/web_state_view.dart`）：只出 `story_vars` 和各角色的公开状态字段。
  绝不出：卡的 `private`、已揭示真相和知情者、导演运行时和事件、角色记忆、其他 Agent 的提示内容。
  过滤结果再过一遍 `collectAllSecretNeedles`，命中的字段整条去掉并记日志。
- 读到的数据有大小上限（如 64 KB），超出截断并告知网页。

### 2c 桥接口（写）

- `setVariable(name, value)`、`setMvuVariable(path, value)` → 转成 `ActorStateOp`，经新的
  `api` 方法写入：带故事线修订号做乐观锁；**有回合在生成时拒绝**（回合用工作副本，提交时会覆盖）；
  只允许最新一层的网页写。
- 写入值同样过私密 needle 检查（防止网页把东西塞进下一轮提示词绕过隔离），字段数受 `maxActorStateFields`
  限制，单值受 `maxInteractiveTextBytes` 限制。
- 网页写入后同时更新最新消息的快照，滑版本、重新生成时跟着快照走；
  幕后"角色心事"自然能看到。
- 写入后通知所有活的网页（事件 `state_updated`），对应 MVU 的 `mag_variable_updated`。

### 2d 顺手补的

- 正则替换文本里的变量宏（HANDOFF 记的未做项）：显示层的宏上下文带上这一层的只读变量，前端卡
  常用 `{{getvar::…}}` 往 HTML 里填数。
- MVU 的 `_.insert`、`_.assign`：看统计结果再定。

**衔接**：酒馆变量、MVU、模型状态更新、网页写入，都还是 `actor_state` 一列、同一种操作、同一个写点，
不出现第二套状态。备份不用改（快照在 `provenance` 里，状态在原列里）。

**工作量**：2a 约 1k–1.5k 行，风险最高；2b–2d 约 1.5k–2k 行。合计约 2.5k–3.5k 行。

**风险**

- 2a 动回合提交和有效历史，是全仓最敏感的地方；要先写现状测试再改，全量测试要跑多次看时序。
- 模型状态更新原来是整列覆盖写回（`generation_handler.dart` 约 1485 行的注释），设回快照时要确认
  不会丢掉 `_preserveActorExtensions` 保留的东西；快照和 `actor_state` 列要始终一致。
- 压平再还原有损：键名里本来带点、或者数组路径，还原不回原样。可以在操作里多存一份原始路径来还原。

## 4. 第三步：交互型

**前置（已定）**：先下载 15–20 张公开前端卡，统计它们调用的接口（酒馆助手的 `getChatMessages`、
`triggerSlash`、`generate`、`eventOn`、`SillyTavern.getContext()`、MVU 的 `Mvu.*` 等），只放本地，
不进仓库。下面的接口清单按统计结果删减。

| 能力 | 做法 |
| --- | --- |
| 填输入框 | `fillInput(text)`：放进输入栏，玩家自己按发送。最安全，优先支持。 |
| 以玩家身份发送 | `sendAsPlayer(text)`：要求是用户手势触发（桥脚本记录最近一次点击），首次每张卡弹确认，之后受限速。走 `ChatController` 的正常发送路径，严格模式、隔离、正则改写层照常生效。 |
| 让 AI 再说一条 | `generate()`：同上，走 `continueConversation`；不能指定模型、不能改提示词、拿不到任何密钥。 |
| 读聊天记录 | `getChatMessages(range)`：只给本故事线公开消息的显示文本，最多最近 N 条；被拦截的消息、检定记录、导演账本不给。 |
| 事件 | `onMessage`、`onStateUpdated`、`onGenerationEnd`：只推公开信息。 |
| 卡级脚本（酒馆助手角色脚本） | 没有消息也要跑的后台脚本：放到故事线级的一个隐藏 WebView，同样断网、同样的桥；默认关，卡的 `interactive` 打开才跑。统计显示用得少就推迟。 |
| 不做 | STscript / `triggerSlash` 的通用执行（已定不跟插件生态）；只对统计里最常见的几条命令（如 `/send`、`/trigger`、`/setvar`）做映射，其余拒绝。 |

- **限速**（`core/web/web_rate_limit.dart`）：每条故事线一个令牌桶，比如生成类每 10 秒 1 次、每分钟
  最多 3 次；有回合在跑时一律排队或拒绝；连续被拒会在界面上提示"这张卡在频繁触发生成"，并提供
  一键关掉这张卡的交互。
- **只给最新一层**：发送 / 生成类接口只对最新一条消息里的活网页开放。

**衔接**：网页发起的生成和玩家点按钮一样，经 `ChatController` → 回合 → 提交，正则、隔离、状态写点
都不需要另开路径。

**工作量**：统计约 0.5 天；接口兼容层和桥约 2.5k–4k 行；卡级脚本另算约 1k 行。

**风险**

- 前端卡普遍深度依赖酒馆助手的全局对象和 jQuery 环境，兼容层永远不完整，要接受"部分卡只能展示"。
- 网页驱动生成会花用户的 API 费用，限速和确认是硬要求。
- 交互类是安全面最大的一步：桥的每个方法都要有参数校验和大小上限的测试。

## 5. 汇总

| 步骤 | 主要改动 | 规模（含测试） | 主要风险 |
| --- | --- | --- | --- |
| 1 展示型 | 新依赖和原生关网；解析器 `BlockKind.web`；`core/web/` 组装；`ui/web/`；显示层上限；导入和开关 | 2.5k–3.5k 行 + 原生 | 平台视图性能；原生关网只能真机验 |
| 2 状态型 | 状态随楼层（每层快照存 provenance）；桥读写；隐私过滤；正则里的变量宏 | 2.5k–3.5k 行 | 动回合提交 |
| 3 交互型 | 接口统计；兼容层；限速；卡级脚本 | 3k–5k 行 | 兼容面大；费用和安全 |

数据库结构三步都不改（开关在卡 JSON，状态快照在 `provenance`），备份格式不变。

### 用户的决定

已定（2026-12-16）：

1. WebView **用 `flutter_inappwebview`**（统计后定，理由见第 8.4 节）：要能拦下网页的请求交给 Muse 代取，
   还要每张卡一个自定义协议的源。
2. 写作模式的书页里，网页块**只给"全屏打开"**，阅读区保持原生排版；游戏聊天页仍内嵌，并像酒馆助手那样
   把 `vh` 换成可视区高度。
3. 状态随楼层（2a）**放在第二步做**，按 MVU 的做法**每层每个版本存一份快照**放在 `provenance` 里，不做操作重放。
4. 远程资源**按卡一个"允许联网资源"开关**（统计后改定，替换原来"只代取 HTML 里写死的图片地址"）：图片、界面代码、
   库一起管；只取卡里出现过的主机，打开时列给用户看；只允许 GET；第一次取到就缓存，不自动更新，提供"检查更新"按钮。
   远程图片取不到时显示占位，打开开关的按钮就在占位图旁边。
5. 兼容层做多全：**按统计按需做**。先做统计里真正用到的接口（第一批见第 8.6 节），之后按需增补；
   不一开始就把第 7.3 节的第一、二类做齐。

### 验证

每步照常跑聚焦测试、全量测试、`flutter analyze`、边界检查；新增 `core/web/` 自动落在 core 的
"零 Flutter 导入"门禁里。断网和渲染效果要在真机（至少一台 Android、一台 iPhone）上按第 2 节的
测试页逐项核对，这一项本地和 CI 都做不了，需要用户配合。

## 6. 酒馆的做法（核对公开源码）

核对的版本：SillyTavern `82b64a4`、酒馆助手 JS-Slash-Runner `e57d834`、MVU（MagVarUpdate）`d8c59bf`。
下文路径都相对各自仓库根目录。

### 6.1 前端卡怎么渲染

- 酒馆本体不跑网页：消息 HTML 过 DOMPurify，脚本去掉（`public/script.js` 的 `messageFormatting`，约 1967 行）。
- 网页是酒馆助手渲染的：代码块文字里含 `html>`、`<head>` 或 `<body` 就算前端（`src/util/is_frontend.ts`），
  把代码块换成 `<iframe srcdoc=…>`，或者用 Blob URL（`src/panel/render/Iframe.vue`）。
- **没有隔离**：iframe 不带 `sandbox`，srcdoc 和酒馆同源；预置脚本直接把父窗口的 `_`、`TavernHelper`、
  `SillyTavern`、`Mvu`、`toastr`、`YAML`、`z` 挂进来（`src/iframe/predefine.js`）。网页能做的事和酒馆页面本身一样。
- **联网、走 CDN**：每个网页都先从 `testingcf.jsdelivr.net` 加载 Font Awesome、jQuery、jQuery UI（含主题和
  touch-punch）、Vue 运行时、vue-router，Tailwind 用扩展自带的副本（`src/iframe/third_party_message.html`、
  `src/panel/render/iframe.ts` 的 `createSrcContent`）。卡里再引什么 CDN 都能加载。
- 开关：渲染器是全局的，默认开（`src/type/settings.ts` 约 61–70 行）；卡里的**后台脚本**按卡启用，导入时会问
  "是否现在就启用"（`src/store/scripts.ts` 约 61–69 行，`i18n/en.json` 约 187 行）。

### 6.2 网页在消息里怎么嵌

- 原地替换代码块；`loading="lazy"`；靠 `adjust_iframe_height.js` 自动调高度。卡里写的 `min-height: …vh` 会被换成
  "父窗口高度"的变量（`iframe.ts` 的 `replaceVhInContent`、`src/iframe/adjust_viewport.js`），所以 `100vh` 在
  消息里等于整屏高。
- 渲染深度：默认 0 = **所有楼层都渲染**，可设只渲染最近 N 层（`src/store/iframe_runtimes/message.ts` 的
  `calcToRender`）。可选流式渲染（默认关，开时警告）。
- **没有全屏**之类的方式；未渲染的前端代码块默认折叠成"显示前端代码块"按钮。

### 6.3 变量和 MVU 存在哪、怎么回退

- 酒馆本体的 `{{setvar}}` 存 `chat_metadata.variables`，整个聊天一份（`public/scripts/variables.js` 约 48–77 行），
  **滑版本、重新生成都不回退**——和 Muse 现在一样。
- 酒馆助手的"消息变量"按楼层、按版本存：`chat[i].variables[swipe_id]`（`src/function/variables.ts` 约 56–70 行）。
  消息里的网页用 `getAllVariables` 时，合并的是**到它自己那一层为止**的消息变量（同文件约 103–120 行）。
- MVU 的 `stat_data` 每层每个版本存一份**完整快照**（`src/variable_def.ts` 约 137 行）；新回复从"往前最近一层
  有效快照"算起（`src/util.ts` 的 `getLastValidVariable`，`src/function/update/on_message_received.ts`）。
  所以重新生成、滑版本天然回到正确的状态，不会重复计入。

### 6.4 远程图片

- 酒馆本体有"禁止外部媒体"（`forbid_external_media`，默认开，`public/scripts/power-user.js` 约 336 行），可以按
  角色或群组单独允许或禁止，不区分主机（`external_media_allowed_overrides` / `…_forbidden_overrides`，
  `public/scripts/chats.js` 的 `isExternalMediaAllowed`，约 854 行）。
- 作用范围只有消息 HTML：DOMPurify 钩子去掉外链的 `img/audio/video/source/track/embed/object`
  （`chats.js` 约 1976–2030 行），自定义样式里带 `://` 的声明也去掉（`decodeStyleTags`，约 553 行）。
- **管不到酒馆助手的 iframe**；而且酒馆助手的"禁用不兼容选项"默认开，会把"禁止外部媒体"直接关掉
  （`src/panel/optimize/disable_incompatible_option/index.ts` 约 30 行，`src/type/settings.ts` 约 51 行）。
  装了酒馆助手的用户实际上是全放开。

### 6.5 对四个推荐的影响

1. **WebView 选型：推荐先挂起，等统计。** 酒馆助手的网页依赖联网和父窗口全局对象，Muse 要更严，这一点不变。
   但有两点要改：
   - 离线副本不能只"命中 CDN 地址才替换"，要**默认预置**酒馆助手那一套（jQuery、jQuery UI、Vue、vue-router、
     Font Awesome、Tailwind，再加 lodash、toastr、YAML、zod 这些全局对象）。很多卡不写引用，直接用。
   - 如果卡普遍用 `<script type="module">` 从 CDN `import`，内联就不够用，得拦截请求、从本地返回。
     `webview_flutter` 拦不了请求（它自己占着 WebViewClient；iOS 的自定义协议要在建 WebView 前配好），
     这时 `flutter_inappwebview` 的优势就出来了。所以选哪个，取决于统计里 ES module 引用占多少。
2. **书页只给"全屏打开"：推荐不变，但要知道这是 Muse 自己的取舍。** 酒馆没有全屏，前端卡都是按"嵌在消息里、
   `100vh` 等于整屏"设计的。游戏聊天页照样内嵌，也要像酒馆助手那样换掉 `vh`；全屏打开时 `vh` 本来就对，
   书页用全屏反而最接近卡作者的预期。另外酒馆默认渲染所有楼层，Muse 只活两层更省，但旧楼层会显示回退，
   这一点要在界面上说清楚。
3. **状态随楼层放在第二步做：推荐不变，做法改。** 方案原来写的是"操作记进 `provenance`、改动后按有效历史重放"。
   MVU 的做法更简单：**每层每个版本存一份完整快照**，回退就是取最近一层有效快照，不用重放。建议改成这样：
   回合提交时把提交后的 `actor_state` 快照存进这条消息版本的 `provenance`，滑版本、重新生成、删消息后把
   `actor_state` 设成最新有效消息的快照。网页读"这一层"就读这一层的快照，和酒馆助手的语义一致。
   代价是每条消息多存一份状态（酒馆也是这样）；风险从"重放逻辑"变成"快照和列保持一致"，更容易测。
   `{{setvar}}` 在酒馆本体里不回退，Muse 一起回退算是做得更好，不算偏离。
4. **远程图片默认占位、按卡允许：推荐基本不变，粒度改一下。**
   - 和酒馆本体一致：全局默认禁止、按卡单独允许。
   - 酒馆按卡允许是不分主机的。建议也改成按卡一个开关，不再要求列主机，更简单，也和酒馆一致。
   - 仍由 Muse 代取，而且**只代取组装时 HTML 里写死的地址**。网页运行时用脚本拼出来的图片地址不代取，
     免得网页把状态拼进地址带出去。代价是"按状态换立绘"这类动态图片不显示，要在统计里看占比。
   - 实际体验会比装了酒馆助手的酒馆严（那边是全放开），所以允许开关要做成一键、就在占位图旁边。

## 7. 按酒馆助手的功能做 Muse 自己的实现：接口兼容和许可证

用户的意思是照酒馆助手的功能，按 Muse 的架构做本地化实现，不直接拿它的代码。这和许可证的要求一致：
**酒馆助手的代码不进 Muse**，只照着卡会调用的接口自己写一个兼容层。
MVU 是 MIT 许可，可以借，但它的打包文件不适合直接放进网页框。下面不是法律意见；要发布到应用商店，
最好向作者确认，或者请专业人士看一眼。

### 7.1 许可证

| 项目 | 现在的许可证 | 出处 | 对 Muse 意味着什么 |
| --- | --- | --- | --- |
| 酒馆助手 JS-Slash-Runner | **PolyForm Noncommercial 1.0.0**（2026-09-22 起） | 仓库根目录 `LICENSE`、`README.md` "许可证"一节 | 只许非商业用途。复制、改写、分发都要带上许可条款，**而且收到的人也只能非商业使用**。 |
| MVU（MagVarUpdate） | MIT（版权 MagicalAstrogy & StageDog） | 仓库根目录 `LICENSE`；打包文件附带的 `artifact/bundle.js.LICENSE.txt` 里的第三方库也都是 MIT | 可以用、可以改、可以商用，保留版权声明即可。 |
| SillyTavern | AGPL-3.0 | 仓库根目录 `LICENSE` | 方案只参考它的做法，不搬代码。 |
| Muse 本身 | MIT | 本仓库 `LICENSE` | 见下。 |

酒馆助手许可证的变化（看 `LICENSE` 的提交历史）：2025-01 GPL-3.0 → 2025-02 AGPL-3.0 →
2025-02 起 Aladdin Free Public License（不许商用）→ 2026-09 PolyForm Noncommercial。也就是说，
2025 年 2 月以后的版本一直禁止商用；更早的 GPL 版本又太旧，接口对不上现在的卡，还会要求 Muse 整体
改成 GPL，而 GPL 和 App Store 的条款本身就有冲突。

**为什么不能搬**：Muse 仓库是公开的 MIT 项目，MIT 允许任何人拿去商用。把 PolyForm NC 的代码放进来，
等于替原作者把商用权利也授了出去，这是许可证不允许的。就算 Muse 免费发布，应用商店上架是否算
"非商业"也说不清（比如以后加内购、广告就肯定不算）。所以：

- **不复制**酒馆助手的任何源文件，包括 `src/iframe/` 下的网页端脚本（`predefine.js`、
  `adjust_iframe_height.js`、`adjust_viewport.js` 等）和 `@types/` 下的接口声明文件。
- 函数名、参数形状这种"接口"可以兼容（卡要能找到同名函数），但实现、注释和文档文字要自己写，
  依据是公开文档和我们自己统计到的卡的用法。接口本身受不受版权保护各地说法不一，这也是建议问作者的原因。
- 如果用户想走得更近（比如直接用它的网页端脚本），唯一干净的路是**联系作者（StageDog / N0VI028）
  另外授权**；PolyForm 允许版权方另行授权。

### 7.2 网页里那一半：能不能原样放进 Muse 的网页框

| 部分 | 能否复用 | 做法 |
| --- | --- | --- |
| 预加载的第三方库：jQuery、jQuery UI、touch-punch、Vue、vue-router、Font Awesome、Tailwind，以及挂到网页里的 lodash、toastr、YAML、showdown、zod、EJS | **能**，它们本身是 MIT / ISC / Apache / OFL / CC BY 等宽松许可 | 从各自上游取原版，不从酒馆助手仓库拿（比如它的 `lib/tailwindcss.min.js` 要换成 Tailwind 官方文件），在 `assets/web_libs/` 里附各自的许可文本，并在应用的“开源许可”页列出。要注意的只有三处：Font Awesome Free 的图标是 CC BY 4.0，要署名；touch-punch 是 MIT/GPL 双许可，选 MIT；EJS 是 Apache-2.0，要带 NOTICE（如果有）。 |
| 网页端脚本（挂全局对象、调高度、换 `vh`、清理事件） | **不能复制** | 自己写，约 300–500 行 JS，作为 Muse 的桥脚本。 |
| `TavernHelper`、`SillyTavern`、`Mvu`、`EjsTemplate` 这些全局对象 | 函数名照着兼容，**实现自己写** | 在酒馆助手里它们直接调用父窗口；Muse 里一律变成发给桥的消息，由 Dart 处理。 |
| MVU 的打包文件 | 许可证允许，但**不建议放进网页** | 它会在网页里自己调用额外的模型（带 API 密钥和网络请求），在断网的网页框里跑不起来，也违反"拿不到密钥"。Muse 已经用 Dart 解析了 MVU 命令；网页只需要一个自己写的小 `Mvu` 对象（`getMvuData`、`replaceMvuData`、`setMvuVariable`、事件），背后走桥。需要的话可以参考 MVU 的代码（MIT，保留声明）。 |

### 7.3 替卡干活那一半：要用 Dart 重写多少

酒馆助手的接口声明约有 **170 个函数**，分布在 30 来个文件里（`@types/function/`、`@types/iframe/`）。
按和 Muse 的关系分三类：

| 类别 | 例子 | 处理 | 规模估计 |
| --- | --- | --- | --- |
| Muse 有对应、值得做 | 变量（`getVariables`、`replaceVariables`、`insertOrAssignVariables`、`updateVariablesWith`）、聊天消息（`getChatMessages`、`setChatMessages`、`getLastMessageId`、`getCurrentMessageId`）、事件（`eventOn`、`eventEmit` 及消息、生成相关事件）、生成（`generate`、`generateRaw` 只开放受限版本）、显示相关小工具、`Mvu.*` | 照它的接口形状实现，背后接 Muse 的状态引擎、聊天控制器和隔离过滤 | 约 40–60 个函数 |
| 只读能给一点 | 角色卡、世界书、玩家设定（`getCharacter`、`getWorldbook`、`getPersona` 等） | 只给公开内容，**不给私密卡、不给别的角色的设定**；写入一律不支持 | 约 20–30 个函数 |
| 不做 | 预设、扩展设置、酒馆正则管理、音频、导入原始文件、斜杠命令通用执行（`triggerSlash` 只映射几条常用命令）、全局变量和预设变量 | 调用时报"Muse 不支持"，不让网页崩掉 | 其余 |

MVU 打包文件本身调用最多的也正是第一类：`eventEmit`、`getVariables`、`getLastMessageId`、
`getChatMessages`、`updateVariablesWith`、`setChatMessages`、`replaceVariables`、`generate`、`eventOn`
（按打包文件里出现的次数统计），说明第一类覆盖了状态型卡的主要需求。

### 7.4 对方案和工作量的影响

- **方向不变**：第三步本来就是"模拟酒馆助手接口"。"内置酒馆助手"落到实处，就是把这个兼容层做得更全：
  第一类全做，第二类做只读，第三类给明确的"不支持"。
- **网页框和隔离不变**：酒馆助手让网页直接碰到酒馆的全部数据，Muse 不照搬，所有调用都过桥、限速、
  过隐私过滤。
- **工作量**：
  - 第一步多出桥脚本自己写的部分和第三方库的许可整理，约多 0.5k 行；
  - 第二步的变量接口按酒馆助手的形状做（按楼层的消息变量、聊天变量），和第 6.5 节的"每层快照"正好对上，基本不加量；
  - 第三步从原来的 3k–5k 行涨到约 **5k–7k 行**（第一、二类约 70–90 个函数，每个都要有参数校验和测试），
    外加一份"支持 / 不支持"对照表放进文档。
- **问作者不是开工前提**：只沿用函数名和参数形状，实现、注释和文档文字都自己写；正式上架前可以顺手问一下。
- **兼容层做多全已定：按统计按需做**（见第 5 节）。第三步的 5k–7k 行是第一、二类都做齐的上限；按需做的话，
  实际规模取决于统计结果。

## 8. 卡的接口和依赖统计（2026-12-16）

### 8.1 样本和做法

- 样本：20 部作品，来自 GitHub 上公开的卡仓库和卡的前端工程，涉及约 14 位作者：
  本格修仙、命定之诗与黄昏之歌、酒馆助手官方示例卡、ArtificRealm（英文）、青空理（MVU 示例）、F1 领队模拟器、
  KOF 学园、血衣江湖录、花间游、日记络络、圣樱学院 RE、九条会、鸣潮、万界商店、韩娱、转生 TS 勇者、魅魔牛、
  兽血沸腾、莫恩瑟利亚、可点击的选择框。
- 其中 12 部有成品卡（PNG 里的卡 JSON），8 部只有前端源码；同一部有多个版本时只取最新一版。
  卡和源码只下载到本地临时目录，不进仓库。
- 统计口径：每部作品把卡里的正则、酒馆助手脚本、开场和前端源码合在一起，记"用没用到"，不记次数。
  接口名取自酒馆助手的接口声明（约 165 个函数）。
- 偏差：这个环境只能访问 GitHub，卡站（类脑、Discord 等）上不去，所以样本偏向"有 GitHub 工程的作者"，
  其中不少是基于酒馆助手官方模板写的；有 3 部出自同一作者。比例只作参考，用来排优先级足够。

### 8.2 最重要的发现：界面和代码大多是运行时从网上拉的

| 现象 | 作品数 | 说明 |
| --- | --- | --- |
| 卡里只有一行加载器，界面运行时从 jsDelivr 拉 | 有成品卡的 12 部里 6 部，只有源码的 8 部里能看出来的又有 1 部 | 正则把标记换成 `<body><script>$('body').load('https://testingcf.jsdelivr.net/gh/作者/仓库@版本/dist/…/index.html')</script></body>`。卡里**根本没有界面代码**。只有源码的几部，README 里也说是经 jsDelivr 加载的，因为看不到成品卡，没计入。 |
| 网页里用 ES module 从网址 `import` | 12 / 20 | 拉下来的页面是 `<script type="module">import … from 'https://testingcf.jsdelivr.net/npm/pinia/+esm'`。最常见的：pinia、async-wait-until、klona、zod、json5、compare-versions、jsonrepair、gsap、marked、dexie。 |
| 卡的后台脚本从 CDN 加载 MVU 本体 | 10 / 20 | `import 'https://testingcf.jsdelivr.net/gh/MagicalAstrogy/MagVarUpdate/artifact/bundle.js'`，有的用 `@beta`。 |
| 用 zod 定义变量结构（`registerMvuSchema`） | 9 / 20 | 从 `StageDog/tavern_resource` 拉 `mvu_zod.js`，定义变量的类型、默认值和取值范围。 |
| 不锁版本（拉的永远是最新） | 11 / 20 | 作者一更新，卡里跑的代码就变；锁了版本的只有 3 部。 |
| 用 localStorage / IndexedDB | 11 / 20 | 存设置、存档。 |
| 远程图片 | 写死在 HTML / CSS 里的 7 部；**代码里拼地址的 11 部** | 后者如"按心情拼立绘文件名"，从 gitgud、GitHub Pages、图床拉。 |
| Google Fonts | 7 / 20 | |
| `alert` / `confirm` / `prompt` | 6 / 20 | |
| 访问 `window.parent` | 7 / 20 | 多数是拿父窗口的 `$` 或 `SillyTavern`。 |
| 直接 `fetch` 网址 | 7 / 20 | 大多是拉自己仓库里的 JSON 或 HTML。 |
| WebSocket | 0 | |

预加载的全局库用到的比例：jQuery 15、zod 14、Vue 13、lodash 13、FontAwesome 6、toastr 6、Pinia 5、
Tailwind 3、YAML 3（单位：部，共 20 部）；另有 8 部的世界书或提示词里用了 EJS 模板（`<% %>`，
属于"提示词模板"扩展，不是网页的事，见 8.5）。

### 8.3 接口用量（用到的作品数 / 20）

| 接口 | 作品数 | 接口 | 作品数 |
| --- | --- | --- | --- |
| `getCurrentMessageId` | 14 | `substitudeMacros` | 5 |
| `getVariables` | 14 | `generateRaw` | 4 |
| `waitGlobalInitialized`（等 `Mvu` 就绪） | 13 | `insertOrAssignVariables` | 4 |
| `getChatMessages` | 12 | `errorCatched` | 4 |
| `eventOn` | 11 | `setChatMessages` | 4 |
| `triggerSlash` | 9 | `generate` | 3 |
| `getLastMessageId` | 7 | `getAllVariables` | 3 |
| `createChatMessages` | 6 | `injectPrompts` | 3 |
| `getCharWorldbookNames` | 5 | `updateWorldbookWith`（改世界书） | 3 |
| `getWorldbook` | 5 | 脚本按钮（`getScriptId`、`appendInexistentScriptButtons`、`getButtonEvent`） | 3 |
| `updateVariablesWith` | 5 | 其余约 40 个函数 | 各 1–2 部 |

- `triggerSlash` 用到的命令：`/trigger` 5、`/setinput` 3、`/send` 2，`/pass`、`/buttons`、`/qr-*` 各 1。
- 事件：`CHAT_CHANGED` 5、`MESSAGE_SWIPED` 4、`MESSAGE_DELETED` 3、`MESSAGE_RECEIVED` 3、`MESSAGE_UPDATED` 3、
  `MESSAGE_SENT` 2、`CHARACTER_MESSAGE_RENDERED` 2，生成开始、结束、停止各 1–2；MVU 的
  `mag_variable_update_started` / `_ended` 各 2。
- `Mvu`：`events` 4、`getMvuData` 3、`replaceMvuData` 3、`parseMessage` 2。
- `SillyTavern.*`：7 部，多是 `getContext()`、`getCurrentChatId`、`chat`、`name`。
- 想读或改提示词的（`generateRaw` 自带提示词、`injectPrompts`）一共 5 部。

### 8.4 WebView 选型建议：改用 `flutter_inappwebview`

原推荐（`webview_flutter` + 内联）在第 6.5 节就打了问号，统计坐实了：

- **内联不够用**：至少 7 部的界面是脚本运行时 `$('body').load(网址)` 拉的，12 部用 ES module 从网址 import，
  组装 HTML 时根本看不到这些地址。
- **要能拦截请求**：网页框照样不直接联网，而是把网页发出的请求交给 Muse：Muse 在 Dart 里按卡的允许名单去取、
  按内容哈希缓存，再交回网页。Android 能直接拦截 https 请求；iOS 的 WKWebView 不让拦 https，只能用自定义协议：
  由 Muse 返回的文本把 CDN 地址改写成自定义协议，再加一份 import map 把 `https://testingcf.jsdelivr.net/` 前缀
  映射过去，`$.fn.load`、`fetch` 也在桥脚本里改道。
- **localStorage 要有正常的源**：11 部用到。用 `muse-card://卡的 id/` 这样的自定义协议做页面的源，每张卡一个源，
  存储天然按卡隔开；不透明源（`loadHtmlString`）下访问 localStorage 会直接报错。
- `webview_flutter` 不提供请求拦截和自定义协议；`flutter_inappwebview` 两个平台都提供，还带 Android 的禁网开关和
  iOS 的内容拦截规则，原生代码可以省掉。代价是依赖更大、维护风险更高；具体接口名开工时按锁定的版本核对。

### 8.5 对已定事项和方案的影响

1. **远程图片（原定第 4 条）已按此改定，见第 5 节。** 原定"只代取 HTML 里写死的地址"，但代码里拼地址的有 11 部，
   比写死的 7 部还多；而且至少 7 部的界面代码本身就是从作者仓库现拉的，对卡作者来说这道限制已经挡不住什么。
   建议改成：**按卡一个"允许联网资源"开关**（图片、界面代码、库一起管），Muse 代取，但只取这张卡里出现过的主机
   （自动从卡里提出来，打开开关时列给用户看），只允许 GET，按哈希缓存。真正挡住泄露的是桥：拿不到密钥、
   私密卡和真相，生成要限速。这条和你已定的不一样，需要你再拍板。
2. **"按卡允许 CDN"从可选变成刚需。** 不开就几乎没有卡能显示界面；关着时显示回退面板，并提示"这张卡的界面要从网上加载"。
3. **不锁版本的远程代码**（11 部）：Muse 第一次取到就缓存，之后照用缓存；提供"检查更新"按钮，不自动更新，
   避免作者一改代码，正在玩的故事线就跟着变。
4. **MVU 本体不在网页里跑**：识别"从 CDN 加载 MVU"的脚本，换成 Muse 自己的 `Mvu` 对象（背后是 Dart 里已有的
   MVU 解析）。zod 变量结构（9 部）第一批先不支持，变量照常读写，只是没有类型校验和取值范围；以后可以在脚本
   网页里截下 `registerMvuSchema` 拿到结构再用。
5. **卡的后台脚本比预想的普遍**：有成品卡的 12 部全都带。第二步只需要识别并跳过 MVU 和变量结构脚本；
   其余后台脚本（如本格修仙的"世界推进"）放到第三步，用隐藏网页框跑。
6. **工作量**：第一步要把"请求拦截、Muse 代取、缓存、自定义协议的源"做进去，比原估多约 1k–1.5k 行，变成
   约 3.5k–5k 行。第二、三步不变。
7. 世界书和提示词里的 EJS 模板（8 部）不是网页模式的事，属于"提示词模板"扩展，单独评估，不放进这三步。

### 8.6 兼容层第一批（按统计按需做）

按"至少 3 部用到、和 Muse 对得上"挑。

**第一步（展示型）**
- 预置全局对象：`$` / jQuery、`_`、`z`（zod）、`Vue`、`toastr`、`YAML`，以及 Font Awesome、Tailwind 的样式；
  另缓存常见的 ES module 依赖（pinia、async-wait-until、klona、zod、json5、compare-versions、jsonrepair、gsap、marked）。
- `alert` / `confirm` / `prompt` 改成 Muse 的对话框；`window.parent` 指向网页自己的全局对象。
- 每张卡的 localStorage（按卡的源隔开，跟着卡走，不进备份）。
- `errorCatched`（纯 JS 小工具）、`getCurrentMessageId`、`getLastMessageId`。

**第二步（状态型）**
- 变量：`getVariables`、`getAllVariables`、`updateVariablesWith`、`insertOrAssignVariables`、`replaceVariables`，
  只开放 `message` 和 `chat` 两种范围，`global` / `character` / `preset` 返回空。
- MVU：`waitGlobalInitialized('Mvu')`、`Mvu.getMvuData`、`Mvu.replaceMvuData`、`Mvu.events` 及
  `mag_variable_update_started` / `_ended` 事件。
- 消息（只读）：`getChatMessages`，只给公开消息的显示文本。
- 事件：`eventOn` / `eventRemoveListener`，先接 `CHAT_CHANGED`、`MESSAGE_SWIPED`、`MESSAGE_DELETED`、
  `MESSAGE_RECEIVED`、`MESSAGE_UPDATED`、`MESSAGE_SENT`、`CHARACTER_MESSAGE_RENDERED`、生成开始和结束。
- `substitudeMacros`：走 Muse 自己的宏展开。
- 世界书只读：`getCharWorldbookNames`、`getWorldbook`，只给公开条目。

**第三步（交互型）**
- `triggerSlash` 只认 `/send`、`/trigger`、`/setinput`（`/pass` 当空操作），其余返回"不支持"。
- `createChatMessages`、`setChatMessages`：只能动本故事线最新的消息，过隐私检查，走正常的保存路径。
- `generate`：受限版本，不能换模型、不能改提示词、要限速。
- 卡的后台脚本（隐藏网页框）和脚本按钮（`getScriptId`、`appendInexistentScriptButtons`、`getButtonEvent`），
  按钮放在游戏聊天页里。

**先不做、需要再定的**
- `generateRaw`、`injectPrompts`（5 部）：卡自己拼提示词或往提示词里塞东西，和"网页不能改提示词"的安全要求冲突，
  也可能绕过角色之间的信息隔离。建议先不做，等前三步上线后看需求。
- `updateWorldbookWith` 等改世界书的接口（3 部）：先不做。
- 其余约 40 个各只有 1–2 部用到的接口：调用时返回"Muse 不支持"。
