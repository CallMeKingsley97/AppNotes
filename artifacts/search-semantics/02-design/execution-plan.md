# task_id: SEARCH-20261231-001
# stage: TASK-02
# author: 架构师
# date: 2026-12-31
# run_mode: auto
#
# 说明：
# - 所有 PT 之间无依赖，files_whitelist 全局互斥，可全部并行派发。
# - 跨文件接口签名以 02-design/tech-design.md §3.2 冻结契约为准，禁止自行改名/改签名。
# - 测试文件、test.sh、ui-review.sh、Tests/UIReview.swift 由 TASK-04 负责，不在本计划白名单内。
# - 本次无新增/修改对外 HTTP API，不需要 api-docs PT。

task_slug: search-semantics
parallel_tasks:
  - id: PT-01
    title: 实现纯逻辑搜索核心 SearchEngine（范围、规范化、多词匹配、排序、摘要、高亮）
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/SearchEngine.swift"
    pseudocode: |
      1. 新建 Sources/SearchEngine.swift，仅 import Foundation；严格按 tech-design §3.2.1 定义 SearchScope（all/name/note/description，titleKey="search.scope.\(rawValue)"）、SearchMatchField（name/identifier/note/description）、SearchResult（含 app、matchedFields、terms、nameMatchedTerms、noteMatchedTerms、descriptionMatchedTerms、descriptionSnippet、id、matchedName/matchedNote/matchedDescription）、SearchDocument（app/note/description/normalizedDescription 及默认参数 init）。
      2. 实现 SearchEngine.normalize：precomposedStringWithCompatibilityMapping → folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive], locale: en_US_POSIX) → 折叠所有连续空白/换行/全角空格为单空格并 trim；实现 queryTokens：按 Character.isWhitespace 拆分、按 normalize 结果去重并保留首次出现的原始词；实现 normalizedQuery(tokens)=normalize(tokens.joined(separator:" "))。
      3. 实现 highlightRanges(in:terms:)：对原文用 [.caseInsensitive,.diacriticInsensitive,.widthInsensitive] + en_US_POSIX 查找每个非空 term 的全部出现区间，排序并合并重叠区间，返回 [Range<String.Index>]。
      4. 实现 snippet(for:terms:radius:25)：把描述空白折叠为单空格；在折叠文本中找最早命中的 term 区间（同高亮选项）；无命中返回 nil；按 Character 向前后各扩最多 radius 个字符，截断侧加 "…"，返回摘要字符串。
      5. 实现 search(_:query:scope:limit:)：tokens 为空时返回全部文档按 name.localizedCaseInsensitiveCompare、再按 app.id 升序排序，SearchResult 字段为空（忽略 scope），limit 截断；非空时按 scope 映射允许字段（all=name+identifier+note+description；name=name+identifier；note=note；description=description），每个规范化词必须命中所选字段中至少一个（AND），命中字段取并集（OR），未全命中则排除。
      6. 排序 tier：命中 name 且 nameNorm==queryNorm 或 hasPrefix(queryNorm) → 0；命中 name → 1；命中 note → 2；命中 description → 3；仅 identifier → 4；同 tier 按名称本地化比较（localizedCaseInsensitiveCompare）、再按 app.id 升序；limit 在排序后截断。
      7. 仅当 matchedFields 含 .description 且不含 .note 时调用 snippet(for: description ?? "", terms: descriptionMatchedTerms) 填充 descriptionSnippet，否则 nil；description 匹配使用 document.normalizedDescription ?? normalize(document.description ?? "")；禁止引入任何 SwiftUI/AppKit/网络/磁盘依赖。
    acceptance:
      - "Sources/SearchEngine.swift 存在且仅依赖 Foundation 与同模块类型（不 import SwiftUI/AppKit）"
      - "声明了 tech-design §3.2.1 中全部冻结类型与静态方法签名，名称与参数完全一致"
      - "normalize 对大小写、变音符号、全半角、换行/连续空白/全角空格输出一致；queryTokens 能按空白与全角空格拆词并去重"
      - "search 支持四范围过滤、多词跨字段 AND、五档排序、同档按名称本地化排序、空查询返回全部按名称排序、limit 生效"
      - "descriptionSnippet 仅在描述命中且备注未命中时非空，摘要含前后约 25 字符窗口并在截断侧带「…」"
      - "highlightRanges 返回排序且合并后的非重叠区间，支持大小写/变音/全半角与多词"

  - id: PT-02
    title: 实现描述索引 DescriptionIndex 与后台批量补齐 DescriptionPrefetcher
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/DescriptionIndex.swift"
    pseudocode: |
      1. 新建 Sources/DescriptionIndex.swift，仅 import Foundation；按 tech-design §3.2.2 定义 DescriptionRecord、DescriptionCoverage、DescriptionTarget、DescriptionLookupHit、DescriptionLookupLoading、DescriptionLookupError、AppStoreDescriptionClient、DescriptionPrefetchStatus、DescriptionIndex、DescriptionPrefetcher，名称/字段/签名严格一致。
      2. DescriptionIndex 为 @MainActor ObservableObject：初始化时创建目录（默认 ~/Library/Application Support/AppNotes）并从 search-descriptions.json 解码 {schemaVersion, records}（损坏/缺失则空启动），提供 @Published records 与 revision、串行 DispatchQueue 异步 atomic 保存与同步 flush()。
      3. 实现静态 identity（appStoreID>0 → "track:<id>"，否则非空 bundleID → "bundle:<bundleID>"）、country（同 AppDetailsStore.country）、languageCode（zh-Hans→zh_cn 其它→en_us）、key（"identity|country|language"）、isPrefetchEligible（有身份且跳过 /System/、com.apple.*、自身 bundle；manual 导入不跳过）、staleInterval=30*86400。
      4. 实现 description(for:language:)：精确 key 优先；否则同 identity+同 language 任意 country 取 fetchedAt 最新；否则同 identity 任意 language（优先同 country 再最新）；实现 document(s)（includeDescriptions=false 时不附带描述；true 时填 text+normalizedText）、coverage(for:language:)（严格同 language 覆盖数 / 可补齐总数）、pendingTargets(for:language:now:)（无当前 key 或超过 30 天则纳入，按 key 去重并按 country/language/identity 稳定排序）。
      5. 实现 upsert 系列：trim 后空描述、空 identity、空 normalizedText（调用 SearchEngine.normalize）返回 false 不写入；否则写入 records[key]、revision += 1、异步保存并返回 true；upsert(details: AppDetails) 使用 listing.trackId/bundleId、details.country/language/fetchedAt/listing.description；upsert(app:country:language:description:fetchedAt:) 用 identity(for: app)。
      6. 实现 AppStoreDescriptionClient（actor）：ephemeral URLSession（超时 18/30，User-Agent 含 AppNotes/AppVersion.current (macOS; Search descriptions)），经 AppleRequestQueue.shared.data(from:session:) 调 https://itunes.apple.com/lookup；fetchBatch 使用 id=逗号拼接(≤10)、country、lang=languageCode，仅返回请求 id 集合结果；fetchBundle 使用 bundleId、entity=macSoftware、country、lang，仅接受 kind 为 mac-software/software 且 bundleId 相等；HTTP 429 抛 AppleRequestError.rateLimited(AppleRequestQueue.retryDate(Retry-After, now: Date()))，非 2xx 或 >5MB 抛 DescriptionLookupError.invalidResponse；解码 {results:[StoreListing]} 并映射 DescriptionLookupHit。
      7. 实现 DescriptionPrefetcher（@MainActor ObservableObject，static shared 用 index:.shared、preferences:.shared、AppStoreDescriptionClient、appsProvider{AppLibrary.shared.apps}）：schedule(delay:4) 取消旧任务并用 Task(priority:.utility) 延迟后 startAutoPass（执行时重新读取开关/apps/语言）；retry() 在开启时清 failedKeys 并立即/排队执行；setEnabled(false) 取消延迟与在途任务并重置 status、清失败，setEnabled(true) 清失败并 schedule；resetFailures()/cancel() 按契约实现。
      8. 实现一轮补齐：targets=pendingTargets.filter{!failedKeys.contains($0.key)}，初始化 status(isRunning:!targets.isEmpty,total:targets.count,...)，按 country|language 分组；trackId>0 的每 10 个一批 fetchBatch，bundle-only 逐个 fetchBundle；成功需 identity 校验（trackId/kind/bundleId）且描述非空并 upsert 成功；失败写 failedKeys、累计 failed、completed 按目标数递增；速率限制错误 lastErrorKey="search.index.error.rate" 并终止本轮剩余请求，URLError 非 cancelled→"search.index.error.network"，其它→"search.index.error.failed"；Task 取消不计失败直接停止；结束置 isRunning=false、lastFinishedAt=now、needsAnotherPass 时延迟 1s 再 schedule。
    acceptance:
      - "Sources/DescriptionIndex.swift 存在，导出类型与签名与 tech-design §3.2.2 完全一致，且不依赖 SwiftUI"
      - "search-descriptions.json 使用 {schemaVersion, records} 结构、按 identity|country|language 建键，写入含原文/预计算规范化文本/fetchedAt，原子保存且 flush() 同步落盘"
      - "description(for:language:) 实现当前语言优先、同语言跨地区与跨语言回退；coverage/pendingTargets 跳过无身份及系统/自身应用并识别 30 天过期"
      - "upsert 拒绝空描述并更新 revision；upsert(details:) 可由 AppDetails 生成 track identity 记录"
      - "DescriptionPrefetcher 按 country/language 分组且每批 ≤10、bundle-only 单独查询、仅调用 AppleRequestQueue、失败/取消/429 处理符合契约且不反复重试失败键"
      - "setEnabled(false) 立即取消任务且不发请求；retry() 清失败后重新补齐；status 字段更新完整（completed/total/succeeded/failed/lastErrorKey/lastFinishedAt）"

  - id: PT-03
    title: 实现共享搜索 UI 组件并在 SearchField 内嵌范围菜单
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/SearchUI.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/Components.swift"
    pseudocode: |
      1. 新建 Sources/SearchUI.swift（import SwiftUI），严格按 tech-design §3.2.3 实现 SearchScopeMenu(scope:index:prefetcher:)、HighlightedText(_:terms:font:color:highlightColor:)、DescriptionSnippetLabel(snippet:terms:font:lineLimit:)、SearchResultSubtitle(result:note:suggestion:font:lineLimit:)、SearchEmptyStateView(scope:apps:index:prefetcher:compact:onResetScope:)、SearchResultPresentation.matchSources(for:preferences:)。
      2. SearchScopeMenu 标签显示 preferences.text(scope.titleKey) + chevron.down；scope==.all 用 AppSurface.secondary + AppSurface.pill，否则 AppSurface.accent + semibold + accent.opacity(0.14) 胶囊底；设置 accessibilityLabel("search.scope.menu")。
      3. SearchScopeMenu 菜单内用 ForEach(SearchScope.allCases) + Toggle(Binding(get:{scope==option}, set:{if $0 { scope=option }})) 实现原生勾选；Divider 后显示 statusText（关闭→search.index.disabled；运行→search.index.progress(completed,total)；lastErrorKey→对应文案；failed>0→search.index.failed；否则→search.index.idle(index.records.count)）；当开关开启且 !prefetcher.status.isRunning 时显示 Button(search.index.retry){prefetcher.retry()}。
      4. HighlightedText 调用 SearchEngine.highlightRanges(in:terms:)，用 Text 拼接普通段（font+color）与命中段（font.weight(.semibold)+highlightColor），空 terms 或无命中退化为单段普通文本；DescriptionSnippetLabel 渲染前置胶囊 search.source.description + HighlightedText 摘要（font/lineLimit 透传，lineLimit 1 截断尾部）。
      5. SearchResultSubtitle 按顺序：matchedDescription && !matchedNote && descriptionSnippet != nil → DescriptionSnippetLabel(terms: descriptionMatchedTerms)；否则 note 为空 → 普通 Text(suggestion?.text ?? preferences.text("detail.noNote"))；否则 HighlightedText(note, terms: matchedNote ? noteMatchedTerms : [], color: .secondary)。
      6. SearchEmptyStateView 严格按 tech-design §3.2.3 的 6 个分支顺序渲染 EmptyState/ProgressView/AppActionStyle 按钮，所有文案使用冻结 key（search.index.progress/fetching.help、search.index.failed、error key、search.index.notice/notice.help/fetch、search.noResults、search.noResults.descriptionOff、search.noResults.scope/scope.help、search.scope.switchAll、search.tryAgain），重试调用 prefetcher.retry()，切换全部调用 onResetScope()。
      7. 修改 Sources/Components.swift 的 SearchField：新增 @Binding var scope: SearchScope、@ObservedObject var index: DescriptionIndex、@ObservedObject var prefetcher: DescriptionPrefetcher；在 TextField 与清除按钮之间插入 SearchScopeMenu(scope:$scope,index:index,prefetcher:prefetcher)；保持 font/padding/fieldChrome 与清除按钮行为不变；保留 AppEntry.matches 与其他类型不动。
    acceptance:
      - "Sources/SearchUI.swift 存在且声明 tech-design §3.2.3 全部组件与签名"
      - "SearchScopeMenu 具备当前范围短标签、四范围勾选、非全部强调态、底部状态文本与开启且空闲时的重试按钮"
      - "HighlightedText 同时使用字重（semibold）与颜色（AppSurface.accent）高亮命中词，且对空词/无命中安全"
      - "SearchResultSubtitle 满足描述命中且备注未命中→前置「描述」胶囊+高亮摘要；备注命中→高亮备注；仅名称命中/空备注→保留现有副标题"
      - "SearchEmptyStateView 覆盖运行进度 x/y、失败+重试、未收录+获取、关闭提示、非全部范围引导切换全部、普通无结果六种状态"
      - "Components.swift SearchField 内嵌 SearchScopeMenu 且签名与 §3.2.3 一致；其余既有代码不受影响"

  - id: PT-04
    title: 主列表、快捷搜索、分类编辑统一接入 SearchEngine 与范围/高亮/空状态
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/Views.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/OverlayViews.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/CategoryViews.swift"
    pseudocode: |
      1. Views.swift ManagerView：新增 @State scope: SearchScope = .all、@ObservedObject descriptionIndex = DescriptionIndex.shared、@ObservedObject descriptionPrefetcher = DescriptionPrefetcher.shared；filtered 改为 [SearchResult]：先按 activeFilter/activeCustomCategory 筛出 allowed，再用 descriptionIndex.documents(for: allowed, note:{store.note(for:$0.path)}, language: preferences.language.resolvedIdentifier(), includeDescriptions: preferences.searchDescriptionsEnabled) 构造 docs，调用 SearchEngine.search(docs, query: query, scope: scope)。
      2. ManagerView 列表/计数/选中收敛改用 SearchResult（.app.id）；新增 .onChange(of: descriptionIndex.revision) 调 reconcileSelection()；filter 变化时同时 query="" 且 scope=.all；query 变化时若 trim 为空置 scope=.all；SearchField 传入 scope:$scope、index:descriptionIndex、prefetcher:descriptionPrefetcher。
      3. Views.swift listEmptyState：查询 trim 非空时改为 SearchEmptyStateView(scope:scope, apps:library.apps, index:descriptionIndex, prefetcher:descriptionPrefetcher, compact:true, onResetScope:{ scope = .all })，其余分类空状态保留；SidebarRow 新增 var result: SearchResult? = nil，名称用 HighlightedText（matchedName 时传 nameMatchedTerms，否则空数组），副标题有 result 时用 SearchResultSubtitle(result:note:suggestion:font:.caption,lineLimit:1)、无 result 保持原 Text，行加 .accessibilityValue(SearchResultPresentation.matchSources(for: result, preferences: preferences) ?? "")（按非可选 result 实际写法确保可编译）。
      4. OverlayViews.swift SearchOverlayView：新增 @State scope=.all 与 descriptionIndex/descriptionPrefetcher 注入属性；results 改为 [SearchResult]：term 为空时 docs 经 SearchEngine.search(query:"",scope:.all) 后过滤 note 非空并 prefix(40)，非空时 SearchEngine.search(docs, query:term, scope:scope, limit:40)；头部插入 SearchScopeMenu；onAppear/focusSession 变化/query trim 为空均重置 scope=.all；空状态 query 空保留原 EmptyState，非空使用 SearchEmptyStateView(compact:false)。
      5. OverlayViews.swift ResultRow：新增 var result: SearchResult? = nil（位于 note 与 isHighlighted 之间）；名称用 HighlightedText，副标题 result 存在时用 SearchResultSubtitle(result:note:suggestion:nil)，保留 hover/选中/return 图标/combine，加 accessibilityValue；调用处透传 result。
      6. CategoryViews.swift CategoryAppsEditor：新增 @State scope=.all 与 descriptionIndex/descriptionPrefetcher 属性；visibleApps 改为 visibleResults:[SearchResult]（docs 用 note:{ _ in "" } 构造，空 query 用 SearchEngine.search(query:"",scope:.all)，非空按 scope 搜索）；query trim 为空与 onAppear 重置 scope=.all；SearchField 传入 scope/index/prefetcher。
      7. CategoryAppsEditor 列表行改用 result.app：名称用 HighlightedText(name, terms: matchedName ? nameMatchedTerms : [])；第二行描述命中且未命中备注且有 snippet 时用 DescriptionSnippetLabel(snippet:terms:descriptionMatchedTerms,font:.caption,lineLimit:1)，否则保留 path 文本；保留 help/accessibilityLabel/accessibilityIdentifier 并加 accessibilityValue(matchSources)；空状态 overlay 查询非空改用 SearchEmptyStateView(compact:true,onResetScope:{scope = .all})，查询为空保留原提示。
    acceptance:
      - "ManagerView.filtered、SearchOverlayView.results、CategoryAppsEditor.visibleResults 均只通过 SearchEngine.search 与 DescriptionIndex.documents 计算，不再调用 AppEntry.matches"
      - "三处入口均默认 scope=.all，且清空查询、切换分类/筛选、重开快捷搜索（focusSession 变化）时恢复 .all"
      - "三处 SearchField/头部均嵌入 SearchScopeMenu 并传入同一 DescriptionIndex/DescriptionPrefetcher；关闭搜索开关时 documents 不附带描述"
      - "SidebarRow 与 ResultRow 支持名称/备注高亮、描述命中且备注未命中时显示前置「描述」胶囊+高亮摘要、仅名称命中保持原副标题，并通过 accessibilityValue 读出匹配来源"
      - "ManagerView 监听 descriptionIndex.revision 调用 reconcileSelection；结果实时刷新且选中项有效"
      - "三处空状态（查询非空无结果）均使用 SearchEmptyStateView 覆盖进度 x/y、失败重试、关闭提示、范围引导；query 为空时行为保持现状（主列表全量、快捷搜索显示已有备注应用、分类编辑显示全部）"

  - id: PT-05
    title: 新增搜索描述偏好、设置卡片，并打通详情写索引与 main 生命周期触发
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/Preferences.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/SettingsView.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/AppDetails.swift"
      - "/Users/kingsley/Documents/code/swift/app-notes/Sources/main.swift"
    pseudocode: |
      1. Preferences.swift AppPreferences：新增 @Published var searchDescriptionsEnabled: Bool { didSet { persist(searchDescriptionsEnabled, forKey: "searchDescriptionsEnabled") } }；init 中 defaults.object(forKey: "searchDescriptionsEnabled") as? Bool ?? true；不修改现有属性、persist、text() 与通知行为。
      2. SettingsView.swift：新增 @ObservedObject descriptionIndex: DescriptionIndex = .shared、descriptionPrefetcher: DescriptionPrefetcher = .shared、library: AppLibrary = .shared；在语言卡片之后新增 DetailCard：标题 Label(settings.search, systemImage:"magnifyingglass")、Toggle($preferences.searchDescriptionsEnabled)（主标题 settings.search.description，副说明 settings.search.description.help，.toggleStyle(.switch)）。
      3. SettingsView 状态区：language=preferences.language.resolvedIdentifier()，coverage=descriptionIndex.coverage(for:library.apps, language:language)；running 时显示小号 ProgressView + preferences.text("settings.search.progress", completed, total)；否则显示 preferences.text("settings.search.status", coverage.covered, coverage.total)；lastErrorKey 非空追加错误文案；开启且空闲时显示 Button(search.index.retry){ descriptionPrefetcher.retry() }（AppActionStyle()）。
      4. AppDetails.swift AppDetailsStore：新增 var onDetailsFetched: ((AppDetails) -> Void)?；load(app:language:force:) 开头计算 key 后若 records[key] 存在且 description 非空则调用 onDetailsFetched?(cached)；新获取成功 guard details.listing.matches(app) 后、page==nil 分支前若 details.listing.description trim 非空则调用 onDetailsFetched?(details)；不引入任何新类型引用、不改变错误/缓存/TTL 行为与 app-details.json 结构。
      5. main.swift AppDelegate：import Combine，新增 cancellables、lastSearchLanguage、lastSearchDescriptionsEnabled；applicationDidFinishLaunching 在 library.refresh() 之后设置 AppDetailsStore.shared.onDetailsFetched = { details in DescriptionIndex.shared.upsert(details: details) }，初始化 lastSearchLanguage/lastSearchDescriptionsEnabled，并订阅 library.$apps.dropFirst().sink { _ in Task { @MainActor in DescriptionPrefetcher.shared.schedule() } }.store(in:&cancellables)（扫描完成后延迟触发）。
      6. main.swift preferencesChanged()：读取当前 language 与 enabled；language 变化时更新 lastSearchLanguage 并 DescriptionPrefetcher.shared.schedule()；enabled 变化时更新 lastSearchDescriptionsEnabled 并 DescriptionPrefetcher.shared.setEnabled(enabled)。
      7. main.swift applicationWillTerminate：在现有 flush 旁调用 DescriptionPrefetcher.shared.cancel() 与 DescriptionIndex.shared.flush()；不新增菜单项、不改 validateMenuItem 与既有快捷键。
    acceptance:
      - "AppPreferences.searchDescriptionsEnabled 默认 true、写入 UserDefaults 键 searchDescriptionsEnabled、修改时发送 didChange"
      - "SettingsView 新增搜索设置卡片含默认开启的开关、说明文案、收录状态 x/y、运行进度、错误提示与重试按钮，且不破坏现有外观/语言/监控/快捷访问卡片"
      - "AppDetailsStore 缓存命中与新鲜获取（含 page 获取失败但有 listing）在描述非空时调用 onDetailsFetched，失败/取消路径不调用；AppDetails.swift 不引用 SearchEngine/DescriptionIndex 类型"
      - "main.swift 在启动扫描发布 apps 后延迟触发 schedule，语言变化重新 schedule，开关变化调用 setEnabled，退出时 cancel 预取并 flush 索引"
      - "Preferences.swift、AppDetails.swift 的改动保持与 test.sh 既有测试目标源码集兼容（不新增类型依赖）"

  - id: PT-06
    title: 同步中英文本地化文案并更新 README 功能/交互/隐私说明
    files_whitelist:
      - "/Users/kingsley/Documents/code/swift/app-notes/Resources/zh-Hans.lproj/Localizable.strings"
      - "/Users/kingsley/Documents/code/swift/app-notes/Resources/en.lproj/Localizable.strings"
      - "/Users/kingsley/Documents/code/swift/app-notes/README.md"
    pseudocode: |
      1. 读取 Resources/zh-Hans.lproj/Localizable.strings 与 Resources/en.lproj/Localizable.strings，按 tech-design §3.6 新增全部键（search.scope.*、search.source.description、search.match.*、search.index.*、search.noResults.*、search.scope.switchAll、settings.search*）并保持两个文件 key 集合完全一致、顺序对应、引号转义与 plutil 语法合法。
      2. 按 §3.6 修改现有键文案：menu.search（搜索应用 / Search Apps）、search.placeholder（搜索应用、备注或描述 / Search apps, notes, or descriptions）、search.tryAgain、search.empty.help、settings.shortcut（随时搜索应用 / Search apps from anywhere）、category.search、category.searchHelp；不得改动其他现有键的值或占位符。
      3. 校验所有带格式化占位符的键在中英文间完全一致：search.index.progress、settings.search.progress 为 %ld/%ld；search.index.idle 为 %ld；settings.search.status 为 %ld / %ld；不使用未配对的 %d/%ld/@。
      4. 更新 README.md 特性列表：说明搜索覆盖名称/备注/App Store 描述、范围菜单（全部/名称/备注/描述）、命中高亮与描述摘要、多词搜索与排序。
      5. README.md 补充搜索交互说明：默认全部、范围仅在输入后生效、清空查询/切换分类/重开快捷搜索恢复全部、描述未就绪显示进度并实时补入、失败/关闭提示与重试、设置开关默认开启可关闭。
      6. README.md 数据与隐私章节：新增 search-descriptions.json（位于 ~/Library/Application Support/AppNotes/，按商店身份+地区+语言保存描述原文、规范化文本与获取时间，与 24 小时详情缓存解耦）；说明后台批量 lookup（按地区/语言、每批最多 10 个 App ID、限速队列、默认开启、可关闭且关闭后不请求不参与搜索、失败保留旧数据、超过约 30 天后台刷新、系统应用/无身份跳过、当前语言优先可回退已缓存其它语言）。
    acceptance:
      - "zh-Hans 与 en Localizable.strings 均包含 tech-design §3.6 全部新增键与修改键，key 集合完全一致且非空"
      - "plutil -lint 对 Info.plist 与两个 Localizable.strings 均通过；带 %ld 占位的键中英文占位符一致"
      - "menu.search、search.placeholder、category.search、settings.shortcut、search.tryAgain、search.empty.help、category.searchHelp 已按 §3.6 更新"
      - "README 特性/交互/数据与隐私章节包含描述搜索、范围菜单、高亮摘要、进度/重试/开关、search-descriptions.json 存储与后台请求/关闭行为，且与实现一致"
      - "未修改白名单外文件，未改动 §3.6 未列出的其他本地化键"
