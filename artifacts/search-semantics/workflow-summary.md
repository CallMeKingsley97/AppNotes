---
task_id: SEARCH-20261231-001
stage: summary
author: 最终汇总员
date: 2027-01-01
run_mode: auto
---

# 工作流最终汇总：搜索语义方案（步骤 1–4）

## 1. 任务信息

| 项目 | 内容 |
|------|------|
| 任务 ID | `SEARCH-20261231-001` |
| 任务 Slug | `search-semantics` |
| 流程规模 | medium（multi-agent 全流程） |
| 运行模式 | auto |
| 工作区 | `/Users/kingsley/Documents/code/swift/app-notes` |
| 任务目录 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics` |
| 开始时间 | 2026-12-31T23:09:43+08:00 |
| 目标 | 实现搜索语义方案步骤 1–4：纯逻辑搜索引擎、独立 App Store 描述索引与后台预取、三处入口统一接入范围菜单/命中来源/摘要高亮/空状态、设置开关、本地化、README 与验证 |
| 用户确认 | 按步骤 1–4 全部实现；后台描述预取默认开启（设置可关闭） |

### 流程阶段概览

| 阶段 | 执行者 | 状态 | 说明 |
|------|--------|------|------|
| PHASE-0 | main | 完成 | 初始化 + 大小判定 medium |
| TASK-01 | main | completed | 需求报告 + 用户澄清确认 |
| TASK-02 | architect | completed | 技术方案 + execution-plan（6 PT，14 文件白名单互斥） |
| TASK-03 | developer | completed | 6/6 PT 完成，34/34 acceptance PASS |
| CODE-REVIEW | code-reviewer | completed / passed | PASSED，0 P0 / 0 P1 / 7 P2 建议 |
| TASK-04 | test-engineer | completed | 自动化测试全部通过；真实 App GUI 人工交互 blocked；全量 UIReview 既有基线失败 blocked |
| TASK-05 | knowledge-engineer | completed | 知识沉淀写入全局知识库 |
| SUMMARY | leader | completed | 本报告 |

## 2. 产物链接

所有路径读取自 `workflow-state.json` 各阶段 `artifact_path` 字段（实际路径）：

| 阶段 | 产物 | 路径 |
|------|------|------|
| PHASE-0 | Phase 0 扫描 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/01-requirement/phase0-scan.md` |
| TASK-01 | 需求报告 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/01-requirement/requirement-report.md` |
| TASK-02 | 技术方案 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/02-design/tech-design.md` |
| TASK-02 | 执行计划 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/02-design/execution-plan.md` |
| TASK-03 | 变更报告 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/03-code/change-report.md` |
| CODE-REVIEW | 代码审查报告 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/03-code/review-report.md` |
| TASK-04 | 测试报告 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/04-e2e/test-report.md` |
| TASK-04 | 新增/修改用例清单 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/04-e2e/added-cases.md` |
| TASK-05 | 知识沉淀（全局知识库） | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/knowledge/search-semantics.md` |
| — | 工作流状态 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/workflow-state.json` |
| — | 最终汇总（本文件） | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/search-semantics/workflow-summary.md` |
| API 文档 | 无（`api_docs_generated=false`，`api_docs_path=null`） | 本次无对外 HTTP API 新增/修改，不需要 `api-docs.md` |

## 3. 变更摘要

新增 3 个文件、修改 11 个文件（白名单并集 14 文件 + 文档/本地化）：

- **搜索核心（新增 `Sources/SearchEngine.swift`）**：纯 Foundation，`SearchScope`（全部/名称/备注/描述）、`SearchMatchField`、`SearchResult`、`SearchDocument`、`SearchEngine`。规范化（NFKC + 大小写/变音/全半角折叠 + 空白折叠）、按空白及全角空格拆词去重、多词 AND / 字段 OR、五档排序（名称精确/前缀 → 名称包含 → 备注 → 描述 → 标识符）、描述摘要（前后约 25 字窗口 + 省略号）、高亮区间排序合并。
- **描述索引与预取（新增 `Sources/DescriptionIndex.swift`）**：独立持久化 `~/Library/Application Support/AppNotes/search-descriptions.json`（`{schemaVersion:1, records}`，按 `identity|country|language` 建键，含原文、预计算 `normalizedText`、`fetchedAt`），与 24h 详情缓存解耦；当前语言优先 → 同语言跨地区 → 跨语言回退；30 天过期后台刷新；`DescriptionPrefetcher` 按 country/language 分组、trackId 每批 ≤10、bundle-only 单独查询，仅走 `AppleRequestQueue` 限速；429 终止本轮、失败键不自动重试、取消不计失败；默认开启可关闭。
- **共享搜索 UI（新增 `Sources/SearchUI.swift`，修改 `Sources/Components.swift`）**：`SearchScopeMenu`（当前范围标签、四范围勾选、非全部强调态、底部索引状态与重试）、`HighlightedText`（字重 + 颜色）、`DescriptionSnippetLabel`、`SearchResultSubtitle`（描述命中且备注未命中 → 前置「描述」胶囊 + 高亮摘要；备注命中 → 高亮备注）、`SearchEmptyStateView`（进度 x/y、失败重试、未收录获取、关闭提示、范围引导、普通无结果）、`SearchResultPresentation.matchSources`。`SearchField` 内嵌范围菜单并保留兼容初始化器，白名单外 `PriceViews.swift` 未改动。
- **三处入口统一接入（`Sources/Views.swift`、`Sources/OverlayViews.swift`、`Sources/CategoryViews.swift`）**：`ManagerView.filtered`、`SearchOverlayView.results`、`CategoryAppsEditor.visibleResults` 统一经 `DescriptionIndex.documents` + `SearchEngine.search` 计算；默认 `.all`，清空查询、切换分类/筛选、重开快捷搜索、进入编辑页恢复 `.all`；名称/备注高亮、描述摘要、`accessibilityValue` 匹配来源；主列表监听 `descriptionIndex.revision` 调用 `reconcileSelection()`；空状态接入 `SearchEmptyStateView`。
- **偏好、设置、详情回调与生命周期（`Sources/Preferences.swift`、`Sources/SettingsView.swift`、`Sources/AppDetails.swift`、`Sources/main.swift`）**：`searchDescriptionsEnabled` 默认 true 并持久化；设置页新增搜索卡片（开关、说明、收录 x/y、进度、错误、重试）；`AppDetailsStore.onDetailsFetched` 在缓存命中与新鲜获取含描述时触发（`AppDetails.swift` 不引用新类型）；`main.swift` 启动扫描后延迟 `schedule()`、语言变化重排、开关变化 `setEnabled`、退出 `cancel()` + `flush()`。
- **本地化与文档（`Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`、`README.md`）**：中英各 343 键、集合与 `%ld` 占位符一致，新增 33 键、修改 7 键；README 特性/搜索与描述索引/数据与隐私/界面交互已同步。
- **测试与测试支持（TASK-04，未修改生产代码）**：新增 `Tests/SearchEngineTests.swift`、`Tests/DescriptionIndexTests.swift`；修改 `Tests/PreferencesTests.swift`、`Tests/AppDetailsTests.swift`、`Tests/UIReview.swift`、`test.sh`、`ui-review.sh`。
- 未修改 `Sources/PriceViews.swift`、`build.sh`、既有 JSON 数据结构与价格监控逻辑。

## 4. 代码审查结论

- **审查结果**：PASSED（审查文件 14 个；严重 0 / 一般 0 / 建议 7）。
- **前置硬校验**：越界检查 PASS；acceptance 完成度 PASS（6 PT / 34 项全部 PASS，数量一致）；API 文档不适用（无对外 HTTP API）；产物完整。
- **质量门禁**：安全、性能、规范、错误处理、并发安全、架构一致性、Plan 完成度（R6）均通过；无 P0/P1 问题。
- **P2 建议 7 项**（不阻断结论，可选修复）：
  - CR-001：`DescriptionIndex.country(for:language:)` 仅校验 `isLetter`，缺少 `isASCII`，与 `AppDetails` 既有规则有细微漂移。
  - CR-002：每次 `upsert` 都整文件编码并原子写盘，批量补齐期间存在写放大。
  - CR-003：详情 24h 旧缓存命中可能以较旧 `fetchedAt` 覆盖索引中较新描述记录。
  - CR-004：视图计算属性（`filtered`/`results`/`visibleResults`）在单次 body 求值中重复执行全量搜索，300 应用规模下有超出 <16ms 目标的风险。
  - CR-005：`SearchField` 兼容初始化器仍观察共享索引/预取器，价格列表搜索框会随索引变化连带重渲染。
  - CR-006：`DescriptionPrefetcher.run` 偏长（约 97 行），存在重复逻辑、魔法数字与 `URLComponents(...)!` 强制解包。
  - CR-007：索引磁盘读写错误被静默吞掉，缺少错误日志。
- **改进建议 4 项**：语言切换立即收敛旧语言补录；bundle-only 命中后 track 身份归一；TASK-04 测试隔离（已落地）；`AppDetailsStore.load` 重复回调去重。

## 5. 测试结论

### 5.1 自动化验证（passed）

| 项目 | 命令/方式 | 结果 | 说明 |
|------|-----------|------|------|
| 全量单元/集成测试 | `SDKROOT=<Xcode MacOSX.sdk> zsh test.sh` | **passed** | 8/8 目标通过（PreferencesTests、AppDetailsTests、CustomCategoryTests、ManualImportTests、PriceMonitoringTests、MonitorReliabilityTests、SearchEngineTests、DescriptionIndexTests）；plutil 3/3 OK |
| 应用构建 | `SDKROOT=<Xcode MacOSX.sdk> ./build.sh` | **passed** | 生成 `Build/AppNotes.app` |
| UIReview 构建 | `SDKROOT=<Xcode MacOSX.sdk> zsh ui-review.sh` | **passed** | 生成 `Build/UIReview.app` |
| 搜索专项 UI 验收 | `UIReview --search-only` | **passed** | SearchField 新签名/范围菜单/摘要高亮、隔离索引描述搜索、开关关闭不参与匹配、清空查询恢复列表；exit 0 |
| 外观专项 UI 验收 | `UIReview --appearance-only` | **passed** | 双语明暗渲染、免费/关注/编辑页布局检查通过；exit 0 |
| 真实 App 安装/启动/预取 | 替换 `/Applications/AppNotes.app` 并 `open -a` | **passed** | 启动约 6s 后生成 `search-descriptions.json`，`schemaVersion=1`、`records=128` 且 128 条均有非空 `text` 与完整字段；用户数据 SHA-256 前后一致；进程保持运行 |
| 用户数据完整性 | 启动前后 SHA-256 对比 | **passed** | `USER_DATA_UNCHANGED`（仅新增 `search-descriptions.json`） |

新增/受影响测试失败数：**failed = 0**。

### 5.2 阻塞与未执行项（blocked / not-run）

| 项目 | 状态 | 说明 |
|------|------|------|
| 全量 UIReview | **blocked（既有基线失败）** | exit 1：`populated-en-dark-1080, all: sidebar click did not select the requested page`；已在干净 HEAD 临时 worktree 复现同样失败，确认与本次变更无关；搜索相关交互由 `--search-only` 覆盖 |
| 真实 App GUI 手动交互（快捷键 `⌃⌥N`、范围菜单切换、描述搜索摘要/高亮、设置进度/重试、关闭开关即时过滤） | **blocked / not-run（待人工验收）** | AppleScript `System Events` 自动化挂起/超时，无法读取搜索面板 UI；**未完成真实用户链路验收，不能宣称真实 GUI 全链路通过**；人工验收步骤见 §7.2 |
| 全量 UIReview 修复 | not-run | 属既有测试支持问题，未纳入本次范围 |
| 真实网络异常场景（持续限流、离线启动） | not-run（仅 Mock 覆盖） | `DescriptionIndexTests` 已用 Mock 覆盖 429 终止、网络/未知错误映射、取消与重试 |

### 5.3 环境说明

- 本机默认 `xcrun --show-sdk-path` 指向 CommandLineTools SDK，与 `xcrun swiftc`（Swift 6.2.4）版本不匹配，直接运行 `build.sh`/`test.sh` 会失败（改动前基线同样失败）；通过设置 `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` 后全部通过，未修改构建脚本。

## 6. 知识要点

知识沉淀已写入全局知识库：`/Users/kingsley/Documents/code/swift/app-notes/artifacts/knowledge/search-semantics.md`（仅追加，未覆盖既有条目）。要点摘录：

- **范围重置规则**：默认「全部」且仅在输入后生效；清空查询、切换分类/筛选、重开快捷搜索（`focusSession` 变化）、进入编辑页均恢复 `.all`；空查询忽略 scope 保持各入口原行为。
- **架构模式**：搜索核心只依赖 Foundation 并独立成文件；三处入口统一经 `DescriptionIndex.documents` + `SearchEngine.search`；描述索引与 24h 详情缓存解耦，搜索只读本地索引无按键网络请求；详情写索引用 `onDetailsFetched` 回调注入，避免 `AppDetails`/`Preferences` 引入新类型破坏既有测试目标编译。
- **预取与回退**：`DescriptionPrefetcher` 按 `(country, language)` 分组、trackId 每批 ≤10、bundle-only 单独查询，经 `AppleRequestQueue` 限速；429 终止本轮、失败键不自动重试、取消不计失败；描述回退顺序为精确 key → 同语言跨地区 → 跨语言（优先同地区）；`isPrefetchEligible` 跳过系统/自身应用。
- **实现踩坑**：布尔偏好默认开启必须 `defaults.object(forKey:) as? Bool ?? true`（不能用 `bool(forKey:)`）；`@MainActor` 类型中的纯函数静态工具需标记 `nonisolated`；异步到达时 `ManagerView` 监听 `revision` 调 `reconcileSelection()`，预取器用 `passToken` 防过期结果回写。
- **测试体系**：无 XCTest，`test.sh` 用 `swiftc -swift-version 5` 编译 `@main` + `precondition` 独立测试程序；新增测试套件需同步 `test.sh`，新增源码需加入 `ui-review.sh`；UIReview 必须向视图注入隔离 `DescriptionIndex`/`DescriptionPrefetcher`，否则默认 `.shared` 会触碰真实用户数据。
- **已知改进点（CR 遗留）**：`country` 校验漂移（CR-001）、`upsert` 写放大（CR-002）、旧缓存覆盖新描述（CR-003）、视图重复全量计算（CR-004）。

## 7. 剩余风险与后续建议

### 7.1 待办与优化建议

1. **真实应用人工验收尚未完成（高优先级）**：自动化无法覆盖真实 GUI 链路，需由用户在已安装的 `/Applications/AppNotes.app` 中按 §7.2 步骤验收确认；验收前不应视为真实用户链路已通过。
2. **全量 UIReview 既有失败**：`populated-en-dark-1080, all: sidebar click did not select the requested page` 为干净 HEAD 可复现的基线问题，与本次变更无关；建议后续单独修复该测试支持问题，以恢复全量回归能力。
3. **CR-001 ~ CR-007（P2 建议，未阻断本次验收）**：
   - CR-001：`DescriptionIndex.country` 改为 `isASCII && isLetter` 或抽取公共工具函数与 `AppDetails` 共用。
   - CR-002：`upsert` 写盘合并（dirty 标记 + 短延迟 debounce 或每批/每轮结束后统一保存），保留 `flush()` 同步落盘。
   - CR-003：`upsert` 对同 key 且已有更新 `fetchedAt` 时跳过覆盖。
   - CR-004：在视图求值入口一次性计算搜索结果，按 scope 跳过无关字段规范化，必要时按 `(revision, query, scope)` 增加轻量缓存。
   - CR-005：将带范围菜单与无菜单的搜索框拆分为独立子视图，避免 `PriceViews` 路径订阅共享对象。
   - CR-006：拆分 `DescriptionPrefetcher.run` 子函数、常量化超时/大小/延迟、去除强制解包。
   - CR-007：为索引磁盘读写失败增加 `os.Logger` 错误日志（不打印描述内容）。
4. **CR 改进建议**：语言切换时收敛旧语言补录；bundle-only 命中带 `trackId` 时迁移/补写 track 身份；`AppDetailsStore.load` 对相同 details 去重后再触发回调。
5. **性能目标待实测**：要求 300 应用规模每次输入计算 < 16ms，当前自动化未在该数据规模下实测；若实际超出，优先按 CR-004 优化。
6. **构建环境**：本机默认 `xcrun --show-sdk-path` 与 `swiftc` 版本不匹配为既有环境问题，执行 `build.sh`/`test.sh`/`ui-review.sh` 前需设置 `SDKROOT`（Xcode 26.3.0 的 `MacOSX.sdk`）。
7. **`SearchScopeMenu` 视觉小问题（如实记录，未改动代码）**：主线程在审查/界面检查中对范围菜单标签样式存在视觉小瑕疵的观察；本次流程产物中未形成正式缺陷记录，也未修改代码，建议在真实界面人工验收时一并确认是否需要后续微调。

### 7.2 真实应用人工验收步骤（待确认）

```bash
# 1) 确认新版本并启动
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/AppNotes.app/Contents/Info.plist
open -a /Applications/AppNotes.app

# 2) 确认后台预取文件持续写入
ls -l "$HOME/Library/Application Support/AppNotes/search-descriptions.json"

# 3) 手动操作：按 Ctrl+Option+N（或菜单 AppNotes → Search Apps）
#    - 观察范围菜单与“全部/名称/备注/描述”切换，以及非「全部」时的强调态
#    - 输入某个已抓取描述中的关键词（如 OCR），确认出现「描述」来源标签、上下文摘要与高亮
#    - 清空查询/切换分类/重开快捷搜索，确认范围恢复「全部」
#    - 在 设置 → 搜索 中关闭“搜索应用商店描述”，回到搜索确认不再命中描述并停止进度
#    - 在设置中确认预取进度/状态/重试展示正常

# 4) 如需还原旧版本（旧 App 备份）
rm -rf /Applications/AppNotes.app && ditto /tmp/AppNotes-backup-20270101-024510.app /Applications/AppNotes.app
```

## 8. 总结

- **代码交付**：TASK-03 6/6 PT 完成、34/34 acceptance PASS；CODE-REVIEW PASSED（0 P0 / 0 P1 / 7 P2 建议，可选修复）。
- **自动化测试**：`zsh test.sh` 8/8 通过、`./build.sh` 与 `ui-review.sh` 通过、`--search-only` 与 `--appearance-only` 通过、真实 App 已安装并完成描述预取（128 条）且用户数据未受影响；新增/受影响测试失败 0。
- **未完成项（如实记录）**：真实 App GUI 人工交互验收 blocked/not-run（System Events 自动化受限），全量 UIReview 存在与本次无关的既有基线失败；需按 §7.2 人工验收确认后才能视为真实用户链路全部通过。
- **工作流状态**：`summary.status = completed`，`last_event = workflow_completed`，`next_target = main`。
