# TASK-02 execution-plan（扁平并行任务列表）
# 说明：
# - 所有 PT 间无依赖，可全部并行；files_whitelist 全局互斥（绝对路径）。
# - 跨文件接口以 tech-design.md §3.3 冻结契约为准；各 PT 严格按契约中的类型名、字段、方法签名实现，不新增白名单外文件。
# - 测试文件、test.sh、ui-review.sh、Tests/UIReview.swift 由 TASK-04 负责，不进入本计划。
# - 本次不涉及项目 HTTP API，无需 api-docs.md 任务。
# - 不写入 04-e2e/ 或 05-knowledge/ 正式目录。

task_slug: app-update-actions

parallel_tasks:
  - id: PT-01
    title: 实现版本比较、URL/官网过滤、Sparkle appcast 解析与来源判定纯逻辑
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateVersion.swift
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/SparkleAppcast.swift
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateSourceResolver.swift
    pseudocode: |
      1. Sources/UpdateVersion.swift：仅 import Foundation，实现 UpdateVersion.compare/isNewer（去前导 v、+ 元数据、逗号 build 号；按 . 分段比较前导数字；预发布后缀小于正式版；无法解析返回 .orderedSame）。
      2. 在同一文件实现 UpdateURL.web(string:)/web(url:)/officialWeb(string:)/officialWeb(url:)/hostRoot(of:)/isOfficialHost(_:)：仅 http/https 且 host 非空；official 过滤 raw.githubusercontent.com、githubusercontent.com、github.io、gitlab.io、pages.dev、netlify.app、vercel.app、cloudfront.net、amazonaws.com、googleapis.com、azureedge.net、fastly.net、jsdelivr.net、sourceforge.net、bitbucket.io、codeberg.page、firebaseapp.com、web.app、supabase.co 及其子域；hostRoot 生成 https://<host>/。
      3. 在同一文件实现 UpdateDestination.appStoreURL(appStoreID:country:language:)（小写 2 位国家否则 us；zh-Hans → l=zh-Hans-CN，其它 en-US；platform=mac）、searchURL(appName:)（Bing 搜索“应用名 官网”，URLComponents 编码，失败回退 https://www.bing.com/）、websiteURL(homepage:appName:)（web 校验失败则 searchURL）。
      4. Sources/SparkleAppcast.swift：定义 SparkleItem/SparkleAppcast（字段与 tech-design §3.3.2 一致，displayVersion = shortVersion ?? buildVersion），用 XMLParser（shouldResolveExternalEntities=false，shouldProcessNamespaces=false）解析 rss/channel 的 item 与 channel 级 link；收集 title/link/pubDate/sparkle:minimumSystemVersion/sparkle:channel 及 enclosure 的 url、sparkle:version、sparkle:shortVersionString、sparkle:channel、sparkle:deltaFrom、sparkle:os（同时兼容无 sparkle: 前缀属性）。
      5. SparkleAppcastParser.parse(data:currentOSVersion:channel:)：非法 XML 或根非 rss/channel 返回 nil；合法无 item 返回 Appcast(latest:nil)；downloadURL 取首个非 delta enclosure 并经 UpdateURL.web；候选仅保留有版本号者；过滤 sparkle:os 非 macos、minimumSystemVersion 高于当前系统、稳定通道下带 channel 或预发布标记（alpha/beta/rc/dev/preview/nightly/canary）的 item；目标 channel 非空时接受无 channel 或相同 channel；按 UpdateVersion.compare(displayVersion) 取最大（相等取靠后）为 latest。
      6. Sources/UpdateSourceResolver.swift：定义 SparkleMetadata（feedURL/publicKey/hasSparkleFramework/isBuiltInUpdater/read(bundlePath:)，Bundle 读 SUFeedURL 与 SUPublicEDKey，检查 Contents/Frameworks/Sparkle.framework，不抛错不联网）；定义 UpdateSourceKind（rawValue 为 system/manual/appStore/homebrew/sparkle/website，titleKey = "update.source.\(rawValue)"）与 UpdateSource（system/manual(appStoreID:country:)/appStore(appStoreID:country:)/homebrew(HomebrewCaskMapping)/builtInUpdate(feedURL:)/website，kind 与 caskToken 计算属性）。
      7. UpdateSourceResolver.resolve(app:cask:sparkle:) 按 tech-design §3.1 顺序判定：manual → 系统（path 前缀 /System/、bundleID 前缀 com.apple.、bundleID == Bundle.main.bundleIdentifier）→ appStoreID → cask != nil → sparkle.isBuiltInUpdater → website。
      8. 实现 WebsiteResolver.resolve(caskHomepage:appcastLink:feedURL:)（cask homepage 经 web 校验 → appcastLink 经 officialWeb → feedURL 的 hostRoot 经 officialWeb → nil）与 sparkleHomepage(feedURL:appcastLink:)；所有类型为 internal，可离线编译测试，不引用 SwiftUI/AppKit/Process/网络 API。
    acceptance:
      - "三个文件均存在，且仅 import Foundation（无第三方依赖、无网络/Process 调用）"
      - "UpdateVersion.compare/isNewer 对 1.2.10>1.2.9、1.0==1.0.0、v2.0.0>1.9.9、1.2.3-beta.1<1.2.3、1.2.3,456 不高于 1.2.3、无法解析返回 .orderedSame 的语义与 tech-design §3.3.1 一致"
      - "UpdateURL 拒绝非 http/https、raw.githubusercontent.com、*.github.io 与 CDN/Pages 域名；UpdateDestination.appStoreURL/searchURL/websiteURL 输出与契约一致且不强制解包崩溃"
      - "SparkleAppcastParser 能解析带 sparkle: 命名空间的 RSS；minimumSystemVersion、channel、预发布、delta-only、非法 XML、空 feed、shortVersionString 缺失回退 build 的行为与 §3.3.2 一致"
      - "SparkleMetadata.read、UpdateSourceResolver.resolve 优先级与 WebsiteResolver.resolve 顺序与 §3.1/§3.3.3 完全一致，所有声明签名与冻结契约一致"
  - id: PT-02
    title: 实现 Homebrew cask 映射、安全 Process 执行与 brew JSON 解析客户端
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift
    pseudocode: |
      1. import Foundation；定义 HomebrewCaskMapping（token/installedVersion/appPath/caskroomAppPath，Equatable+Hashable+Sendable）、HomebrewExecResult（exitCode/stdout/stderr/timedOut/outputTruncated）、HomebrewCaskInfo、HomebrewOutdatedCask、HomebrewUpgradeOutcome，字段与 tech-design §3.3.4 完全一致。
      2. HomebrewCaskScanner：isValidToken 使用正则 ^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$；normalizedPath 使用 URL(fileURLWithPath:).resolvingSymlinksInPath().standardizedFileURL.path；scan(roots:) 遍历 root/<token>/<version>/*.app，过滤非法 token 与不存在目录，appPath 取符号链接解析后的真实路径，按 normalizedPath(appPath) 建键，同路径多版本取 UpdateVersion.compare 更高者（调用 PT-01 UpdateVersion，接口见 §3.3.1）。
      3. 定义 protocol HomebrewProcessRunning: Sendable 与 struct ProcessHomebrewRunner：Async 封装 Process，executableURL 用固定候选路径、arguments 原样传数组，绝不使用 /bin/sh 或 -c 或字符串拼接；standardInput = FileHandle.nullDevice。
      4. ProcessHomebrewRunner 环境设置：继承现有环境并注入 HOMEBREW_NO_AUTO_UPDATE=1、HOMEBREW_NO_INSTALL_CLEANUP=1、HOMEBREW_NO_ENV_HINTS=1、HOMEBREW_NO_ANALYTICS=1、HOMEBREW_COLOR=0、NONINTERACTIVE=1，PATH 前置 brew 所在目录。
      5. ProcessHomebrewRunner 管道与超时：stdout/stderr Pipe 在 run 前设置 readabilityHandler 异步读取并按 outputLimit 字节封顶，超限置 outputTruncated 并 terminate；超时后 terminate，2 秒后仍未退出则 kill(pid, SIGKILL) 并置 timedOut；用 terminationHandler + CheckedContinuation 且保证只 resume 一次；启动失败返回 exitCode=-1 与 stderr 错误描述。
      6. 定义 protocol HomebrewProviding: Sendable 与 actor HomebrewClient，init(brewPathCandidates:caskroomRoots:runner:isExecutable:) 默认值严格按 §3.3.4；caskMappings() 调 HomebrewCaskScanner.scan；路径候选取首个 isExecutable 为 true 的文件，找不到时 caskInfo/outdatedCasks 返回 nil/空、upgrade 返回 exitCode 127。
      7. caskInfo(for:)：校验 isValidToken；执行 ["info","--cask","--json=v2",token]（timeout 20、outputLimit 4_000_000），仅成功且未超时/未截断时用 JSONSerialization 解析 casks[0] 的 version（trim 非空）、homepage（UpdateURL.web(string:)）、auto_updates；outdatedCasks()：执行 ["outdated","--cask","--json=v2"]（timeout 25、outputLimit 4_000_000）解析 casks[].name/current_version；upgrade(token:)：非法 token 返回失败结果，否则执行 ["upgrade","--cask",token]（timeout 600、outputLimit 2_000_000）。
      8. classifyUpgradeResult(_:token:)：timedOut → .timedOut；非法 token → .invalidToken；exitCode == 0 → .succeeded；合并输出命中权限标记（sudo/password/permission denied/operation not permitted/eacces/administrator/not writable/requires admin/must be run，大小写不敏感）→ .needsPermission(command: "brew upgrade --cask \(token)")；否则 .failed(detail: 末行非空错误截断 ≤240 字符)。
      9. 所有 JSON 字段缺失/类型异常按 nil 或默认值处理，不抛错、不崩溃；不修改 UpdateVersion.swift，不引入白名单外文件。
    acceptance:
      - "Sources/HomebrewClient.swift 存在，声明的类型、协议、方法签名与 tech-design §3.3.4 完全一致"
      - "ProcessHomebrewRunner 使用 Process.executableURL + arguments 数组且无 /bin/sh、无 -c、无命令字符串拼接；stdin 为空设备；设置 NONINTERACTIVE=1 与各项 HOMEBREW_NO_* 环境变量；输出读取有上限并在超限时 terminate；有超时终止与单次 continuation resume"
      - "HomebrewCaskScanner.scan 对临时 Caskroom 目录可解析符号链接映射并忽略非法 token、缺失 .app 与不存在目录；多版本取高版本"
      - "caskInfo/outdatedCasks/upgrade 的参数数组分别为 [\"info\",\"--cask\",\"--json=v2\",token]、[\"outdated\",\"--cask\",\"--json=v2\"]、[\"upgrade\",\"--cask\",token]；非法 token 不启动进程"
      - "classifyUpgradeResult 覆盖成功、权限标记、超时、非法 token、普通失败与错误详情截断 ≤240 字符，且 upgrade 执行前不绕过 token 校验"
  - id: PT-03
    title: 实现 App Store 批量更新查询与 Sparkle appcast 抓取客户端
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateNetwork.swift
    pseudocode: |
      1. import Foundation；定义 enum UpdateNetworkError: Error { case invalidURL, invalidResponse, tooLarge }；定义 protocol AppStoreUpdateLookingUp: Sendable（lookup(ids: [Int64], country: String) async throws -> [Int64: String]）。
      2. actor AppStoreUpdateClient: AppStoreUpdateLookingUp：init(session: URLSession? = nil, requestQueue: AppleRequestQueue = .shared)；lookup 过滤 id > 0、去重并 prefix(10)，为空返回 [:]，country 规范化小写 2 位 ASCII 否则 "us"。
      3. 构造 URL https://itunes.apple.com/lookup?id=<逗号分隔>&entity=macSoftware&country=<country>&lang=en_us；默认使用 ephemeral URLSession（请求超时 18s、资源 30s）与 User-Agent AppNotes/\(AppVersion.current) (macOS; App updates)；注入 session 时直接使用。
      4. 请求必须经 requestQueue.data(from:session:) 发出；若返回 HTTP 429 抛 AppleRequestError.rateLimited(AppleRequestQueue.retryDate(Retry-After, now: Date()))；非 2xx 或 data.count > 5_000_000 抛 .invalidResponse；URL 构造失败抛 .invalidURL；不吞掉 CancellationError 与 AppleRequestError。
      5. 用私有 Decodable 解 { results: [{ trackId: Int64?, version: String?, kind: String? }] }；仅保留 trackId 属于请求集合、kind 为空或 mac-software/software、version trim 非空的条目，返回 [trackId: version]。
      6. 定义 protocol SparkleFeedFetching: Sendable（fetchFeed(url: URL) async throws -> Data）与 actor SparkleFeedClient: SparkleFeedFetching，静态常量 maxFeedBytes = 2_000_000，init(session: URLSession? = nil)。
      7. SparkleFeedClient.fetchFeed：先用 UpdateURL.web(url:) 校验（PT-01 契约 §3.3.1），失败抛 .invalidURL；默认 ephemeral URLSession（请求超时 15s、资源 25s，User-Agent 同上），URLRequest.cachePolicy = .reloadIgnoringLocalCacheData；非 2xx 抛 .invalidResponse；data.count > maxFeedBytes 抛 .tooLarge；不经过 AppleRequestQueue。
      8. 网络客户端只使用冻结契约中已有类型（AppleRequestQueue、AppVersion、AppleRequestError、UpdateURL），不新增白名单外文件，不发起任何其他网络请求。
    acceptance:
      - "Sources/UpdateNetwork.swift 存在，类型/协议/初始化器/方法签名与 tech-design §3.3.5 完全一致"
      - "AppStoreUpdateClient.lookup 对 ids 去重、截断至 10 个、过滤非正 id；URL 包含 entity=macSoftware、country 与 lang=en_us，country 非 2 位字母时回退 us"
      - "App Store 请求唯一通过 requestQueue.data(from:session:) 发出；429 映射为 AppleRequestError.rateLimited，非 2xx 与超大响应抛 UpdateNetworkError，解码仅保留匹配 id、合法 kind 与非空 version"
      - "SparkleFeedClient 拒绝非 http/https URL；超过 2_000_000 字节抛 .tooLarge；非 2xx 抛 .invalidResponse；请求使用 reloadIgnoringLocalCacheData 与 15s/25s 超时配置"
      - "文件无第三方依赖、无 Process/shell 调用、无硬编码密钥或环境地址；不修改其他文件"
  - id: PT-04
    title: 实现 UpdateStore 更新检测、缓存、来源发布与 Homebrew 单飞升级状态机
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift
    pseudocode: |
      1. import Foundation；定义 HomebrewFailureReason、HomebrewUpdatePhase、AppUpdateState（含 kind 计算属性）、UpdateCacheRecord，字段/枚举 case 与 tech-design §3.3.6 完全一致。
      2. @MainActor final class UpdateStore: ObservableObject：实现 §3.3.6 全部存储属性（states/isChecking/activeHomebrewPath/lastCheckedAt）与 init 默认参数（directory/homebrew/lookup/appcastClient/appsProvider/requestLibraryRefresh/sparkleMetadataReader/now/osVersion）；static let shared 使用 AppLibrary.shared.apps 与 AppLibrary.shared.refresh()；cacheInterval=6h、checkBatchSize=10、appcastConcurrency=4。
      3. 缓存：默认目录 ~/Library/Application Support/AppNotes，文件 update-checks.json，顶层 {"schemaVersion":1,"records":{path:UpdateCacheRecord}}；load 容错（缺失/损坏/解码失败为空）；save 使用专用串行 DispatchQueue 异步原子写，flush() 同步写；合并规则按 §3.3.6：仅 sourceKind 匹配、homebrew caskToken 匹配、sparkle feedURL 匹配时复用远程字段，updateAvailable 一律用 UpdateVersion.isNewer(latest, app.version) 重算，website/manual/system 恒 false，并保留 homebrewPhase。
      4. ensureLocalState(for:)：已有同版本状态直接返回；否则取缓存的 caskMappingsCache（为空则调 homebrew.caskMappings()），Task.detached 读取 sparkleMetadataReader(app.path)，UpdateSourceResolver.resolve 后合并缓存并复制字典发布（无网络）；state(for:) 纯返回 states[app.path]。
      5. scheduleCheck(delay:)：取消旧防抖 Task，延迟后 Task(priority: .utility) 调 refresh(apps: appsProvider(), force: false)；refresh 防重入（isChecking 时置 needsAnotherPass/pendingForce 并在结束后补跑）；先完成本地来源解析并立即发布全部 state，再挑选 kind ∈ {appStore, homebrew, sparkle} 且 (force 或缓存过期) 的应用远程刷新；passToken 失效或 Task 取消时提前结束且不发布旧结果。
      6. App Store 远程：按 country 分组、ids 去重后每批 ≤10 顺序调用 lookup.lookup；AppleRequestError.rateLimited 中止剩余所有 App Store 请求并保留旧状态；其它错误静默继续；成功则以 versions[id] 更新 latestVersion/updateAvailable/checkedAt 与缓存记录并发布。
      7. Homebrew 远程：按 token 分组调 homebrew.caskInfo(for:)；失败时本轮懒加载一次 homebrew.outdatedCasks() 回退 current_version；latest 为空则保留旧状态；成功则更新 latestVersion/updateAvailable（与 app.version 比较）、homepage（info.homepage 优先）、caskToken、checkedAt 与缓存并发布。
      8. Sparkle 远程：feedURL 为空跳过；按顺序每 4 个 chunk 用 TaskGroup 并发 appcastClient.fetchFeed，组间检查取消/passToken；成功且 parse 返回非 nil 时取 parsed.latest?.displayVersion 为 latest、homepage 用 WebsiteResolver.resolve(caskHomepage:nil, appcastLink:parsed.channelLink, feedURL:)，latest 为空则 updateAvailable=false，更新缓存（含 sparkleFeedURL）并发布；抓取/解析失败静默保留旧状态。
      9. refresh 结束：lastCheckedAt=now()、保存缓存、isChecking=false；若 needsAnotherPass 延迟 2s 用 appsProvider() 以 pendingForce 再跑；cancel() 取消防抖与刷新任务但不杀 brew 进程。
      10. startHomebrewUpdate(for:)：全局单飞 guard activeHomebrewPath == nil；取状态并确认 source == .homebrew(mapping)，否则返回；token 合法性失败置 .failed(.invalidToken,nil,command)；置 activeHomebrewPath 并发布 .running；重新读取 Bundle(path:)?.CFBundleShortVersionString ?? app.version 与 caskInfo/outdated 最新版本；latest 缺失置 .versionUnavailable(command)；!isNewer(latest, installed) 置 .upToDate(installed) 并更新缓存且不调用 upgrade；否则 await homebrew.upgrade(token:) 并用 HomebrewClient.classifyUpgradeResult 分类：成功置 installedVersion/latestVersion=latest、updateAvailable=false、.succeeded(version:latest)、更新缓存、保存并调用 requestLibraryRefresh()；needsPermission/timeout/invalidToken/failed 分别映射到对应 phase 且保留可更新状态；所有路径最终清空 activeHomebrewPath 并保存缓存；clearHomebrewPhase(for:) 清除指定 path 的 homebrewPhase 并发布。
    acceptance:
      - "Sources/UpdateStore.swift 存在，UpdateStore 的 @MainActor/@Published 属性、init 默认参数、static shared、常量与方法签名与 tech-design §3.3.6 完全一致"
      - "本地来源解析与缓存合并不访问网络；refresh 先发布本地状态再执行远程检测；缓存文件路径为 Application Support/AppNotes/update-checks.json 且含 schemaVersion=1 与 records，损坏文件按空启动"
      - "App Store 分组批量 ≤10 经 AppStoreUpdateLookingUp 调用；429 中止剩余 App Store 分组；Homebrew 失败回退 outdatedCasks；Sparkle 每批并发 ≤4 且解析失败保留旧状态；所有远程失败均不弹窗、不清空已有 latestVersion/updateAvailable"
      - "缓存 6h 内不重复远程检测，force=true 忽略 TTL；sourceKind/caskToken/sparkleFeedURL 不匹配时不复用旧远程字段；updateAvailable 始终由版本比较得出（website/manual/system 为 false）"
      - "startHomebrewUpdate 全局单飞；token 非法不调用 upgrade；latest 缺失不调用 upgrade；!isNewer(latest, installed) 返回 .upToDate 且不调用 upgrade；成功更新状态/缓存并调用 requestLibraryRefresh；失败保留 updateAvailable 并映射 .needsPermission/.failed(超时/无效 token/命令失败)；所有路径清空 activeHomebrewPath"
      - "cancel() 不终止正在运行的 brew 进程；flush() 同步写入合法 JSON 缓存；不引用白名单外新类型签名与契约一致"
  - id: PT-05
    title: 实现列表可更新徽标、详情页更新按钮与 Homebrew 状态反馈并接入视图
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateUI.swift
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/Views.swift
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/DetailView.swift
    pseudocode: |
      1. 新建 Sources/UpdateUI.swift（import SwiftUI、AppKit）：实现 UpdateBadgeView（@EnvironmentObject preferences、let update: AppUpdateState?）：仅 updateAvailable == true 时渲染胶囊（arrow.down.circle.fill + preferences.text("update.badge")，10pt、AppSurface.accent 前景与 opacity(0.12) 背景、.fixedSize()），.help/.accessibilityLabel 使用 preferences.text("update.badge.help", preferences.text(kind.titleKey), latest ?? "—", installed ?? "—")，accessibilityIdentifier("sidebar.updateBadge")；否则 EmptyView。
      2. 实现 AppUpdateActionsView（@EnvironmentObject preferences、let app: AppEntry、@ObservedObject var updates: UpdateStore、let storeURL: URL?）：从 updates.state(for: app) 取状态，为 nil 时 .task(id: app.path) 调 updates.ensureLocalState(for: app) 并返回 EmptyView；非 nil 时也挂 .task(id: app.path) 调 ensureLocalState；按 state.source 分支按 §3.3.7 使用 AppActionStyle(.primary) 按钮，语言取 preferences.language.resolvedIdentifier()。
      3. 按钮动作：manual 打开 storeURL ?? appStoreID 的 UpdateDestination.appStoreURL ?? searchURL；appStore 打开 storeURL ?? appStoreURL；homebrew 调 Task { await updates.startHomebrewUpdate(for: app) }，phase 为 .running 或 activeHomebrewPath == app.path 时显示 ProgressView + update.homebrew.runningAction，activeHomebrewPath != nil 时 .disabled(true)，被其他应用占用时 help 用 update.homebrew.busy 否则 combinedHelp(preferences.text("update.homebrew.help", mapping.token)); sparkle/website 使用 UpdateDestination.websiteURL(homepage: state.homepage, appName: app.name) 并按 homepage 是否存在选择 action/searchAction 与 help/searchHelp；system 返回 EmptyView；所有分支加 accessibilityIdentifier("detail.updateAction")。
      4. 实现 combinedHelp(baseKey:state:)：基础 help 文案；若 state.updateAvailable 且 latestVersion 非空则在下一行追加 preferences.text("update.badge.help", 来源标题, 最新, 已安装)；所有打开 URL 统一 NSWorkspace.shared.open(url)。
      5. 实现 UpdateStatusView（@EnvironmentObject preferences、let app: AppEntry、@ObservedObject var updates: UpdateStore）：读取 updates.state(for: app)?.homebrewPhase，nil 或非 homebrew 返回 EmptyView；按 .running/.succeeded/.upToDate/.needsPermission/.versionUnavailable/.failed 渲染 §3.3.7 所列文案，命令行使用等宽字体 + textSelection(.enabled) + 既有 CopyButton(text:)，外层 accessibilityIdentifier("detail.updateStatus")，不弹窗。
      6. 修改 Sources/Views.swift：ManagerView 在 descriptionPrefetcher 之后新增 @ObservedObject var updateStore: UpdateStore = .shared；appList 的 SidebarRow 调用追加 update: updateStore.state(for: result.app)；DetailView 调用在 onCreateCategory 之后传入 updateStore: updateStore；SidebarRow 在 result 之后新增 var update: AppUpdateState? = nil，尾部改为 HStack(spacing: 6) { UpdateBadgeView(update: update); 现有备注图标 }，保持 help、accessibilityElement(children: .combine)、accessibilityValue、tag/选中与行内边距不变。
      7. 修改 Sources/DetailView.swift：仅新增 @ObservedObject var updateStore: UpdateStore = .shared（置于 @ObservedObject var monitor 之后、@State 属性之前），同文件其他类型/扩展保持一致；header 的 ViewThatFits 第一分支在可选 openButton 之后、headerActions 之前插入 AppUpdateActionsView(app: app, updates: updateStore, storeURL: storeDestination)，第二分支在可选 openButton 之后、溢出 Menu 之前插入同一个 AppUpdateActionsView；ViewThatFits 之后插入 UpdateStatusView(app: app, updates: updateStore)；不改动现有 header、tab、overview、ConfirmationDialog 与加载逻辑。
      8. 不引用白名单外未定义类型；严格使用 tech-design §3.3.6/§3.3.7/§3.7 的 UpdateStore、AppUpdateState、AppUpdateActionsView 等签名与本地化键，不修改其他文件，不新增设置项/菜单/弹窗。
    acceptance:
      - "Sources/UpdateUI.swift 存在，UpdateBadgeView/AppUpdateActionsView/UpdateStatusView 声明与 tech-design §3.3.7 一致，且使用 §3.7 中存在的本地化键"
      - "UpdateBadgeView 仅在 updateAvailable == true 时显示胶囊，固定尺寸并位于备注图标之前，带 update.badge.help 的 help/accessibilityLabel 与 accessibilityIdentifier sidebar.updateBadge"
      - "AppUpdateActionsView 按 source 分支展示对应按钮与文案：manual 下载、appStore 更新、homebrew 更新（运行中禁用并显示 ProgressView，其他应用占用时禁用并提示 busy）、sparkle/website 按 homepage 存在与否切换官网/搜索兜底、system 无按钮；所有按钮使用 UpdateDestination 生成/校验 URL 且带 detail.updateAction 标识"
      - "UpdateStatusView 覆盖 running/succeeded/succeededVersion/upToDate/upToDateHelp/needsPermission/versionUnknown/failed(含 timeout、invalidToken、detail) 并展示可复制终端命令；非 Homebrew 或无 phase 时不渲染；带 detail.updateStatus 标识"
      - "Views.swift 仅新增 updateStore 注入与 SidebarRow 徽标展示，备注图标、行选中、搜索高亮、accessibility 语义与其余布局保持原样；DetailView.swift 仅在 header 操作行插入 AppUpdateActionsView（窄宽度分支位于溢出 Menu 之前以保持动作可见）并在下方插入 UpdateStatusView，不破坏 ViewThatFits 折叠与现有按钮"
      - "两个修改文件可被 TASK-04 加入 ui-review.sh 后与新增 Sources 一并编译（不引用未声明成员、不强制解包、不改变既有 init 默认兼容性）"
  - id: PT-06
    title: 接入应用生命周期调度、同步中英本地化文案并更新 README
    files_whitelist:
      - /Users/kingsley/Documents/code/swift/app-notes/Sources/main.swift
      - /Users/kingsley/Documents/code/swift/app-notes/Resources/zh-Hans.lproj/Localizable.strings
      - /Users/kingsley/Documents/code/swift/app-notes/Resources/en.lproj/Localizable.strings
      - /Users/kingsley/Documents/code/swift/app-notes/README.md
    pseudocode: |
      1. 修改 Sources/main.swift：找到 applicationDidFinishLaunching 中 library.$apps.dropFirst().sink { _ in Task { @MainActor in DescriptionPrefetcher.shared.schedule() } }，在同闭包内追加 UpdateStore.shared.scheduleCheck(delay: 5)。
      2. 在 applicationWillTerminate 现有清理逻辑中追加 UpdateStore.shared.cancel() 与 UpdateStore.shared.flush()，保留 monitor.stop()、DescriptionPrefetcher.shared.cancel() 与原有 flush 行为顺序；不新增菜单项、快捷键、设置项与 preferencesChanged 逻辑。
      3. 修改 Resources/zh-Hans.lproj/Localizable.strings：在文件末尾按 tech-design §3.7 表格逐条追加 34 个 update.* 键，使用 "key" = "value"; 格式并确保文件以分号结束、无重复 key、占位符与表格一致（update.badge.help 三个 %@；update.homebrew.help、update.homebrew.succeededVersion、update.homebrew.upToDateHelp 各一个 %@）。
      4. 修改 Resources/en.lproj/Localizable.strings：按同一顺序追加同名 34 个键，英文值与占位符与 §3.7 表格完全一致，中英 key 集合、顺序与占位符数量一致，不修改既有键与既有文案。
      5. 检查两份 Localizable.strings 语法合法（键值对以分号结尾、引号闭合、无裸换行），确保 PreferencesTests 的 key 集合一致性、非空与占位符一致性校验可通过对新键生效。
      6. 修改 README.md：补充应用更新/下载功能说明——来源优先级（手动导入→系统→App Store→Homebrew→Sparkle→官网）、列表行“可更新”提示与悬停说明、详情页按来源按钮、Homebrew 后台单飞更新与反降级/权限提示/失败终端命令/完成后刷新、Sparkle 安全回退官网不自行下载替换、官网解析顺序与搜索兜底。
      7. README 数据与隐私段落补充：新增独立缓存 ~/Library/Application Support/AppNotes/update-checks.json（6 小时 TTL，检查失败静默保留旧结果）、App Store 查询复用限速队列、Sparkle appcast 抓取、所有打开链接仅 http/https/标准 App Store 链接、不收集管理员密码、不修改备注/分类/关注/商店缓存等既有数据。
      8. README 文档描述与实际行为、来源优先级、命令 `brew upgrade --cask <token>` 及界面文案保持一致，不写未实现功能；不修改其他文件。
    acceptance:
      - "Sources/main.swift 在应用库发布后调用 UpdateStore.shared.scheduleCheck(delay: 5)，在 applicationWillTerminate 调用 UpdateStore.shared.cancel() 与 UpdateStore.shared.flush()，且既有启动/退出逻辑保持不变"
      - "Resources/zh-Hans.lproj/Localizable.strings 与 Resources/en.lproj/Localizable.strings 均新增 §3.7 表格全部 34 个 update.* 键，中英 key 集合与顺序一致、值非空、占位符数量一致且不重复，既有键未改动"
      - "两份 Localizable.strings 文件可被 plutil -lint 校验通过（分号/引号/语法合法）"
      - "README.md 包含来源优先级与各来源动作、列表可更新提示、详情页按钮与 Homebrew 状态反馈、Sparkle 安全回退、官网解析与搜索兜底、update-checks.json 缓存与隐私/安全边界说明，且描述与实现契约一致"
      - "仅修改白名单内四个文件，不提交 git、不写测试文件、不修改 04-e2e/ 或 05-knowledge/"
