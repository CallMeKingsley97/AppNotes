---
task_id: SEARCH-20261231-001
stage: TASK-03
author: 开发工程师
date: 2027-01-01
run_mode: auto
---

# 变更报告：搜索语义方案（步骤 1–4）

## 1. 概述

按 `02-design/tech-design.md` 冻结契约与 `02-design/execution-plan.md` 的 6 个并行任务（PT-01 ~ PT-06）完成全部代码、本地化与 README 更新：

- 纯 Foundation 搜索核心 `SearchEngine`（范围、规范化、多词 AND / 字段 OR、五档排序、摘要、高亮区间）。
- 独立描述索引 `DescriptionIndex`（`search-descriptions.json`）与后台批量补齐 `DescriptionPrefetcher` + iTunes lookup 客户端。
- 共享搜索 UI 组件（范围菜单、高亮文本、描述摘要、匹配来源、空状态）与三处入口接入（主列表、快捷搜索、分类编辑）。
- 偏好项 `searchDescriptionsEnabled`（默认开启）、设置卡片、详情回调写索引、main 生命周期触发。
- 中英文本地化键同步（343 键一致）与 README 更新。

本次无对外 HTTP API 新增/修改，不生成 `api-docs.md`（`api_docs_generated = false`）。

## 2. 并行任务摘要

| PT | 标题 | 状态 | 主要产物 |
|---|---|---|---|
| PT-01 | 纯逻辑搜索核心 SearchEngine | completed | `Sources/SearchEngine.swift`（新增） |
| PT-02 | 描述索引与后台批量补齐 | completed | `Sources/DescriptionIndex.swift`（新增） |
| PT-03 | 共享搜索 UI 组件与 SearchField 范围菜单 | completed | `Sources/SearchUI.swift`（新增）、`Sources/Components.swift` |
| PT-04 | 三处入口统一接入 | completed | `Sources/Views.swift`、`Sources/OverlayViews.swift`、`Sources/CategoryViews.swift` |
| PT-05 | 偏好、设置、详情回调与生命周期 | completed | `Sources/Preferences.swift`、`Sources/SettingsView.swift`、`Sources/AppDetails.swift`、`Sources/main.swift` |
| PT-06 | 本地化与 README | completed | `Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`、`README.md` |

- PT 数：6；完成数：6；失败：0。
- whitelist 互斥校验：6 个 PT 共 14 个文件路径唯一、绝对路径、互不重叠，未包含 `Tests/`、`test.sh`、`ui-review.sh`，未写入 `04-e2e/` 或 `05-knowledge/`。
- 执行方式：并行任务文件互斥且契约冻结，由本人直接按 PT 白名单逐项实现（未启动额外 sub-developer，避免接口细节偏差）。

## 3. 变更文件清单

新增：

- `/Users/kingsley/Documents/code/swift/app-notes/Sources/SearchEngine.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/DescriptionIndex.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/SearchUI.swift`

修改：

- `/Users/kingsley/Documents/code/swift/app-notes/Sources/Components.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/Views.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/OverlayViews.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/CategoryViews.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/Preferences.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/SettingsView.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/AppDetails.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Sources/main.swift`
- `/Users/kingsley/Documents/code/swift/app-notes/Resources/zh-Hans.lproj/Localizable.strings`
- `/Users/kingsley/Documents/code/swift/app-notes/Resources/en.lproj/Localizable.strings`
- `/Users/kingsley/Documents/code/swift/app-notes/README.md`

本阶段产物：

- `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/03-code/change-report.md`

白名单外文件（`Tests/`、`test.sh`、`ui-review.sh`、`build.sh`、`Sources/PriceViews.swift` 等）未修改。

## 4. 方案映射

| 方案章节 / 文件 | 实现要点 |
|---|---|
| §3.2.1 `SearchEngine.swift` | 声明 `SearchScope`/`SearchMatchField`/`SearchResult`/`SearchDocument`/`SearchEngine` 全部冻结类型与签名；`normalize` 使用 NFKC + case/diacritic/width folding + 空白折叠；`queryTokens` 拆词去重；`highlightRanges` 排序合并重叠区间；`snippet` 白空折叠 + 前后 radius 窗口 + 截断省略号；`search` 四范围、AND/OR、五档 tier、本地化名称排序、空查询、limit。 |
| §3.2.2 `DescriptionIndex.swift` | 声明 `DescriptionRecord`/`DescriptionCoverage`/`DescriptionTarget`/`DescriptionLookupHit`/`DescriptionLookupLoading`/`DescriptionLookupError`/`AppStoreDescriptionClient`/`DescriptionPrefetchStatus`/`DescriptionIndex`/`DescriptionPrefetcher` 全部冻结签名；JSON `{schemaVersion:1, records}` 原子写盘与 `flush()`；当前语言→同语言其它地区→跨语言回退；30 天过期与系统/自身跳过；批量 ≤10、按 country/language 分组、bundle 单独查询、429 终止本轮、失败键不自动重试、取消不计失败、`status` 字段完整更新。 |
| §3.2.3 `SearchUI.swift` + `Components.swift` | 实现 `SearchScopeMenu`、`HighlightedText`、`DescriptionSnippetLabel`、`SearchResultSubtitle`、`SearchEmptyStateView`、`SearchResultPresentation`；`SearchField` 新签名内嵌范围菜单；保留 `AppEntry.matches` 未删。为兼容白名单外的 `PriceViews.swift` 既有 `SearchField(text:prompt:)` 调用，额外提供不自带范围菜单的兼容初始化器（新签名不变）。 |
| §3.2.4 三处入口 | `ManagerView.filtered`、`SearchOverlayView.results`、`CategoryAppsEditor.visibleResults` 均改为 `[SearchResult]`，统一经 `DescriptionIndex.documents` + `SearchEngine.search`；默认 `.all`，清空查询/切换分类/重开快捷搜索/进入编辑页重置 `.all`；行名称高亮、备注高亮、描述摘要、`accessibilityValue` 匹配来源；空状态接入 `SearchEmptyStateView`；主列表监听 `revision` 调用 `reconcileSelection()`。 |
| §3.2.5 Preferences/Settings/AppDetails/main | `AppPreferences.searchDescriptionsEnabled` 默认 true 并持久化；`SettingsView` 新增搜索卡片（开关、说明、收录 x/y、进度、错误、重试）；`AppDetailsStore.onDetailsFetched` 在缓存命中与新鲜获取含描述时触发（`AppDetails.swift` 不引用新类型）；`main.swift` 绑定回调、订阅 `library.$apps.dropFirst()` 延迟 `schedule()`、语言变化重排、开关变化 `setEnabled`、退出 `cancel()` + `flush()`。 |
| §3.6 本地化 | 两文件新增 33 个键（共 343 键，集合一致），修改 7 个既有键；`plutil -lint` 通过，占位符一致。 |
| README | 特性列表、新增「搜索与描述索引」章节、数据与隐私（`search-descriptions.json`、后台请求/关闭行为）、界面交互补充范围重置与高亮/摘要/空状态说明。 |

## 5. Acceptance 验证结果

| PT | Acceptance 项 | 结果 | 说明 |
|---|---|---|---|
| PT-01 | `Sources/SearchEngine.swift` 存在且仅依赖 Foundation 与同模块类型（不 import SwiftUI/AppKit） | PASS | 仅 `import Foundation`；自检编译通过 |
| PT-01 | 声明了 tech-design §3.2.1 全部冻结类型与静态方法签名，名称与参数完全一致 | PASS | 类型/方法签名逐项对照一致 |
| PT-01 | `normalize` 对大小写、变音符号、全半角、换行/连续空白/全角空格输出一致；`queryTokens` 能按空白与全角空格拆词并去重 | PASS | 离线自检通过（Café/全角/换行/全角空格/去重） |
| PT-01 | `search` 支持四范围过滤、多词跨字段 AND、五档排序、同档按名称本地化排序、空查询返回全部按名称排序、`limit` 生效 | PASS | 离线自检覆盖四范围、跨字段 AND、五档排序、空查询、limit |
| PT-01 | `descriptionSnippet` 仅在描述命中且备注未命中时非空，摘要含前后约 25 字符窗口并在截断侧带「…」 | PASS | 离线自检验证备注优先不生成摘要、描述命中生成带省略号窗口 |
| PT-01 | `highlightRanges` 返回排序且合并后的非重叠区间，支持大小写/变音/全半角与多词 | PASS | 离线自检覆盖多词、重叠合并、变音/全角 |
| PT-02 | `Sources/DescriptionIndex.swift` 存在，导出类型与签名与 tech-design §3.2.2 完全一致，且不依赖 SwiftUI | PASS | 仅 `import Foundation`；签名逐项对照一致 |
| PT-02 | `search-descriptions.json` 使用 `{schemaVersion, records}` 结构、按 `identity\|country\|language` 建键，写入含原文/预计算规范化文本/fetchedAt，原子保存且 `flush()` 同步落盘 | PASS | 离线自检验证落盘重载、记录字段与键格式 |
| PT-02 | `description(for:language:)` 实现当前语言优先、同语言跨地区与跨语言回退；`coverage`/`pendingTargets` 跳过无身份及系统/自身应用并识别 30 天过期 | PASS | 离线自检覆盖精确/同语言跨地区/跨语言回退、30 天边界、系统/自身跳过 |
| PT-02 | `upsert` 拒绝空描述并更新 `revision`；`upsert(details:)` 可由 `AppDetails` 生成 track identity 记录 | PASS | 离线自检验证空描述/空身份拒绝、revision 递增、details 转换 |
| PT-02 | `DescriptionPrefetcher` 按 country/language 分组且每批 ≤10、bundle-only 单独查询、仅调用 `AppleRequestQueue`、失败/取消/429 处理符合契约且不反复重试失败键 | PASS | 离线自检（mock client）验证 12 个 track 拆 10+2、bundle 单独、429 终止本轮、网络错误映射、失败键不自动重试、取消不计失败 |
| PT-02 | `setEnabled(false)` 立即取消任务且不发请求；`retry()` 清失败后重新补齐；`status` 字段更新完整（completed/total/succeeded/failed/lastErrorKey/lastFinishedAt） | PASS | 离线自检验证关闭后延迟/重试均无请求、重新开启 4s 后补齐、status 各字段 |
| PT-03 | `Sources/SearchUI.swift` 存在且声明 tech-design §3.2.3 全部组件与签名 | PASS | 6 个组件/枚举全部声明，编译通过 |
| PT-03 | `SearchScopeMenu` 具备当前范围短标签、四范围勾选、非全部强调态、底部状态文本与开启且空闲时的重试按钮 | PASS | 按契约实现状态优先级与绑定 |
| PT-03 | `HighlightedText` 同时使用字重（semibold）与颜色（`AppSurface.accent`）高亮命中词，且对空词/无命中安全 | PASS | 空 terms/无命中退化为普通 Text |
| PT-03 | `SearchResultSubtitle` 满足描述命中且备注未命中→前置「描述」胶囊+高亮摘要；备注命中→高亮备注；仅名称命中/空备注→保留现有副标题 | PASS | 三分支按顺序实现 |
| PT-03 | `SearchEmptyStateView` 覆盖运行进度 x/y、失败+重试、未收录+获取、关闭提示、非全部范围引导切换全部、普通无结果六种状态 | PASS | 六分支按契约顺序与文案键实现 |
| PT-03 | `Components.swift` `SearchField` 内嵌 `SearchScopeMenu` 且签名与 §3.2.3 一致；其余既有代码不受影响 | PASS | 新签名一致并内嵌菜单；额外兼容初始化器保证 `PriceViews.swift` 既有调用无需修改、菜单不改变价格搜索外观 |
| PT-04 | `ManagerView.filtered`、`SearchOverlayView.results`、`CategoryAppsEditor.visibleResults` 均只通过 `SearchEngine.search` 与 `DescriptionIndex.documents` 计算，不再调用 `AppEntry.matches` | PASS | grep 确认三处无 `.matches(` 调用 |
| PT-04 | 三处入口均默认 `scope = .all`，且清空查询、切换分类/筛选、重开快捷搜索（`focusSession` 变化）时恢复 `.all` | PASS | 三处 `scope` 初始化、`onChange` 与 `onAppear` 均重置 |
| PT-04 | 三处 `SearchField`/头部均嵌入 `SearchScopeMenu` 并传入同一 `DescriptionIndex`/`DescriptionPrefetcher`；关闭搜索开关时 `documents` 不附带描述 | PASS | 三处均传 `includeDescriptions: preferences.searchDescriptionsEnabled` |
| PT-04 | `SidebarRow` 与 `ResultRow` 支持名称/备注高亮、描述命中且备注未命中时显示前置「描述」胶囊+高亮摘要、仅名称命中保持原副标题，并通过 `accessibilityValue` 读出匹配来源 | PASS | 共用 `SearchResultSubtitle` 与 `SearchResultPresentation.matchSources` |
| PT-04 | `ManagerView` 监听 `descriptionIndex.revision` 调用 `reconcileSelection`；结果实时刷新且选中项有效 | PASS | 已添加 `.onChange(of: descriptionIndex.revision)` |
| PT-04 | 三处空状态（查询非空无结果）均使用 `SearchEmptyStateView`；query 为空时行为保持现状 | PASS | 三处空状态分支按 query trim 区分 |
| PT-05 | `AppPreferences.searchDescriptionsEnabled` 默认 true、写入 UserDefaults 键 `searchDescriptionsEnabled`、修改时发送 `didChange` | PASS | `object(forKey:) as? Bool ?? true` + 现有 `persist` 通知路径 |
| PT-05 | `SettingsView` 新增搜索设置卡片含默认开启的开关、说明文案、收录状态 x/y、运行进度、错误提示与重试按钮，且不破坏现有外观/语言/监控/快捷访问卡片 | PASS | 语言卡片之后新增 `DetailCard`，其余卡片未改；编译通过 |
| PT-05 | `AppDetailsStore` 缓存命中与新鲜获取（含 page 获取失败但有 listing）在描述非空时调用 `onDetailsFetched`，失败/取消路径不调用；`AppDetails.swift` 不引用 `SearchEngine`/`DescriptionIndex` 类型 | PASS | 回调位于 `try Task.checkCancellation()` 与 matches guard 之后、`page == nil` 之前；文件无新类型引用；既有 AppDetailsTests 通过 |
| PT-05 | `main.swift` 在启动扫描发布 `apps` 后延迟触发 `schedule`，语言变化重新 `schedule`，开关变化调用 `setEnabled`，退出时 `cancel` 预取并 `flush` 索引 | PASS | `library.$apps.dropFirst().sink` + `preferencesChanged()` + `applicationWillTerminate` |
| PT-05 | `Preferences.swift`、`AppDetails.swift` 的改动保持与 `test.sh` 既有测试目标源码集兼容（不新增类型依赖） | PASS | `zsh test.sh` 全部既有目标编译运行通过 |
| PT-06 | zh-Hans 与 en `Localizable.strings` 均包含 §3.6 全部新增键与修改键，key 集合完全一致且非空 | PASS | 两文件各 343 键，PreferencesTests 校验集合/占位符通过 |
| PT-06 | `plutil -lint` 对 Info.plist 与两个 `Localizable.strings` 均通过；带 `%ld` 占位的键中英文占位符一致 | PASS | `plutil -lint` 全部 OK；PreferencesTests 占位符校验通过 |
| PT-06 | `menu.search`、`search.placeholder`、`category.search`、`settings.shortcut`、`search.tryAgain`、`search.empty.help`、`category.searchHelp` 已按 §3.6 更新 | PASS | 7 个键中英文均已更新 |
| PT-06 | README 特性/交互/数据与隐私章节包含描述搜索、范围菜单、高亮摘要、进度/重试/开关、`search-descriptions.json` 存储与后台请求/关闭行为，且与实现一致 | PASS | 已新增特性条目、「搜索与描述索引」章节并更新数据与隐私/交互段落 |
| PT-06 | 未修改白名单外文件，未改动 §3.6 未列出的其他本地化键 | PASS | `git status` 仅列白名单文件；本地化仅修改 7 个指定键并新增 §3.6 键 |

## 6. 自检结果

- **构建**：`./build.sh` 通过（生成 `Build/AppNotes.app`）。
  - 环境说明：当前环境 `xcrun --show-sdk-path` 默认解析到 CommandLineTools SDK（Swift 6.4.4 构建）而 `xcrun swiftc` 为 Swift 6.2.4，直接运行会报 SDK/compiler 版本不匹配（改动前基线同样失败）；通过设置 `SDKROOT` 指向 Xcode 自带 `MacOSX.sdk` 后构建通过，未修改 `build.sh`。
- **既有测试**：`zsh test.sh` 全部通过（PreferencesTests、AppDetailsTests、CustomCategoryTests、ManualImportTests、PriceMonitoringTests、MonitorReliabilityTests 及 plutil 校验；343 个双语键）。
- **离线自检（临时脚本，未写入仓库）**：
  - SearchEngine：规范化、拆词去重、高亮（变音/全角/重叠合并）、摘要省略号、四范围、多词跨字段、五档排序、同档名称排序、空查询、limit 全部通过。
  - DescriptionIndex / DescriptionPrefetcher：静态工具、upsert 校验与 revision、回退优先级、coverage/pendingTargets 30 天边界、持久化往返与损坏容错、批量 ≤10 分组、bundle 单独查询、bundle 身份校验、失败键不自动重试、429 终止本轮、网络/未知错误映射、`setEnabled(false)` 取消且不请求、`retry()` 禁用时直接返回、`setEnabled(true)` 延迟补齐、`cancel()` 取消延迟任务全部通过。
- **越界检查**：实际变更文件均属于 whitelist_union（14 文件）+ 本报告；未改测试/脚本/其他源码；未写入 `04-e2e/`、`05-knowledge/`。
- **安全与规范**：无字符串拼接 SQL（无 SQL 变更）；无硬编码密钥/IP/端口；网络请求仅走 `AppleRequestQueue` 限速队列；`SearchEngine` 纯本地计算不触发 IO；导出类型与注释齐全；Swift 5 模式、无第三方依赖。

## 7. 关键决策与偏离

1. **SearchField 兼容初始化器**：白名单外的 `Sources/PriceViews.swift` 仍以 `SearchField(text:prompt:)` 调用。为使「其余既有代码不受影响」且不扩大修改范围，保留契约要求的完整签名/内嵌范围菜单，同时提供兼容初始化器（内部 `.constant(.all)` + `.shared`，不显示范围菜单），价格列表搜索行为/外观保持不变。
2. **DescriptionIndex 纯静态工具标记 `nonisolated`**：`identity`/`country`/`languageCode`/`key`/`isPrefetchEligible`/`staleInterval` 为纯函数，标记 `nonisolated` 以便 `DescriptionTarget.key` 与 actor 内客户端调用，签名与契约一致。
3. **`country(for:language:)` 逐字复用 `AppDetailsStore.country` 规则**：满足「与 `AppDetailsStore.country` 完全一致」；有效店铺代码小写、无代码按语言回退、无效代码回退 `"us"`。

## 8. 遗留事项

1. **TASK-04 需更新测试与 UI 检查构建**：`test.sh` 与 `ui-review.sh` 的编译列表尚未包含新增的 `SearchEngine.swift`、`DescriptionIndex.swift`、`SearchUI.swift`；`Tests/UIReview.swift` 需要注入隔离的 `DescriptionIndex`/`DescriptionPrefetcher`（避免触碰真实用户数据）。按计划由 TASK-04 负责，本阶段未修改测试文件。
2. **环境 SDK 说明**：见 §6；若 CI/本机默认 `xcrun --show-sdk-path` 仍指向不匹配的 CommandLineTools SDK，需通过 `SDKROOT` 或工具链配置修正后执行 `build.sh` / `test.sh`。
3. **真实应用验收**：按 AGENTS.md，构建后需替换本地 `/Applications/AppNotes.app` 并在真实界面验证描述搜索、范围切换、进度补入、开关与中英文案（留待后续验收环节）。
