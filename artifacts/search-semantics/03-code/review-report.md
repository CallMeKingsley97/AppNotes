---
task_id: SEARCH-20261231-001
stage: CODE-REVIEW
author: 代码审查员
date: 2027-01-01
run_mode: auto
---

# 代码审查报告

## 审查结论

- **结果**: PASSED
- **审查文件数**: 14（3 个新增 + 11 个修改）
- **问题总数**: 7（严重: 0, 一般: 0, 建议: 7）

### 前置硬校验结果

| 校验项 | 结果 | 说明 |
|---|---|---|
| 越界检查 | PASS | 实际代码变更为白名单并集 14 个文件（`SearchEngine.swift`、`DescriptionIndex.swift`、`SearchUI.swift`、`Components.swift`、`Views.swift`、`OverlayViews.swift`、`CategoryViews.swift`、`Preferences.swift`、`SettingsView.swift`、`AppDetails.swift`、`main.swift`、中英 `Localizable.strings`、`README.md`）+ 本阶段 `change-report.md`；`Tests/`、`test.sh`、`ui-review.sh`、`build.sh`、`Sources/PriceViews.swift` 均未修改。`git status` 中的 `.devflow/install-state.json` 修改时间为 23:05，早于工作流初始化（23:09），属 devflow 工具安装状态，非本次 TASK-03 变更。 |
| acceptance 完成度 | PASS | execution-plan 6 个 PT 共 34 项 acceptance，change-report 验证表逐项覆盖且数量一致（PT-01 6 / PT-02 6 / PT-03 6 / PT-04 6 / PT-05 5 / PT-06 5），结果全部 PASS，无 FAIL/缺失。 |
| API 文档产物 | PASS（不适用） | 本次仅新增客户端对 Apple 公开 lookup 接口的调用，无对外 HTTP API 新增/修改/删除，无需 `api-docs.md`；与 `api_docs_generated=false` 一致。 |
| 产物完整性 | PASS | `03-code/change-report.md` 存在且非空；`03-code/api-docs.md` 非必需。 |

### 规则加载说明

- 已加载：`global`、`code-review`、`sql-standard`、`lang-golang`。
- 本项目为 Swift 5 / macOS 15+ 项目，本次变更无 SQL、无 Go 代码；`sql-standard`、`lang-golang` 按“不适用”处理，审查按 `code-review` 规则并参照项目 Swift/SwiftUI 现有约定执行。

### 代码质量门禁核对

| 门禁项 | 结果 | 说明 |
|---|---|---|
| 安全：SQL 注入 | 通过（不适用） | 无 SQL 变更。 |
| 安全：硬编码凭证 | 通过 | 无密码/密钥/Token；网络请求仅使用固定 `https://itunes.apple.com/lookup`，经 `URLComponents` + `URLQueryItem` 构造。 |
| 安全：输入校验/过滤 | 通过 | 查询词仅用于本地匹配/高亮，不进入网络/命令/路径；lookup 参数来自受限字段（country 2 位校验、languageCode 固定映射）；响应体限制 ≤ 5MB；JSON 解码失败按错误处理。 |
| 安全：权限控制 | 通过 | 仅本机应用内使用，无新增权限面；描述索引写入用户 Application Support 目录，`.atomic` 写盘。 |
| 性能：N+1 / 批量 | 通过 | 后台 lookup 按 country/language 分组、trackId 每批 ≤ 10；bundle-only 单独查询；复用 `AppleRequestQueue` 限速队列；描述搜索只读本机索引，无按键网络请求；描述规范化文本预计算持久化。 |
| 性能：大数据量 | 通过 | 快捷搜索 `limit: 40`；主列表/分类编辑沿用现有全量列表；索引加载/查找为 O(apps + records)；搜索在主线程同步计算（见 P2-4 优化建议）。 |
| 性能：索引 | 通过（不适用） | 无数据库/新增 SQL 索引；本地 JSON 字典索引按 `identity|country|language` 建键。 |
| 规范：与 tech-design 一致 | 通过 | 冻结类型、签名、状态字段、错误键、本地化键表、三处入口与范围重置规则均与 tech-design §3.2/§3.6 一致（见 P2-1 细节偏差）。 |
| 规范：错误处理 | 通过 | 网络失败/超时/429/取消/损坏索引均有明确处理；429 终止本轮、取消不计失败、失败键不重复重试、保留旧记录；`AppDetails` 失败/取消路径不触发回调。 |
| 规范：日志 | 通过（按项目现状） | 项目现无日志框架，本次未新增日志；错误通过 `DescriptionPrefetchStatus.lastErrorKey` 与 UI 呈现。磁盘写入失败静默吞掉，见 P2-7 建议。 |
| 并发安全 | 通过 | `DescriptionIndex`/`DescriptionPrefetcher`/视图为 `@MainActor`；`AppStoreDescriptionClient` 为 actor；`AppleRequestQueue` 为 actor；写盘在专用串行队列，`flush()` 同步落盘；`runTask` 用 `passToken` + 取消令牌防止过期结果回写。 |
| 架构一致性 | 通过 | `SearchEngine`/`DescriptionIndex` 仅依赖 Foundation（`DescriptionIndex` 未引入 SwiftUI/AppKit）；`AppDetails.swift` 未引用新类型；三处入口统一使用 `DescriptionIndex.documents` + `SearchEngine.search`，不再调用 `AppEntry.matches`。 |
| Plan 完成度（R6） | 通过 | 34/34 acceptance 全部 PASS，见上表。 |

### 重点核对摘要

- **三处入口统一**：`ManagerView.filtered`、`SearchOverlayView.results`、`CategoryAppsEditor.visibleResults` 均统一经 `DescriptionIndex.documents` + `SearchEngine.search`；默认 `.all`；清空查询、切换筛选/分类、重开快捷搜索（`focusSession`）、进入编辑页均重置 `.all`；三处均嵌入 `SearchScopeMenu` 并传同一 `DescriptionIndex`/`DescriptionPrefetcher`；关闭开关时 `includeDescriptions=false`，描述不参与匹配；三处空状态在查询非空且无结果时使用 `SearchEmptyStateView`。
- **描述索引与预取**：独立 `search-descriptions.json`（`{schemaVersion:1, records}`，按 `identity|country|language` 键，含原文/规范化文本/fetchedAt），与 24h 详情缓存解耦；30 天过期判断；当前语言 → 同语言跨地区 → 跨语言（优先同地区）回退；按 country/language 分组且每批 ≤10、bundle-only 单独查询、tracks 校验 trackId/kind/bundleId；仅经 `AppleRequestQueue`；429 终止本轮；取消不计失败；`setEnabled(false)` 取消延迟/在途任务且各入口 guard 防请求；`retry()` 清失败后重新补齐。
- **摘要/高亮/备注优先**：`SearchResultSubtitle` 顺序为“描述命中且备注未命中且有摘要 → 描述来源胶囊 + 高亮摘要 → 备注为空 → 原副标题 → 备注高亮”；名称命中由 `HighlightedText` 以 semibold + `AppSurface.accent` 高亮；三处结果行均提供 `accessibilityValue(matchSources)`。
- **异步更新收敛**：`ManagerView` 监听 `descriptionIndex.revision` 调用 `reconcileSelection()`；快捷搜索随 `results.map(\.id)` 收敛高亮项；`@ObservedObject` 保证三处随 `records` 更新实时刷新。
- **本地化**：中英各 343 键、key 集合完全一致、占位符完全一致（`%ld` 匹配）；§3.6 新增 32 键与修改 7 键均已落地。
- **SearchField 兼容初始化器**：保留契约新签名并内嵌范围菜单；兼容初始化器 `showsScopeMenu=false`，`PriceViews.swift` 两处调用无需改动，外观/行为不变（存在共享对象观察副作用，见 P2-5）。
- **README**：特性列表、搜索与描述索引、数据与隐私、界面交互说明与实现一致。
- **构建/测试佐证**：`Build/AppNotes.app` 产物时间（00:27）晚于全部源码修改（最后 00:23），与 change-report 自检记录一致；TASK-04 需按 §8 补齐 `test.sh`/`ui-review.sh` 对新增源文件的编译列表与隔离注入。

## P0 严重问题（必须修复）

无。

## P1 一般问题（必须修复）

无。

## P2 建议（可选修复，不影响审查结论）

### [CR-001] `country(for:language:)` 缺少 ASCII 校验，与既有实现存在细微差异
- **文件**: `Sources/DescriptionIndex.swift:77`（对比 `Sources/AppDetails.swift:311`）
- **类别**: 规范 / 一致性
- **描述**: 实现为 `region.count == 2 && region.allSatisfy({ $0.isLetter }) ? region : "us"`，而 `AppDetailsStore.country(for:language:)` 为 `region.allSatisfy({ $0.isASCII && $0.isLetter })`；tech-design §3.2.2 也要求“2 位 ASCII 字母”。若应用元数据中的 `storefrontCountryCode` 为 2 个非 ASCII 字母（如 `中国`），描述索引会将其作为 lookup `country` 参数并生成与详情缓存不同的键。
- **建议修复**: 改为 `region.allSatisfy { $0.isASCII && $0.isLetter }`，或抽公共工具函数供 `AppDetailsStore` 与 `DescriptionIndex` 共用，避免两处规则漂移。

### [CR-002] 每次 `upsert` 触发整文件编码与写盘，批量补齐期间写放大
- **文件**: `Sources/DescriptionIndex.swift:191-194`、`Sources/DescriptionIndex.swift:238-245`
- **类别**: 性能（磁盘 I/O / CPU）
- **描述**: `upsert` 每次都会快照整个 `records` 并排队一次 JSON 编码 + `.atomic` 写盘。预取 300 个应用成功时约产生 300 次整文件写入（文件随记录增长而增大），另有详情缓存命中的额外写入；虽在串行后台队列不阻塞主线程，但会带来不必要的 I/O、CPU 与电量消耗。
- **建议修复**: 合并写盘（如 dirty 标记 + 短延迟 debounce，或在 `run` 每批/每轮结束后统一保存一次），并保留 `flush()` 在退出/关键节点的同步落盘语义。

### [CR-003] 详情旧缓存命中可能覆盖索引中较新的描述记录
- **文件**: `Sources/DescriptionIndex.swift:207-215`、`Sources/AppDetails.swift:324-327`
- **类别**: 数据新鲜度
- **描述**: `AppDetailsStore.load` 在 24h 缓存命中时把缓存快照交给 `upsert(details:)`；`upsert` 不比较 `fetchedAt`，若索引中已有预取或其它入口刚写入的更新记录，会被较旧的详情缓存文本和 `fetchedAt` 覆盖（且每次 `load` 都会递增 `revision` 触发主列表重算）。
- **建议修复**: `upsert` 同 key 已存在且 `fetchedAt` 更新时跳过覆盖（或仅保留新 `fetchedAt`），避免旧缓存回退与重复刷新。

### [CR-004] 视图计算属性在单次 body 求值中重复执行全量搜索
- **文件**: `Sources/Views.swift:64-72`、`Sources/OverlayViews.swift:19-27`、`Sources/CategoryViews.swift:247-256`；`Sources/SearchEngine.swift:172-176`
- **类别**: 性能（主线程计算）
- **描述**: `filtered`/`results`/`visibleResults` 为计算属性，在单次 body 渲染中被多处引用（如 `Views.swift` 计数、`ForEach`、overlay 判空；`OverlayViews.swift` 判空、`ForEach`、`onChange`），每次引用都会重新构建 documents 并重新规范化全部名称/备注/文件名。300 应用规模下每键输入可能重复 2–3 次全量计算，存在超出 tech-design §6 “< 16ms” 目标的风险。另 `SearchEngine.search` 在 `.note`/`.description` 范围仍对所有文档规范化 `name`/`fileName`/`bundleID`。
- **建议修复**: 在视图求值入口一次性计算出结果并下传；按 scope 跳过不需要的字段规范化；必要时按 `(revision, query, scope)` 增加轻量结果缓存（tech-design §6 已预留该降级策略）。

### [CR-005] `SearchField` 兼容初始化器让价格列表连带观察共享索引/预取器
- **文件**: `Sources/Components.swift:267-274`
- **类别**: 性能 / 兼容行为
- **描述**: 虽 `showsScopeMenu=false` 不渲染范围菜单，兼容初始化器仍用 `@ObservedObject` 包装 `DescriptionIndex.shared` 与 `DescriptionPrefetcher.shared`；价格列表的搜索框会在后台描述补齐期间随 `records`/`status` 每次变化被失效重渲染，并在首次构造时触发共享索引初始化（读盘/建目录）。功能与外观不变，但存在不必要的连带刷新与副作用。
- **建议修复**: 将“带范围菜单的搜索框”与“无菜单搜索框”拆成独立子视图（或把范围菜单及共享对象观察下沉到仅在 `showsScopeMenu` 时渲染的子视图），让 `PriceViews` 路径不订阅共享对象。

### [CR-006] `DescriptionPrefetcher.run` 偏长且存在重复逻辑/魔法数字/强制解包
- **文件**: `Sources/DescriptionIndex.swift:523-619`、`Sources/DescriptionIndex.swift:322,340`
- **类别**: 代码规范 / 可维护性
- **描述**: `run` 约 97 行，batch 与 bundle 两段的状态更新与错误处理高度重复；`URLComponents(string: "...")!` 为强制解包；客户端超时（18/30）、响应大小（5_000_000）及调度延迟（4/1）为散落魔法数字。
- **建议修复**: 抽出 `runBatch`/`runBundle` 子函数减少嵌套与重复；常量化超时、大小与延迟；用 `guard let url = URL(string:)` 替代 `!`。

### [CR-007] 索引磁盘读写错误被静默吞掉
- **文件**: `Sources/DescriptionIndex.swift:222-244`
- **类别**: 错误处理 / 可观测性
- **描述**: `load`、`scheduleSave`、`flush` 对目录创建、解码、编码与写盘失败均未做任何记录，磁盘权限/空间问题只能表现为索引未持久化，排查困难。
- **建议修复**: 使用 `os.Logger`（仅记录错误类型/路径，不打印描述内容）记录持久化失败；保持现有容错行为（不崩溃、内存索引可用）。

## 改进建议（可选）

1. **语言切换立即收敛旧语言补录**：`main.preferencesChanged` 在语言变化时仅 `schedule()`（延迟 4s）；在 `schedule`/`startAutoPass` 中可考虑取消当前语言在途轮次或在禁用时直接提前返回，减少旧语言写入与无意义延迟任务（对最终回退数据无害）。
2. **bundle-only 命中后的身份归一**：`apply` 对 bundle-only 目标记录了 `trackId = nil` 与 `bundle:<id>` 身份；若后续应用解析出 `trackId`，身份变为 `track:<id>` 后旧记录只能依赖 bundle 身份命中。可评估在 bundle lookup 命中带 `trackId` 时同时写入/迁移到 track 身份。
3. **测试隔离**：TASK-04 扩展 `Tests/UIReview.swift` 时注意 `SettingsView(monitor:)`/`ManagerView` 默认使用 `.shared` 索引与预取器，需注入临时目录的隔离实例，避免触碰真实 `~/Library/Application Support/AppNotes/search-descriptions.json`。
4. **重复加载去重**：`AppDetailsStore.load` 可在 `loading.contains(key)` 判断之后/对相同 `details` 去重后再触发 `onDetailsFetched`，减少重复 `revision` 递增。
