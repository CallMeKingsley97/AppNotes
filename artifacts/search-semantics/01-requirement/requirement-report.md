---
task_id: SEARCH-20261231-001
stage: TASK-01
author: main
date: 2026-12-31
run_mode: auto
---

# 需求报告：搜索语义方案（步骤 1–4）

## 1. 背景与目标

用户要寻找应用时，往往只记得用途（如“能 OCR 截图”“画流程图”），不记得应用名，也未写备注。当前 AppNotes 的搜索只匹配名称、文件名、Bundle ID 与备注；App Store 描述仅在打开详情后才会拉取并缓存（24 小时过期），因此大多数应用无法按描述搜索。

本次目标：实现前序确认的搜索语义方案步骤 1–4，把搜索升级为——**可覆盖名称 / 备注 / App Store 描述、可限定范围、能说明命中来源、对未打开详情的应用也有效**。

用户已确认：按步骤 1–4 全部实现；**后台描述预取默认开启**（启动扫描后延迟低优先级批量拉取，可在设置中关闭）。

## 2. AI 代码与上下文分析

- 搜索入口三处共用 `AppEntry.matches(_:note:)`（`Sources/Components.swift:377`，目前匹配 name / fileName / bundleID / note）：
  - 主列表 `ManagerView.filtered`（`Sources/Views.swift:61` 附近），查询变化会 `reconcileSelection()`。
  - 快捷搜索 `SearchOverlayView.results`（`Sources/OverlayViews.swift:16` 附近）。
  - 分类编辑 `CategoryAppsEditor.visibleApps`（`Sources/CategoryViews.swift:245` 附近，note 传空）。
- 搜索控件 `SearchField`（`Sources/Components.swift:246`）；结果行 `SidebarRow`（`Sources/Views.swift:587`）与 `ResultRow`（`Sources/OverlayViews.swift:122`）。
- 商店描述：`StoreListing.description`（`Sources/AppDetails.swift:9`）；`AppDetailsStore`（`Sources/AppDetails.swift:283`）按 `path|appStoreID|bundleID|country|language` 缓存 `app-details.json`，只被 `DetailView` 的 `.task`（`Sources/DetailView.swift:65`）触发，24 小时 TTL，并同时抓公开商店页面。
- 限速：`Sources/AppleRequestQueue.swift` 按主机限速；README 记录 iTunes lookup 可按地区最多 10 个 App ID 一批查询。
- 偏好：`Sources/Preferences.swift` 与 `Sources/SettingsView.swift`；本地化：`Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`（现有搜索文案 `search.placeholder`、`search.tryAgain`、菜单 `menu.search` 等）。
- 测试：`Tests/` 为离线 Swift 测试，由 `zsh test.sh` 统一编译运行并校验本地化；`./build.sh` 生成 `Build/AppNotes.app`。

### 2.1 代码调研摘要（explorer，只读）

- `AppleRequestQueue` 为 actor，公开 `data(from:session:)` 与 `static retryDate`；按 host 串行、约 6 秒间隔，429 `Retry-After` 冷却持久化。
- `AppDetailsStore` 为 `@MainActor`，键为 `path|appStoreID|bundleID|country|language`；`DetailView` 的 `.task` 触发 `load`，同时抓公开页面。
- 偏好用 `UserDefaults` + `@Published`；设置页用 `DetailCard` 加项；`AppLanguage.resolvedIdentifier` 产出 `zh-Hans` / `en`。
- 测试由 `test.sh` 用 `swiftc -swift-version 5` 逐文件编译 `Tests/*.swift` 为独立可执行程序，无 XCTest，使用 `precondition` 断言；夹具在 `Tests/DetailsFixtures.swift`。
- 并发与存储：Swift 5 模式、macOS 15 arm64，未开启 Swift 6 严格并发；备注与详情均为 JSON `.atomic` 写入 `Application Support/AppNotes`，`NotesStore` 延迟 0.4 秒写并提供 `flush()`。
- 对方案的约束：`SearchEngine` 保持纯 Swift 可独立测试；描述索引走独立网络拉取并复用 `AppleRequestQueue`；搜索只读本地索引，避免每次按键触发请求；新增本地化键需中英同步。

## 3. 澄清 Q&A

**Q1（主线程，TASK-01 范围确认）**：是否按前序方案步骤 1–4 实现（SearchEngine、DescriptionIndex、UI 范围菜单与命中高亮、设置/本地化/README/测试），排除拼写纠错、语义搜索、最近更新/评价索引；并选择后台描述预取的默认方式？

**A1（用户）**：**确认；预取默认开启（Recommended）**。启动扫描后延迟低优先级批量拉取描述并缓存本机，设置中可关闭；首次搜索即可覆盖描述。

补充确认（前序设计交互已由用户明确要求落地）：默认搜索范围为「全部」；范围仅在输入后生效；清空查询、切换分类、重开快捷搜索时范围恢复「全部」；不做拼写纠错与语义搜索。

## 4. 收敛结论

实现搜索语义四步方案：搜索核心纯逻辑、独立 App Store 描述索引与后台批量补齐、三处入口统一接入范围菜单/命中来源/摘要高亮/进度与空状态、设置开关 + 中英文文案 + README + 测试与真实应用验收。后台描述预取默认开启。

## 5. 纳入范围

### 步骤 1：搜索核心（SearchEngine）
- 范围：全部（名称、文件名、Bundle ID + 备注 + 描述）、名称、备注、描述。默认「全部」。
- 规范化：忽略大小写、变音符号、全半角差异；描述空白/换行折叠；查询按空白（含全角空格）拆词，所有词必须命中（AND），字段间 OR；中文子串匹配。
- 排序（查询非空）：名称完全/前缀 → 名称包含 → 备注包含 → 描述包含 → 其余标识符（Bundle ID/文件名）；同档按名称本地化排序。查询为空保持现状。
- 命中信息：每个结果提供命中字段、高亮区间/关键词、描述上下文摘要（首个命中词前后约 25–30 字、省略号）。
- 不做拼写纠错 / 语义搜索 / 模糊匹配。

### 步骤 2：描述索引（DescriptionIndex）
- 独立持久化文件 `~/Library/Application Support/AppNotes/search-descriptions.json`，与 `AppDetailsStore` 的 24 小时 TTL 解耦；按商店身份（trackId 或 bundleID）+ 地区 + 语言存储描述原文、预计算规范化文本、获取时间。
- 打开详情成功获取 `StoreListing.description` 时写入/更新索引。
- 后台批量补齐：复用 iTunes lookup（仅描述，不抓公开页面），按地区/语言分组，每次 ≤10 个 App ID，通过 `AppleRequestQueue` 限速、低优先级；启动扫描完成后延迟触发；应用库或界面语言变化时补齐；支持手动重试。
- 默认开启，设置可关闭；关闭后不发描述请求、不参与搜索。失败/离线保留已有描述，记录失败但不反复重试；无商店身份的应用跳过。超过约 30 天在后台刷新。
- 当前语言优先；当前语言未收录时可回退已缓存的其它语言。搜索只读本地索引、输入即算、无防抖；索引变化时结果实时更新并调用现有选中项收敛逻辑。

### 步骤 3：UI 接入
- `SearchField` 内嵌范围菜单（短标签「全部 ▾」等，带勾选；底部索引状态与手动重试入口）；非「全部」时标签有可见强调态；清空查询/切换分类/重开快捷搜索恢复「全部」。
- 结果行（主列表 `SidebarRow` 与快捷搜索 `ResultRow`）显示匹配来源：命中名称/备注时高亮关键词；因描述命中且未命中备注时，副标题显示前置「描述」标签的上下文摘要并高亮；仅名称命中保持现有副标题。高亮由字重 + 颜色共同表达，VoiceOver 读出匹配来源。
- 空状态与加载：描述未就绪且当前无结果显示进度“正在获取商店描述 x/y…”并实时补入；失败/关闭时提示并提供获取/重试，不阻塞名称/备注搜索；无结果文案引导切换范围。
- 主列表、快捷搜索、分类编辑接入同一引擎与呈现；范围重置规则一致。
- 设置：新增“搜索 App Store 描述”开关（默认开启）及收录状态说明。
- 文案：搜索框占位符改为“搜索应用、备注或描述”；`menu.search` 从“搜索备注”改为“搜索应用”；空状态与帮助文案同步。

### 步骤 4：本地化、文档与验证
- 更新 `Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`。
- 更新 `README.md` 的功能、交互与数据/隐私说明，保持与实现一致。
- 补充离线单元测试覆盖规范化、多词跨字段、范围、排序、摘要截取、索引导入/批量分组等（由 TASK-04 按项目测试体系落地）；性能目标：300 应用规模每次输入计算 < 16ms。
- 构建、`zsh test.sh`、替换本地已安装 AppNotes（保留用户数据）并启动，在真实应用里验证按描述搜索与进度/刷新链路（遵循 AGENTS.md）。

## 6. 排除范围

- 不做拼写纠错、模糊匹配、语义/向量搜索。
- 不索引「最近更新」、评价、内购、价格关注搜索（`Sources/PriceViews.swift` 独立）。
- 不修改现有 `notes.json`、`app-details.json`、`price-monitoring.json` 的数据结构；不改动价格监控逻辑。
- 不新增服务端 HTTP API（仅客户端调用 Apple 公开 lookup 接口），不需要 `api-docs.md`。
- 不做全局环境/账号/付费操作。

## 7. 成功标准（可验证）

1. 输入仅出现在 App Store 描述中的词（如 `OCR`）能搜到对应应用，结果行显示「描述」来源、上下文摘要并高亮命中词。
2. 备注命中显示高亮；多个词分别落在备注/描述/名称时可 AND 命中；四个范围可切换且当前范围可见；清空查询/切换分类/重开快捷搜索恢复「全部」。
3. 首次使用且描述未就绪时显示收录进度、结果实时补入，不出现“无结果”假象；离线/关闭开关时名称与备注仍可搜，不弹错误框。
4. 主列表、`⌃⌥N` 快捷搜索、分类编辑行为一致；键盘导航、焦点与无障碍标签正常；深浅色与减少动态效果无回归。
5. 设置开关默认开启；关闭后不再发起描述请求且描述不参与匹配；重新开启后恢复补齐。
6. 300 应用规模每次输入计算 < 16ms；新增离线测试全部通过；`zsh test.sh` 本地化校验通过；`./build.sh` 通过。
7. README 与实现行为一致。
8. 本地 `/Applications/AppNotes.app` 已替换并启动，真实界面中验证描述搜索与进度/刷新结果。

## 8. 风险与待确认问题

- **后台联网预期**：默认开启会按地区/语言批量请求 Apple lookup；通过设置开关可关闭，说明写入设置与 README。已由用户确认默认开启。
- **限流与耗时**：批量 ≤10、复用 `AppleRequestQueue`；失败保留旧数据，不阻塞界面。
- **性能**：描述文本较长，需预计算规范化文本；若 300 应用规模仍超 16ms，需在 TASK-02 方案中给出降级策略（后台计算/缓存匹配结果）。
- **异步到达导致结果与选中项跳动**：索引更新时复用 `reconcileSelection` 逻辑，并避免无意义动画。
- **语言覆盖**：当前语言描述缺失时回退已缓存语言并照常显示；切换语言后台补齐。
- **待确认问题**：无（范围与默认预取均已确认）。
