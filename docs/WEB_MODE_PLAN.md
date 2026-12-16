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
| 依赖 | `pubspec.yaml` 里**没有任何 WebView** | 要新增 `webview_flutter`（官方插件），外加一小段 Kotlin / Swift。 |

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

- WebView 用 `loadHtmlString`，基址为空（不透明源），不给文件、内容提供者、定位、相机、麦克风权限；
  `window.open`、下载、跳转一律拦（`NavigationDelegate` 只放行初次加载）；`alert/confirm/prompt`
  改成 Muse 自己的提示或直接吞掉。
- **断网三层**：
  1. 原生：Android `WebSettings.setBlockNetworkLoads(true)`；iOS 加一条 `WKContentRuleList`
     拦 `http(s)`/`ws(s)` 全部请求。
  2. 注入 CSP：`default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline';
     img-src data: blob:; font-src data:; media-src data: blob:; connect-src 'none'; frame-src 'none'`。
     卡自带的 CSP 只会更严（多条策略取交集），放不宽。
  3. 桥脚本在卡的脚本之前运行，删掉 `RTCPeerConnection`、`WebSocket`、`EventSource`、
     `navigator.sendBeacon`（CSP 管不到 WebRTC）。
- **常用库离线副本**：放在 `app/assets/web_libs/`，附 `manifest.json`（CDN 地址模式 → 文件 → 版本 →
  许可）。组装 HTML 时把命中的 `<script src>` / `<link href>` 换成内联内容，**WebView 自身永远不联网**。
  第一批候选：jQuery、Vue 3、lodash、Chart.js、anime.js / GSAP、marked、DOMPurify、Font Awesome
  Free（字体转 data URI）、Tailwind Play CDN 脚本。合计约 2–3 MB，以第三步前的统计为准增删。
- **按卡允许公共 CDN**（已定，带风险提示）：不放开 WebView 的网络，而是由 Muse 在 Dart 侧按卡的
  白名单下载、按哈希缓存，再内联进去。代价：运行时动态 `import()`、`fetch()` 拿资源仍然不行。
  远程图片同理（很多卡引用图床图片）：默认显示占位，卡允许了对应主机才由 Muse 代取。
  缓存不进备份，恢复后重新下载。
- **只让最新一两层真正运行**：最新两条 AI 消息里的网页块是活的；更早的显示回退（原生面板），
  带"运行"按钮，点了临时运行，同时最多 3 个活的 WebView（最久没看的先停）。

### 1.2 每张卡单独打开

- 开关存在卡 JSON 的 `extensions.muse.web`（和 `multi_character`、`seat` 同处），**不改数据库结构**，
  随卡片修订和备份走。形状：`{enabled, cdn_hosts: [...], interactive: bool}`。
- 改开关沿用正则开关的做法（`cardRegexTogglePatch` → 存成新修订）。角色库里改的是原卡；作品里的
  复制品在角色详情里单独改，互不影响（和"角色进作品是复制"一致）。
- 导入页识别前端卡（显示层正则的替换文本里有 `<script>` / `<html>` / `<body>`，或扩展里带酒馆助手
  脚本），提示"这张卡带网页，默认关闭"，给开关和风险说明。

## 2. 第一步：展示型

目标：卡的网页能按原样画出来（样式、动画、卡内脚本做的本地效果），但拿不到 Muse 的任何数据，
也不能改任何东西。

| 改哪里 | 做什么 |
| --- | --- |
| `pubspec.yaml` | 加 `webview_flutter`（含 android / wkwebview 实现）；加 `assets/web_libs/`。 |
| `core/regex.dart` | 显示层的替换文本上限放宽到 256 KB（改写层、提示词层保持 4 KB，避免撑大存储和提示词）；`_maxInput`、`_maxOutput` 对显示层相应放宽。显示层结果已经按 (角色, 原文, 深度) 缓存。 |
| `core/chat/narrative_parser.dart` | 新增 `BlockKind.web`：① 代码围栏内容含 `<html` / `<body` / `<!DOCTYPE`（和酒馆助手的判定一致）；② 正文里以 `<!DOCTYPE` / `<html>` 开头的块。块里留原文 `source`，另附回退用的 `panel`（用现有 `parseHtmlPanel` 算好）。流式中（`streamOpen`）只给回退，定稿后才可能变成网页。 |
| `core/web/web_card.dart`（新） | 读写 `extensions.muse.web`；`isFrontendCard(card)` 导入时识别。 |
| `core/web/web_document.dart`（新） | 组装沙箱 HTML：插 CSP、插桥脚本、按 manifest 内联库、去掉外链（图片换占位）。纯字符串处理，输入库内容的 map，不读文件。 |
| `core/web/web_bridge.dart`（新） | 桥协议的骨架。这一步只有 `ready`、`resize(height)`、`log`（只进调试日志）；每个 WebView 带随机 nonce，不带的消息丢掉。 |
| `ui/narrative/narrative_text.dart` | `BlockKind.web` 交给外面传进来的 `webBlockBuilder`；没传（旧页面、书页、预览）就画回退。 |
| `ui/web/web_card_view.dart`（新） | WebView 外壳：高度跟着 `resize` 走（有上限，超出内部滚动）、加载中占位、出错退回原生面板、"源码"和"全屏"按钮。 |
| `ui/web/web_runtime.dart`（新） | 活跃层判定（离最新的 AI 消息距离 ≤ 1）和最多 3 个活实例的 LRU。 |
| `ui/chat/chat_reading_view.dart` | 只在游戏聊天页（`ChatReadingLook.chat` 且新外壳）传 `webBlockBuilder`；按消息的 `characterId` 找卡、看开关。写作模式的书页先只给回退和"全屏打开"。 |
| `ui/roster/roster_import_page.dart`、角色详情 | 前端卡提示、开关、风险说明、CDN 白名单编辑。 |
| 原生 | Android：`MainActivity` 里通过 `WebViewFlutterAndroidExternalApi.getWebView` 拿到实例，关网络、关文件访问。iOS：通过 `FWFWebViewFlutterWKWebViewExternalAPI` 拿到实例，装 `WKContentRuleList`。用一个小的方法通道由 Dart 在创建后调用。 |

**和现有部件的衔接**

- **正则**：不改三层语义。前端卡的网页就是显示层的产物，保存的原文和提示词都不含这一大段 HTML，
  这点现在已经成立；只是放宽显示层上限。`regexMayHang` 照旧生效。
- **原生卡片**：网页块关着或不活跃时就是今天的原生面板（或代码块），所以开关关掉时行为和现在一样，
  现有 `html_panel_test.dart` 不受影响。
- **状态引擎**：这一步不碰。网页里看到的数字只能是正则替换时已经写进 HTML 的文本（比如用
  `{{getvar}}`——注意现在正则替换文本里的变量宏还没接，见第 3 节）。

**测试**：解析器识别（围栏、裸文档、流式、关掉时回退）；`web_document` 的 CSP、内联、外链剥离、
nonce；显示层上限只对显示层放宽；导入识别；聊天页用替身 WebView 工厂断言"活跃层才建实例、超过 3 个
会停最旧的、关掉开关显示原生面板"。真机上的断网要人工核对：准备一张测试页，逐项尝试 `fetch`、
`<img src=http…>`、WebSocket、WebRTC、表单提交、跳转、`window.open`，全部应失败。

**工作量**：约 2.5k–3.5k 行（含测试）+ 两段各约 50–80 行原生代码 + 库副本整理和许可文件。

**风险**

- 聊天列表里嵌平台视图（Android hybrid composition）滚动可能掉帧、键盘弹起时重排。缓解：只活两层、
  限高、提供全屏打开；真机效果不好时退为"点开全屏看"，列表里只放回退卡片。
- 插件的外部接口在版本间变过名字，要锁版本；原生关网这层只能真机验证，CI 测不到。
- 不同 WebView 内核版本对 CSP 的支持有差异（老 Android System WebView），以原生关网为主、CSP 为辅。
- Tailwind Play CDN 是运行时编译，体积大、首屏慢。

## 3. 第二步：状态型（MVU 等）

目标：网页能读这一层的变量 / MVU 数据并显示，能写回（如网页里的按钮改数值），写入和模型产出的
状态更新走同一个落库点。

### 2a 先补：状态随楼层走

- 回合提交时，把这一条回复产生的状态操作（写宏 + MVU 命令 + 模型的状态更新）记进这条消息的
  `provenance`（JSON 列，已经进备份，**不改数据库结构**）。
- 重新生成、滑版本、删消息之后，按有效历史从故事线的初始状态（`[initvar]` + 开场变量）把操作重放一遍，
  得出 `actor_state`。这同时修掉"重新生成后 `_.add` 重复计入"的问题。
- 这一层的状态 = 重放到这条消息为止的结果，网页读的就是它。
- 要和 [TURN_COMMIT_CONTRACT.md](TURN_COMMIT_CONTRACT.md) 对齐：重放必须在回合事务里做，不能另开写点；
  `effective_history_write_guard_test.dart` 的清单可能要加一条。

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
- 网页的写入记成一条"网页改动"放在最新消息的状态操作里，滑版本、重新生成时和其他操作一起重放；
  幕后"角色心事"自然能看到。
- 写入后通知所有活的网页（事件 `state_updated`），对应 MVU 的 `mag_variable_updated`。

### 2d 顺手补的

- 正则替换文本里的变量宏（HANDOFF 记的未做项）：显示层的宏上下文带上这一层的只读变量，前端卡
  常用 `{{getvar::…}}` 往 HTML 里填数。
- MVU 的 `_.insert`、`_.assign`：看统计结果再定。

**衔接**：酒馆变量、MVU、模型状态更新、网页写入，都还是 `actor_state` 一列、同一种操作、同一个写点，
不出现第二套状态。备份不用改（操作在 `provenance` 里，状态在原列里）。

**工作量**：2a 约 1k–1.5k 行，风险最高；2b–2d 约 1.5k–2k 行。合计约 2.5k–3.5k 行。

**风险**

- 2a 动回合提交和有效历史，是全仓最敏感的地方；要先写现状测试再改，全量测试要跑多次看时序。
- 模型状态更新原来是整列覆盖写回（`generation_handler.dart` 约 1485 行的注释），改成操作重放要确认
  不会丢掉 `_preserveActorExtensions` 保留的东西。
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
| 2 状态型 | 状态随楼层（provenance + 重放）；桥读写；隐私过滤；正则里的变量宏 | 2.5k–3.5k 行 | 动回合提交 |
| 3 交互型 | 接口统计；兼容层；限速；卡级脚本 | 3k–5k 行 | 兼容面大；费用和安全 |

数据库结构三步都不改（开关在卡 JSON，状态操作在 `provenance`），备份格式不变。

### 需要用户拍板的点

1. WebView 用官方 `webview_flutter` + 少量原生代码（推荐），还是用第三方 `flutter_inappwebview`
   （自带请求拦截，省原生代码，但依赖大、维护风险高）。
2. 写作模式的书页里，网页块是只给"全屏打开"（推荐，阅读区保持原生排版），还是也嵌在正文里。
3. 第二步的 2a（状态随楼层、修重新生成重复计入）放在状态型里做（推荐），还是先单独作为修复提前做。
4. 远程图片：默认占位、按卡允许主机（推荐），还是一律不显示。

### 验证

每步照常跑聚焦测试、全量测试、`flutter analyze`、边界检查；新增 `core/web/` 自动落在 core 的
"零 Flutter 导入"门禁里。断网和渲染效果要在真机（至少一台 Android、一台 iPhone）上按第 2 节的
测试页逐项核对，这一项本地和 CI 都做不了，需要用户配合。
