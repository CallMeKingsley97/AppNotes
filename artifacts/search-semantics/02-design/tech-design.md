---
task_id: SEARCH-20261231-001
stage: TASK-02
author: 架构师
date: 2026-12-31
run_mode: auto
---

# 技术方案：搜索语义方案（步骤 1–4）

## 1. 概述

### 1.1 背景与目标

AppNotes 现有搜索只匹配名称、文件名、Bundle ID 与备注（`AppEntry.matches`，`Sources/Components.swift:377`），App Store 描述仅在打开详情后缓存 24 小时，无法按用途描述搜索。

本次实现用户确认的步骤 1–4：

1. **SearchEngine**：纯 Swift 搜索核心（范围、规范化、多词 AND / 字段 OR、分层排序、描述摘要与高亮词）。
2. **DescriptionIndex**：独立的 App Store 描述持久化索引（与 24h 详情缓存解耦）+ 后台低优先级批量补齐（默认开启、设置可关、手动重试）。
3. **UI 接入**：`SearchField` 内嵌范围菜单；主列表 / 快捷搜索 / 分类编辑三处统一接入；结果行命中来源 + 高亮 + 描述摘要；空状态进度/失败/关闭引导；设置新增开关与收录状态。
4. **本地化、README 与验证**：中英 `Localizable.strings` 同步；README 更新；TASK-04 补离线测试；构建 + `zsh test.sh` + 替换本地 App 真实验收。

### 1.2 非目标（Out of Scope）

- 不做拼写纠错、模糊匹配、语义/向量搜索。
- 不索引最近更新、评价、内购、价格关注（`PriceViews.swift` 独立，不改）。
- 不修改 `notes.json`、`app-details.json`、`price-monitoring.json` 数据结构。
- 不新增服务端 / HTTP API（仅客户端调用 Apple 公开 lookup 接口），无 api-docs 产物。
- 不修改现有 `StoreListing` / `AppDetails` 模型字段。

### 1.3 名词解释

| 术语 | 含义 |
|------|------|
| 商店身份 identity | `track:<trackId>`（优先）或 `bundle:<bundleID>`（规范化后非空） |
| 描述记录 | `search-descriptions.json` 中按 `identity|country|language` 存储的原文 + 规范化文本 + 获取时间 |
| 当前语言 | `AppPreferences.language.resolvedIdentifier()`，取值 `zh-Hans` / `en` |
| 补齐目标 target | 有商店身份且（当前语言无记录 或 记录超过 30 天）的应用；系统应用/自身跳过 |

---

## 2. 现状与链路变更

### 2.1 现状

```mermaid
flowchart LR
    Q[query] --> M[AppEntry.matches]
    M --> V1[ManagerView.filtered]
    M --> V2[SearchOverlayView.results]
    M --> V3[CategoryAppsEditor.visibleApps]
    D[DetailView .task] --> S[AppDetailsStore.load]
    S --> F[AppStoreDetailsClient.fetch: lookup + 公开页面]
    S --> C[(app-details.json 24h TTL)]
```

- 三处调用点：
  - `Sources/Views.swift` `ManagerView.filtered` + `SidebarRow`
  - `Sources/OverlayViews.swift` `SearchOverlayView.results` + `ResultRow`
  - `Sources/CategoryViews.swift` `CategoryAppsEditor.visibleApps`
- `SearchField` 在 `Sources/Components.swift:246`；仅主列表与分类编辑使用，快捷搜索头部为自定义 `TextField`。
- `AppDetailsStore.load`（`Sources/AppDetails.swift:321`）为 `@MainActor`，成功结果按 `path|appStoreID|bundleID|country|language` 写入 `app-details.json`。
- 限速：`AppleRequestQueue` actor，按 host 串行约 6s 间隔、429 冷却持久化；公开 `data(from:session:)` 与 `static retryDate`。
- 偏好：`AppPreferences`（UserDefaults + `@Published` + `didChange` 通知）；`main.swift` 监听 `preferencesChanged`。
- 测试：`test.sh` 按目标逐个 `swiftc -swift-version 5` 编译指定 Sources 文件；`Tests/*.swift` 无 XCTest，用 `precondition`。

### 2.2 目标链路

```mermaid
flowchart TD
    subgraph 输入
      A1[ManagerView] --> E[SearchEngine.search]
      A2[SearchOverlayView] --> E
      A3[CategoryAppsEditor] --> E
    end
    DI[(DescriptionIndex<br/>search-descriptions.json)] -->|documents: 当前语言优先<br/>回退其它语言| E
    PREF[AppPreferences.searchDescriptionsEnabled] -->|false: 不附带描述| DI
    E --> R[SearchResult: 命中字段/高亮词/描述摘要]
    R --> UI[SidebarRow / ResultRow / 分类行 + 空状态]
    DET[AppDetailsStore.load 成功/缓存命中] -->|onDetailsFetched 回调| DI
    PF[DescriptionPrefetcher] -->|批量 lookup ≤10/批| NET[AppleRequestQueue → itunes lookup]
    NET --> PF -->|upsert| DI
    MAIN[main.swift: 启动扫描后/语言变化/重新开启] -->|schedule 延迟 4s| PF
    LIB[AppLibrary.apps 变化] --> MAIN
```

关键决策：

1. **索引与详情缓存解耦**：描述索引独立文件、不随 24h TTL 失效；存储预计算规范化文本，搜索只读本地索引，无网络按键请求。
2. **详情加载写入口采用回调注入**：`AppDetailsStore` 增加 `var onDetailsFetched: ((AppDetails) -> Void)?`，由 `main.swift` 绑定到 `DescriptionIndex.shared.upsert(details:)`。原因：`AppDetails.swift` 被 `test.sh` 现有多个测试目标直接编译，避免在它内部引用新类型导致既有测试目标编译失败，同时避免测试夹具写脏真实索引文件。
3. **后台补齐复用 `AppleRequestQueue` + iTunes lookup 批量**：只取 `description`，不抓公开页面；按 `(country, language)` 分组、trackId 每批 ≤10；无 trackId 但有 bundleID 的可用应用按 bundle 单独查询；`/System/`、`com.apple.*`、自身 bundle 跳过。
4. **范围/命中/摘要全部由 SearchEngine 计算**：UI 只负责展示，三处入口行为一致、可离线单测。

---

## 3. 方案设计

### 3.1 文件划分（TASK-03 并行白名单依据）

| 文件 | 类型 | 归属 PT | 说明 |
|------|------|---------|------|
| `Sources/SearchEngine.swift` | 新增 | PT-01 | 纯 Foundation：规范化/范围/匹配/排序/摘要/高亮区间 |
| `Sources/DescriptionIndex.swift` | 新增 | PT-02 | 描述索引存储 + `DescriptionPrefetcher` + lookup 客户端 |
| `Sources/SearchUI.swift` | 新增 | PT-03 | 范围菜单/高亮文本/结果副标题/空状态组件 |
| `Sources/Components.swift` | 修改 | PT-03 | `SearchField` 内嵌范围菜单 |
| `Sources/Views.swift` | 修改 | PT-04 | 主列表接入引擎、范围重置、行高亮/摘要、空状态 |
| `Sources/OverlayViews.swift` | 修改 | PT-04 | 快捷搜索接入、范围重置、`ResultRow` |
| `Sources/CategoryViews.swift` | 修改 | PT-04 | 分类编辑接入、范围重置、行呈现 |
| `Sources/Preferences.swift` | 修改 | PT-05 | 新增 `searchDescriptionsEnabled`（默认 true） |
| `Sources/SettingsView.swift` | 修改 | PT-05 | 设置卡片：开关 + 收录状态 + 重试 |
| `Sources/AppDetails.swift` | 修改 | PT-05 | `onDetailsFetched` 回调（缓存命中 + 新获取成功） |
| `Sources/main.swift` | 修改 | PT-05 | 绑定回调、注册启动/语言/库变化触发、退出 flush/cancel |
| `Resources/zh-Hans.lproj/Localizable.strings` | 修改 | PT-06 | 中英文案 |
| `Resources/en.lproj/Localizable.strings` | 修改 | PT-06 | 中英文案 |
| `README.md` | 修改 | PT-06 | 功能/交互/数据隐私 |

> 测试文件、`test.sh`、`ui-review.sh`、`Tests/UIReview.swift` 不属于 TASK-03 白名单，由 TASK-04 统一补充（见 §7）。

### 3.2 跨文件接口契约（冻结，各 PT 必须严格一致）

#### 3.2.1 `Sources/SearchEngine.swift`（PT-01 定义）

```swift
import Foundation

enum SearchScope: String, CaseIterable, Identifiable, Sendable {
    case all, name, note, description
    var id: Self { self }
    var titleKey: String { "search.scope.\(rawValue)" }   // search.scope.all / .name / .note / .description
}

enum SearchMatchField: String, Hashable, Sendable {
    case name, identifier, note, description
}

struct SearchResult: Identifiable, Equatable, Sendable {
    let app: AppEntry
    let matchedFields: Set<SearchMatchField>   // 空 query 时为空
    let terms: [String]                        // 原始查询词（保留大小写/全半角，去掉首尾空白）
    let nameMatchedTerms: [String]
    let noteMatchedTerms: [String]
    let descriptionMatchedTerms: [String]
    let descriptionSnippet: String?            // 描述命中且未命中备注时的上下文摘要；否则 nil
    var id: String { app.id }
    var matchedName: Bool { matchedFields.contains(.name) }
    var matchedNote: Bool { matchedFields.contains(.note) }
    var matchedDescription: Bool { matchedFields.contains(.description) }
}

struct SearchDocument: Sendable {
    let app: AppEntry
    let note: String
    let description: String?
    let normalizedDescription: String?
    init(app: AppEntry, note: String, description: String? = nil, normalizedDescription: String? = nil)
}

enum SearchEngine {
    static let snippetContextRadius = 25          // 命中词前后各约 25 个字符

    static func normalize(_ text: String) -> String
    static func queryTokens(_ query: String) -> [String]
    static func normalizedQuery(_ tokens: [String]) -> String   // normalize(tokens.joined(separator: " "))
    static func highlightRanges(in text: String, terms: [String]) -> [Range<String.Index>]
    static func snippet(for description: String, terms: [String], radius: Int = 25) -> String?

    /// query 去除首尾空白为空 → 返回全部文档按名称本地化排序（忽略 scope）；
    /// 非空 → 按 scope 过滤、所有词 AND / 字段 OR、分层排序；limit 在排序后截断。
    static func search(_ documents: [SearchDocument], query: String, scope: SearchScope, limit: Int? = nil) -> [SearchResult]
}
```

约定细节：

- `normalize`：`precomposedStringWithCompatibilityMapping`（NFKC 折叠全半角）→ `folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))` → 折叠所有连续空白/换行（含全角空格）为单个空格并 trim。
- `queryTokens`：按 `Character.isWhitespace`（含 U+3000）拆分，去空，按规范化结果去重，保留首次出现的原始词。
- `scope` 允许字段：`.all` = name+identifier+note+description；`.name` = name+identifier；`.note` = note；`.description` = description。
- 匹配：每个规范化词必须至少命中一个允许字段；命中字段为并集。
- 分层排序（tier）：
  - 0：命中 name 且 `nameNorm == queryNorm || nameNorm.hasPrefix(queryNorm)`
  - 1：命中 name（包含）
  - 2：命中 note
  - 3：命中 description
  - 4：仅命中 identifier（fileName / bundleID）
  - 同 tier 按 `app.name.localizedCaseInsensitiveCompare`，仍相同按 `app.id` 升序。
- 摘要：仅当 `matchedDescription && !matchedNote` 时计算（scope 为 description 时也成立）；在空白折叠后的原文中找最早命中的词（大小写/变音/全半角不敏感），前后各取最多 `snippetContextRadius` 个字符，截断侧加 `…`。
- 高亮：`highlightRanges` 对原文用 `[.caseInsensitive, .diacriticInsensitive, .widthInsensitive]`（locale `en_US_POSIX`）查找全部词的出现区间，排序并合并重叠。
- 空 query 返回的 `SearchResult`：`matchedFields = []`，`terms = []`，各 `*MatchedTerms = []`，`descriptionSnippet = nil`。

#### 3.2.2 `Sources/DescriptionIndex.swift`（PT-02 定义）

```swift
import Foundation

struct DescriptionRecord: Codable, Equatable, Sendable {
    let identity: String       // "track:<id>" 或 "bundle:<bundleID>"
    let trackId: Int64?
    let bundleID: String?
    let country: String
    let language: String       // "zh-Hans" / "en"
    let text: String           // 描述原文（trim 后）
    let normalizedText: String // SearchEngine.normalize(text) 预计算
    let fetchedAt: Date
}

struct DescriptionCoverage: Equatable, Sendable {
    let covered: Int           // 有当前语言记录（任意国家）的可用应用数
    let total: Int             // 有商店身份的可补齐应用数
}

struct DescriptionTarget: Equatable, Sendable {
    let identity: String
    let appStoreID: Int64?
    let bundleID: String?
    let country: String
    let language: String
    var key: String { DescriptionIndex.key(identity: identity, country: country, language: language) }
}

@MainActor
final class DescriptionIndex: ObservableObject {
    static let shared = DescriptionIndex()
    static let staleInterval: TimeInterval = 30 * 86_400

    @Published private(set) var records: [String: DescriptionRecord] = [:]
    @Published private(set) var revision: Int = 0

    init(directory: URL? = nil, now: @escaping () -> Date = Date.init)

    // 纯静态工具
    static func identity(for app: AppEntry) -> String?
    static func identity(trackId: Int64?, bundleID: String?) -> String?
    static func country(for app: AppEntry, language: String) -> String   // 规则同 AppDetailsStore.country
    static func languageCode(for language: String) -> String            // zh-Hans → "zh_cn"，其它 → "en_us"
    static func key(identity: String, country: String, language: String) -> String // "identity|country|language"
    static func isPrefetchEligible(_ app: AppEntry) -> Bool

    // 查询（当前语言优先 → 同语言其它地区 → 其它语言，取 fetchedAt 最新）
    func description(for app: AppEntry, language: String) -> DescriptionRecord?
    func document(for app: AppEntry, note: String, language: String, includeDescriptions: Bool) -> SearchDocument
    func documents(for apps: [AppEntry], note: (AppEntry) -> String, language: String,
                   includeDescriptions: Bool) -> [SearchDocument]
    func coverage(for apps: [AppEntry], language: String) -> DescriptionCoverage
    func pendingTargets(for apps: [AppEntry], language: String, now: Date) -> [DescriptionTarget]

    // 写入
    @discardableResult
    func upsert(identity: String, trackId: Int64?, bundleID: String?, country: String, language: String,
                description: String, fetchedAt: Date) -> Bool
    @discardableResult
    func upsert(app: AppEntry, country: String, language: String, description: String, fetchedAt: Date = Date()) -> Bool
    @discardableResult
    func upsert(details: AppDetails) -> Bool
    func flush()
}

struct DescriptionLookupHit: Equatable, Sendable {
    let trackId: Int64
    let bundleId: String?
    let kind: String?
    let description: String?
}

protocol DescriptionLookupLoading: Sendable {
    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit]
    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit?
}

actor AppStoreDescriptionClient: DescriptionLookupLoading {
    init(session: URLSession? = nil, queue: AppleRequestQueue = .shared)
    func fetchBatch(ids: [Int64], country: String, language: String) async throws -> [DescriptionLookupHit]
    func fetchBundle(bundleID: String, country: String, language: String) async throws -> DescriptionLookupHit?
}

struct DescriptionPrefetchStatus: Equatable, Sendable {
    var isRunning = false
    var completed = 0
    var total = 0
    var succeeded = 0
    var failed = 0
    var lastErrorKey: String?      // search.index.error.rate / .network / .failed
    var lastFinishedAt: Date?
}

@MainActor
final class DescriptionPrefetcher: ObservableObject {
    static let shared = DescriptionPrefetcher(
        index: .shared, preferences: .shared, client: AppStoreDescriptionClient(),
        appsProvider: { AppLibrary.shared.apps }, now: Date.init)

    @Published private(set) var status = DescriptionPrefetchStatus()

    init(index: DescriptionIndex, preferences: AppPreferences, client: any DescriptionLookupLoading,
         appsProvider: @escaping () -> [AppEntry], now: @escaping () -> Date = Date.init)

    func schedule(delay: TimeInterval = 4)  // 防抖延迟触发自动补齐（低优先级）
    func retry()                            // 手动重试：清失败记录并立即补齐
    func setEnabled(_ enabled: Bool)        // false: 取消延迟/在途任务并清失败；true: 清失败并 schedule()
    func cancel()
    func resetFailures()
}
```

`DescriptionIndex` 约定：

- 文件：默认目录 `~/Library/Application Support/AppNotes/`，文件名 `search-descriptions.json`，JSON 顶层 `{ "schemaVersion": 1, "records": { key: DescriptionRecord } }`；`JSONEncoder`/`Decoder` 默认日期策略（与 `app-details.json` 一致）；串行 `DispatchQueue(label: "AppNotes.description-index")` 异步 `.atomic` 写入；`flush()` 同步落盘。
- `identity`：`appStoreID` 存在且 > 0 → `"track:<id>"`；否则 `bundleID` 非空（trim）→ `"bundle:<bundleID>"`；否则 nil。`identity(trackId:bundleID:)` 同规则。
- `country`：`app.storefrontCountryCode` 小写且为 2 位 ASCII 字母则用之，否则 `language == "zh-Hans" ? "cn" : "us"`（与 `AppDetailsStore.country` 完全一致）。
- `isPrefetchEligible`：有 `identity`，且 `app.origin != .manual` 时跳过 `path.hasPrefix("/System/")`、`bundleID.hasPrefix("com.apple.")`、`bundleID == Bundle.main.bundleIdentifier`；manual 导入应用有身份即纳入。用于 `coverage` 与 `pendingTargets`。
- `description(for:language:)`：先精确 `key(identity, country(for:language), language)`；无则同 identity + 同 language 任意 country 取 `fetchedAt` 最新；再无则同 identity 任意 language（优先同 country，其次最新）。回退记录直接用于搜索（原文 + 预计算规范化文本）。
- `pendingTargets`：对 `isPrefetchEligible` 应用计算 identity/country/language 目标；若 `key(identity,country,language)` 无记录或 `now - fetchedAt >= staleInterval` 则纳入；按 `target.key` 去重；返回顺序稳定（按 country、language、identity 排序）。
- `upsert`：`description` trim 后为空 / identity 为空 / `normalizedText` 为空 → 返回 false 不写入；否则写入 key 对应记录、`revision += 1`、异步保存，返回 true。`upsert(details:)` 使用 `details.listing.trackId` / `bundleId` / `details.country` / `details.language` / `details.fetchAt`（`details.fetchedAt`）与 `details.listing.description`。
- `document(s)`：`includeDescriptions == false` → 不附带 description；为 true 时取 `description(for:language:)` 记录，把 `text` 与 `normalizedText` 填入 `SearchDocument`。

`DescriptionPrefetcher` 约定：

- `schedule(delay:)`：取消已有待触发任务，创建 `Task(priority: .utility)` 睡眠 `delay` 秒后调用内部 `startAutoPass()`；`startAutoPass` 每次重新读取 `preferences.searchDescriptionsEnabled`、`appsProvider()`、当前语言。
- `retry()`：`preferences.searchDescriptionsEnabled == false` 时直接返回；清空 `failedKeys`；若正在运行则置 `needsAnotherPass = true`，否则立即 `startPass()`。
- `setEnabled(false)`：取消延迟任务与在途 `runTask`；清空 `failedKeys` 与 `needsAnotherPass`；`status` 停止为 `isRunning = false`、`completed = 0`、`total = 0`、`lastErrorKey = nil`（不清已有 `records`）。
- `setEnabled(true)`：清失败记录并 `schedule(delay: 4)`。
- 自动补齐一轮：`targets = index.pendingTargets(apps, language, now).filter { !failedKeys.contains($0.key) }`；`status = (isRunning: !targets.isEmpty, completed: 0, total: targets.count, succeeded: 0, failed: 0, lastErrorKey: nil, lastFinishedAt: 旧值)`；按 `"country|language"` 分组；组内 `appStoreID > 0` 的按 10 个一批调用 `fetchBatch(ids:country:language:)`；`appStoreID == nil` 且有 bundleID 的逐个 `fetchBundle`；每组/每批后回到主线程更新 `status`（`completed` 按目标数递增，成功 `succeeded`，失败 `failed` 并写入 `failedKeys`）。
- 成功条件：命中 trackId 一致；`kind` 为空或为 `"mac-software"` / `"software"`；目标有 bundleID 且命中带 bundleId 时需相等；`description` trim 非空；`upsert(...)` 成功。否则记失败。
- 错误映射：`AppleRequestError.rateLimited` 或 HTTP 429 → `"search.index.error.rate"` 并终止本轮剩余批次（避免继续打限流接口）；`URLError`（非 `.cancelled`）→ `"search.index.error.network"`；其它 → `"search.index.error.failed"`。任务取消 / `URLError.cancelled` 不计失败并停止本轮。
- 本轮结束：`isRunning = false`、`lastFinishedAt = now()`；若 `needsAnotherPass` 则清零并 `schedule(delay: 1)`。
- `AppStoreDescriptionClient`：`URLSessionConfiguration.ephemeral`，请求超时 18s / 资源 30s，`User-Agent` 含 `AppNotes/\(AppVersion.current) (macOS; Search descriptions)`；`fetchBatch` URL：`https://itunes.apple.com/lookup?id=<ids 逗号拼接>&country=<country>&lang=<zh_cn|en_us>`；`fetchBundle` URL：`https://itunes.apple.com/lookup?bundleId=<bundle>&entity=macSoftware&country=<country>&lang=<lang>`。经 `AppleRequestQueue.shared.data(from:session:)`；HTTP 429 抛 `AppleRequestError.rateLimited(AppleRequestQueue.retryDate(Retry-After, now: Date()))`；非 2xx 或数据 > 5MB 抛 `DescriptionLookupError.invalidResponse`；用 `LookupResponse { results: [StoreListing] }` 解码；`fetchBatch` 仅返回请求 id 集合内的结果；`fetchBundle` 仅接受 `kind == "mac-software"` 或 `"software"` 且 `bundleId == bundleID` 的结果。定义 `enum DescriptionLookupError: Error { case invalidResponse }`。

#### 3.2.3 `Sources/SearchUI.swift` + `Sources/Components.swift`（PT-03 定义）

```swift
// SearchUI.swift（import SwiftUI）
struct SearchScopeMenu: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Binding var scope: SearchScope
    @ObservedObject var index: DescriptionIndex
    @ObservedObject var prefetcher: DescriptionPrefetcher
    init(scope: Binding<SearchScope>, index: DescriptionIndex, prefetcher: DescriptionPrefetcher)
}

struct HighlightedText: View {
    init(_ text: String, terms: [String], font: Font = .system(size: 13),
         color: Color = .primary, highlightColor: Color = AppSurface.accent)
}

struct DescriptionSnippetLabel: View {
    init(snippet: String, terms: [String], font: Font = .caption, lineLimit: Int = 1)
    // 前置胶囊标签 preferences.text("search.source.description") + 高亮摘要
}

struct SearchResultSubtitle: View {
    @EnvironmentObject private var preferences: AppPreferences
    init(result: SearchResult, note: String, suggestion: AppSuggestion? = nil,
         font: Font = .caption, lineLimit: Int = 1)
}

struct SearchEmptyStateView: View {
    @EnvironmentObject private var preferences: AppPreferences
    init(scope: SearchScope, apps: [AppEntry], index: DescriptionIndex,
         prefetcher: DescriptionPrefetcher, compact: Bool, onResetScope: @escaping () -> Void)
}

enum SearchResultPresentation {
    static func matchSources(for result: SearchResult, preferences: AppPreferences) -> String
}
```

`SearchField`（`Components.swift`，PT-03 修改）新签名：

```swift
struct SearchField: View {
    @EnvironmentObject private var preferences: AppPreferences
    @Binding var text: String
    let prompt: String
    @Binding var scope: SearchScope
    @ObservedObject var index: DescriptionIndex
    @ObservedObject var prefetcher: DescriptionPrefetcher
}
```

布局：`HStack(spacing: 7) { 放大镜; TextField; SearchScopeMenu(scope:index:prefetcher:); 清除按钮(非空时) }`；保持现有 `fieldChrome(focused:)`；`AppEntry.matches` 保留不删（避免无谓改动）。

`SearchScopeMenu`：

- 标签：当前范围 `preferences.text(scope.titleKey)` + 下箭头；`scope == .all` 用次级色 + `AppSurface.pill`；其它范围用 `AppSurface.accent` + semibold + `AppSurface.accent.opacity(0.14)` 胶囊底（可见强调态）。`.menuStyle(.borderlessButton).fixedSize()`；`.accessibilityLabel(preferences.text("search.scope.menu"))`。
- 菜单内容：`ForEach(SearchScope.allCases)` 用 `Toggle(preferences.text(option.titleKey), isOn: Binding(get: { scope == option }, set: { if $0 { scope = option } }))` 实现原生勾选；`Divider()`；状态 `Text(statusText)`；当 `preferences.searchDescriptionsEnabled && !prefetcher.status.isRunning` 时 `Button(preferences.text("search.index.retry")) { prefetcher.retry() }`。
- `statusText` 优先级：关闭 → `search.index.disabled`；运行中 → `search.index.progress(completed, total)`；`lastErrorKey` → 该 key；`failed > 0` → `search.index.failed`；否则 `search.index.idle(index.records.count)`。

`HighlightedText`：调用 `SearchEngine.highlightRanges(in:terms:)` 把文本切成段，用 `Text` 拼接；命中段 `.font(font.weight(.semibold))` + `highlightColor`，普通段 `font` + `color`；空 terms/无命中直接普通段。

`SearchResultSubtitle` 规则：

1. 若 `result.matchedDescription && !result.matchedNote && result.descriptionSnippet != nil` → `DescriptionSnippetLabel(snippet:terms:result.descriptionMatchedTerms, font:, lineLimit:)`。
2. 否则若 `note.isEmpty` → 普通 `Text(suggestion?.text ?? preferences.text("detail.noNote"))`（保留现有副标题，不在此情况高亮）。
3. 否则 → `HighlightedText(note, terms: result.matchedNote ? result.noteMatchedTerms : [], font:, color: .secondary)` 限制 `lineLimit`。

`SearchEmptyStateView`（仅在“查询非空且当前无结果”时由三处入口使用；全部使用 `EmptyState` / `Button(style: AppActionStyle())` / `ProgressView`）：

- `language = preferences.language.resolvedIdentifier()`，`coverage = index.coverage(for: apps, language: language)`，`status = prefetcher.status`，`desc = preferences.searchDescriptionsEnabled`。
- 分支顺序：
  1. `desc && (scope == .all || scope == .description) && status.isRunning`：`EmptyState(symbol: "arrow.down.circle", title: preferences.text("search.index.progress", status.completed, status.total), message: preferences.text("search.index.fetching.help"), compact:)` + `ProgressView(value: completed, total: max(total,1))`（宽 ≤ 220）。
  2. `desc && (scope == .all || scope == .description) && (status.lastErrorKey != nil || status.failed > 0)`：`EmptyState(title: search.index.failed, message: preferences.text(status.lastErrorKey ?? "search.index.error.failed"))` + 重试按钮（`prefetcher.retry()`）+（`scope != .all` 时）`search.scope.switchAll` 按钮。
  3. `desc && (scope == .all || scope == .description) && coverage.covered < coverage.total`：`EmptyState(title: search.index.notice, message: search.index.notice.help)` + `search.index.fetch` 按钮（`prefetcher.retry()`）+（`scope != .all` 时）切换全部按钮。
  4. `!desc && (scope == .all || scope == .description)`：`EmptyState(title: search.noResults, message: search.noResults.descriptionOff)` +（`scope != .all` 时）切换全部按钮。
  5. `scope != .all`：`EmptyState(title: search.noResults.scope, message: search.noResults.scope.help)` + 切换全部按钮（`onResetScope()`）。
  6. 否则：`EmptyState(title: search.noResults, message: search.tryAgain, compact:)`。
- 切换全部按钮文案 `search.scope.switchAll`，动作 `onResetScope()`（父视图把 `scope = .all`）。

`SearchResultPresentation.matchSources`：按 name → note → description → identifier 顺序取 `search.match.*` 文案，用 `search.match.separator` 拼接；空返回 `""`。

#### 3.2.4 三处入口（PT-04 修改）

共同约定：

- 各自 `@State private var scope: SearchScope = .all`；`@ObservedObject var descriptionIndex: DescriptionIndex = .shared`；`@ObservedObject var descriptionPrefetcher: DescriptionPrefetcher = .shared`（保留默认值以便现有调用/测试编译）。
- 文档构造：`descriptionIndex.documents(for: apps, note: { store.note(for: $0.path) }, language: preferences.language.resolvedIdentifier(), includeDescriptions: preferences.searchDescriptionsEnabled)`。
- 结果：`SearchEngine.search(docs, query: query, scope: scope, limit: ...)`。
- 范围重置：查询 trim 为空时 `scope = .all`；分类/筛选切换时 `scope = .all`；快捷搜索 `focusSession` 变化（重开）时 `scope = .all`。

`Views.swift`（ManagerView + SidebarRow）：

- `filtered` 改为 `[SearchResult]`：先按当前筛选/分类筛出 `allowed: [AppEntry]`，再构造 docs 并 `SearchEngine.search(docs, query: query, scope: scope)`；query 为空时引擎返回全部按名称排序，与原行为一致。列表 `ForEach(filtered)` 用 `result.id`/`result.app`；计数用 `filtered.count`；`reconcileSelection` 用 `filtered.contains { $0.app.id == selection }` / `filtered.first?.app.id`。
- 新增 `.onChange(of: descriptionIndex.revision) { _, _ in reconcileSelection() }`；`filter` 变化时 `scope = .all`（与 `query = ""` 一起）；`query` 变化时若 trim 为空置 `scope = .all`；保留其余 onChange。
- `SearchField(text: $query, prompt: preferences.text("search.placeholder"), scope: $scope, index: descriptionIndex, prefetcher: descriptionPrefetcher)`。
- `listEmptyState`：`!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty` 分支改为 `SearchEmptyStateView(scope: scope, apps: library.apps, index: descriptionIndex, prefetcher: descriptionPrefetcher, compact: true, onResetScope: { scope = .all })`；其余空状态不变。
- `SidebarRow` 增加 `var result: SearchResult? = nil`：名称用 `HighlightedText(app.name, terms: result?.matchedName == true ? result!.nameMatchedTerms : [], font: .system(size: 13, weight: .medium))`（无 result 时保持原 `Text`）；副标题在 result 存在时用 `SearchResultSubtitle(result: result, note: note, suggestion: suggestion, font: .caption, lineLimit: 1)`（无 result 保持原 `Text`）；行尾 `note.text` 图标不变；保留 `.help(app.name)`、`.accessibilityElement(children: .combine)`，加 `.accessibilityValue(SearchResultPresentation.matchSources(for: result, preferences: preferences))`（result 为 nil 传 `""`）。注意包装 `if let result` 构建分支，避免强制解包风格，若采用可选链则 `terms:` 传空数组。

`OverlayViews.swift`（SearchOverlayView + ResultRow）：

- `results` 改为 `[SearchResult]`：`term` 为空 → docs 按名称排序后过滤首条备注非空（即 `docs.filter { !$0.note.isEmpty }` 经 `SearchEngine.search(docs, query: "", scope: .all)` 后 filter）并 `prefix(40)`；非空 → `SearchEngine.search(docs, query: term, scope: scope, limit: 40)`。
- 头部 HStack 在 `TextField` 与关闭按钮之间插入 `SearchScopeMenu(scope: $scope, index: descriptionIndex, prefetcher: descriptionPrefetcher)`。
- 重置：`.onAppear` 与 `.onChange(of: focusSession)` 置 `scope = .all`；`.onChange(of: query)` 若 trim 为空置 `scope = .all`（同时保留 `highlighted = 0`）；`.onChange(of: results.map(\.id))` 保留。
- 空状态：查询为空保留现有 `EmptyState(search.empty / search.empty.help)`；查询非空改用 `SearchEmptyStateView(scope: scope, apps: library.apps, index: descriptionIndex, prefetcher: descriptionPrefetcher, compact: false, onResetScope: { scope = .all })` 撑满剩余空间。
- `ResultRow` 增加 `var result: SearchResult? = nil`（放在 `note` 之后、`isHighlighted` 之前）：名称用 `HighlightedText`；副标题用 `SearchResultSubtitle(result: note: suggestion: nil, font: .caption, lineLimit: 1)`；保留 hover/选中/返回图标/`accessibilityElement(children: .combine)`，加 `.accessibilityValue(...matchSources...)`。调用处传 `result: result`。

`CategoryViews.swift`（CategoryAppsEditor）：

- `visibleApps` 改为 `visibleResults: [SearchResult]`：docs 由 `descriptionIndex.documents(for: library.apps, note: { _ in "" }, language:, includeDescriptions: preferences.searchDescriptionsEnabled)` 生成；query 空 → `SearchEngine.search(docs, query: "", scope: .all)`；非空 → 按 scope 搜索。
- 新增 `@State private var scope: SearchScope = .all`；query 变化 trim 为空 → `scope = .all`；`.onAppear { scope = .all }`。
- `SearchField(text: $query, prompt: preferences.text("category.search"), scope: $scope, index: descriptionIndex, prefetcher: descriptionPrefetcher)`。
- 列表 `ForEach(visibleResults)`：`app = result.app`；第一行 `HighlightedText(app.name, terms: result.matchedName ? result.nameMatchedTerms : [], font: .callout.weight(.medium))`；第二行若 `result.matchedDescription && !result.matchedNote` 且有 `descriptionSnippet` → `DescriptionSnippetLabel(snippet:terms:result.descriptionMatchedTerms, font:.caption, lineLimit:1)`，否则保留 `Text(app.path)`（`.caption` `.secondary` `.lineLimit(1)` `.truncationMode(.middle)`）；保留 `help(app.path)`、`accessibilityLabel(app.name)`、`accessibilityIdentifier`，追加 `.accessibilityValue(matchSources)`。
- 空状态 overlay：query trim 非空 → `SearchEmptyStateView(scope: scope, apps: library.apps, index: descriptionIndex, prefetcher: descriptionPrefetcher, compact: true, onResetScope: { scope = .all })`；query 为空且无应用保留原 `EmptyState(search.noResults, category.searchHelp, compact: true)`。

#### 3.2.5 `Preferences.swift` / `SettingsView.swift` / `AppDetails.swift` / `main.swift`（PT-05）

- `AppPreferences` 新增：
  ```swift
  @Published var searchDescriptionsEnabled: Bool {
      didSet { persist(searchDescriptionsEnabled, forKey: "searchDescriptionsEnabled") }
  }
  ```
  `init` 中：`searchDescriptionsEnabled = defaults.object(forKey: "searchDescriptionsEnabled") as? Bool ?? true`（缺省为 true；不能使用 `bool(forKey:)`）。保留 `persist` 现有逻辑（写 UserDefaults + 发 `didChange`）。
- `SettingsView` 新增注入属性（带默认值）：`@ObservedObject var descriptionIndex: DescriptionIndex = .shared`、`@ObservedObject var descriptionPrefetcher: DescriptionPrefetcher = .shared`、`@ObservedObject var library: AppLibrary = .shared`。在「语言」卡片之后或「快捷访问」之前新增 `DetailCard`：
  - 标题 `Label(preferences.text("settings.search"), systemImage: "magnifyingglass").font(.headline)`。
  - `Toggle(isOn: $preferences.searchDescriptionsEnabled)`：主标题 `settings.search.description`，副说明 `settings.search.description.help`（`.caption` `.secondary`）；`.toggleStyle(.switch)`。
  - 状态区：`language = preferences.language.resolvedIdentifier()`；`coverage = descriptionIndex.coverage(for: library.apps, language: language)`；若 `descriptionPrefetcher.status.isRunning` → `ProgressView`（小号）+ `Text(settings.search.progress = preferences.text("search.index.progress", completed, total))`；否则 `Text(preferences.text("settings.search.status", coverage.covered, coverage.total))`；若有 `lastErrorKey` 追加错误文案（`.caption` `.secondary`）；右侧/下方在 `preferences.searchDescriptionsEnabled && !isRunning` 时显示 `Button(preferences.text("search.index.retry")) { descriptionPrefetcher.retry() }`（`AppActionStyle()`）。
- `AppDetailsStore` 新增：`var onDetailsFetched: ((AppDetails) -> Void)?`（不限访问级别，内部默认 nil）。在 `load(app:language:force:)` 中：
  - 方法开头计算 key 后：若 `records[key]` 存在且含描述，调用 `self.onDetailsFetched?(cached)`（缓存命中补录）。
  - 新获取成功 `guard details.listing.matches(app)` 后、检查 `details.page == nil` 之前：调用 `self.onDetailsFetched?(details)`（含 page 获取失败但有 listing 的情形）。
  - 仅在对象内调用回调，不引入新类型依赖；不修改 `app-details.json` 结构。
- `main.swift`：
  - `import Combine`，`private var cancellables = Set<AnyCancellable>()`、`private var lastSearchLanguage: String = ""`、`private var lastSearchDescriptionsEnabled: Bool = true`。
  - `applicationDidFinishLaunching`（`library.refresh()` 之后）：绑定 `AppDetailsStore.shared.onDetailsFetched = { details in DescriptionIndex.shared.upsert(details: details) }`；记录 `lastSearchLanguage = preferences.language.resolvedIdentifier()`、`lastSearchDescriptionsEnabled = preferences.searchDescriptionsEnabled`；订阅 `library.$apps.dropFirst().sink { _ in Task { @MainActor in DescriptionPrefetcher.shared.schedule() } }.store(in: &cancellables)`（AppLibrary 在扫描完成时发布 apps，从而“启动扫描完成后延迟触发”）。
  - `preferencesChanged()`：计算当前 language 与 enabled；language 变化时更新 `lastSearchLanguage` 并 `DescriptionPrefetcher.shared.schedule()`；enabled 变化时更新 `lastSearchDescriptionsEnabled` 并 `DescriptionPrefetcher.shared.setEnabled(enabled)`。
  - `applicationWillTerminate`：`DescriptionPrefetcher.shared.cancel()`、`DescriptionIndex.shared.flush()`（置于现有 flush 旁）。
  - 不新增菜单项；`validateMenuItem` 等保持不变。

### 3.3 核心算法伪代码（SearchEngine）

```text
normalize(text):
  nfkc = text.precomposedStringWithCompatibilityMapping
  folded = nfkc.folding([.caseInsensitive, .diacriticInsensitive, .widthInsensitive], en_US_POSIX)
  return foldWhitespace(folded)   // 连续 whitespace/newline/U+3000 → 单空格，trim

queryTokens(query):
  raw = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  seen = Set<String>(); result = []
  for token in raw:
    key = normalize(token)
    if !key.isEmpty && seen.insert(key).inserted { result.append(token) }
  return result   // 保留原始 token 供高亮

search(documents, query, scope, limit):
  tokens = queryTokens(query)
  if tokens.isEmpty:
    return documents.sorted(by localizedName, id).map(SearchResult.empty).prefix(limit)
  normTokens = tokens.map(normalize)
  queryNorm = normTokens.joined(separator: " ")
  allowed = fields(for: scope)
  scored = []
  for doc in documents:
    nameNorm = normalize(doc.app.name)
    fileNorm = normalize(doc.app.fileName)
    bundleNorm = normalize(doc.app.bundleID ?? "")
    noteNorm = normalize(doc.note)
    descNorm = doc.normalizedDescription ?? normalize(doc.description ?? "")
    fields = Set(); nameTerms = []; noteTerms = []; descTerms = []
    for (token, norm) in zip(tokens, normTokens):
      var matched = false
      if allowed.contains(.name) && nameNorm.contains(norm) { fields.insert(.name); nameTerms.append(token); matched = true }
      if allowed.contains(.identifier) && (fileNorm.contains(norm) || bundleNorm.contains(norm)) { fields.insert(.identifier); matched = true }
      if allowed.contains(.note) && noteNorm.contains(norm) { fields.insert(.note); noteTerms.append(token); matched = true }
      if allowed.contains(.description) && descNorm.contains(norm) { fields.insert(.description); descTerms.append(token); matched = true }
      if !matched { continue next doc }
    tier = fields.contains(.name)
             ? ((nameNorm == queryNorm || nameNorm.hasPrefix(queryNorm)) ? 0 : 1)
             : fields.contains(.note) ? 2
             : fields.contains(.description) ? 3 : 4
    snippet = (fields.contains(.description) && !fields.contains(.note))
              ? snippet(doc.description ?? "", descTerms) : nil
    scored.append((tier, app.name, app.id, SearchResult(...)))
  sort scored by (tier asc, localizedCaseInsensitiveCompare(name), id)
  return sorted.prefix(limit)

snippet(description, terms):
  collapsed = foldWhitespace(description)
  hit = earliest range among terms using [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
  if hit == nil: return nil
  start = collapsed.index(hit.lowerBound, offsetBy: -radius, limitedBy: startIndex) ?? startIndex
  end   = collapsed.index(hit.upperBound, offsetBy: +radius, limitedBy: endIndex) ?? endIndex
  return (start > startIndex ? "…" : "") + collapsed[start..<end] + (end < endIndex ? "…" : "")
```

### 3.4 持久化与数据兼容

- 新增 `~/Library/Application Support/AppNotes/search-descriptions.json`：`{ "schemaVersion": 1, "records": { "track:123|cn|zh-Hans": { identity, trackId, bundleID, country, language, text, normalizedText, fetchedAt } } }`。
- 不修改 `notes.json` / `app-details.json` / `price-monitoring.json` / UserDefaults 既有键。
- 加载失败（文件缺失/损坏）→ 以空记录启动，不崩溃；下一次写入覆盖为合法 JSON。
- 删除旧 App 不影响索引（按 identity 存储，允许离线回退使用）；不主动清理孤儿记录（占用小，避免误删跨语言缓存）。

### 3.5 UI 交互规格汇总

- 范围菜单处处一致，默认 `.all`；“非全部”为强调态；菜单底部显示状态 + 重试入口（开启且空闲时）。
- 重置规则：清空查询（手动 x 或删空文本）→ `.all`；切换分类/筛选 → `.all`；重开快捷搜索（`focusSession` 变化）→ `.all`；首次打开面板/编辑页默认 `.all`。
- 结果行：
  - 名称命中 → 名称高亮（semibold + accent）。
  - 备注命中 → 副标题显示备注并高亮备注关键词（即使描述也命中，优先备注）。
  - 描述命中且备注未命中 → 副标题前缀胶囊「描述」+ 摘要（高亮描述关键词），覆盖原备注/建议占位。
  - 仅名称命中（或未命中任何文本）→ 保持现有副标题（备注/建议/“添加一条备注…”）。
  - VoiceOver：行合并 + `accessibilityValue` 读出“匹配名称/备注/描述/标识”；摘要胶囊文字可读。
- 空状态：见 §3.2.3 分支；描述到达时 `DescriptionIndex.revision`/`records` 触发视图刷新并实时补入结果；主列表 `reconcileSelection` 保持选中项有效。
- 设置：开关默认开启；说明本机缓存与联网行为；展示“已收录 x / y 个应用的描述”、运行进度、失败提示与重试；关闭后不再请求且描述不参与搜索；重新开启后自动 `schedule` 补齐。

### 3.6 本地化键表（PT-06 必须与各 PT 代码引用完全一致）

新增键（中英同步，占位符一致）：

| Key | zh-Hans | en |
|-----|---------|-----|
| `search.scope.all` | 全部 | All |
| `search.scope.name` | 名称 | Name |
| `search.scope.note` | 备注 | Note |
| `search.scope.description` | 描述 | Description |
| `search.scope.menu` | 搜索范围 | Search scope |
| `search.source.description` | 描述 | Description |
| `search.match.name` | 匹配名称 | Matches name |
| `search.match.identifier` | 匹配标识 | Matches identifier |
| `search.match.note` | 匹配备注 | Matches note |
| `search.match.description` | 匹配描述 | Matches description |
| `search.match.separator` | 、 | `, ` |
| `search.index.disabled` | 描述搜索已关闭 | Description search is off |
| `search.index.progress` | 正在获取商店描述 %ld/%ld… | Fetching store descriptions %ld/%ld… |
| `search.index.idle` | 已缓存 %ld 条描述 | %ld descriptions cached |
| `search.index.failed` | 部分描述获取失败 | Some descriptions couldn’t be fetched |
| `search.index.retry` | 重试获取描述 | Retry Descriptions |
| `search.index.notice` | 尚未获取全部商店描述 | Some store descriptions haven’t been fetched yet |
| `search.index.notice.help` | 获取后即可按描述搜索；名称和备注仍可正常搜索。 | Fetch them to search by description. Name and note search keep working. |
| `search.index.fetch` | 获取商店描述 | Fetch Store Descriptions |
| `search.index.fetching.help` | 描述到达后会实时出现在结果中。 | Results appear as descriptions arrive. |
| `search.index.error.rate` | 商店暂时限制请求，稍后重试。 | The store is limiting requests. Try again later. |
| `search.index.error.network` | 无法连接 App Store，已保留已有描述。 | Couldn’t reach the App Store. Saved descriptions are kept. |
| `search.index.error.failed` | 部分描述获取失败，可稍后重试。 | Some descriptions couldn’t be fetched. Try again later. |
| `search.noResults.scope` | 当前范围没有结果 | No Results in This Scope |
| `search.noResults.scope.help` | 试试切换到「全部」，或检查搜索词。 | Try All, or check your search terms. |
| `search.scope.switchAll` | 搜索全部范围 | Search All |
| `search.noResults.descriptionOff` | 描述搜索已关闭，可在设置中开启。 | Description search is off. You can enable it in Settings. |
| `settings.search` | 搜索 | Search |
| `settings.search.description` | 搜索 App Store 描述 | Search App Store descriptions |
| `settings.search.description.help` | 在后台按地区与语言批量获取已安装应用的 App Store 描述，仅保存在本机，用于搜索与摘要；关闭后不发起描述请求，描述也不参与搜索。 | Fetches App Store descriptions for installed apps in the background by region and language, kept on this Mac for search and snippets. When off, no description requests are made and descriptions aren’t searched. |
| `settings.search.status` | 已收录 %ld / %ld 个应用的描述 | %ld of %ld apps have descriptions |
| `settings.search.progress` | 正在获取商店描述 %ld/%ld… | Fetching store descriptions %ld/%ld… |

修改现有键：

| Key | zh-Hans（新） | en（新） |
|-----|---------------|----------|
| `menu.search` | 搜索应用 | Search Apps |
| `search.placeholder` | 搜索应用、备注或描述 | Search apps, notes, or descriptions |
| `search.tryAgain` | 试试其他应用名称，或备注、描述中的关键词。 | Try a different app name or a word from your notes or descriptions. |
| `search.empty.help` | 输入应用名称、备注或描述中的关键词。 | Search by app name, or words from your notes and descriptions. |
| `settings.shortcut` | 随时搜索应用 | Search apps from anywhere |
| `category.search` | 搜索应用、备注或描述 | Search apps, notes, or descriptions |
| `category.searchHelp` | 试试其他关键词，或清除搜索查看全部应用。 | Try another word, or clear the search to see all apps. |

> `PreferencesTests` 会校验中英 key 集合一致与 `%ld/%d/@` 占位一致；新增键必须同时写入两个文件并保持占位一致。

---

## 4. 变更点清单（文件级）

| 文件 | 变更点 |
|------|--------|
| `Sources/SearchEngine.swift`（新） | `SearchScope` / `SearchMatchField` / `SearchResult` / `SearchDocument` / `SearchEngine`（normalize、queryTokens、highlightRanges、snippet、search） |
| `Sources/DescriptionIndex.swift`（新） | `DescriptionRecord` / `DescriptionCoverage` / `DescriptionTarget` / `DescriptionIndex` / `DescriptionLookupHit` / `DescriptionLookupLoading` / `AppStoreDescriptionClient` / `DescriptionPrefetchStatus` / `DescriptionPrefetcher` |
| `Sources/SearchUI.swift`（新） | `SearchScopeMenu` / `HighlightedText` / `DescriptionSnippetLabel` / `SearchResultSubtitle` / `SearchEmptyStateView` / `SearchResultPresentation` |
| `Sources/Components.swift` | `SearchField` 增加 `scope`/`index`/`prefetcher` 参数并内嵌 `SearchScopeMenu` |
| `Sources/Views.swift` | `ManagerView.filtered`/空状态/范围重置/索引刷新收敛；`SidebarRow` 支持 `SearchResult` 呈现与无障碍值 |
| `Sources/OverlayViews.swift` | `SearchOverlayView` 引擎/范围/空状态/重开重置；`ResultRow` 支持命中呈现 |
| `Sources/CategoryViews.swift` | `CategoryAppsEditor` 引擎/范围/行高亮/描述摘要/空状态 |
| `Sources/Preferences.swift` | `searchDescriptionsEnabled`（默认 true） |
| `Sources/SettingsView.swift` | 搜索设置卡片（开关、收录状态、进度、错误、重试） |
| `Sources/AppDetails.swift` | `AppDetailsStore.onDetailsFetched` 回调（缓存命中 + 新获取成功） |
| `Sources/main.swift` | 绑定回调；库变化/语言变化/开关变化触发；退出 cancel + flush |
| `Resources/zh-Hans.lproj/Localizable.strings` | 新增/修改键（§3.6） |
| `Resources/en.lproj/Localizable.strings` | 新增/修改键（§3.6） |
| `README.md` | 功能列表、搜索交互说明、数据与隐私（新增 `search-descriptions.json`、后台请求与关闭方式） |

---

## 5. 错误与失败处理

| 场景 | 处理 |
|------|------|
| lookup 网络失败 / DNS / 超时 | 批次目标记失败并写入 `failedKeys`；`lastErrorKey = search.index.error.network/failed`；保留旧描述；本轮不再重试；UI 显示失败 + 重试按钮 |
| 429 / `AppleRequestError.rateLimited` | `lastErrorKey = search.index.error.rate`；终止本轮剩余请求，避免扩大限流；冷却由 `AppleRequestQueue` 持久化；手动重试可再试 |
| 部分 ID 无结果 / 描述为空 | 该目标记失败（`failedKeys`），不计入 `lastErrorKey`（仅 `status.failed > 0`）；保留已有记录 |
| 任务取消（关闭开关/退出/重新安排） | 取消延迟与在途任务；不计失败；不改变已有索引；`URLRequest` 通过 Task 取消中断 |
| 无商店身份 / 系统应用 / 自身 | 不生成 target，跳过；不影响名称/备注搜索 |
| 索引文件损坏 | 启动为空索引，不崩溃；下一次 upsert 覆盖写为合法 JSON |
| 查询为空 | 引擎返回全部文档按名称排序，不参与范围过滤；保持各入口现有行为（主列表全量、快捷搜索仅有备注、分类编辑全量） |
| 描述搜索关闭 | 不触发任何请求（`setEnabled(false)` 取消任务；自动/手动入口均 guard）；`documents` 不附带描述；范围「全部/描述」仅匹配名称/备注/标识；空状态提示在设置中开启 |
| 当前语言无描述 | `description(for:language:)` 回退同身份其它语言/地区记录参与搜索与摘要；后台仍会为该语言生成 target 补齐 |
| 详情页刷新失败 | `AppDetailsStore` 原逻辑保留；`onDetailsFetched` 仅在缓存命中或新获取 listing 校验通过后调用 |

---

## 6. 性能与并发

- **目标**：300 应用规模单次输入计算 < 16ms（Typical Mac，arm64）。
- 措施：
  - 描述规范化文本随索引持久化（`normalizedText`），按键搜索不重复规范化长描述；`SearchDocument.normalizedDescription` 直接复用。
  - 每次按键仅规范化查询词 1 次 + 每个应用名称/备注（短文本）；描述匹配为 `String.contains` 的线性扫描（300 条描述预规范化文本约数百 KB，< 5ms 量级）。
  - 搜索在主线程同步执行（无网络、无磁盘）；索引变化才触发视图重算；`DescriptionIndex.records` 仅在 `upsert`/加载时发布，后台按批（≤10）更新状态，避免逐条刷新抖动。
  - 若实测超 16ms 的降级策略：将 `normalizedDescription` 查询结果按 `(revision, query)` 缓存于引擎调用侧，或只对名称/备注命中与否先做快速路径；本方案不预先引入缓存复杂度。
- 并发：
  - Swift 5 模式、无严格并发；`AppDetailsStore` / `DescriptionIndex` / `DescriptionPrefetcher` 与 SwiftUI 视图均 `@MainActor`；`AppStoreDescriptionClient` 为 `actor`；`AppleRequestQueue` 为 actor，按 host 串行约 6s 间隔并处理取消/429。
  - `DescriptionIndex` 写盘在专用串行队列异步 `.atomic`，`flush()` 退出时同步写盘。
  - 后台任务使用 `Task(priority: .utility)`；批量等待期间不阻塞主线程；`runTask` 取消由 `setEnabled(false)`/`cancel()`/退出触发。
  - 语言切换：`preferencesChanged` 检测语言变化后重新 `schedule()`；`failedKeys` 按 `identity|country|language` 键控，新语言不受旧语言失败影响。

---

## 7. 测试策略（TASK-04 负责，TASK-03 不写测试）

- 沿用 `Tests/*.swift` + `swiftc -swift-version 5` + `precondition` 体系；TASK-04 新增测试（如 `Tests/SearchEngineTests.swift`、`Tests/DescriptionIndexTests.swift`），并更新 `test.sh` 编译列表（加入 `Sources/SearchEngine.swift`、`Sources/DescriptionIndex.swift` 及 `AppDetailsTests` 所需依赖）与 `ui-review.sh`/`Tests/UIReview.swift`（加入新 Sources 文件，注入隔离 `DescriptionIndex`/`DescriptionPrefetcher`，避免触碰真实用户数据）。
- 建议覆盖：
  - `normalize`/`queryTokens`：大小写、变音、全半角、空白/换行/全角空格、中文子串、去重。
  - 多词 AND 跨字段 OR；四范围过滤；排序五档 + 同档本地化名称；空查询；`limit`。
  - `snippet`：命中词前后窗口、首尾省略号、空白折叠、无命中返回 nil；`highlightRanges` 多词/重叠/大小写变音全半角。
  - `DescriptionIndex`：key 构造（trackId/bundleID、地区、语言）、当前语言优先与跨语言回退、持久化往返与损坏文件容错、`coverage`/`pendingTargets`（缺失、30 天过期、跳过系统/无身份）、`upsert` 空描述拒绝、`upsert(details:)`。
  - `DescriptionPrefetcher`：用 mock `DescriptionLookupLoading` 验证按 (country, language) 分组、每批 ≤10、bundle 单独查询、失败保留旧记录不重复重试、手动 retry 清失败、关闭开关不发请求并取消、429 中止本轮；`now` 注入验证 30 天刷新。
  - `AppDetailsStore`：成功/缓存命中触发 `onDetailsFetched`；失败不触发。
  - `PreferencesTests`：`searchDescriptionsEnabled` 默认 true、持久化、中英 key/占位校验。
- 真实应用验收（AGENTS.md）：`./build.sh` → `zsh test.sh` → 替换 `/Applications/AppNotes.app`（保留用户数据）→ 启动新版本，在真实界面验证按描述搜索（如 `OCR`）、范围切换与重置、进度补入、失败/重试、设置开关与中英文案。

---

## 8. 风险与取舍

| 风险/取舍 | 说明 | 应对 |
|-----------|------|------|
| 后台联网行为 | 默认开启会按 `(country, language)` 批量请求 iTunes lookup；300 应用约 30 批 × ~6s ≈ 3 分钟 | 低优先级、延迟 4s 启动、每批 ≤10、`AppleRequestQueue` 限速、设置可关闭；README/设置说明 |
| 描述命中噪音 | 长描述易出现泛词命中 | 排序分层（名称→备注→描述→标识）+ 范围收窄 + 空状态引导切换；摘要展示上下文 |
| 地区覆盖 | `country` 跟随安装收据/语言默认（同 `AppDetailsStore.country`）；某地区商店无该应用时无法补齐 | 记录失败并保留旧数据；回退同身份已缓存语言/地区；不阻塞搜索；后续可按需加地区回退 |
| 异步到达导致列表/选中项跳动 | 描述陆续 upsert 触发重算 | 主列表 `onChange(revision)` 调 `reconcileSelection()`；`SearchEngine` 排序稳定；按批发布状态减少刷新 |
| 测试夹具写脏用户数据 | `AppDetailsStore` 测试使用临时目录 | 采用 `onDetailsFetched` 回调由 `main.swift` 绑定，而非在 AppDetails 内直写 `DescriptionIndex.shared`；TASK-04 在 UIReview 注入隔离实例 |
| 现有测试目标编译受影响 | `AppDetails.swift`/`Preferences.swift` 被 test.sh 直接编译 | 两个文件仅增加不依赖新类型的字段/回调/Bool 属性；新类型仅在新建文件中定义；TASK-04 再扩展测试 |
| 中文/英文文案与占位不一致 | 新增 30+ 键 | §3.6 冻结键名与文案；`PreferencesTests` 自动校验 key 集合与占位符一致 |
| 性能超标 | 300 应用描述较大时规范化/扫描耗时 | 预计算 `normalizedText` 持久化；若仍超 16ms，按 §6 降级增加查询缓存 |

---

## 9. 关键决策记录

1. 采用独立 `search-descriptions.json` 而非复用 `app-details.json`：24h TTL 与搜索索引生命周期不同，且详情按 path 建键会随安装路径/手动导入重复。
2. 详情页写索引采用 `onDetailsFetched` 回调注入，避免 `AppDetails.swift` 依赖新类型、避免既有离线测试污染真实索引。
3. `SearchScope`/`SearchResult` 等全部放进纯 Foundation 的 `SearchEngine.swift`，便于离线单测与三处入口复用；UI 共享组件集中 `SearchUI.swift`。
4. 后台补齐按 `(country, language)` 分组、trackId 批量 ≤10，bundle-only 单独查询；不抓公开商店页面（描述来自 lookup `description` 字段）。
5. 关闭开关立即取消延迟/在途任务且搜索不附带描述；重新开启后延迟补齐。
