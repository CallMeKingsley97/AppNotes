---
task_id: SEARCH-20261231-001
stage: TASK-05
author: 知识沉淀师
date: 2027-01-01
run_mode: auto
---

## 2027-01-01 | search-semantics | 搜索语义方案：纯逻辑搜索引擎、独立描述索引与三处入口统一接入

### 需求澄清要点

- 搜索范围默认「全部」，且仅在输入查询后生效；清空查询、切换分类/筛选、重开快捷搜索（`focusSession` 变化）、进入分类编辑页都恢复 `.all`。查询为空时忽略 scope，保持各入口原有行为：主列表全量、快捷搜索仅显示有备注应用、分类编辑全量。
- 后台描述预取默认开启：启动扫描完成后延迟低优先级批量拉取并缓存本机，设置中可关闭；关闭后不发请求且描述不参与匹配，重新开启后恢复补齐。
- 本次明确排除拼写纠错、模糊/语义搜索、最近更新/评价/内购/价格关注索引（不改 `PriceViews.swift` 与既有 JSON 结构），也不新增对外 HTTP API，因此不产出 `api-docs.md`。

### 技术方案决策

- 搜索核心 `SearchEngine`（`SearchScope`/`SearchResult`/`SearchDocument`）仅依赖 Foundation 并独立成文件；三处入口 `ManagerView.filtered`、`SearchOverlayView.results`、`CategoryAppsEditor.visibleResults` 统一经 `DescriptionIndex.documents` + `SearchEngine.search` 计算，UI 只负责展示，便于离线单测且行为一致。
- 描述索引使用独立文件 `~/Library/Application Support/AppNotes/search-descriptions.json`（`{schemaVersion: 1, records}`，按 `identity|country|language` 建键，含原文、预计算 `normalizedText`、`fetchedAt`），与 `AppDetailsStore` 的 24 小时 TTL 缓存解耦；搜索只读本地索引，无按键网络请求；`DescriptionIndex.staleInterval = 30 * 86_400` 控制 30 天后台刷新。
- 详情写索引采用回调注入：`AppDetailsStore.onDetailsFetched: ((AppDetails) -> Void)?` 由 `main.swift` 绑定 `DescriptionIndex.shared.upsert(details:)`，在缓存命中与新鲜获取成功（含 `page == nil` 仅有 listing）时触发。原因是 `AppDetails.swift`/`Preferences.swift` 被 `test.sh` 多个既有测试目标直接编译，避免内部引用新类型导致编译失败，也避免测试夹具写脏真实索引。
- 后台补齐客户端 `AppStoreDescriptionClient`（actor）经 `AppleRequestQueue.shared.data(from:session:)` 限速，按 `(country, language)` 分组、trackId 每批 ≤10 调 `fetchBatch`，bundle-only 逐个调 `fetchBundle`；只取 lookup 的 `description` 不抓公开页面。429 终止本轮剩余批次，失败键记入 `failedKeys` 不自动重试，`Task` 取消不计失败。
- 描述读取回退顺序：`DescriptionIndex.description(for:language:)` 精确 key → 同语言其它地区最新 `fetchedAt` → 跨语言（优先同地区）；`isPrefetchEligible` 跳过 `/System/`、`com.apple.*` 与自身 bundle，manual 导入应用有身份即纳入。

### 可复用模式

- 并行 PT 前先在 `tech-design.md` §3.2 冻结全部跨文件类型/签名/本地化键，`execution-plan.md` 的 `files_whitelist` 全局互斥（本次 6 PT / 14 文件无重叠），使 TASK-03 实现与 CODE-REVIEW 一次通过 34/34 acceptance。
- 给存量组件 `SearchField` 加新参数时保留兼容初始化器（`showsScopeMenu=false`，内部 `.constant(.all)` + `.shared`），白名单外 `PriceViews.swift` 的 `SearchField(text:prompt:)` 调用无需改动；注意兼容初始化器仍 `@ObservedObject` 观察 `DescriptionIndex.shared`/`DescriptionPrefetcher.shared`，会让价格列表随索引变化重渲染（CR-005）。
- `@MainActor` 类型中的纯函数静态工具（`DescriptionIndex.identity/country/languageCode/key/isPrefetchEligible`）标记 `nonisolated`，才能在 `DescriptionTarget` 与 `actor` 内客户端等非主线程上下文调用。
- 搜索 UI 抽成 `SearchUI.swift` 共享组件（`SearchScopeMenu`/`HighlightedText`/`DescriptionSnippetLabel`/`SearchResultSubtitle`/`SearchEmptyStateView`），并统一用 `SearchResultPresentation.matchSources` 生成 `accessibilityValue`，三处结果行无障碍与视觉行为一致。

### 代码踩坑

- `AppPreferences` 布尔项默认值必须写 `defaults.object(forKey: key) as? Bool ?? true`，不能用 `bool(forKey:)`（缺省返回 false 会破坏默认开启）；新增本地化键必须中英同步，`PreferencesTests` 会校验 key 集合与 `%ld` 占位符一致（本次 343 键）。
- 异步描述到达会改变结果数和排序：`ManagerView` 监听 `.onChange(of: descriptionIndex.revision)` 调 `reconcileSelection()`；`DescriptionPrefetcher` 用 `passToken` 防止旧轮次结果回写。
- CR 留下的已知改进点：`DescriptionIndex.country(for:language:)` 仅校验 `isLetter` 未校验 `isASCII`，与 `AppDetails` 既有规则有漂移（CR-001）；每次 `upsert` 触发整文件 JSON 编码原子写盘造成写放大（CR-002）；24h 旧详情缓存命中可能以更旧 `fetchedAt` 覆盖索引中较新描述（CR-003）；建议改用 `isASCII && isLetter`、合并写盘、比较 `fetchedAt`。
- 视图计算属性 `filtered`/`results`/`visibleResults` 在一次 body 求值中被多处引用会重复执行全量搜索，300 应用规模可能超出 <16ms 目标（CR-004）；应在入口一次性计算结果，或按 `(revision, query, scope)` 缓存，并按 scope 跳过无关字段规范化。

### E2E 经验

- 项目测试体系无 XCTest：`test.sh` 用 `swiftc -swift-version 5` 把 `Tests/*.swift` 逐目标编译为独立可执行程序，使用 `@main` + `precondition` 断言；新增测试套件需同步更新 `test.sh` 的编译源列表，新增源码文件需加入 `ui-review.sh` 编译列表。
- 测试隔离用 `FileManager.default.temporaryDirectory` 下 UUID 临时目录、内存 `UserDefaults` 与 Mock `DescriptionLookupLoading`；`Tests/UIReview.swift` 必须向 `SettingsView`/`ManagerView`/`SearchOverlayView` 注入隔离的 `DescriptionIndex`/`DescriptionPrefetcher`，因为这些视图默认参数是 `.shared`，否则会读写真实 `search-descriptions.json`。
- 本机默认 `xcrun --show-sdk-path` 指向 CommandLineTools SDK，与 `xcrun swiftc`（Swift 6.2.4）不匹配导致 `./build.sh`/`test.sh` 直接失败；执行前 export `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` 即可，无需修改脚本。
- 全量 `UIReview` 存在既有基线失败 `populated-en-dark-1080, all: sidebar click did not select the requested page`（干净 HEAD 同样复现，与本次无关）；为本次改动补了 `--search-only` 与 `--appearance-only` 专项模式做可重复回归。
- 真实 App 验收：`ditto` 备份 `/Applications/AppNotes.app` 后替换并 `open -a`，约 6 秒后 `search-descriptions.json` 生成并持续增长（核对 `schemaVersion=1`、128 条记录均含非空 `text`/`normalizedText`），启动前后用户数据 SHA-256 一致；AppleScript `System Events` 点击菜单/触发搜索面板会挂起超时，GUI 交互需按记录步骤人工验收，不得据此宣称真实链路已自动通过。

### 流程改进

- TASK-03 本次由 developer 按 PT 白名单直接串行实现（未再拆 sub-developer）；接口契约冻结使并行/串行均可落地，若后续需要缩小上下文可严格按 PT 文件白名单分别派发。
- 为可测试性，新增视图应延续「`@ObservedObject` 注入属性 + `.shared` 默认值」模式，并在 TASK-04 明确写入测试隔离清单，避免真实用户数据被测试触碰。
