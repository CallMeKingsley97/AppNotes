---
task_id: UPDATE-20270101-001
stage: TASK-02
author: 架构师
date: 2027-01-02
run_mode: auto
---

# 技术方案：为应用增加下载 / 更新按钮

## 1. 概述

### 1.1 背景与目标

AppNotes 当前列出本机应用并展示来源分类、备注、App Store 资料与价格关注，但没有「下载 / 更新」动作：用户看到一个应用有新版本时，需要自行打开 App Store、终端执行 Homebrew 或去官网下载。本方案基于已确认的需求报告实现：

1. **来源判定与优先级**：手动导入 → 系统应用 → App Store → Homebrew → 内置自动更新（Sparkle）→ 官网下载；命中即停止。
2. **Homebrew 精确映射与安全更新**：通过 `/opt/homebrew/Caskroom/<token>/<version>/<App>.app` 符号链接精确映射应用与 cask token；使用固定可执行文件 + 参数数组的 `Process` 执行 `brew upgrade --cask <token>`，不经过 shell、无字符串拼接；单飞、输出上限、超时、非交互、失败分类、权限提示、完成后重新扫描应用库并刷新状态、执行前反降级比较。
3. **更新可用性检测与缓存**：后台异步检测 App Store（复用 `AppleRequestQueue`）、Homebrew（cask 元数据 + 实际 bundle 版本比较）、Sparkle appcast（XML 解析 + 系统版本/渠道/预发布过滤），独立缓存文件 `update-checks.json`（6 小时 TTL）；检查失败静默保留已有结果；官网应用不显示「可更新」标识。
4. **官网解析**：Homebrew cask `homepage` → Sparkle appcast `<link>` / `SUFeedURL` 主机推导（过滤 raw 内容、CDN、Pages 等非官网域名）→ 系统浏览器搜索「应用名 + 官网」兜底；只打开 `http` / `https` / App Store 链接。
5. **UI 接入**：列表行（`SidebarRow`）低调显示「可更新」提示并保留备注图标；详情页操作区（靠近「打开应用」）按来源显示下载 / 更新按钮、帮助说明与 Homebrew 状态反馈（进行中 / 成功 / 已最新 / 需要权限 / 失败 + 可复制终端命令）。
6. **本地化、README 与可测试性**：中英文案同步；README 更新；所有解析与状态逻辑通过纯函数 + 依赖注入协议实现，支持离线测试（TASK-04 补充测试，不在本阶段写测试）。

### 1.2 非目标（Out of Scope）

- 不在 AppNotes 内下载、验签、替换 Sparkle 应用；不修改 Sparkle 自动更新配置。
- 不支持 Electron / Squirrel 等自研更新器的直接更新；不通过 AppleScript / 辅助功能模拟点击其他应用。
- 不实现 App Store 自动安装、Homebrew 安装 / 卸载、应用卸载或回滚。
- 不处理 macOS 系统更新；不新增设置项或菜单项。
- 不在 GUI 内输入或保存管理员密码；需要权限时提示到终端执行命令。
- 不修改 `notes.json`、`custom-categories.json`、`price-monitoring.json`、`app-details.json`、`search-descriptions.json` 或 UserDefaults 既有键。
- 不新增第三方依赖（仅 Foundation / SwiftUI / AppKit）。
- 本项目无对外 HTTP API，不产生 `api-docs.md`。

### 1.3 名词解释

| 术语 | 含义 |
|------|------|
| 来源（UpdateSource） | 单个应用最终采用的更新渠道：`system` / `manual` / `appStore` / `homebrew` / `sparkle`（内置更新）/ `website` |
| Caskroom 映射 | `<prefix>/Caskroom/<token>/<version>/<App>.app` 符号链接解析到 `/Applications/<App>.app` 的精确映射（token、Caskroom 版本、真实 app 路径） |
| cask token | Homebrew cask 标识（如 `jordanbaird-ice`），仅接受 `^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$` |
| Sparkle appcast | RSS XML 更新源，`item/enclosure` 携带 `sparkle:version`、`sparkle:shortVersionString`、`sparkle:minimumSystemVersion`、`sparkle:channel` 等 |
| 可更新 | 已确认「最新版本 > 已安装版本」时才为 true；官网应用无可靠版本源时恒为 false |
| 单飞 | 同一时间只允许一个 Homebrew 升级进程；升级进行中再次触发直接返回 |
| 反降级 | 执行 `brew upgrade` 前用实际 bundle 版本与 cask 最新版本比较，实际版本已不低于最新版本时不执行升级 |

---

## 2. 现状与链路变更

### 2.1 现状

```mermaid
flowchart LR
    S[AppScanner.scan] --> L[AppLibrary.apps]
    L --> V[ManagerView / SidebarRow]
    L --> D[DetailView header]
    D --> H[openButton + headerActions]
    D --> DS[AppDetailsStore -> AppStoreDetailsClient]
    DS --> Q[AppleRequestQueue]
    F[Fetcher.swift DescriptionFetcher] --> BREW[brew list/info --cask 按文件名兜底]
    F --> Q
```

- `Sources/Models.swift`：`AppEntry`（`path/name/bundleID/version/appStoreID/storefrontCountryCode/origin`）、`AppCategory.of`、`AppLibrary`（扫描/刷新/发布）。`AppEntry.storeCountryCode` 已校验并回退 `"us"`。
- `Sources/AppleRequestQueue.swift`：按 host 串行的 actor，默认 6s 间隔、429 冷却持久化；`AppDetails` 与 `DescriptionIndex` 复用。
- `Sources/AppDetails.swift`：`StoreListing.storeURL(country:language:)`、`AppDetailsStore`（24h 缓存、按 `path|appStoreID|bundleID|country|language` 建键，仅打开详情时加载）；`URL.web` 校验 http/https。
- `Sources/DetailView.swift`：`header` 内 `ViewThatFits { openButton + headerActions }`，`headerActions` 有价格关注、App Store / 查看商店链接、Finder/移除导入；无更新动作。
- `Sources/Views.swift`：`SidebarRow`（主列表、筛选、搜索结果共用）尾部只有备注图标；行点击选中由 `List(selection:)` 与 `.tag(result.id)` 实现。
- `Sources/Components.swift`：`AppActionStyle`、`IconButtonStyle`、`AppSurface`、`Motion`、`CopyButton`（定义于 `DetailView.swift`）。
- `Sources/main.swift`：`applicationDidFinishLaunching` 订阅 `library.$apps` 触发后台任务；`applicationWillTerminate` 调用各 store `flush()`；`preferencesChanged` 处理外观/语言/搜索设置。
- `Tests/` + `test.sh` + `ui-review.sh`：`swiftc -swift-version 5` 直接编译指定 Sources 文件；`UIReview` 用固定 Sources 列表构造 `ManagerView` / `DetailView`。
- 本机调研：Homebrew 7.0.25 位于 `/opt/homebrew/bin/brew`；`brew list --cask` 可用；`brew list --cask --versions` 可能因 untrusted tap 报错；`brew info --cask --json=v2` 全量约 5s/20MB 且跳过 untrusted tap；`brew info --cask --json=v2 <token>` 约 0.3s；`brew outdated --cask --json=v2` 约 0.3s（`auto_updates` cask 可能不在列表中）；`/opt/homebrew/Caskroom/<token>/<version>/<App>.app` 为指向 `/Applications/<App>.app` 的符号链接；约 28 个应用带 `SUFeedURL`，部分指向 `raw.githubusercontent.com` / `*.github.io`。

### 2.2 目标链路

```mermaid
flowchart TD
    subgraph 本地解析[本地来源解析（后台、无网络）]
      A[AppEntry] --> R[UpdateSourceResolver.resolve]
      C[HomebrewCaskScanner.scan Caskroom] --> R
      M[SparkleMetadata.read Info.plist / Sparkle.framework] --> R
      R --> SRC[UpdateSource: manual/system/appStore/homebrew/sparkle/website]
    end
    SRC --> ST[UpdateStore.states]
    ST --> UB[UpdateBadgeView -> SidebarRow]
    ST --> UA[AppUpdateActionsView + UpdateStatusView -> DetailView]
    ST --> CK{后台检测 refresh}
    CK -->|App Store 批量 lookup| Q[AppleRequestQueue]
    CK -->|Homebrew caskInfo / outdated| HB[HomebrewClient]
    CK -->|Sparkle appcast 抓取解析| SP[SparkleFeedClient + SparkleAppcastParser]
    CK --> CACHE[(update-checks.json 6h)]
    UA -->|Homebrew 更新| HB
    HB -->|brew upgrade --cask token| P[Process 参数数组]
    P -->|成功| LIB[AppLibrary.refresh -> 重新扫描版本]
    LIB --> CK
```

### 2.3 关键决策

1. **来源解析保持纯函数 + 本地元数据读取**：`UpdateSourceResolver` 只接收 `AppEntry`、`HomebrewCaskMapping?`、`SparkleMetadata`，不访问网络，离线可测；优先级严格按需求顺序，系统判断在 App Store 之前，Homebrew 在 Sparkle 之前，手动导入最高。
2. **Homebrew 映射优先读 Caskroom 文件系统符号链接**：不依赖 `brew list --versions`（本机实测可能因 untrusted tap 失败）或文件名兜底；映射结果精确到 token 与真实 app 路径，且离线可用。cask 最新版本 / homepage 通过 `brew info --cask --json=v2 <token>` 获取，失败时回退 `brew outdated --cask --json=v2`。
3. **更新检测与 UI/缓存解耦**：`UpdateStore` 是唯一 `@MainActor` 状态中心，持有 `states`、`activeHomebrewPath` 与缓存记录；网络/进程客户端为 actor / protocol，便于离线注入 stub。缓存写入独立文件 `update-checks.json`，不碰用户数据文件。
4. **检测与更新都后台执行、失败静默**：检测任务 `Task(priority: .utility)`，防抖 5s（应用库变化后触发）；单次失败仅保留旧结果，不弹窗、不覆盖已有 `latestVersion/updateAvailable`；App Store 请求复用 `AppleRequestQueue` 并按国家每批 ≤10 个 ID。
5. **Homebrew 执行安全边界**：固定可执行路径候选 `/opt/homebrew/bin/brew`、`/usr/local/bin/brew`；`Process.arguments` 数组，绝不调用 `/bin/sh`；token 正则校验且必须来自本机 Caskroom 映射；`stdin` 置空设备 + `NONINTERACTIVE=1`；stdout/stderr 读取带上限并在超限时终止进程；超时终止；反降级比较在进程启动前完成；全局单飞。
6. **UI 组件独立成文件**：`UpdateUI.swift` 承载 `UpdateBadgeView` / `AppUpdateActionsView` / `UpdateStatusView`，`Views.swift` 与 `DetailView.swift` 仅做小范围接线，减少对现有布局与无障碍语义的影响。
7. **保持既有测试源码集兼容**：新增代码全部落在新文件；修改的存量文件（`Views.swift`/`DetailView.swift`/`main.swift`）只引用新类型，不改动既有测试编译目标依赖的文件（`Preferences.swift`、`AppDetails.swift`、`Models.swift` 等）。TASK-04 负责把新 Sources 加入 `test.sh` 新测试目标与 `ui-review.sh` 源码列表。

---

## 3. 方案设计

### 3.1 来源判定与优先级

判定输入：`app: AppEntry`、`cask: HomebrewCaskMapping?`（来自 Caskroom 扫描，按真实路径匹配）、`sparkle: SparkleMetadata`（读取 bundle `Info.plist` 与 `Contents/Frameworks/Sparkle.framework`）。按顺序命中即返回：

| 顺序 | 条件 | 来源 (`UpdateSource`) | 列表「可更新」 | 详情操作区按钮 |
|------|------|------------------------|----------------|----------------|
| 1 | `app.origin == .manual` | `.manual(appStoreID: app.appStoreID, country: app.storeCountryCode)` | 否 | 「前往 App Store 下载」→ 打开商店页 |
| 2 | `path.hasPrefix("/System/")` 或 `bundleID.hasPrefix("com.apple.")` 或自身 bundleID | `.system` | 否 | 不显示 |
| 3 | `app.appStoreID != nil` | `.appStore(appStoreID:, country: app.storeCountryCode)` | lookup 版本 > 已安装版本 | 「前往 App Store 更新」→ 打开商店页 |
| 4 | `cask != nil` | `.homebrew(cask)` | 实际 bundle 版本 < cask 最新版本 | 「通过 Homebrew 更新」→ 执行安全升级 + 状态反馈 |
| 5 | `sparkle.isBuiltInUpdater`（`SUFeedURL` 或 `SUPublicEDKey` 或 `Sparkle.framework`） | `.builtInUpdate(feedURL: sparkle.feedURL)` | appcast 最新兼容版本 > 已安装版本 | 「前往官网更新 / 搜索官网」→ 打开官网 / 下载页或搜索兜底 |
| 6 | 其余 | `.website` | 否（无可靠版本源） | 「前往官网下载 / 搜索官网」→ 官网或搜索兜底 |

补充规则：

- 同时是 Homebrew cask 且带 Sparkle feed 的应用（如 Ice、Maccy）按顺序归 Homebrew，动作是 `brew upgrade --cask`，并执行反降级比较。
- 官网解析顺序（`WebsiteResolver.resolve`）：Homebrew cask `homepage` → Sparkle appcast channel `<link>` → 由 `SUFeedURL` 推导 host 根地址（过滤非官网域名）→ `nil`（UI 使用搜索兜底）。对 Homebrew 来源，homepage 仅记录在状态中，不替代 Homebrew 更新动作。
- 搜索兜底：`https://www.bing.com/search?q=<应用名> 官网`（`URLComponents` 编码；仅打开浏览器，不在应用内发请求）。
- 允许打开的链接：`http` / `https` 且 host 非空（`UpdateURL.web`），或 `UpdateDestination.appStoreURL` 生成的标准 App Store 链接；其它 scheme 一律拒绝。

### 3.2 文件划分（TASK-03 并行白名单依据）

| 文件 | 类型 | 归属 PT | 说明 |
|------|------|---------|------|
| `Sources/UpdateVersion.swift` | 新增 | PT-01 | `UpdateVersion` 版本比较、`UpdateURL` URL / 官网域名过滤、`UpdateDestination` 目标 URL 生成（仅 Foundation） |
| `Sources/SparkleAppcast.swift` | 新增 | PT-01 | `SparkleItem` / `SparkleAppcast` / `SparkleAppcastParser`（XMLParser 解析与筛选，仅 Foundation） |
| `Sources/UpdateSourceResolver.swift` | 新增 | PT-01 | `SparkleMetadata`、`UpdateSourceKind`、`UpdateSource`、`UpdateSourceResolver`、`WebsiteResolver` |
| `Sources/HomebrewClient.swift` | 新增 | PT-02 | `HomebrewCaskMapping`、`HomebrewCaskScanner`、`HomebrewExecResult`、`HomebrewProcessRunning`、`ProcessHomebrewRunner`、`HomebrewClient`、`HomebrewCaskInfo`、`HomebrewOutdatedCask`、`HomebrewUpgradeOutcome` |
| `Sources/UpdateNetwork.swift` | 新增 | PT-03 | `UpdateNetworkError`、`AppStoreUpdateLookingUp` / `AppStoreUpdateClient`（复用 `AppleRequestQueue`）、`SparkleFeedFetching` / `SparkleFeedClient` |
| `Sources/UpdateStore.swift` | 新增 | PT-04 | `HomebrewFailureReason`、`HomebrewUpdatePhase`、`AppUpdateState`、`UpdateCacheRecord`、`UpdateStore`（来源发布、检测、缓存、Homebrew 升级状态机） |
| `Sources/UpdateUI.swift` | 新增 | PT-05 | `UpdateBadgeView`、`AppUpdateActionsView`、`UpdateStatusView` |
| `Sources/Views.swift` | 修改 | PT-05 | `ManagerView` 注入 `UpdateStore`；`SidebarRow` 新增 `update` 参数并显示提示；`DetailView` 调用传入 `updateStore` |
| `Sources/DetailView.swift` | 修改 | PT-05 | 新增 `updateStore` 属性；头部的操作行加入 `AppUpdateActionsView`，下方加入 `UpdateStatusView` |
| `Sources/main.swift` | 修改 | PT-06 | 应用库发布后调度 `UpdateStore.scheduleCheck()`；退出时 `cancel()` + `flush()` |
| `Resources/zh-Hans.lproj/Localizable.strings` | 修改 | PT-06 | 新增更新相关文案（§3.7） |
| `Resources/en.lproj/Localizable.strings` | 修改 | PT-06 | 与中文同步（§3.7） |
| `README.md` | 修改 | PT-06 | 功能、交互、数据与隐私说明 |

> 测试文件、`test.sh`、`ui-review.sh`、`Tests/UIReview.swift` 不属于 TASK-03 白名单，由 TASK-04 负责（见 §7）。本次无 HTTP API，无需 api-docs PT。

### 3.3 跨文件接口契约（冻结，各 PT 必须严格一致）

#### 3.3.1 `Sources/UpdateVersion.swift`（PT-01）

```swift
import Foundation

enum UpdateVersion {
    /// 语义化比较：忽略前导 v、构建元数据（+ 之后）与逗号后的 build 号（如 cask "1.2.3,456" 取 1.2.3）。
    /// 按 "." 分段比较前导数字；缺失段视为 0；预发布后缀（-beta.1 等）小于同号正式版。
    /// 无法解析出任何数字时返回 .orderedSame（保守：不视为更新）。
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult

    /// candidate 非空且 compare(candidate, installed) == .orderedDescending；installed 为空按 "0"。
    static func isNewer(_ candidate: String?, than installed: String?) -> Bool
}

enum UpdateURL {
    static func web(string: String?) -> URL?        // scheme ∈ {http, https} 且 host 非空
    static func web(url: URL?) -> URL?
    static func officialWeb(string: String?) -> URL? // web + isOfficialHost
    static func officialWeb(url: URL?) -> URL?
    static func hostRoot(of url: URL) -> URL?        // https://<host>/
    static func isOfficialHost(_ host: String) -> Bool
    // 域名过滤：小写后拒绝空 host、无 "."、localhost，以及等于或子域匹配以下后缀：
    // raw.githubusercontent.com, githubusercontent.com, github.io, gitlab.io, pages.dev,
    // netlify.app, vercel.app, cloudfront.net, amazonaws.com, googleapis.com, azureedge.net,
    // fastly.net, jsdelivr.net, sourceforge.net, bitbucket.io, codeberg.page,
    // firebaseapp.com, web.app, supabase.co
}

enum UpdateDestination {
    /// https://apps.apple.com/<country>/app/id<id>?l=<zh-Hans-CN|en-US>&platform=mac
    /// country：小写 2 位 ASCII 字母否则 "us"；language == "zh-Hans" → zh-Hans-CN，其它 → en-US
    static func appStoreURL(appStoreID: Int64, country: String, language: String) -> URL
    /// https://www.bing.com/search?q=<appName> 官网（URLComponents.queryItems 编码；失败回退 https://www.bing.com/）
    static func searchURL(appName: String) -> URL
    /// homepage 经 UpdateURL.web 校验后返回，否则 searchURL(appName:)
    static func websiteURL(homepage: URL?, appName: String) -> URL
}
```

版本比较细则（`UpdateVersion.compare`）：

1. `trim` → 小写 → 去掉前导 `v`；去掉 `+` 及之后内容；截断第一个 `,` 及之后内容。
2. 按第一个 `-` 拆出 core 与 prerelease（如 `1.0.0-beta.1` → core `1.0.0`，pre `beta.1`）。
3. core 按 `.` 拆分；每段取前导数字（`01` → 1，`1a` → 1）；非数字且无前导数字的段视为 0；不足段补 0；逐段整数比较。
4. core 相等时：均无 prerelease → `.orderedSame`；一方有 prerelease → 有 prerelease 的一方较小；都有则按 `.` 拆分标识符比较（均为数字按整数；数字 < 非数字；非数字按字典序；前缀短者较小）。
5. 双方都解析不出任何数字：`.orderedSame`。

#### 3.3.2 `Sources/SparkleAppcast.swift`（PT-01）

```swift
import Foundation

struct SparkleItem: Equatable, Sendable {
    let shortVersion: String?          // sparkle:shortVersionString（显示版本）
    let buildVersion: String?          // sparkle:version（构建号，兼容旧 appcast）
    let downloadURL: URL?              // 非 delta（无 sparkle:deltaFrom）enclosure 的 url，且通过 UpdateURL.web
    let minimumSystemVersion: String?  // sparkle:minimumSystemVersion
    let channel: String?               // sparkle:channel（item 子元素或 enclosure 属性）
    let link: URL?                     // item <link>（UpdateURL.web）
    let publishedAt: String?           // <pubDate>
    var displayVersion: String? { shortVersion ?? buildVersion }
}

struct SparkleAppcast: Equatable, Sendable {
    let items: [SparkleItem]           // 全部解析到的 item
    let channelLink: URL?              // channel 级 <link>（UpdateURL.web）
    let latest: SparkleItem?           // 通过系统版本/渠道/预发布过滤后的最高版本 item
}

enum SparkleAppcastParser {
    /// 解析失败（XML 非法/根不是 rss/channel）返回 nil；合法但无可用 item 返回 Appcast(latest: nil)。
    /// 解析使用 XMLParser，shouldResolveExternalEntities = false；data 预期已由调用方限制 ≤ 2MB。
    static func parse(data: Data,
                      currentOSVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
                      channel: String? = nil) -> SparkleAppcast?
}
```

解析与筛选规则：

- 遍历 `<item>`：收集 `<title>`、`<link>`、`<pubDate>`、`<sparkle:minimumSystemVersion>`、`<sparkle:channel>` 子元素文本，以及 `<enclosure>` 属性 `url`、`sparkle:version`、`sparkle:shortVersionString`、`sparkle:channel`、`sparkle:deltaFrom`、`sparkle:os`；解析器 `shouldProcessNamespaces = false`（属性名保留 `sparkle:` 前缀，同时兼容无前缀的 `version` / `shortVersionString`）。
- 只有包含至少一个版本字段（`sparkle:shortVersionString` 或 `sparkle:version`）的 item 进入候选；`downloadURL` 取第一个带 `url` 且无 `sparkle:deltaFrom` 的 enclosure（仅 delta 的 item 仍保留版本信息，`downloadURL = nil`）。
- `sparkle:os` 存在且不为 `macos` 的 item 跳过。
- 系统兼容：`minimumSystemVersion` 为空，或 `UpdateVersion.compare("\(os.major).\(os.minor).\(os.patch)", min) != .orderedAscending`。
- 渠道：目标 `channel` 为空（稳定通道）时，跳过带非空 `channel` 的 item；目标 `channel` 非空时，仅接受 `item.channel == nil || item.channel == channel`。
- 预发布：目标 `channel` 为空时，跳过 `displayVersion` 含预发布标记（不区分大小写：`alpha` / `beta` / `rc` / `dev` / `preview` / `nightly` / `canary`）的 item。
- `latest`：在所有合格候选中以 `UpdateVersion.compare(displayVersion)` 取最大；相等时取靠后出现的 item（更晚发布）。`channelLink` 取 channel 级（非 item 内）第一个 `<link>`。

#### 3.3.3 `Sources/UpdateSourceResolver.swift`（PT-01）

```swift
import Foundation

struct SparkleMetadata: Equatable, Sendable {
    let feedURL: URL?              // Info.plist SUFeedURL，经 UpdateURL.web(string:)
    let publicKey: String?         // SUPublicEDKey，trim 后非空
    let hasSparkleFramework: Bool  // <bundlePath>/Contents/Frameworks/Sparkle.framework 存在
    var isBuiltInUpdater: Bool { feedURL != nil || publicKey != nil || hasSparkleFramework }
    static func read(bundlePath: String) -> SparkleMetadata
}

enum UpdateSourceKind: String, Codable, Sendable, CaseIterable {
    case system, manual, appStore, homebrew, sparkle, website
    var titleKey: String { "update.source.\(rawValue)" } // update.source.appStore 等，与 §3.7 完全一致
}

enum UpdateSource: Equatable, Sendable {
    case system
    case manual(appStoreID: Int64?, country: String)
    case appStore(appStoreID: Int64, country: String)
    case homebrew(HomebrewCaskMapping)
    case builtInUpdate(feedURL: URL?)
    case website

    var kind: UpdateSourceKind { /* 与 case 对应：system/manual/appStore/homebrew/sparkle/website */ }
    var caskToken: String? { /* homebrew(mapping) → mapping.token，其它 nil */ }
}

enum UpdateSourceResolver {
    /// 按 §3.1 优先级解析；纯函数，不访问磁盘（元数据由调用方传入）。
    static func resolve(app: AppEntry, cask: HomebrewCaskMapping?, sparkle: SparkleMetadata) -> UpdateSource
}

enum WebsiteResolver {
    /// 顺序：caskHomepage（UpdateURL.web）→ appcastLink（UpdateURL.officialWeb）→ feedURL 根地址（UpdateURL.officialWeb）→ nil
    static func resolve(caskHomepage: URL?, appcastLink: URL?, feedURL: URL?) -> URL?
    /// resolve(caskHomepage: nil, appcastLink:, feedURL:)
    static func sparkleHomepage(feedURL: URL?, appcastLink: URL?) -> URL?
}
```

`SparkleMetadata.read(bundlePath:)`：`Bundle(path:)` 读取 `SUFeedURL` / `SUPublicEDKey`；即使 `Bundle` 为 nil 仍检查 `Sparkle.framework` 路径；不抛错、不网络请求。`UpdateSourceResolver.resolve` 的系统判断：`path.hasPrefix("/System/")` 或 `bundleID?.hasPrefix("com.apple.") == true` 或 `bundleID == Bundle.main.bundleIdentifier`（避免 AppNotes 对自身显示官网下载）；手动导入优先于系统判断。

#### 3.3.4 `Sources/HomebrewClient.swift`（PT-02）

```swift
import Foundation

struct HomebrewCaskMapping: Equatable, Hashable, Sendable {
    let token: String
    let installedVersion: String   // Caskroom 版本目录名
    let appPath: String            // 解析符号链接后的真实 .app 路径
    let caskroomAppPath: String    // Caskroom 内符号链接路径
}

struct HomebrewExecResult: Equatable, Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
    let outputTruncated: Bool
}

protocol HomebrewProcessRunning: Sendable {
    func run(executable: String, arguments: [String], timeout: TimeInterval, outputLimit: Int) async -> HomebrewExecResult
}

struct ProcessHomebrewRunner: HomebrewProcessRunning {
    init()
    func run(executable: String, arguments: [String], timeout: TimeInterval, outputLimit: Int) async -> HomebrewExecResult
}

enum HomebrewCaskScanner {
    /// ^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$
    static func isValidToken(_ token: String) -> Bool
    /// URL(fileURLWithPath:).resolvingSymlinksInPath().standardizedFileURL.path
    static func normalizedPath(_ path: String) -> String
    /// 遍历 <root>/<token>/<version>/*.app，仅接受合法 token、真实存在的 .app；
    /// 解析符号链接后按 normalizedPath(真实路径) 建键；同路径多版本时取 UpdateVersion.compare 较高者。
    static func scan(roots: [URL]) -> [String: HomebrewCaskMapping]
}

struct HomebrewCaskInfo: Equatable, Sendable {
    let token: String
    let version: String?
    let homepage: URL?      // 经 UpdateURL.web(string:)
    let autoUpdates: Bool
}

struct HomebrewOutdatedCask: Equatable, Sendable {
    let token: String
    let currentVersion: String?
}

enum HomebrewUpgradeOutcome: Equatable, Sendable {
    case succeeded
    case needsPermission(command: String)
    case failed(detail: String?)
    case timedOut
    case invalidToken
}

protocol HomebrewProviding: Sendable {
    func caskMappings() async -> [String: HomebrewCaskMapping]
    func caskInfo(for token: String) async -> HomebrewCaskInfo?
    func outdatedCasks() async -> [String: HomebrewOutdatedCask]
    func upgrade(token: String) async -> HomebrewExecResult
}

actor HomebrewClient: HomebrewProviding {
    static let defaultBrewPaths = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    static let defaultCaskroomRoots = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]

    init(brewPathCandidates: [String] = defaultBrewPaths,
         caskroomRoots: [URL]? = nil,
         runner: any HomebrewProcessRunning = ProcessHomebrewRunner(),
         isExecutable: @escaping (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) })

    /// 判定顺序：timedOut → .timedOut；非法 token → .invalidToken；exitCode == 0 → .succeeded；
    /// 输出含权限标记（sudo / password / permission denied / operation not permitted / eacces /
    /// administrator / not writable / requires admin / must be run）→ .needsPermission(command: "brew upgrade --cask \(token)")；
    /// 否则 .failed(detail: 合并输出中最后一行非空错误截断 ≤240 字符)。
    static func classifyUpgradeResult(_ result: HomebrewExecResult, token: String) -> HomebrewUpgradeOutcome

    func caskMappings() async -> [String: HomebrewCaskMapping]
    func caskInfo(for token: String) async -> HomebrewCaskInfo?
    func outdatedCasks() async -> [String: HomebrewOutdatedCask]
    func upgrade(token: String) async -> HomebrewExecResult
}
```

执行与解析约定：

- `ProcessHomebrewRunner`：
  - `Process.executableURL = URL(fileURLWithPath: executable)`，`arguments` 原样传入；**禁止** `/bin/sh`、`-c` 或任何字符串拼接。
  - 环境：继承 `ProcessInfo.processInfo.environment`，覆盖/追加：`HOMEBREW_NO_AUTO_UPDATE=1`、`HOMEBREW_NO_INSTALL_CLEANUP=1`、`HOMEBREW_NO_ENV_HINTS=1`、`HOMEBREW_NO_ANALYTICS=1`、`HOMEBREW_COLOR=0`、`NONINTERACTIVE=1`；`PATH` 前置 `dirname(executable)`。
  - `standardInput = FileHandle.nullDevice`（非交互，无法等待密码输入，直接失败进入分类）。
  - `standardOutput` / `standardError` 使用 Pipe；在 `run()` 前设置 `readabilityHandler` 并发读取，各自累计上限 `outputLimit` 字节；累计超限时置 `outputTruncated = true` 并调用 `process.terminate()`。
  - 超时：`Task.sleep(for: .seconds(timeout))` 后若进程仍运行，`terminate()`，2 秒后仍未结束则 `kill(processIdentifier, SIGKILL)`（`timedOut = true`）。
  - 使用 `terminationHandler` + `CheckedContinuation`（只 resume 一次）；启动抛错返回 `exitCode = -1`、`stderr = error.localizedDescription`；不得用 `readDataToEndOfFile` 阻塞主线程。
- `HomebrewClient`：
  - 仅使用 `isExecutable` 返回 true 的第一个候选路径；找不到时 `caskInfo`/`outdatedCasks` 返回 nil/`[:]`，`upgrade` 返回 `exitCode = 127, stderr = "brew not found"`。
  - `caskMappings()`：`HomebrewCaskScanner.scan(roots: caskroomRoots ?? defaultCaskroomRoots.map(URL.init(fileURLWithPath:)))`。
  - `caskInfo(for:)`：token 必须 `isValidToken`，否则 nil；执行 `["info", "--cask", "--json=v2", token]`，`timeout = 20`，`outputLimit = 4_000_000`；仅 `exitCode == 0 && !timedOut && !outputTruncated` 时解析 JSON：`casks[0]` 取 `version`（非空字符串 trim）、`homepage`（`UpdateURL.web(string:)`）、`auto_updates`（Bool ?? false）。
  - `outdatedCasks()`：执行 `["outdated", "--cask", "--json=v2"]`，`timeout = 25`，`outputLimit = 4_000_000`；解析 `casks` 数组的 `name`（`isValidToken`）与 `current_version`。
  - `upgrade(token:)`：先 `isValidToken` 校验（非法返回 `exitCode = -1, stderr = "invalid token"`）；执行 `["upgrade", "--cask", token]`，`timeout = 600`，`outputLimit = 2_000_000`。
  - JSON 解析使用 `JSONSerialization`，任何字段缺失/类型不符按 nil/默认值处理，不抛出、不崩溃。

#### 3.3.5 `Sources/UpdateNetwork.swift`（PT-03）

```swift
import Foundation

enum UpdateNetworkError: Error { case invalidURL, invalidResponse, tooLarge }

protocol AppStoreUpdateLookingUp: Sendable {
    /// ids 去重且 >0，最多取前 10 个；返回 [trackId: 最新版本号]（只含校验通过的命中）。
    func lookup(ids: [Int64], country: String) async throws -> [Int64: String]
}

actor AppStoreUpdateClient: AppStoreUpdateLookingUp {
    init(session: URLSession? = nil, requestQueue: AppleRequestQueue = .shared)
    func lookup(ids: [Int64], country: String) async throws -> [Int64: String]
}

protocol SparkleFeedFetching: Sendable {
    func fetchFeed(url: URL) async throws -> Data
}

actor SparkleFeedClient: SparkleFeedFetching {
    static let maxFeedBytes = 2_000_000
    init(session: URLSession? = nil)
    func fetchFeed(url: URL) async throws -> Data
}
```

约定：

- `AppStoreUpdateClient.lookup`：
  - `ids` 过滤 `> 0`、去重、`prefix(10)`；为空直接返回 `[:]`；`country` 小写且 2 位 ASCII 字母，否则 `"us"`。
  - URL：`https://itunes.apple.com/lookup?id=<ids 逗号拼接>&entity=macSoftware&country=<country>&lang=en_us`。
  - 默认 `URLSessionConfiguration.ephemeral`：请求超时 18s / 资源 30s；`User-Agent: AppNotes/\(AppVersion.current) (macOS; App updates)`；注入 `session` 时直接使用。
  - 必须经 `requestQueue.data(from:session:)`；HTTP 429 抛 `AppleRequestError.rateLimited(AppleRequestQueue.retryDate(Retry-After, now: Date()))`；非 2xx 或 `data.count > 5_000_000` 抛 `.invalidResponse`；URL 构造失败抛 `.invalidURL`。
  - 轻量私有 Decodable：`{ results: [{ trackId: Int64?, version: String?, kind: String? }] }`；只接受请求 id 集合内、`kind` 为空或 `"mac-software"` / `"software"`、`version` trim 非空的条目；不吞掉取消错误与 `AppleRequestError`。
- `SparkleFeedClient.fetchFeed`：
  - URL 必须 `UpdateURL.web(url:)` 通过，否则抛 `.invalidURL`；默认 ephemeral session：请求超时 15s / 资源 25s；`User-Agent: AppNotes/\(AppVersion.current) (macOS; App updates)`；`URLRequest.cachePolicy = .reloadIgnoringLocalCacheData`。
  - 非 2xx 抛 `.invalidResponse`；`data.count > maxFeedBytes` 抛 `.tooLarge`；不经过 `AppleRequestQueue`（非 Apple 主机，由 `UpdateStore` 控制并发 4 与 6h 缓存）。

#### 3.3.6 `Sources/UpdateStore.swift`（PT-04）

```swift
import Foundation

enum HomebrewFailureReason: Equatable, Sendable {
    case timeout
    case invalidToken
    case commandFailed
}

enum HomebrewUpdatePhase: Equatable, Sendable {
    case running
    case succeeded(version: String?)
    case upToDate(installed: String?)
    case needsPermission(command: String)
    case versionUnavailable(command: String)
    case failed(reason: HomebrewFailureReason, detail: String?, command: String)
}

struct AppUpdateState: Equatable, Sendable {
    let path: String
    let source: UpdateSource
    var installedVersion: String?
    var latestVersion: String?
    var updateAvailable: Bool
    var homepage: URL?
    var caskToken: String?
    var checkedAt: Date?
    var homebrewPhase: HomebrewUpdatePhase?
    var kind: UpdateSourceKind { source.kind }
}

struct UpdateCacheRecord: Codable, Equatable, Sendable {
    var installedVersion: String?
    var sourceKind: UpdateSourceKind
    var latestVersion: String?
    var updateAvailable: Bool
    var homepageURL: String?
    var sparkleFeedURL: String?
    var caskToken: String?
    var checkedAt: Date
}

@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore(
        directory: nil,
        homebrew: HomebrewClient(),
        lookup: AppStoreUpdateClient(),
        appcastClient: SparkleFeedClient(),
        appsProvider: { AppLibrary.shared.apps },
        requestLibraryRefresh: { AppLibrary.shared.refresh() },
        sparkleMetadataReader: { SparkleMetadata.read(bundlePath: $0) },
        now: Date.init,
        osVersion: { ProcessInfo.processInfo.operatingSystemVersion })

    static let cacheInterval: TimeInterval = 6 * 3600
    static let checkBatchSize = 10
    static let appcastConcurrency = 4

    @Published private(set) var states: [String: AppUpdateState] = [:]
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var activeHomebrewPath: String? = nil
    @Published private(set) var lastCheckedAt: Date? = nil

    init(directory: URL? = nil,
         homebrew: any HomebrewProviding = HomebrewClient(),
         lookup: any AppStoreUpdateLookingUp = AppStoreUpdateClient(),
         appcastClient: any SparkleFeedFetching = SparkleFeedClient(),
         appsProvider: @escaping () -> [AppEntry] = { [] },
         requestLibraryRefresh: @escaping () -> Void = {},
         sparkleMetadataReader: @escaping (String) -> SparkleMetadata = SparkleMetadata.read(bundlePath:),
         now: @escaping () -> Date = Date.init,
         osVersion: @escaping () -> OperatingSystemVersion = { ProcessInfo.processInfo.operatingSystemVersion })

    func state(for app: AppEntry) -> AppUpdateState?      // states[app.path]，纯读取
    func ensureLocalState(for app: AppEntry) async        // 详情页首次展示：补算本地来源（无网络）
    func scheduleCheck(delay: TimeInterval = 5)           // 防抖后调 refresh(apps: appsProvider(), force: false)
    func refresh(apps: [AppEntry], force: Bool = false) async
    func startHomebrewUpdate(for app: AppEntry) async     // 单飞；完整升级流程，结束才返回
    func clearHomebrewPhase(for path: String)
    func cancel()                                          // 取消延迟/检测任务，不杀正在运行的 brew 进程
    func flush()                                           // 同步落盘 update-checks.json
}
```

持久化：

- 文件：默认目录 `~/Library/Application Support/AppNotes/`，文件名 `update-checks.json`；顶层 `{ "schemaVersion": 1, "records": { "<app.path>": UpdateCacheRecord } }`；`JSONEncoder/Decoder` 默认日期策略；目录自动创建。
- 加载：缺失/损坏/解码失败按空记录启动，不崩溃。写入：专用串行 `DispatchQueue(label: "AppNotes.update-cache")` 异步 `.atomic`；`flush()` 同步落盘。
- 缓存有效性与合并（`merge(cached, source, app)`，供 `ensureLocalState` / `refresh` 复用）：
  - 仅当 `cached.sourceKind == source.kind`，且 Homebrew 来源 `cached.caskToken == mapping.token`，且 Sparkle 来源 `cached.sparkleFeedURL == feedURL?.absoluteString`（feedURL 为 nil 时不使用远程缓存）时，视为可复用缓存。
  - 可复用时：`latestVersion = cached.latestVersion`；`updateAvailable = UpdateVersion.isNewer(cached.latestVersion, than: app.version)`（website/manual/system 恒 false）；`homepage = UpdateURL.web(string: cached.homepageURL) ?? 本地推导主页`；`caskToken = cached.caskToken ?? source.caskToken`；`checkedAt = cached.checkedAt`；保留原 `homebrewPhase`。
  - 本地推导主页：Sparkle 来源用 `WebsiteResolver.sparkleHomepage(feedURL:, appcastLink: nil)`；其它为 nil。
  - 缓存新鲜：`checkedAt != nil && now().timeIntervalSince(checkedAt) < cacheInterval`。

#### 3.3.7 `Sources/UpdateUI.swift` 与 `DetailView.swift` / `Views.swift`（PT-05）

```swift
import SwiftUI
import AppKit

struct UpdateBadgeView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let update: AppUpdateState?
    var body: some View
}

struct AppUpdateActionsView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var updates: UpdateStore
    let storeURL: URL?
    var body: some View
}

struct UpdateStatusView: View {
    @EnvironmentObject private var preferences: AppPreferences
    let app: AppEntry
    @ObservedObject var updates: UpdateStore
    var body: some View
}
```

- `UpdateBadgeView`：仅当 `update?.updateAvailable == true` 时渲染胶囊（`arrow.down.circle.fill` + `preferences.text("update.badge")`，字号 10、`AppSurface.accent` 前景 + `AppSurface.accent.opacity(0.12)` 背景，`.fixedSize()`）；`.help(tooltip)`，tooltip = `preferences.text("update.badge.help", preferences.text(update.kind.titleKey), update.latestVersion ?? "—", update.installedVersion ?? "—")`；`.accessibilityLabel(tooltip)`；`.accessibilityIdentifier("sidebar.updateBadge")`。否则 `EmptyView`。
- `AppUpdateActionsView`：
  - `@ViewBuilder` 读取 `updates.state(for: app)`；为 nil 时 `.task(id: app.path) { await updates.ensureLocalState(for: app) }` 并返回 `EmptyView`；已有状态时同样挂 `.task(id: app.path)` 确保版本变化后刷新本地状态。
  - 按钮按 `state.source` 分支渲染（均先取 `let lang = preferences.language.resolvedIdentifier()`）：
    - `.system` → `EmptyView`。
    - `.manual(id, country)` → Button `Label(preferences.text("update.manual.action"), systemImage: "arrow.down.circle")`，`.buttonStyle(AppActionStyle(.primary))`，`.help(preferences.text("update.manual.help"))`；动作打开 `storeURL ?? id.map { UpdateDestination.appStoreURL(appStoreID: $0, country: country, language: lang) } ?? UpdateDestination.searchURL(appName: app.name)`。
    - `.appStore(id, country)` → Button `Label(preferences.text("update.appStore.action"), systemImage: "arrow.up.right.square")`；动作打开 `storeURL ?? UpdateDestination.appStoreURL(...)`；`.help(combinedHelp("update.appStore.help", state: state))`。
    - `.homebrew(mapping)` → Button：自身运行中（`state.homebrewPhase == .running || updates.activeHomebrewPath == app.path`）时标签为 `HStack { ProgressView().controlSize(.small); Text(preferences.text("update.homebrew.runningAction")) }`，否则 `Label(preferences.text("update.homebrew.action"), systemImage: "arrow.down.circle")`；动作 `Task { await updates.startHomebrewUpdate(for: app) }`；`.disabled(updates.activeHomebrewPath != nil)`；`.help`：若被其他应用占用（`activeHomebrewPath != nil && activeHomebrewPath != app.path`）用 `update.homebrew.busy`，否则 `combinedHelp(preferences.text("update.homebrew.help", mapping.token), state: state)`。
    - `.builtInUpdate(feedURL)` → `homepage = state.homepage`；target = `UpdateDestination.websiteURL(homepage: homepage, appName: app.name)`；标签 `Label(preferences.text(homepage != nil ? "update.sparkle.action" : "update.sparkle.searchAction"), systemImage: homepage != nil ? "arrow.up.right.square" : "magnifyingglass")`；`.help(combinedHelp(homepage != nil ? "update.sparkle.help" : "update.sparkle.searchHelp", state: state))`。
    - `.website` → 与上类似：标题 `homepage != nil ? "update.website.action" : "update.website.searchAction"`，help `homepage != nil ? "update.website.help" : "update.website.searchHelp"`，target `UpdateDestination.websiteURL(homepage: homepage, appName: app.name)`。
  - 所有打开动作统一 `guard let url = ...`（URL 由 `UpdateDestination` / `UpdateURL` 产生）后 `NSWorkspace.shared.open(url)`。
  - `combinedHelp(_ baseKey: String, state:)`：基础 help；若 `state?.updateAvailable == true` 且 `latestVersion` 非空，追加 `"\n" + preferences.text("update.badge.help", preferences.text(state.kind.titleKey), latest, installed ?? "—")`。
  - 外层按钮加 `.accessibilityIdentifier("detail.updateAction")`（仅按钮；manual/appStore/homebrew/sparkle/website 分支均加）。
- `UpdateStatusView`：读取 `updates.state(for: app)?.homebrewPhase`，为 nil 或非 Homebrew 来源返回 `EmptyView`；按 phase 渲染（`.accessibilityIdentifier("detail.updateStatus")`，命令行等宽 11pt + `.textSelection(.enabled)` + `CopyButton(text: command)`）：
  - `.running`：`HStack { ProgressView().controlSize(.small); Text(preferences.text("update.homebrew.running")) }`。
  - `.succeeded(let version)`：`Label(version.map { preferences.text("update.homebrew.succeededVersion", $0) } ?? preferences.text("update.homebrew.succeeded"), systemImage: "checkmark.circle")`，`AppSurface.success`。
  - `.upToDate(let installed)`：`Label(preferences.text("update.homebrew.upToDate"), systemImage: "checkmark.circle")` + caption `preferences.text("update.homebrew.upToDateHelp", installed ?? "—")`。
  - `.needsPermission(let command)`：warning 图标 + `Label(preferences.text("update.homebrew.needsPermission"), systemImage: "lock")` + 命令行。
  - `.versionUnavailable(let command)`：warning 图标 + `preferences.text("update.homebrew.versionUnknown")` + 命令行。
  - `.failed(let reason, let detail, let command)`：warning 图标 + `Label(preferences.text("update.homebrew.failed"), systemImage: "exclamationmark.triangle")`；`reason == .timeout` 追加 `preferences.text("update.homebrew.failed.timeout")`；`reason == .invalidToken` 追加 `preferences.text("update.homebrew.failed.invalidToken")`；`detail` 非空追加 `.caption .secondary` 截断 ≤3 行；最后命令行。
  - 使用 `AppSurface.warning` / `.secondary` / `Motion` 风格与现有详情卡片一致；不弹窗。
- `DetailView.swift` 修改：
  - 在 `@ObservedObject var monitor` 之后、`@State` 属性之前新增 `@ObservedObject var updateStore: UpdateStore = .shared`；保留全部既有属性与初始化调用兼容。
  - `header` 的 `ViewThatFits`：第一分支在可选 `openButton` 之后、`headerActions` 之前插入 `AppUpdateActionsView(app: app, updates: updateStore, storeURL: storeDestination)`；第二分支在可选 `openButton` 之后、溢出 `Menu` 之前插入同一个 `AppUpdateActionsView`（保证窄宽度下更新动作仍可直接点击，其余头部动作折叠进 Menu）。
  - `ViewThatFits { ... }.buttonStyle(AppActionStyle())` 之后插入 `UpdateStatusView(app: app, updates: updateStore)`（全宽，仅在 Homebrew 有阶段时显示）。
  - 其余 header / tabs / overview / 详情加载逻辑不变。
- `Views.swift` 修改：
  - `ManagerView` 新增 `@ObservedObject var updateStore: UpdateStore = .shared`（放在 `descriptionPrefetcher` 之后，带默认值）。
  - `appList` 中 `SidebarRow` 调用追加 `update: updateStore.state(for: result.app)`；`navigation` 中 `DetailView(...)` 调用末尾 `onCreateCategory:` 之后追加 `updateStore: updateStore`（保持参数声明顺序）。
  - `SidebarRow` 在 `result` 之后新增 `var update: AppUpdateState? = nil`；尾部改为：
    ```swift
    HStack(spacing: 6) {
        UpdateBadgeView(update: update)
        if !note.isEmpty {
            Image(systemName: "note.text").font(.caption).foregroundStyle(.tertiary)
        }
    }
    ```
    保持 `.help(app.name)`、`.accessibilityElement(children: .combine)`、`.accessibilityValue(matchSources)` 与行 `.tag` / 选中逻辑不变；不改变 `SearchResultSubtitle`、高亮与备注图标样式。

#### 3.3.8 `Sources/main.swift`（PT-06）

- `applicationDidFinishLaunching`：现有 `library.$apps.dropFirst().sink { _ in Task { @MainActor in DescriptionPrefetcher.shared.schedule() } }` 闭包内追加 `UpdateStore.shared.scheduleCheck(delay: 5)`（在扫描完成后触发更新检测；应用库再次变化同样触发防抖刷新）。
- `applicationWillTerminate`：现有 `flush()` 之间/之后追加 `UpdateStore.shared.cancel()` 与 `UpdateStore.shared.flush()`（不新增其他清理）。
- 不新增菜单项、快捷键、设置项；`preferencesChanged` 不改（更新可用性与语言无关，商店链接语言在 UI 侧用 `preferences.language` 动态生成）。

### 3.4 核心算法与流程伪代码

#### 3.4.1 更新检测刷新 `UpdateStore.refresh(apps:force:)`

```text
refresh(apps, force):
  if isChecking: needsAnotherPass = true; pendingForce |= force; return
  isChecking = true; token = UUID(); passToken = token
  mappings = await homebrew.caskMappings(); caskMappingsCache = mappings
  metadata = await Task.detached { for app in apps: sparkleMetadataReader(app.path) }
  localSources = for app in apps:
      cask = mappings[normalizedPath(app.path)]
      src = UpdateSourceResolver.resolve(app, cask, metadata[app.path])
      state = buildState(app, src, cached: records[app.path], phase: states[app.path]?.homebrewPhase)
      // buildState 见 §3.3.6 缓存合并；system/manual/website 的 updateAvailable=false
  publish(all localSources)   // 立即显示来源与详情按钮，不等网络
  remoteNeeded = localSources.filter { kind in [appStore, homebrew, sparkle] && (force || !isCacheFresh(state)) }
    其中 sparkle 且 feedURL == nil 的不需要网络；homebrew 无 cask token 的跳过
  // 1) App Store：按 country 分组，ids 去重后每批 ≤ 10（顺序调用，经 AppleRequestQueue）
  for (country, group) in remoteNeeded.appStore.groupBy(country).sortedKeys:
      guard token == passToken, !Task.isCancelled else return finishCancelled
      for chunk in ids.chunked(10):
          do versions = try await lookup.lookup(ids: chunk, country: country)
          catch AppleRequestError.rateLimited: break all App Store groups (保留全部旧缓存)
          catch URLError/其它: continue next chunk/group (静默保留旧缓存)
          for (app, id) in chunkApps:
              if let latest = versions[id]?.trimmedNonEmpty:
                 newState = 更新 latestVersion=latest, updateAvailable=isNewer(latest, app.version), checkedAt=now
                 records[app.path] = makeRecord(newState, app, feedURL:nil, token:nil)
                 publish(newState)
  // 2) Homebrew：按 token 去重顺序查询 caskInfo；失败回退 outdatedCasks（本轮懒加载一次）
  for (token, appsForToken) in remoteNeeded.homebrew.groupBy(token):
      info = await homebrew.caskInfo(for: token)
      latest = info?.version?.trimmedNonEmpty ?? outdatedCache[token]?.currentVersion
      if latest == nil: continue (保留旧状态/旧缓存)
      for app in appsForToken:
          newState = latestVersion=latest, updateAvailable=isNewer(latest, app.version),
                     homepage = info?.homepage ?? existing.homepage, caskToken=token, checkedAt=now
          records[app.path] = makeRecord(...); publish(newState)
  // 3) Sparkle：feedURL 非空；按顺序每 4 个一组并发抓取，组间检查 token/取消
  for batch in remoteNeeded.sparkle.chunked(4):
      results = await withTaskGroup: appcastClient.fetchFeed(url: app.feedURL)
      for each (app, result):
        if result 成功, let parsed = SparkleAppcastParser.parse(data, osVersion(), channel:nil):
            latest = parsed.latest?.displayVersion?.trimmedNonEmpty
            homepage = WebsiteResolver.resolve(caskHomepage: nil, appcastLink: parsed.channelLink, feedURL: app.feedURL)
                       ?? existing.homepage
            newState = latestVersion=latest, updateAvailable=(latest.map{isNewer($0, app.version)} ?? false),
                       homepage=homepage, checkedAt=now
            records[app.path] = makeRecord(sparkleFeedURL: feedURL.absoluteString, ...); publish(newState)
        else: 保留旧状态/旧缓存（静默）
  if token == passToken:
     lastCheckedAt = now(); saveCache(); isChecking = false
     if needsAnotherPass: 延迟 2s 用 appsProvider() 再 refresh(force: pendingForce)
```

`ensureLocalState(for app)`：

```text
if let existing = states[app.path], existing.installedVersion == app.version { return }
if caskMappingsCache == nil { caskMappingsCache = await homebrew.caskMappings() }
metadata = await Task.detached { sparkleMetadataReader(app.path) }
src = UpdateSourceResolver.resolve(app, caskMappingsCache[normalizedPath(app.path)], metadata)
state = buildState(app, src, cached: records[app.path], phase: states[app.path]?.homebrewPhase)
guard states[app.path]?.source.kind != .homebrew || ... // 简单起见：无条件写入合并结果
states[app.path] = state (复制字典赋值发布)
```

#### 3.4.2 Homebrew 升级 `startHomebrewUpdate(for:)`

```text
startHomebrewUpdate(app):
  guard activeHomebrewPath == nil else { return }             // 全局单飞（同应用与跨应用）
  state = states[app.path] ?? await resolveLocalState(app)
  guard case .homebrew(let mapping) = state.source else { return }
  token = mapping.token
  command = "brew upgrade --cask \(token)"
  activeHomebrewPath = app.path
  guard HomebrewCaskScanner.isValidToken(token) else:
      finish phase .failed(.invalidToken, nil, command); active=nil; return
  publish(state.homebrewPhase = .running)
  // 反降级前置检查：重新读取实际 bundle 版本与 cask 最新版本
  installed = Bundle(path: app.path)?.CFBundleShortVersionString ?? app.version
  latest = await homebrew.caskInfo(for: token)?.version
  if latest == nil: latest = (await homebrew.outdatedCasks())[token]?.currentVersion
  guard let latest, !latest.isEmpty else:
      publish(state.homebrewPhase = .versionUnavailable(command: command))
      activeHomebrewPath = nil; return
  guard UpdateVersion.isNewer(latest, than: installed) else:
      publish(state latestVersion=latest, updateAvailable=false, checkedAt=now,
              homebrewPhase = .upToDate(installed: installed))
      update cache record (latestVersion=latest, updateAvailable=false, checkedAt=now); save; active=nil; return
  result = await homebrew.upgrade(token: token)          // 只传参数数组，无 shell
  outcome = HomebrewClient.classifyUpgradeResult(result, token: token)
  switch outcome:
    .succeeded:
        publish(state installedVersion=latest, latestVersion=latest, updateAvailable=false,
                checkedAt=now, homebrewPhase = .succeeded(version: latest))
        update cache record (installedVersion=latest, latestVersion=latest, updateAvailable=false, checkedAt=now)
        saveCache(); requestLibraryRefresh()              // AppLibrary.refresh -> 重新扫描版本；main 订阅触发后续 refresh
    .needsPermission(let cmd): publish(phase = .needsPermission(command: cmd))
    .timedOut: publish(phase = .failed(.timeout, nil, command))
    .invalidToken: publish(phase = .failed(.invalidToken, nil, command))
    .failed(let detail): publish(phase = .failed(.commandFailed, detail, command))
  activeHomebrewPath = nil; saveCache()
```

#### 3.4.3 官网与链接

```text
WebsiteResolver.resolve(caskHomepage, appcastLink, feedURL):
  if let u = UpdateURL.web(url: caskHomepage) return u
  if let u = UpdateURL.officialWeb(url: appcastLink) return u
  if let feed = UpdateURL.web(url: feedURL), let root = UpdateURL.hostRoot(of: feed),
     let safe = UpdateURL.officialWeb(url: root) return safe
  return nil
```

- 示例：`raw.githubusercontent.com/.../appcast.xml` 推导被拒绝（落入搜索兜底）；`jordanbaird.github.io/ice-releases/appcast.xml` 推导被拒绝（但 Ice 为 Homebrew 来源，不被官网动作使用）；cask `homepage = https://bowen.dev/` 直接可用；appcast channel `<link> = https://www.iina.io/` 可用。
- 所有打开动作统一通过 `UpdateDestination.websiteURL(homepage:appName:)` / `appStoreURL` / `searchURL`；不直接打开未经校验的字符串 URL。

### 3.5 持久化与数据兼容

- 新增独立文件 `~/Library/Application Support/AppNotes/update-checks.json`（`schemaVersion = 1`），与 `notes.json`、`custom-categories.json`、`price-monitoring.json`、`app-details.json`、`search-descriptions.json` 解耦；不迁移、不覆盖既有文件与 UserDefaults 键。
- `UpdateCacheRecord` 字段：`installedVersion / sourceKind / latestVersion / updateAvailable / homepageURL / sparkleFeedURL / caskToken / checkedAt`；`sourceKind` 使用 `UpdateSourceKind.rawValue`。
- 6 小时 TTL 仅作用于远程检测；已安装版本变化或来源/token/feed 变化时立即重算 `updateAvailable`（按最新版本 vs 当前版本）；缓存文件缺失/损坏按空启动，下次写入覆盖为合法 JSON。
- 退出时 `flush()` 同步写入；Homebrew 升级成功/失败、refresh 结束时异步写入（串行队列 `.atomic`）。
- 清空/移除：refresh 只保留当前 `apps` 路径对应的 state；cache records 允许保留（体积小），不主动删除用户数据目录其他文件。

### 3.6 UI 交互规格汇总

- **列表行**（`SidebarRow`，覆盖主列表 / 筛选 / 搜索结果）：
  - 仅在 `updateAvailable == true` 时显示「可更新」胶囊；悬停说明「来源 · 最新版本 · 已安装版本」；无更新/系统/手动导入/官网应用不显示。
  - 不覆盖、不挤压备注图标：提示与备注图标放在行尾 `HStack(spacing: 6)`，均固定尺寸；应用名仍 `lineLimit(1)` 截断；点击行仍选中应用并更新详情（`.tag(result.id)` 不变）。
  - 检测结果异步到达后徽标自动出现/消失；检测失败不弹窗、不显示错误。
- **详情页操作区**（靠近「打开应用」，窄宽度时与 `headerActions` 一起保持现有 `ViewThatFits` 折叠逻辑）：
  - 手动导入：「前往 App Store 下载」（主按钮）→ 打开商店页。
  - 系统应用：无更新动作。
  - App Store：「前往 App Store 更新」→ 打开商品页；有更新时帮助追加版本信息。
  - Homebrew：「通过 Homebrew 更新」→ 后台执行；运行中按钮禁用并显示小号 `ProgressView` +「正在更新…」；其他应用更新进行中时全应用 Homebrew 按钮禁用并提示稍候；下方状态区显示：进行中 / 更新完成（含版本）/ 已是最新版本（含已安装版本说明）/ 需要管理员权限（提示终端执行 + 命令 + 复制）/ 无法确认版本或 cask / 失败（标题 + 超时/无效 token 原因 + 截断错误详情 + 命令 + 复制）。
  - Sparkle：「前往官网更新」/ 无官网时「搜索官网」→ 打开官网、下载页或浏览器搜索；帮助说明不会自行下载替换应用。
  - 官网：「前往官网下载」/ 无官网时「搜索官网」→ 官网或搜索兜底。
  - 所有来源按钮均无弹窗打扰；URL 打开失败静默（或仅系统行为）。
- **无障碍**：`UpdateBadgeView` 提供 `.accessibilityLabel(tooltip)`；按钮提供 `.help` 与 `accessibilityIdentifier`；列表行仍 `.accessibilityElement(children: .combine)`。
- **视觉**：沿用 `AppSurface` / `AppActionStyle` / `IconButtonStyle` / `CopyButton` / `Radius` / `Motion`；不新增配色或字体体系。

### 3.7 本地化键表（PT-06 必须与各 PT 代码引用完全一致）

新增键（中英同步，占位符一致；`update.source.*` 的 key 必须与 `UpdateSourceKind.rawValue` 对应）：

| Key | zh-Hans | en |
|-----|---------|-----|
| `update.badge` | 可更新 | Update |
| `update.badge.help` | %@ · 最新 %@ · 已安装 %@ | %@ · Latest %@ · Installed %@ |
| `update.source.system` | 系统应用 | System App |
| `update.source.manual` | 手动导入 | Imported |
| `update.source.appStore` | App Store | App Store |
| `update.source.homebrew` | Homebrew | Homebrew |
| `update.source.sparkle` | 内置更新 | Built-in Updater |
| `update.source.website` | 官网应用 | Website App |
| `update.manual.action` | 前往 App Store 下载 | Download from App Store |
| `update.manual.help` | 打开 App Store 商品页下载此应用。 | Opens the App Store listing to download this app. |
| `update.appStore.action` | 前往 App Store 更新 | Update in App Store |
| `update.appStore.help` | 打开 App Store 商品页，由 App Store 完成更新。 | Opens the App Store listing so the App Store can install the update. |
| `update.homebrew.action` | 通过 Homebrew 更新 | Update via Homebrew |
| `update.homebrew.runningAction` | 正在更新… | Updating… |
| `update.homebrew.help` | 使用 Homebrew 更新（cask：%@），AppNotes 不会在界面中询问管理员密码。 | Updates with Homebrew (cask: %@). AppNotes never asks for an administrator password. |
| `update.homebrew.busy` | 正在更新其他应用，请稍候。 | Another app is updating. Try again when it finishes. |
| `update.homebrew.running` | 正在通过 Homebrew 更新… | Updating with Homebrew… |
| `update.homebrew.succeeded` | 更新完成 | Update Complete |
| `update.homebrew.succeededVersion` | 已更新到 %@ | Updated to %@ |
| `update.homebrew.upToDate` | 已是最新版本 | Already Up to Date |
| `update.homebrew.upToDateHelp` | 已安装版本 %@ 不低于 Homebrew 的最新版本，未执行升级。 | Installed version %@ is not older than the latest Homebrew version, so no upgrade was run. |
| `update.homebrew.needsPermission` | 需要管理员权限，请在终端执行以下命令： | This update needs administrator permission. Run this command in Terminal: |
| `update.homebrew.failed` | Homebrew 更新失败，请在终端执行以下命令： | Homebrew update failed. Run this command in Terminal: |
| `update.homebrew.failed.timeout` | Homebrew 更新超时。 | Homebrew update timed out. |
| `update.homebrew.failed.invalidToken` | 无法确认 Homebrew cask 信息。 | Couldn’t verify the Homebrew cask. |
| `update.homebrew.versionUnknown` | 未能确认 Homebrew 最新版本，请在终端执行以下命令： | Couldn’t confirm the latest Homebrew version. Run this command in Terminal: |
| `update.sparkle.action` | 前往官网更新 | Update on Website |
| `update.sparkle.searchAction` | 搜索官网 | Search for Website |
| `update.sparkle.help` | 此应用使用内置更新，AppNotes 会打开官网 / 下载页，不直接下载或替换应用。 | This app uses a built-in updater. AppNotes opens its website or download page instead of downloading or replacing the app. |
| `update.sparkle.searchHelp` | 未能确定官网地址，将在浏览器中搜索“应用名 + 官网”。 | Couldn’t determine the website. A browser search for the app name and “官网” will open. |
| `update.website.action` | 前往官网下载 | Visit Website |
| `update.website.searchAction` | 搜索官网 | Search for Website |
| `update.website.help` | 打开应用官网或下载页。 | Opens the app’s website or download page. |
| `update.website.searchHelp` | 未能确定官网地址，将在浏览器中搜索“应用名 + 官网”。 | Couldn’t determine the website. A browser search for the app name and “官网” will open. |

> 占位符约定：`update.badge.help` 三个 `%@`；`update.homebrew.help`、`update.homebrew.succeededVersion`、`update.homebrew.upToDateHelp` 各一个 `%@`；其余无占位符。`PreferencesTests` 校验中英 key 集合与占位符一致。

---

## 4. 变更点清单（文件级）

| 文件 | 变更点 |
|------|--------|
| `Sources/UpdateVersion.swift`（新） | `UpdateVersion`（compare/isNewer）、`UpdateURL`（web/officialWeb/hostRoot/isOfficialHost）、`UpdateDestination`（appStoreURL/searchURL/websiteURL） |
| `Sources/SparkleAppcast.swift`（新） | `SparkleItem` / `SparkleAppcast` / `SparkleAppcastParser.parse(data:currentOSVersion:channel:)` |
| `Sources/UpdateSourceResolver.swift`（新） | `SparkleMetadata.read`、`UpdateSourceKind`、`UpdateSource`、`UpdateSourceResolver.resolve`、`WebsiteResolver.resolve/sparkleHomepage` |
| `Sources/HomebrewClient.swift`（新） | `HomebrewCaskMapping`、`HomebrewCaskScanner`、`HomebrewExecResult`、`HomebrewProcessRunning`、`ProcessHomebrewRunner`、`HomebrewCaskInfo`、`HomebrewOutdatedCask`、`HomebrewUpgradeOutcome`、`HomebrewProviding`、`HomebrewClient` |
| `Sources/UpdateNetwork.swift`（新） | `UpdateNetworkError`、`AppStoreUpdateLookingUp`、`AppStoreUpdateClient`、`SparkleFeedFetching`、`SparkleFeedClient` |
| `Sources/UpdateStore.swift`（新） | `HomebrewFailureReason`、`HomebrewUpdatePhase`、`AppUpdateState`、`UpdateCacheRecord`、`UpdateStore`（状态/缓存/检测/Homebrew 更新流程） |
| `Sources/UpdateUI.swift`（新） | `UpdateBadgeView`、`AppUpdateActionsView`、`UpdateStatusView` |
| `Sources/Views.swift` | `ManagerView` 新增 `updateStore` 属性；`SidebarRow` 新增 `update` 参数并展示 `UpdateBadgeView`；`DetailView` 调用透传 `updateStore` |
| `Sources/DetailView.swift` | 新增 `updateStore` 属性；header 操作行插入 `AppUpdateActionsView`，下方插入 `UpdateStatusView` |
| `Sources/main.swift` | 应用库变化时 `UpdateStore.shared.scheduleCheck(delay: 5)`；退出时 `cancel()` + `flush()` |
| `Resources/zh-Hans.lproj/Localizable.strings` | 追加 §3.7 全部键 |
| `Resources/en.lproj/Localizable.strings` | 追加 §3.7 全部键 |
| `README.md` | 特性、更新交互、来源优先级、数据与隐私（`update-checks.json`、网络行为、安全边界） |

---

## 5. 影响面分析

### 5.1 涉及模块

| 模块 | 变更类型 | 说明 |
|------|----------|------|
| 来源解析层 | 新增 | 纯函数解析来源、Sparkle 元数据、官网 URL 校验与兜底 |
| Homebrew 层 | 新增 | Caskroom 映射扫描、安全 Process 封装、brew JSON 解析、升级结果分类 |
| 网络层 | 新增 | App Store 批量 lookup（复用 `AppleRequestQueue`）、Sparkle appcast 抓取 |
| 状态与缓存层 | 新增 | `UpdateStore` 后台检测、状态发布、6h 缓存、Homebrew 状态机与单飞 |
| UI 层 | 新增/修改 | 列表徽标、详情操作按钮与状态反馈；既有布局、选中、备注图标、搜索高亮不变 |
| 生命周期 | 修改 | 启动扫描后防抖触发检测；退出取消并落盘 |
| 本地化 / 文档 | 修改 | 中英文案同步；README 说明 |

### 5.2 兼容性

| 维度 | 结论 | 说明 |
|------|------|------|
| 既有用户数据 | 兼容 | 不修改备注、分类、价格监控、详情缓存、搜索描述索引与 UserDefaults 键 |
| 旧缓存 / 缺失文件 | 兼容 | `update-checks.json` 缺失/损坏按空启动；无迁移 |
| 离线可用性 | 兼容 | 检测失败静默保留旧结果；本地来源与官网兜底不需要网络 |
| 既有测试编译 | 需 TASK-04 更新 | 新增新 Sources 的文件依赖；`ui-review.sh` 固定源码列表需追加 7 个新文件；`test.sh` 新增测试目标（§7） |
| macOS / Swift | 兼容 | Swift 5 模式、macOS 15 arm64、SwiftUI + AppKit；无第三方依赖；`XMLParser` / `Process` 均系统 API |

### 5.3 性能与并发

- 检测在 `Task(priority: .utility)` 中执行；本地元数据读取与 Caskroom 扫描在 `Task.detached` 中执行，不阻塞主线程；App Store 批量每批 ≤10、按 host 串行限速；Sparkle appcast 并发 4、单请求超时 15s/资源 25s、响应 ≤2MB；Homebrew caskInfo 串行（本机约 0.3s/个，约 19 个 cask 应用 ≈ 6s）带 20s 超时；全部结果按批发布，刷新时复制 `states` 字典赋值以可靠触发 SwiftUI 更新。
- 缓存 6h 内不重复网络请求；App Store 429 冷却沿用 `AppleRequestQueue` 持久化文件；失败不重试本轮（避免放大限流）。
- Homebrew 升级进程全局单飞，避免多 brew 进程并发锁冲突；升级在后台 actor/Process 执行，不阻塞 UI；输出读取带上限避免内存膨胀。
- 单元格刷新：`states` 仅检测完成/阶段变化时更新；200 应用规模字典复制开销可忽略；`state(for:)` O(1)。

### 5.4 安全边界

- **命令执行**：固定 brew 路径候选 + 参数数组 + 合法 token 正则，绝不使用 shell 或字符串拼接；token 必须来自本机 Caskroom 映射；`stdin` 空设备、非交互环境变量、超时终止、输出上限。
- **反降级**：执行升级前比较实际 bundle 版本与 cask 最新版本；实际版本不低于最新版本时不启动进程；无法确认最新版本时仅提示终端命令，不盲目执行。
- **链接安全**：仅允许 `http` / `https`（host 非空）或标准 App Store https 链接；官网推导过滤 raw 内容、CDN、Pages 域名；不自动打开未知 scheme。
- **数据安全**：不将密码/令牌写入磁盘；不收集管理员密码；错误详情截断 ≤240 字符，不包含敏感环境；缓存仅存版本/URL/token/时间。
- **Sparkle 边界**：只解析 appcast 版本用于提示与跳官网，不下载、不验签、不替换应用。
- **XML 解析**：`XMLParser` 禁用外部实体解析，输入限制 ≤2MB。

---

## 6. 错误与失败处理

| 场景 | 处理 |
|------|------|
| App Store lookup 网络失败 / 超时 | 静默保留旧缓存与旧状态；不弹窗、不清空徽标；继续其它分组 |
| App Store 429 / `AppleRequestError.rateLimited` | 中止本轮剩余 App Store 分组，保留旧缓存；冷却由 `AppleRequestQueue` 持久化 |
| Homebrew `caskInfo` 失败 | 回退 `outdatedCasks()` 的 `current_version`；仍失败则保留旧状态/旧缓存 |
| Homebrew 未安装 / 找不到 brew 路径 | `caskMappings()` 为空 → 无 Homebrew 来源；升级返回 exit 127 → 失败提示 + 终端命令 |
| Sparkle appcast 抓取失败 / 超时 / 超大 / XML 非法 | 保留旧缓存与旧状态；不弹窗；后续仍可通过官网或搜索兜底打开 |
| Sparkle appcast 合法但无兼容/渠道候选 | `latest = nil`，`updateAvailable = false`，清除旧徽标（feed 有效但当前无适用版本） |
| 官网无法解析 | 不显示更新徽标；详情按钮显示「搜索官网」，打开浏览器搜索「应用名 + 官网」 |
| Homebrew 更新中再次点击 / 另一应用更新中 | 单飞 guard 直接返回；按钮禁用并提示「正在更新其他应用，请稍候」 |
| Homebrew 升级需要密码 / 权限 | 非交互进程失败输出命中权限标记 → `needsPermission`，显示提示 + `brew upgrade --cask <token>` + 复制 |
| Homebrew 升级失败 / 超时 / 输出超限 | 分类为 `.failed` / `.timedOut`，展示原因（截断）与终端命令；保留可更新状态便于重试 |
| Homebrew 实际版本 ≥ cask 最新版本 | `upToDate`，不启动 `brew upgrade`，清除徽标并说明未执行升级 |
| Homebrew 升级成功 | 状态「更新完成」，清除徽标与请求缓存，调用 `AppLibrary.refresh()` 重新扫描版本，后续检测刷新状态 |
| 退出应用时升级进行中 | `cancel()` 仅取消检测任务并 `flush()` 缓存，不终止 brew 子进程（避免安装中断）；退出后 brew 在系统继续完成 |
| 缓存文件损坏 | 空记录启动，不崩溃；下次写入覆盖为合法 JSON |

---

## 7. 测试策略（TASK-04 负责，TASK-03 不写测试）

沿用 `Tests/*.swift` + `swiftc -swift-version 5` + `precondition` 体系与 `test.sh` 离线目标；**TASK-04 需更新 `test.sh` 与 `ui-review.sh`**：

- `test.sh` 新增离线测试目标（建议 `Tests/UpdateVersionTests.swift`、`Tests/UpdateSourceTests.swift`、`Tests/HomebrewClientTests.swift`、`Tests/UpdateNetworkTests.swift`、`Tests/UpdateStoreTests.swift`，文件名可调整），编译依赖：
  - 版本/URL/Appcast：`Sources/UpdateVersion.swift` + `Sources/SparkleAppcast.swift`。
  - 来源解析：`Sources/UpdateVersion.swift` + `Sources/SparkleAppcast.swift` + `Sources/HomebrewClient.swift` + `Sources/UpdateSourceResolver.swift` + `Sources/Models.swift`。
  - Homebrew：`Sources/UpdateVersion.swift` + `Sources/HomebrewClient.swift`（stub `HomebrewProcessRunning` + 临时 Caskroom 目录/替身 `isExecutable`）。
  - 网络：`Sources/UpdateVersion.swift` + `Sources/UpdateNetwork.swift` + `Sources/AppleRequestQueue.swift` + `Sources/AppVersion.swift`（`URLProtocol` stub 或临时 `URLSession`；`AppleRequestQueue` 注入间隔 0 的实例）。
  - Store：`Sources/UpdateVersion.swift` + `Sources/SparkleAppcast.swift` + `Sources/HomebrewClient.swift` + `Sources/UpdateSourceResolver.swift` + `Sources/UpdateNetwork.swift` + `Sources/UpdateStore.swift` + `Sources/Models.swift` + `Sources/AppleRequestQueue.swift` + `Sources/AppVersion.swift`（stub `HomebrewProviding` / `AppStoreUpdateLookingUp` / `SparkleFeedFetching`，注入临时 `directory`、`sparkleMetadataReader`、`now`、`osVersion`、`appsProvider`、`requestLibraryRefresh`）。
- `ui-review.sh` 源码列表追加 7 个新 Sources：`Sources/UpdateVersion.swift Sources/SparkleAppcast.swift Sources/UpdateSourceResolver.swift Sources/HomebrewClient.swift Sources/UpdateNetwork.swift Sources/UpdateStore.swift Sources/UpdateUI.swift`；`Tests/UIReview.swift` 构造 `ManagerView` / `DetailView` 时可注入隔离 `UpdateStore(directory: temp, ...)` 或依赖默认参数；新增 UI 检查覆盖：列表行徽标（有/无更新、不遮挡备注图标）、详情页按来源按钮（手动/App Store/Homebrew/Sparkle/官网/系统隐藏）、Homebrew 状态展示、中英与明暗外观。
- `PreferencesTests` 自动校验中英 key 集合与占位符一致；TASK-04 可在其中增加 §3.7 新键存在性断言。
- 建议覆盖用例：
  - `UpdateVersion`：`1.2.10 > 1.2.9`、`1.0 == 1.0.0`、`v2.0.0 > 1.9.9`、`1.2.3-beta.1 < 1.2.3`、`1.2.3,456` 不视为高于 `1.2.3`、`abc` 保守返回 `.orderedSame`、空 installed 处理。
  - `UpdateURL`：拒绝 ftp/file/javascript、拒绝 `raw.githubusercontent.com` / `*.github.io` / CDN 子域、允许 `https://www.iina.io/` 与 `https://github.com/foo/bar`（cask homepage）；`hostRoot("https://www.iina.io/appcast.xml")` → `https://www.iina.io/`；`searchURL` 编码空格与中文；`appStoreURL` country/language 规范化。
  - `SparkleAppcastParser`：标准 RSS + `sparkle:` 命名空间、`shortVersionString` 优先、item 无 shortVersion 回退 build、minimumSystemVersion 过滤、channel 过滤、稳定通道跳过 beta/pre-release、仅 delta item 不崩溃、非法 XML 返回 nil、合法空 feed 返回 `latest = nil`。
  - `UpdateSourceResolver`：手动导入优先、系统 `/System/` 与 `com.apple.*`、App Store 优先于 Homebrew、Homebrew 优先于 Sparkle、Sparkle framework/SUFeedURL/SUPublicEDKey 判定、其余 website；`SparkleMetadata.read` 对临时 bundle 目录读取 `SUFeedURL`/Sparkle.framework。
  - `HomebrewCaskScanner`：合法/非法 token、Caskroom 符号链接解析到真实 `/Applications` 路径、多版本取高版本、缺失目标跳过；`ProcessHomebrewRunner` 参数校验（可只验证传入 stub 的 arguments 永不含 shell）；`classifyUpgradeResult`：成功、权限标记、超时、非法 token、错误输出截断；`caskInfo`/`outdatedCasks` JSON 解析与失败回退；`upgrade` 调用参数严格为 `["upgrade", "--cask", token]`。
  - `UpdateNetwork`：App Store lookup 批量 ≤10、429 抛 `rateLimited`、非 2xx/超大抛错、kind 过滤与 id 过滤；Sparkle fetch 非 http(s) 拒绝、>2MB 抛 `.tooLarge`、非 2xx 抛错。
  - `UpdateStore`：本地来源立即发布（无网络）、App Store/Homebrew/Sparkle 可用性判断与反降级、缓存 6h 命中不请求、force 忽略缓存、检查失败保留旧结果、429 中止剩余 Apple 请求、Sparkle 并发 ≤4、Homebrew 单飞（重复触发返回）、升级前 `upToDate` 不调用 `upgrade`、升级成功更新状态并调用 `requestLibraryRefresh`、失败/权限/超时/无效 token 分类、缓存文件往返与损坏容错、`flush()` 落盘、`cancel()` 取消调度。
- 真实应用验收（AGENTS.md）：`./build.sh` → `zsh test.sh` → 替换 `/Applications/AppNotes.app`（保留用户数据哈希记录）→ 启动新版本，在真实界面核对：列表「可更新」提示（Homebrew / App Store / Sparkle 各一例，不遮挡备注图标）、详情页各来源按钮与帮助、官网/搜索兜底打开浏览器、Homebrew 对已知可更新 cask 执行成功并刷新版本（或按需验证失败/权限路径而不实际修改用户应用）、中英文切换、深色/浅色外观；记录用户数据文件未变化。

---

## 8. 风险与应对

| 风险 | 概率 | 影响 | 应对 |
|------|------|------|------|
| Homebrew 7 untrusted tap 导致 `brew info`/`list --versions` 失败 | 高 | 中 | 映射改用 Caskroom 文件系统扫描；caskInfo 失败回退 outdated；仍失败保留旧缓存/显示可复制终端命令，不崩溃 |
| `auto_updates` cask（如 bowel/maccy）不在 `brew outdated` 列表 | 高 | 中 | 以 `brew info --cask --json=v2 <token>` 的 `version` 与实际 bundle 版本比较；升级仍用显式 token 的 `brew upgrade --cask` |
| 应用自带 Sparkle 已升级到比 cask 更新版本 | 中 | 高（降级） | 升级前用实际 `CFBundleShortVersionString` 与 cask 最新版本比较，不更新则 `upToDate` 不启动进程 |
| 前台升级耗时/需权限/需退出应用 | 高 | 中 | 后台执行、非交互 stdin、超时 600s、输出上限、失败分类与终端命令提示；不收集密码 |
| Sparkle appcast 结构差异（渠道、delta、最低系统） | 中 | 低 | 兼容属性/子元素、过滤系统版本/渠道/预发布；解析失败保留旧缓存并静默 |
| 30+ 应用后台请求造成延迟或限流 | 中 | 中 | App Store 批量 ≤10 + `AppleRequestQueue`；Sparkle 并发 4、超时、6h 缓存；启动延迟 5s；失败静默 |
| 官网推导误指向非官网 | 中 | 低 | `isOfficialHost` 过滤 raw/CDN/Pages；cask homepage 优先；无法确定走搜索兜底 |
| 列表徽标挤压备注图标或影响选中 | 低 | 中 | 徽标固定尺寸放备注图标前、行尾 HStack 不改变 List selection 与 tag；TASK-04 UIReview 断言像素/帧 |
| 网络缓存污染/写脏用户数据 | 低 | 高 | 独立 `update-checks.json`；不修改既有用户数据文件；TASK-04 测试使用临时目录并注入 stub |
| `ui-review.sh`/现有 UIReview 因新增按钮或源码列表失败 | 中 | 中 | TASK-04 同步源码列表与基线断言；本方案保持既有 header 结构与默认参数兼容 |
| 退出时 brew 升级子进程继续运行 | 低 | 中 | `cancel()` 不杀 brew 进程避免半安装；文档说明，启动后可检测版本/重新更新 |
| AppNotes 自身被识别为官网应用 | 低 | 低 | 来源解析将自身 bundleID 视为系统应用，不显示更新动作 |

---

## 9. 关键决策记录与遗留问题

1. **Caskroom 文件系统映射优先于 brew 命令行查询**：解决 `brew list --cask --versions` 在 untrusted tap 下失败的问题，映射精确到符号链接真实路径且离线可测；brew 命令行仅用于 cask 最新版本、homepage 与升级。
2. **Homebrew 检测以 cask 元数据 `version` 与实际 bundle 版本比较**，不以 `brew outdated` 为唯一依据：覆盖 `auto_updates` cask 且满足反降级要求；`brew outdated` 仅作 `caskInfo` 失败时回退。
3. **全局 Homebrew 单飞**：同一时间仅一个 brew 升级进程，既满足同一应用单飞，也避免不同应用并发 brew 锁冲突；UI 以 `activeHomebrewPath` 禁用其余 Homebrew 按钮并提示。
4. **缓存独立 `update-checks.json`、TTL 6h**：与 24h 详情缓存、30 天描述索引解耦；检测失败静默保留旧结果。
5. **官网解析把 `SUFeedURL` 主机推导与 appcast `<link>` 作为元数据推导来源**，并过滤内容/CDN/Pages 域名；无可用线索统一搜索兜底（Bing「应用名 + 官网」）。
6. **搜索兜底选择 Bing**：无需登录、国内可达性更好、支持中文查询；仅用系统浏览器打开，不增加应用内网络请求。
7. **遗留问题**：真实验收阶段不未经确认实际升级用户已安装应用（只验证可更新展示、或由用户确认后对可更新 cask 执行一次并记录）；Homebrew untrusted tap 的 cask 无法通过 `brew info` 获取 homepage/latest 时仅能靠 outdated 回退或提示终端命令；后续如需支持 Sparkle 渠道（beta）可在 `UpdateStore` 传入 `channel` 参数扩展。
