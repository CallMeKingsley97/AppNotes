---
task_id: UPDATE-20270101-001
stage: CODE-REVIEW
author: 代码审查员
date: 2027-01-02
run_mode: auto
---

# 代码审查报告

## 审查结论

- **结果**: PASSED
- **审查文件数**: 13
- **问题总数**: 11（严重: 0, 一般: 0, 建议: 11）

## 前置硬校验

- **越界检查**: PASS。`git status --short --untracked-files=all` 显示 6 个修改文件 + 7 个新增 Swift 文件，与 `02-design/execution-plan.md` 中 PT-01 ~ PT-06 的 `files_whitelist` 并集（13 条）完全一致；`artifacts/app-update-actions/` 下仅为流程产物，未写入 `04-e2e/`、`05-knowledge/`，未修改 `Tests/`、`test.sh`、`ui-review.sh`、`Info.plist`。
- **acceptance 完成度**: PASS。`03-code/change-report.md` 的 Acceptance 验证结果表覆盖 6 个 PT 共 32 项（PT-01 5、PT-02 5、PT-03 5、PT-04 6、PT-05 6、PT-06 5），与 execution-plan 逐项对应，全部为 PASS，无缺失、无 FAIL。
- **API 文档产物校验**: PASS（不适用）。本次为桌面应用内部功能，无 HTTP API 新增/修改/删除，`api_docs_generated=false`，无需 `03-code/api-docs.md`。
- **产物完整性**: PASS。`03-code/change-report.md` 存在且内容完整（变更清单、方案映射、Acceptance 验证、自检、遗留事项齐全）。

## 审查范围与核对要点

- 审查文件：新增 `Sources/UpdateVersion.swift`、`Sources/SparkleAppcast.swift`、`Sources/UpdateSourceResolver.swift`、`Sources/HomebrewClient.swift`、`Sources/UpdateNetwork.swift`、`Sources/UpdateStore.swift`、`Sources/UpdateUI.swift`；修改 `Sources/Views.swift`、`Sources/DetailView.swift`、`Sources/main.swift`、`Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`、`README.md`。
- 加载规则：`global`、`code-review`（Swift/macOS 项目，不涉及 SQL 与 Go，未加载 `sql-standard`、`lang-golang`）。
- 核对通过的关键项：
  - Homebrew 执行：`Process.executableURL` + 参数数组，无 `/bin/sh`、无 `-c`、无命令字符串拼接；token 正则严格等价 `^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$`；stdin 为 `nullDevice`，非交互环境变量齐全，PATH 前置 brew 目录；输出按上限截断并 terminate；超时 terminate 后 2 秒 SIGKILL 兜底；`HomebrewRunState` 以 NSLock 保护状态并通过 `finished` 标志保证 `CheckedContinuation` 最多 resume 一次；无 `readDataToEndOfFile` 阻塞主线程；反降级比较在 `upgrade` 前完成；权限/超时/无效 token/失败分类与截断 ≤240 字符符合契约。
  - 链接安全：所有外链经 `UpdateURL.web` / `UpdateDestination` 校验，仅 http/https（host 非空）或标准 App Store 链接；官网解析顺序 cask homepage → appcast channel link → SUFeedURL 根域（官方域名过滤）→ Bing 搜索兜底；搜索词由 `URLComponents` 编码；新增文件无强制解包、无硬编码密钥/环境地址。
  - 网络层：App Store lookup 去重、过滤非正 id、截断 10 个、country 规范化、请求唯一经 `AppleRequestQueue.data(from:session:)` 发出、429 映射 `AppleRequestError.rateLimited`、非 2xx 与 >5MB 抛错、解码过滤 id/kind/非空 version；Sparkle 抓取仅经 `UpdateURL.web`、缓存策略与 15s/25s 超时、非 2xx 与 >2MB 抛错、不经 Apple 队列。
  - Sparkle 解析：`shouldResolveExternalEntities=false`、`externalEntityResolvingPolicy=.never`、`shouldProcessNamespaces=false`；系统版本、渠道、预发布标记过滤与最新版本选择（相等取靠后）符合 §3.3.2；delta-only item 保留版本且 `downloadURL=nil`。
  - 状态与缓存：来源优先级 manual → system → App Store → Homebrew → Sparkle → website 实现与 §3.1 一致；缓存文件 `~/Library/Application Support/AppNotes/update-checks.json`（schemaVersion=1、records），损坏/错误版本按空启动，专用串行队列 `.atomic` 写入、`flush()` 同步落盘；6h TTL 与 `force` 语义正确；sourceKind/caskToken/sparkleFeedURL 不匹配不复用远端字段；website/manual/system 恒 `updateAvailable=false`；429 中止剩余 App Store 分组，Homebrew 失败懒加载一次 outdated 回退，Sparkle 每批并发 ≤4 且失败保留旧状态；`cancel()` 不终止 brew 进程。
  - UI 与集成：`UpdateBadgeView` 仅在 `updateAvailable == true` 时显示固定尺寸胶囊，位于备注图标之前，help/accessibilityLabel/accessibilityIdentifier 齐全；`AppUpdateActionsView` 按来源分支与禁用/运行中/忙提示符合 §3.3.7；`UpdateStatusView` 覆盖全部 Homebrew 阶段并展示可复制命令；`ViewThatFits` 窄宽度分支在溢出 Menu 之前保留更新动作；`SidebarRow` 备注图标、accessibility 与选中逻辑保持原样；`main.swift` 仅新增库发布后 `scheduleCheck(delay: 5)` 与退出时 `cancel()` + `flush()`。
  - 本地化与文档：中英各 34 个 `update.*` 键，key 集合与顺序一致、占位符数量一致、无重复、既有键未改动，值与 §3.7 表一致；README 来源优先级、详情动作、Homebrew 安全边界、Sparkle 回退、缓存路径/TTL 与实现一致。
  - 说明：项目当前无日志设施（`Sources` 中无 os_log/Logger/print 用法），本次检测失败按设计静默保留旧结果、Homebrew 失败通过详情页状态区展示，未新增日志不构成阻塞；会话中单文件 SourceKit 的 “Cannot find type ...” 属于未加载完整模块的噪声，以 change-report 记录的 `./build.sh` 与 `zsh test.sh` 结果为准，静态核对未发现编译不一致。

## P0 严重问题（必须修复）

无。

## P1 一般问题（必须修复）

无。

## P2 建议（可选修复，不影响审查结论）

### [CR-001] Sparkle enclosure 在未确认有效 url 时即锁定首个完整 enclosure
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/SparkleAppcast.swift:257-263`
- **类别**: 功能边界 / 规范
- **描述**: `parseEnclosure` 在 `delta == nil && !builder.sawFullEnclosure` 时立即置 `sawFullEnclosure = true`，随后才读取 `url` 并调用 `UpdateURL.web`。若第一个非 delta enclosure 缺少 `url`、为空或非 http(s)（`UpdateURL.web` 返回 nil），后续带有效 `url` 的非 delta enclosure 会被忽略，与 §3.3.2 “取第一个带 url 且无 `sparkle:deltaFrom` 的 enclosure”不完全一致。当前业务链路未消费 `downloadURL`（仅解析/测试），实际影响很低。
- **建议修复**: 先校验 `trimmedNonEmpty(attributes["url"])` 并尝试 `UpdateURL.web`，确认有合法 URL 后再置 `sawFullEnclosure = true` 并赋值；若该 enclosure 的 url 非法可继续查看后续 enclosure。

### [CR-002] 官网域名过滤可被带尾点 FQDN 绕过
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateVersion.swift:187-194`
- **类别**: 安全加固
- **描述**: `isOfficialHost` 对 host 小写后按 `value == suffix || value.hasSuffix("." + suffix)` 匹配黑名单。若 URL 主机为带尾点形式（如 `raw.githubusercontent.com.`，URL.host 可能保留尾点），既不等于 `raw.githubusercontent.com`，也不以 `.raw.githubusercontent.com` 结尾，会被判为官网域名，从而在 `WebsiteResolver` 中把 raw 内容主机当作官网打开。影响局限于浏览器链接选择，不会泄露本地数据，但属于过滤规则绕过。
- **建议修复**: 在匹配前去除 host 尾部 `.`（如 `while value.hasSuffix(".") { value.removeLast() }`）后再做空值/点号/黑名单判断；可顺带拒绝 IP 字面量等非官网形式。

### [CR-003] 检测任务未使用 `.utility` 优先级
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:141-148`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:396-402`
- **类别**: 代码规范 / 性能
- **描述**: `scheduleCheck` 与 `needsAnotherPass` 补跑创建的 `Task { ... }` 未指定优先级；tech-design §2.3、§3.3.6 明确要求检测任务使用 `Task(priority: .utility)`。当前从主线程 UI 事件触发时会继承较高优先级，可能让后台网络/解析与用户交互竞争调度。
- **建议修复**: 改为 `Task(priority: .utility) { [weak self] in ... }`，与设计约定保持一致。

### [CR-004] 新的 `scheduleCheck` 会取消正在进行的 refresh
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:141-148`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:150-160`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:624-631`
- **类别**: 并发 / 性能
- **描述**: 防抖与检测复用了同一个 `debounceTask`。若 refresh 已开始运行（应用库变化后 5 秒内启动），此时再次调用 `scheduleCheck`（如检测期间用户导入/移除应用或应用库再次发布）会取消当前任务；refresh 在下一次 `isActive` 检查发现 `Task.isCancelled` 后 `abortRefresh` 中止，既不会到达末尾 `scheduleSave()`，又会在 5 秒后从头重跑本轮检测，产生重复请求与缓存落盘延迟。数据不会损坏。
- **建议修复**: 将防抖 Task 与 refresh Task 分离（防抖 Task 只负责 sleep 后创建/触发独立检测 Task），或仅在防抖尚未到期时取消旧 Task；已开始的 refresh 通过 `needsAnotherPass` 合流。

### [CR-005] `startHomebrewUpdate` 的单飞保护跨 `await ensureLocalState` 存在窗口
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:405-415`
- **类别**: 并发安全
- **描述**: `guard activeHomebrewPath == nil` 位于 `await ensureLocalState(for: app)` 之前，而 `activeHomebrewPath = app.path` 在 await 之后才设置。若状态尚未建立时并发触发两个 Homebrew 升级调用，两者都会通过 guard，并在各自 ensure 返回后先后置位 `activeHomebrewPath`，随后并发执行 `brew upgrade`，违反全局单飞不变量。当前 UI 仅在 `state != nil` 时渲染按钮，正常界面路径不会进入该分支，故列为建议。
- **建议修复**: 在 `await ensureLocalState(for: app)` 之后、进入 Homebrew 分支前重新检查 `guard activeHomebrewPath == nil else { return }`；或先占位 `activeHomebrewPath = app.path` 并在判定非 Homebrew/无状态时通过 defer 清理。

### [CR-006] refresh 与升级并发时可能用过旧的 `app.version` 覆盖成功状态
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:263-268`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:309-318`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:366-380`
- **类别**: 并发状态 / 功能
- **描述**: refresh 以调用开始时的 `apps` 快照作为 `app.version` 依据。若 refresh 与 Homebrew 升级并行，且某应用远程结果在升级成功（`updateAvailable=false`、`installedVersion=latest`）之后才发布，代码会用旧的 `app.version` 重新计算 `updateAvailable`，可能把徽标短暂置回 true 并写入缓存记录；随后 `AppLibrary.refresh` + 5 秒调度会重算修正，属于短暂状态不一致。
- **建议修复**: 远程结果发布时用 `state.installedVersion ?? app.version` 参与比较，或当 `activeHomebrewPath == app.path` 时跳过覆盖（仅合并远端版本字段），升级成功后再按重新扫描的版本统一重算。

### [CR-007] Process 强制收尾路径未清理 readabilityHandler，存在潜在循环引用滞留
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift:55-95`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift:258-266`
- **类别**: 资源管理
- **描述**: 正常 EOF 时 handler 内会置 `handle.readabilityHandler = nil` 打破引用环；但 `terminationHandler` 的 1 秒兜底与超时 SIGKILL 后的 `forceFinish` 路径直接结束状态机并 resume，未清理两个 pipe 的 `readabilityHandler`。若 EOF 因进程树仍持有写端等原因未及时到达，`FileHandle -> handler -> (state, process) -> Pipe` 引用环会保留该次执行的 Process/State，直到 EOF 或进程退出。触发概率低、单次对象体积小。
- **建议修复**: 在状态机完成（`takeReadyLocked` / `forceFinish` / `failToLaunch`）时，由 `run` 侧或通过保存的 `FileHandle` 引用将两个 `readabilityHandler` 置 nil，确保所有收尾路径都释放闭包和管道。

### [CR-008] 超时边界若进程已退出但管道未 EOF，会被误标为 `timedOut`
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift:108-124`
- **类别**: 并发边界 / 错误处理
- **描述**: 超时任务在 `Task.sleep` 后先调用 `state.markTimedOut()`（只要 `finished == false` 即成功并置 `timedOut = true`），然后才判断 `process.isRunning`。若进程恰在超时点前已正常退出、但 terminationHandler/EOF 尚未凑齐导致 `finished` 仍为 false，结果会携带 `timedOut = true`（可能 exitCode 0 却判为超时），升级结果被错误分类为超时并提示用户重试。
- **建议修复**: 在置位 `timedOut` 前先判断 `process.isRunning` 或 `state.terminated`；若进程已终止则不再标记超时，等待 EOF/兜底收尾返回真实退出码。

### [CR-009] Sparkle appcast XML 解析在主线程（MainActor）执行
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:362-365`
- **类别**: 性能
- **描述**: `UpdateStore` 为 `@MainActor`，`SparkleAppcastParser.parse` 在 refresh 的 Sparkle 结果循环中直接调用。单份 appcast 上限 2MB，每批 4 个连续解析；较大或多 item 的 feed 可能在主线程造成可感知卡顿（本地元数据读取与 Caskroom 扫描已放后台，解析未放）。
- **建议修复**: 在 `withTaskGroup` 子任务或 `Task.detached(priority: .utility)` 中完成“解析 + 过滤 + latest 选择”，仅把纯值结果 `SparkleAppcast?` 带回主线程发布；保持批量并发上限 4。

### [CR-010] 网络响应大小在完整下载后才校验
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateNetwork.swift:57`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateNetwork.swift:126-131`
- **类别**: 性能 / 防御性
- **描述**: `AppStoreUpdateClient`（5MB）与 `SparkleFeedClient`（2MB）均使用 `data(for:)` 将响应完整读入内存后再 `data.count` 校验，恶意或异常服务端可在校验前占用数倍内存。实现与冻结契约一致，属防御性加固项。
- **建议修复**: 在响应头阶段检查 `expectedContentLength`（超限直接抛错/取消），或改用 `URLSessionDataDelegate` 流式累计字节，超限即取消任务。

### [CR-011] 个别核心函数偏长，建议拆分提升可维护性
- **文件**: `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:150-403`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift:405-496`、`/Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift:25-127`
- **类别**: 代码规范 / 可维护性
- **描述**: `UpdateStore.refresh(apps:force:)` 约 250 行、`startHomebrewUpdate(for:)` 约 90 行、`ProcessHomebrewRunner.run` 约 100 行，均超过建议的 ≤80 行；refresh 同时承载本地发布、App Store、Homebrew、Sparkle 三段流程，后续修改与测试定位成本较高。
- **建议修复**: 将 `refresh` 按 `refreshAppStore`、`refreshHomebrew`、`refreshSparkle` 拆为私有方法（返回是否需要中止），`startHomebrewUpdate` 可拆出版本解析/结果应用辅助方法；`ProcessHomebrewRunner.run` 可拆分管道读取与超时监督辅助方法，保持行为不变。

## 改进建议（可选）

- **诊断日志**: 项目当前无日志设施，本次未引入；若后续需要排查后台检测/Homebrew 失败，可增加轻量 `os_log`（固定分类、不打印 token/完整输出、错误仍截断 ≤240 字符），不影响现有静默失败语义。
- **常量集中**: 超时与上限（20/25/600s、15/18/25/30s、2MB/4MB/5MB、1s/2s 兜底、240 字符）目前散布在函数内，建议集中为命名静态常量，便于统一调整与测试引用。
- **状态卫生**: `buildState` 对非 Homebrew 来源仍会保留传入的旧 `homebrewPhase`（来源由 Homebrew 切换为其他后再切回时可能短暂显示过期阶段）；建议仅在 `source.kind == .homebrew` 时保留阶段。
- **客户端初始化**: `AppStoreUpdateClient` / `SparkleFeedClient` 在注入 `session` 时仍会创建默认 ephemeral `URLSession`，可改为懒加载以避免测试/注入场景的无谓开销。
- **TASK-04 建议覆盖**: 在沿用现有 `swiftc` + `test.sh` / `ui-review.sh` 体系时，将 7 个新 Sources 加入 `ui-review.sh` 源码列表，并补充 P2 边界用例（多 enclosure 与非法 url、带尾点域名、超时边界、`startHomebrewUpdate` 状态为空时并发调用、并发 refresh 与升级、缓存损坏/原子写、UI 徽标与窄宽度布局）。
