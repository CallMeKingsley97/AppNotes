---
task_id: UPDATE-20270101-001
stage: TASK-04
author: 测试工程师
date: 2027-01-02
run_mode: auto
---

# TASK-04 新增与修改测试用例

## 文件清单

| 文件 | 类型 | 说明 | 执行结果 |
|------|------|------|----------|
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/UpdateVersionTests.swift` | 新增（单元/解析） | 版本比较、更新 URL 安全过滤、官方目的地、Sparkle appcast 解析；依赖 `UpdateVersion.swift`、`SparkleAppcast.swift` | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/UpdateSourceTests.swift` | 新增（单元/集成） | 来源枚举/元数据读取/优先级/`WebsiteResolver`；依赖 `UpdateVersion.swift`、`SparkleAppcast.swift`、`HomebrewClient.swift`、`UpdateSourceResolver.swift`、`Models.swift` | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/HomebrewClientTests.swift` | 新增（单元/Process 集成） | token 校验、路径规范化、Caskroom 扫描、失败分类、brew JSON/参数、`ProcessHomebrewRunner`（本地假脚本）；依赖 `UpdateVersion.swift`、`HomebrewClient.swift` | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/UpdateNetworkTests.swift` | 新增（API 合同/集成） | `URLProtocol` stub 验证 App Store 批量查询/限流/大小边界、Sparkle feed 抓取、默认会话配置；依赖 `AppVersion.swift`、`AppleRequestQueue.swift`、`UpdateVersion.swift`、`UpdateNetwork.swift` | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/UpdateStoreTests.swift` | 新增（状态机/集成） | 隔离临时目录 + stub Homebrew/lookup/appcast + 测试时钟，17 个场景覆盖缓存、刷新、合并、升级与并发；依赖 `UpdateStore.swift` 及其依赖源码 | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/PreferencesTests.swift` | 修改 | 新增 34 个 `update.*` 键完整集合、6 个来源键、3 个单参数键及 `update.badge.help` 3 个 `%@` 的占位符精确校验；沿用既有全键双语/查找循环 | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/Tests/UIReview.swift` | 修改 | 为既有 `ManagerView/DetailView` 构造注入隔离 `UpdateStore`；新增 `--update-only` 专项：六来源、8 个 Homebrew phase、侧栏徽标/备注像素断言、双语 × 明暗渲染与 `DetailView` 集成，输出 46 张 PNG；不触真实网络或 brew | passed（专项）；全量既有基线 failed（记录见 test-report） |
| `/Users/kingsley/Documents/code/swift/app-notes/test.sh` | 修改 | 接入 5 个新测试目标编译运行，保留既有 8 组与 `plutil` 校验（共 13 组） | passed |
| `/Users/kingsley/Documents/code/swift/app-notes/ui-review.sh` | 修改 | 编译源码列表加入 `UpdateVersion/SparkleAppcast/UpdateSourceResolver/HomebrewClient/UpdateNetwork/UpdateStore/UpdateUI` | passed |

未修改任何生产代码（`Sources/**`、`Resources/**`、`README.md`、`build.sh`、`Info.plist` 等）。

## 场景覆盖矩阵

| 风险/契约 | 覆盖文件 | 关键场景 | 层级 | 结果 |
|-----------|----------|----------|------|------|
| 版本比较边界 | `UpdateVersionTests.swift` | 多段数字、前导零、v/V 前缀、预发布与 build 先后、缺失段、非数字/空/空白候选、相等版本 `isNewer=false`、存在最新版本信息时版本新旧判定 | 单元 | passed |
| 更新 URL / 官方域名安全 | `UpdateVersionTests.swift` | 拒绝 nil/空/非 http(s)/空白/无点主机；黑名单域及子域、大小写；官方根域强制 https；App Store 国家/语言规范化；搜索链接查询编码；官网回退 | 单元 | passed |
| Sparkle appcast 解析 | `UpdateVersionTests.swift` | `enclosure` 属性 `shortVersion/buildVersion/deltaFrom`、`sparkle:` 前后缀、`minimumSystemVersion`/`channel`/`link`/`pubDate` 子元素；非 macOS、minOS 过高、稳定通道预发布与带 channel 过滤；相等取后；delta-only 保留版本但 `downloadURL=nil`；非法 XML/根错误返回 nil；合法空 feed latest nil；300 项性能 | 单元 | passed |
| 来源识别与优先级 | `UpdateSourceTests.swift` | manual > system（`/System/`、`com.apple.*`、自身 bundleID）> appStoreID > cask > Sparkle（feedURL/公钥/框架）> website；`SparkleMetadata.read` 全量/仅 feed/坏 feed/仅公钥/仅框架/空路径；`WebsiteResolver` 顺序与黑名单 | 单元/集成 | passed |
| Homebrew cask 扫描与 token 安全 | `HomebrewClientTests.swift` | token 正则长度 128 边界/非法字符/非法首字符；`normalizedPath` 符号链接与 `..`；Caskroom 版本号 1.9/1.10、隐藏/损坏/非目录忽略；多根扫描 | 单元/集成 | passed |
| brew 参数与 Process 安全 | `HomebrewClientTests.swift` | 无 shell（注入字符按字面参数）、参数数组、null stdin、PATH 前置、6 个环境变量、stdout/stderr 分离与上限截断、超时终止（0.3s 对 sleep 5）、非零退出、无效 token/无 brew 不调用 runner；使用临时本地可执行脚本，不触真实 brew/升级 | 集成 | passed |
| brew 输出/失败分类/反降级 | `HomebrewClientTests.swift`、`UpdateStoreTests.swift` | `classifyUpgradeResult` 优先级（timedOut → invalidToken → exit0 → 权限标记 9 种大小写 → failed 最后非空行/240 截断）；JSON 缺省/非法/截断；caskInfo/outdated 解析；真实临时 `.app` bundle 版本高于 stale 模型时判定 `upToDate` 且不调用 upgrade | 单元/集成 | passed |
| App Store 网络合同 | `UpdateNetworkTests.swift` | 去重、过滤 ≤0、最多 10、URL/query/country/lang 规范化表；响应 JSON 过滤 kind `mac-software/software/空`、version trim、非法 JSON 返回空；201 成功、取消传播；429→`rateLimited` + Retry-After/默认 60s + 队列冷却阻断第二次请求；404/500/503；5,000,000/5,000,001 字节边界；默认会话超时/UA（Mirror） | API 合同 | passed |
| Sparkle feed 网络合同 | `UpdateNetworkTests.swift` | `maxFeedBytes == 2_000_000`；ftp/file URL 零请求；200 数据与 `reloadIgnoringLocalCacheData`、UA；2,000,000/2,000,001 边界；301/404/500；传输错误透传；默认会话超时/UA | API 合同 | passed |
| UpdateStore 本地状态与来源动作 | `UpdateStoreTests.swift`、`UIReview.swift` | 6 类来源解析、非规范 cask 路径映射、无远程/无升级副作用；同版本提前返回不重读元数据；版本变化重算；website manual system 恒不可更新；Sparkle 无 feed 保留官网动作 | 集成/UI | passed |
| 缓存 6h TTL、合并与持久化 | `UpdateStoreTests.swift` | age 1h/5h59m59s 不远程；恰好 6h 过期；force 忽略 fresh；14 例缓存合并：按当前 `app.version`、`sourceKind`、homebrew token、sparkle feedURL 匹配校验，cached homepage 合法性，website/manual/system 恒 false；`scheduleSave` 异步原子落盘、重启重载、损坏 JSON/schemaVersion=2 忽略；`flush()` | 集成 | passed |
| 刷新批处理、失败与重入 | `UpdateStoreTests.swift` | 按 country 分组 cn→us、同 id 多 app、11 个 us id 分 2 批 ≤10；新/等/旧版本与无版本；本地缓存先发布；重入快速返回 + 2s 后续 pass 调 `appsProvider` 一次；429 中断剩余分组保留状态；普通错误继续下批；移除 app 清状态；取消期间不覆盖本地与 `lastCheckedAt` | 集成 | passed |
| Homebrew 刷新 | `UpdateStoreTests.swift` | 按 token 分组只取一次 caskInfo；同 token 不同版本分别判定；caskInfo 失败回退全局 outdated 且单次懒加载；空版本回退/保持；homepage/缓存记录 | 集成 | passed |
| Sparkle 刷新与并发 | `UpdateStoreTests.swift` | 6 feed + 1 nil feed、并发上限 ≤4 且实际并发 ≥2、channel link/feed root homepage、空 feed/非法 XML/minOS 过滤清或保留 latest、抓取失败保留旧缓存、nil feed 不抓取、缓存字段 | 集成 | passed |
| Homebrew 升级状态机 | `UpdateStoreTests.swift` | 成功 phase 与缓存/刷新回调；反降级（bundle 版本）；版本未知与 outdated 回退；无效 token 不调用任何 brew 命令；needsPermission/timeout/commandFailed 保留旧状态；`clearHomebrewPhase`；单飞（同/跨 app 拒绝、完成后可继续）；`cancel()` 不终止运行中的升级；缓存 seed 变更 | 集成 | passed |
| 调度防抖与取消 | `UpdateStoreTests.swift` | `scheduleCheck` 二次调用重置防抖仅触发一次加载/查询；随后非 force 因 fresh cache 不远程；cancel 阻止 pending check | 集成 | passed |
| 本地化键完整性 | `PreferencesTests.swift` | 34 个 `update.*` 键集合精确相等；6 个来源键；`update.badge.help` 3 个 `%@`、3 个单参数键 1 个 `%@`、其余 0 个 `%`/`%@`；中英双语非空、占位符一致与 `preferences.text` 查找（总 377 条） | 单元 | passed |
| 更新 UI 与集成渲染 | `UIReview.swift`（`--update-only`） | 六来源状态/动作；徽标有/无强调色；Homebrew 8 phase 与清除后/非 Homebrew 空白；侧栏徽标+备注/仅备注/隐藏行右半区像素：备注低饱和、强调色饱和、右端差 ≤3px；`DetailView` 集成；中英 × 明暗 4 组渲染，46 张 PNG；隔离数据目录与 stub，无真实网络/brew | UI 渲染 | passed |
| 既有 UI 基线 | `UIReview.swift`（全量模式） | 既有 `ManagerView/DetailView` 构造改用隔离 `UpdateStore`，避免用户数据/真实扫描影响；全量运行因既有 `populated-en-dark-1080` 侧栏点击基线失败，未修复，非本次回归 | UI 渲染 | failed（既有基线） |

## 运行前提与隔离说明

- 工具链：`xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path Build/ModuleCache`；构建须指定 `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk`；先执行 `./build.sh` 再执行 `zsh test.sh` / `zsh ui-review.sh`（`build.sh` 会清空 `Build/`）。
- 所有测试沿用项目原生 `@main` + `precondition` 可执行模式，无第三方测试框架或新增依赖。
- 网络：`UpdateNetworkTests` 使用 ephemeral `URLSessionConfiguration` + 自注册 `URLProtocol` stub；`UpdateStoreTests` 与 `UIReview --update-only` 使用协议 stub，不发起真实网络请求。
- 文件系统：`UpdateStoreTests` 与 `UIReview --update-only` 均使用独立临时目录并在结束时清理/关闭；不读取也不写入 `~/Library/Application Support/AppNotes/`，不扫描真实 `/Applications` 或 Caskroom 进行升级。
- Homebrew：所有 `brew` 行为由 stub 或本地临时可执行假脚本驱动，不调用真实 `/opt/homebrew/bin/brew`，不执行真实 `brew upgrade --cask`。
- 密钥/令牌：测试仅使用明显无效的本地占位 token；不包含真实凭据、Token 或环境地址。
- UI：`--update-only` 通过离屏 `NSHostingView` 缓存显示渲染 PNG 并用像素饱和度/位置断言；不依赖辅助功能树；输出目录位于系统临时目录（本次 `update-FD204124` 共 46 张 PNG），可人工查看。

## 执行结果摘要

- 新增 5 个测试目标（`UpdateVersionTests`、`UpdateSourceTests`、`HomebrewClientTests`、`UpdateNetworkTests`、`UpdateStoreTests`）全部 passed，且 `UpdateStoreTests` 内 17 个场景全部通过。
- `zsh test.sh` 共 13 组 passed + 3 项 `plutil` OK。
- `UIReview --update-only` passed（46 张 PNG）；`ui-review.sh` 构建 passed。
- `UIReview` 全量 failed（既有 `populated-en-dark-1080` 基线）；`--sidebar-only` blocked（环境 `screencapture -l` 失败）。
- 真实 App 已替换并启动（PID 29264），既有用户数据 SHA-256 不变，`update-checks.json` 已生成 137 条/22 可更新；未执行真实 Homebrew 升级。
