---
task_id: UPDATE-20270101-001
stage: TASK-05
author: 知识沉淀师
date: 2027-01-02
run_mode: auto
---

## 2027-01-02 | app-update-actions | 应用下载与更新：来源优先级、Homebrew 安全升级、更新检测缓存与 UI 接入

### 需求澄清要点

- 内置自动更新（Sparkle）应用不做自研下载/验签/替换，安全回退官网/下载页；列表行仅显示「可更新」提示，点击行后在详情页操作区显示下载/更新按钮；官网无法解析时用系统浏览器搜索「应用名 + 官网」兜底。
- 来源判定优先级固定为：手动导入 → 系统应用（`/System/`、`com.apple.*`、自身 bundleID）→ App Store（`appStoreID`）→ Homebrew（Caskroom 精确映射）→ 内置更新（`SUFeedURL`/`SUPublicEDKey`/`Sparkle.framework`）→ 官网；同时是 cask 与 Sparkle 的应用按 Homebrew 处理。
- 仅当确认「最新版本 > 已安装版本」时 `updateAvailable = true`；官网应用无可靠版本源恒为 false；不修改备注/分类/关注/商店缓存等用户数据，检测缓存使用独立文件。

### 技术方案决策

- Homebrew 来源映射用 `HomebrewCaskScanner.scan` 直接遍历 `<prefix>/Caskroom/<token>/<version>/*.app` 并解析符号链接真实路径建键，避免依赖 `brew list --cask --versions`（本机实测在 untrusted tap 下可能失败）或文件名兜底；cask 最新版本与 homepage 用 `brew info --cask --json=v2 <token>`，失败回退 `brew outdated --cask --json=v2`。
- Homebrew 检测以 cask `version` 与实际 bundle `CFBundleShortVersionString` 比较，而非仅看 `brew outdated`（`auto_updates` cask 可能不在列表）；升级前重新读取两者，实际版本不低于最新版本则进入 `.upToDate` 且不启动 `brew upgrade`（反降级）。
- Homebrew 升级走 `ProcessHomebrewRunner`：固定路径候选 `/opt/homebrew/bin/brew`、`/usr/local/bin/brew`，`Process.arguments` 参数数组，token 正则 `^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$` 且必须来自本机 Caskroom 映射，`standardInput = FileHandle.nullDevice`、`NONINTERACTIVE=1` 与 `HOMEBREW_NO_*` 环境变量，输出超上限即 terminate，超时 terminate 后 2s SIGKILL 兜底，`CheckedContinuation` 最多 resume 一次。
- Homebrew 升级全局单飞（`UpdateStore.activeHomebrewPath` 覆盖同应用与跨应用，避免 brew 锁冲突）；结果经 `classifyUpgradeResult` 按 timedOut → invalidToken → exit 0 → 权限标记 → failed 分类，错误详情截断 ≤240 字符，权限不足不收集密码而展示可复制的 `brew upgrade --cask <token>`。
- `UpdateStore` 是唯一 `@MainActor` 状态中心；`ensureLocalState` 仅做本地来源解析（无网络）供详情页立即显示按钮，`refresh` 先发布本地来源再执行远程检测；库变化后防抖 5s，入口以 `isChecking` 做重入保护。
- App Store 更新检测复用 `AppleRequestQueue`（`AppStoreUpdateClient.lookup` 仅经 `requestQueue.data(from:session:)`），ids 去重并过滤 >0、每批 ≤10、按 `country` 分组；429 映射为 `AppleRequestError.rateLimited` 并中止本轮剩余分组、冷却由队列持久化，普通失败静默保留旧缓存。Sparkle feed 抓取不经 Apple 队列（`SparkleFeedClient`：仅 `UpdateURL.web` 通过的 URL、`reloadIgnoringLocalCacheData`、15s/25s 超时、>2MB 抛 `.tooLarge`），`UpdateStore` 控制每批并发 ≤4。
- Sparkle appcast 用 `SparkleAppcastParser` 解析（`XMLParser` 关闭外部实体，`shouldProcessNamespaces=false` 保留 `sparkle:` 属性前缀）：仅带版本字段的 item 入选、`shortVersionString` 优先回退 `version`、非 delta enclosure 才作 `downloadURL`（delta-only 保留版本、`downloadURL=nil`）；过滤非 macOS `sparkle:os`、`minimumSystemVersion` 高于当前系统、渠道不匹配及稳定通道的预发布标记（alpha/beta/rc/dev/preview/nightly/canary），相等版本取靠后 item；解析失败或非法 XML 保留旧缓存。
- 更新缓存独立为 `~/Library/Application Support/AppNotes/update-checks.json`（`schemaVersion=1`、`records` 按 `app.path` 建键，TTL 6h，`force` 忽略 TTL），专用串行队列 `.atomic` 异步写、`flush()` 同步落盘；仅当 `sourceKind` 一致且 Homebrew `caskToken` / Sparkle `sparkleFeedURL` 匹配时才复用远程字段，`updateAvailable` 始终按当前 `app.version` 重算；缺失/损坏/错误 schema 按空启动。
- 官网解析顺序：`WebsiteResolver.resolve` 依次取 cask `homepage`（`UpdateURL.web`）→ appcast channel `<link>`（`UpdateURL.officialWeb`）→ `SUFeedURL` host 根地址（经官网域过滤）→ 搜索兜底；`isOfficialHost` 拒绝无点/localhost 及 `raw.githubusercontent.com`、`githubusercontent.com`、`*.github.io`、`pages.dev`、`netlify.app`、`vercel.app`、`cloudfront.net`、`amazonaws.com` 等 CDN/Pages 域。所有外链仅允许 http/https（host 非空）或标准 App Store 链接，搜索用 `https://www.bing.com/search?q=<应用名> 官网` 经 `URLComponents` 编码。
- `UpdateVersion.compare`：去前导 `v`、去 `+` 构建元数据、截断 `,` 后 build 号，按 `.` 取前导数字逐段比较、缺段补 0，预发布（`-` 后）小于正式版；无法解析出数字返回 `.orderedSame`（保守不视为更新），`isNewer` 要求 candidate 非空且严格大于 installed。

### 可复用模式

- UI 组件独立成 `UpdateUI.swift`（`UpdateBadgeView`/`AppUpdateActionsView`/`UpdateStatusView`），存量 `Views.swift`/`DetailView.swift` 仅注入 `@ObservedObject updateStore: UpdateStore = .shared` 接线；`SidebarRow` 新增 `update: AppUpdateState? = nil` 默认参数，徽标 `.fixedSize()` 放在备注图标前，保持 `.tag`/行选中/无障碍语义不变；`DetailView` 的 `ViewThatFits` 两个分支都在溢出 `Menu` 之前插入更新动作。
- 网络与进程客户端全部协议化并依赖注入（`HomebrewProviding`、`AppStoreUpdateLookingUp`、`SparkleFeedFetching`、`HomebrewProcessRunning`、`appsProvider`、`sparkleMetadataReader`、`now`、`osVersion`、临时 `directory`），使 `UpdateStore` 可离线单测且 `UIReview` 能注入隔离 store，不触真实网络/Caskroom/用户数据文件。
- 本地化 34 个 `update.*` 键中英按同序追加，`update.source.*` 必须与 `UpdateSourceKind.rawValue` 对应；`PreferencesTests` 校验 key 集合与占位符数量（`update.badge.help` 3 个 `%@`，3 个单参数键各 1 个 `%@`），并由 `plutil -lint` 校验 strings 语法。

### 代码踩坑

- `brew info --cask --json=v2` 不带 token 时全量约 5s/20MB 且会跳过 untrusted tap，必须传 token 只查单个（约 0.3s）；Caskroom 文件系统符号链接扫描离线可用且不受 untrusted tap 影响。
- `Process` 管道必须用 `readabilityHandler` 并发累计并设上限，禁止 `readDataToEndOfFile` 阻塞；超时判定应先确认进程是否仍在运行，否则进程已退出但管道未 EOF 会被误标 `timedOut`（CR-008），终止/兜底收尾路径还需显式清理 `readabilityHandler` 防止引用环滞留（CR-007）。
- `@MainActor` 的 `UpdateStore` 中直接解析 2MB appcast XML 会阻塞主线程（CR-009）；响应大小在 `data(for:)` 完整下载后才校验，异常服务端可先占内存（CR-010）；`isOfficialHost` 匹配前未去除 host 尾点，带尾点 FQDN 可绕过黑名单（CR-002）；`parseEnclosure` 未先校验 URL 合法性就锁定首个完整 enclosure（CR-001）。
- 并发边界：`startHomebrewUpdate` 的单飞 guard 位于 `await ensureLocalState` 之前而 `activeHomebrewPath` 赋值在其后，存在并发窗口（CR-005）；refresh 与升级并行时旧 `app.version` 快照可能把成功状态短暂覆盖回可更新（CR-006）；`scheduleCheck` 未显式 `.utility` 且与 refresh 复用同一 `debounceTask`，运行中再调度会取消当前 refresh（CR-003/CR-004）。
- 可维护性：`UpdateStore.refresh`（约 250 行）、`startHomebrewUpdate`（约 90 行）、`ProcessHomebrewRunner.run`（约 100 行）超过 ≤80 行建议，宜拆出 App Store/Homebrew/Sparkle 刷新与管道/超时监督辅助方法（CR-011）；`buildState` 对非 Homebrew 来源保留旧 `homebrewPhase` 可能导致切回时短暂显示过期阶段。

### E2E 经验

- 沿用项目原生 `test.sh`（`swiftc -swift-version 5` + `@main`/`precondition`）新增 5 组离线测试：`UpdateVersionTests`、`UpdateSourceTests`、`HomebrewClientTests`、`UpdateNetworkTests`、`UpdateStoreTests`；网络用自注册 `URLProtocol` stub + ephemeral session，Homebrew 用本地临时假脚本/stub，Store 用临时目录 + 测试时钟。`ui-review.sh` 需同步追加 7 个新 Sources，`UIReview` 既有构造需注入隔离 `UpdateStore`。
- 新增 `UIReview --update-only` 专项覆盖六来源、8 个 Homebrew phase、侧栏徽标/备注像素断言（备注低饱和、强调色饱和、右端差 ≤3px）与中英×明暗 4 组渲染（46 张 PNG）；全量 `UIReview` 仍因既有 `populated-en-dark-1080` 基线失败，`--sidebar-only` 受环境 `screencapture -l` 限制 blocked，均非本次回归（构建 SDKROOT 前缀与既有基线详见 `search-semantics.md`、`refresh-button-flash.md`、`sidebar-category-style.md`）。
- 真实 App 验收：备份并替换 `/Applications/AppNotes.app` 后启动，既有 9 个用户数据文件（排除新生成的 `update-checks.json`）SHA-256 不变；后台只读刷新生成 `update-checks.json`（137 条、22 条可更新），按边界未执行任何真实 Homebrew 升级；真实 GUI 点击与真实 `brew upgrade` 留作人工验收项。
- 验证顺序固定为先 `./build.sh`（会清空 `Build/`）再 `test.sh` / `ui-review.sh`；`UIReview --update-only` 应输出到系统临时目录，避免污染仓库或读取真实用户缓存。

### 流程改进

- CODE-REVIEW 通过但遗留 11 项 P2（CR-001~CR-011，均未修复，TASK-04 未将其写成失败断言）：后续迭代优先补 enclosure 合法 URL、尾点域名、单飞 `await` 窗口、refresh 与升级并发、超时边界等边界单测并修复，再处理 `.utility` 优先级、任务取消语义、主线程解析、流式响应大小校验与函数拆分。
