---
task_id: UPDATE-20270101-001
stage: TASK-03
author: 开发工程师
date: 2027-01-02
run_mode: auto
---

# TASK-03 变更报告

## 概述

按冻结技术方案 `02-design/tech-design.md` 与 `02-design/execution-plan.md` 完成全部 6 个并行任务（PT-01 ~ PT-06），全部变更严格落在 13 条 `files_whitelist` 并集路径内。本次无 HTTP API 新增/修改，`api_docs_generated=false`，未生成 `api-docs.md`。

### 并行任务摘要

| PT | 任务 | 状态 | 产出 |
|---|---|---|---|
| PT-01 | 版本比较、URL/官网过滤、Sparkle appcast 解析与来源判定纯逻辑 | completed | `Sources/UpdateVersion.swift`、`Sources/SparkleAppcast.swift`、`Sources/UpdateSourceResolver.swift` |
| PT-02 | Homebrew cask 映射、安全 Process 执行与 brew JSON 解析客户端 | completed | `Sources/HomebrewClient.swift` |
| PT-03 | App Store 批量更新查询与 Sparkle appcast 抓取客户端 | completed | `Sources/UpdateNetwork.swift` |
| PT-04 | UpdateStore 更新检测、缓存、来源发布与 Homebrew 单飞升级状态机 | completed | `Sources/UpdateStore.swift` |
| PT-05 | 列表可更新徽标、详情页更新按钮与 Homebrew 状态反馈并接入视图 | completed | `Sources/UpdateUI.swift`、`Sources/Views.swift`、`Sources/DetailView.swift` |
| PT-06 | 生命周期调度、中英本地化文案与 README | completed | `Sources/main.swift`、两份 `Localizable.strings`、`README.md` |

## 变更文件清单

| # | 文件（绝对路径） | 类型 | PT | 变更摘要 |
|---|---|---|---|---|
| 1 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateVersion.swift` | 新增 | PT-01 | `UpdateVersion.compare/isNewer`、`UpdateURL`、`UpdateDestination` 纯逻辑 |
| 2 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/SparkleAppcast.swift` | 新增 | PT-01 | `SparkleItem`、`SparkleAppcast`、`SparkleAppcastParser`（关闭外部实体/命名空间处理） |
| 3 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateSourceResolver.swift` | 新增 | PT-01 | `SparkleMetadata.read`、`UpdateSourceKind/UpdateSource`、`UpdateSourceResolver`、`WebsiteResolver` |
| 4 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/HomebrewClient.swift` | 新增 | PT-02 | `HomebrewCaskScanner`、`ProcessHomebrewRunner`、`HomebrewClient`、升级结果分类 |
| 5 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateNetwork.swift` | 新增 | PT-03 | `AppStoreUpdateClient`（复用 `AppleRequestQueue`）、`SparkleFeedClient` |
| 6 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateStore.swift` | 新增 | PT-04 | `@MainActor UpdateStore`：缓存/刷新/合并/远程检测/Homebrew 单飞升级状态机 |
| 7 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/UpdateUI.swift` | 新增 | PT-05 | `UpdateBadgeView`、`AppUpdateActionsView`、`UpdateStatusView` |
| 8 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/Views.swift` | 修改 | PT-05 | 注入 `updateStore`，`SidebarRow` 备注图标前展示可更新徽标 |
| 9 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/DetailView.swift` | 修改 | PT-05 | 宽/窄 header 操作行接入 `AppUpdateActionsView`，下方接入 `UpdateStatusView` |
| 10 | `/Users/kingsley/Documents/code/swift/app-notes/Sources/main.swift` | 修改 | PT-06 | 库发布后 `scheduleCheck(delay: 5)`；退出时 `cancel()` + `flush()` |
| 11 | `/Users/kingsley/Documents/code/swift/app-notes/Resources/zh-Hans.lproj/Localizable.strings` | 修改 | PT-06 | 末尾追加 34 个 `update.*` 中文键值 |
| 12 | `/Users/kingsley/Documents/code/swift/app-notes/Resources/en.lproj/Localizable.strings` | 修改 | PT-06 | 末尾按同序追加 34 个 `update.*` 英文键值 |
| 13 | `/Users/kingsley/Documents/code/swift/app-notes/README.md` | 修改 | PT-06 | 补充应用下载与更新说明、来源优先级、安全边界与缓存隐私说明 |

白名单外未修改任何文件（`git status --short` 仅显示上述 6 个修改文件 + 7 个新增文件，其余为 `artifacts/app-update-actions/` 既有产物）；未写入 `04-e2e/` 或 `05-knowledge/`。

## 方案映射

| 方案章节 | 实现位置 | 对应 PT |
|---|---|---|
| §3.1 来源判定优先级与官网解析 | `UpdateSourceResolver.swift`、`WebsiteResolver` | PT-01 |
| §3.3.1 版本比较 / URL / 目标链接契约 | `UpdateVersion.swift` | PT-01 |
| §3.3.2 Sparkle appcast 解析契约 | `SparkleAppcast.swift` | PT-01 |
| §3.3.3 元数据读取与来源契约 | `UpdateSourceResolver.swift` | PT-01 |
| §3.3.4 Homebrew 扫描、安全执行与 JSON 客户端 | `HomebrewClient.swift` | PT-02 |
| §3.3.5 App Store / Sparkle 网络客户端 | `UpdateNetwork.swift` | PT-03 |
| §3.3.6 UpdateStore 状态机、缓存与升级流程 | `UpdateStore.swift` | PT-04 |
| §3.3.7 UI 组件与视图接入 | `UpdateUI.swift`、`Views.swift`、`DetailView.swift` | PT-05 |
| §3.7 本地化键表（34 键） | `zh-Hans.lproj/Localizable.strings`、`en.lproj/Localizable.strings` | PT-06 |
| 生命周期调度与 README | `main.swift`、`README.md` | PT-06 |

## Acceptance 验证结果

验证手段说明：
- **build**：`SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ./build.sh` 通过，生成 `Build/AppNotes.app`，无编译错误/警告。
- **test.sh**：`zsh test.sh` 全部 8 个测试二进制通过（PreferencesTests 报告 377 条双语字符串），`plutil -lint` 通过。
- **temp-h1 / temp-h2 / temp-h3**：`/tmp/devflow_update_check/p1`、`p2`、`p3` 临时离线验收程序分别运行通过（输出 `check1 passed`、`check2 passed`、`check3 passed`），不写入仓库。
- **ui-review-check**：在临时输出路径按 `ui-review.sh` 同源文件集追加新增 Sources 后编译 `UIReview`，退出码 0（未修改 `ui-review.sh`）。

| PT | Acceptance 项 | 结果 | 说明 |
|---|---|---|---|
| PT-01 | 三个文件均存在，且仅 import Foundation（无第三方依赖、无网络/Process 调用） | PASS | 三文件存在；仅 `import Foundation`；temp-h1 编译通过且无网络/Process 调用 |
| PT-01 | UpdateVersion.compare/isNewer 对 1.2.10>1.2.9、1.0==1.0.0、v2.0.0>1.9.9、1.2.3-beta.1<1.2.3、1.2.3,456 不高于 1.2.3、无法解析返回 .orderedSame 的语义与 tech-design §3.3.1 一致 | PASS | temp-h1 用例逐项验证通过；build 通过 |
| PT-01 | UpdateURL 拒绝非 http/https、raw.githubusercontent.com、*.github.io 与 CDN/Pages 域名；UpdateDestination.appStoreURL/searchURL/websiteURL 输出与契约一致且不强制解包崩溃 | PASS | temp-h1 覆盖拒绝列表、官方/非官方 host、App Store/搜索/官网回退用例通过；源码无 `!` 强制解包 |
| PT-01 | SparkleAppcastParser 能解析带 sparkle: 命名空间的 RSS；minimumSystemVersion、channel、预发布、delta-only、非法 XML、空 feed、shortVersionString 缺失回退 build 的行为与 §3.3.2 一致 | PASS | temp-h1 逐项验证（含 delta-only 版本保留、downloadURL=nil 语义、空 feed、非法 XML、回退 build）；build 通过 |
| PT-01 | SparkleMetadata.read、UpdateSourceResolver.resolve 优先级与 WebsiteResolver.resolve 顺序与 §3.1/§3.3.3 完全一致，所有声明签名与冻结契约一致 | PASS | temp-h1 验证 manual→system→App Store→Homebrew→Sparkle→website 与官网解析顺序；build 通过 |
| PT-02 | Sources/HomebrewClient.swift 存在，声明的类型、协议、方法签名与 tech-design §3.3.4 完全一致 | PASS | 文件存在；temp-h2 与 build 编译通过，签名对照 §3.3.4 |
| PT-02 | ProcessHomebrewRunner 使用 Process.executableURL + arguments 数组且无 /bin/sh、无 -c、无命令字符串拼接；stdin 为空设备；设置 NONINTERACTIVE=1 与各项 HOMEBREW_NO_* 环境变量；输出读取有上限并在超限时 terminate；有超时终止与单次 continuation resume | PASS | temp-h1 真实子进程验证字面参数、启动失败、超时、输出截断；源码核对 `executableURL`/参数数组、nullDevice、环境变量、SIGKILL 兜底与单次 resume |
| PT-02 | HomebrewCaskScanner.scan 对临时 Caskroom 目录可解析符号链接映射并忽略非法 token、缺失 .app 与不存在目录；多版本取高版本 | PASS | temp-h2 临时 Caskroom 符号链接与多版本扫描用例通过 |
| PT-02 | caskInfo/outdatedCasks/upgrade 的参数数组分别为 ["info","--cask","--json=v2",token]、["outdated","--cask","--json=v2"]、["upgrade","--cask",token]；非法 token 不启动进程 | PASS | temp-h2 以 stub runner 验证参数数组、超时/输出上限、非法 token 零进程调用 |
| PT-02 | classifyUpgradeResult 覆盖成功、权限标记、超时、非法 token、普通失败与错误详情截断 ≤240 字符，且 upgrade 执行前不绕过 token 校验 | PASS | temp-h1 覆盖分类与截断；temp-h2 验证非法 token 不启动进程；build 通过 |
| PT-03 | Sources/UpdateNetwork.swift 存在，类型/协议/初始化器/方法签名与 tech-design §3.3.5 完全一致 | PASS | 文件存在；temp-h2 与 build 编译通过，签名对照 §3.3.5 |
| PT-03 | AppStoreUpdateClient.lookup 对 ids 去重、截断至 10 个、过滤非正 id；URL 包含 entity=macSoftware、country 与 lang=en_us，country 非 2 位字母时回退 us | PASS | temp-h2 以 URLProtocol 验证去重/截断/过滤、查询参数与非法 country 回退 us |
| PT-03 | App Store 请求唯一通过 requestQueue.data(from:session:) 发出；429 映射为 AppleRequestError.rateLimited，非 2xx 与超大响应抛 UpdateNetworkError，解码仅保留匹配 id、合法 kind 与非空 version | PASS | temp-h2 验证 429 映射、500/超大响应错误与解码过滤；源码仅经 `requestQueue.data(from:session:)` 请求 |
| PT-03 | SparkleFeedClient 拒绝非 http/https URL；超过 2_000_000 字节抛 .tooLarge；非 2xx 抛 .invalidResponse；请求使用 reloadIgnoringLocalCacheData 与 15s/25s 超时配置 | PASS | temp-h2 验证 ftp 拒绝且不发请求、2,000,001 字节 tooLarge、404 invalidResponse、cachePolicy 与 UA；超时配置源码核对 15/25 |
| PT-03 | 文件无第三方依赖、无 Process/shell 调用、无硬编码密钥或环境地址；不修改其他文件 | PASS | 仅 `import Foundation`；无 Process/shell；无硬编码密钥；git 状态确认仅白名单文件 |
| PT-04 | Sources/UpdateStore.swift 存在，UpdateStore 的 @MainActor/@Published 属性、init 默认参数、static shared、常量与方法签名与 tech-design §3.3.6 完全一致 | PASS | 文件存在；temp-h3 与 build 编译通过；仅额外 `import Combine` 以支持 `ObservableObject/@Published`，签名与 §3.3.6 对照一致 |
| PT-04 | 本地来源解析与缓存合并不访问网络；refresh 先发布本地状态再执行远程检测；缓存文件路径为 Application Support/AppNotes/update-checks.json 且含 schemaVersion=1 与 records，损坏文件按空启动 | PASS | temp-h3 验证 ensureLocalState 零网络/零 brew 查询、慢网络下 refresh 先发布本地状态、缓存 JSON schemaVersion=1/records、损坏与错误 schema 版本按空启动 |
| PT-04 | App Store 分组批量 ≤10 经 AppStoreUpdateLookingUp 调用；429 中止剩余 App Store 分组；Homebrew 失败回退 outdatedCasks；Sparkle 每批并发 ≤4 且解析失败保留旧状态；所有远程失败均不弹窗、不清空已有 latestVersion/updateAvailable | PASS | temp-h3 验证 429 中止后续 country 组、outdated 懒加载一次回退、Sparkle 最大并发 2~4、抓取/解析失败保留旧状态且不抛错 |
| PT-04 | 缓存 6h 内不重复远程检测，force=true 忽略 TTL；sourceKind/caskToken/sparkleFeedURL 不匹配时不复用旧远程字段；updateAvailable 始终由版本比较得出（website/manual/system 为 false） | PASS | temp-h3 验证 TTL 内零远程调用、force 强制刷新、三类不匹配不复用、website 缓存重算为 false、升级后按版本重算 |
| PT-04 | startHomebrewUpdate 全局单飞；token 非法不调用 upgrade；latest 缺失不调用 upgrade；!isNewer(latest, installed) 返回 .upToDate 且不调用 upgrade；成功更新状态/缓存并调用 requestLibraryRefresh；失败保留 updateAvailable 并映射 .needsPermission/.failed(超时/无效 token/命令失败)；所有路径清空 activeHomebrewPath | PASS | temp-h3 覆盖单飞阻塞第二应用、非法 token、latest 缺失、upToDate、成功（含 requestLibraryRefresh 与缓存）、权限/超时/普通失败/无效 token phase 与 active 清理 |
| PT-04 | cancel() 不终止正在运行的 brew 进程；flush() 同步写入合法 JSON 缓存；不引用白名单外新类型签名与契约一致 | PASS | temp-h3 验证 cancel 期间升级继续完成且 active 保留、flush 后可解码 JSON；build 与白名单检查通过 |
| PT-05 | Sources/UpdateUI.swift 存在，UpdateBadgeView/AppUpdateActionsView/UpdateStatusView 声明与 tech-design §3.3.7 一致，且使用 §3.7 中存在的本地化键 | PASS | 文件存在；build 与 ui-review-check 编译通过；本地化键均在 34 键清单中 |
| PT-05 | UpdateBadgeView 仅在 updateAvailable == true 时显示胶囊，固定尺寸并位于备注图标之前，带 update.badge.help 的 help/accessibilityLabel 与 accessibilityIdentifier sidebar.updateBadge | PASS | 源码核对仅 `updateAvailable` 渲染、`.fixedSize()`、help/accessibilityLabel 与标识；`Views.swift` 中位于备注图标前；编译通过 |
| PT-05 | AppUpdateActionsView 按 source 分支展示对应按钮与文案：manual 下载、appStore 更新、homebrew 更新（运行中禁用并显示 ProgressView，其他应用占用时禁用并提示 busy）、sparkle/website 按 homepage 存在与否切换官网/搜索兜底、system 无按钮；所有按钮使用 UpdateDestination 生成/校验 URL 且带 detail.updateAction 标识 | PASS | 源码核对各 source 分支、禁用/ProgressView/busy、`UpdateDestination` 兜底与 `detail.updateAction` 标识；build 与 ui-review-check 通过 |
| PT-05 | UpdateStatusView 覆盖 running/succeeded/succeededVersion/upToDate/upToDateHelp/needsPermission/versionUnknown/failed(含 timeout、invalidToken、detail) 并展示可复制终端命令；非 Homebrew 或无 phase 时不渲染；带 detail.updateStatus 标识 | PASS | 源码核对全部 phase 分支、等宽可选文本 + CopyButton 命令与 `detail.updateStatus`；非 Homebrew/无 phase 返回 EmptyView；编译通过 |
| PT-05 | Views.swift 仅新增 updateStore 注入与 SidebarRow 徽标展示，备注图标、行选中、搜索高亮、accessibility 语义与其余布局保持原样；DetailView.swift 仅在 header 操作行插入 AppUpdateActionsView（窄宽度分支位于溢出 Menu 之前以保持动作可见）并在下方插入 UpdateStatusView，不破坏 ViewThatFits 折叠与现有按钮 | PASS | `git diff` 核对仅新增/插入上述视图与属性；build 与 ui-review-check 通过 |
| PT-05 | 两个修改文件可被 TASK-04 加入 ui-review.sh 后与新增 Sources 一并编译（不引用未声明成员、不强制解包、不改变既有 init 默认兼容性） | PASS | 按 ui-review.sh 文件集追加 7 个新 Sources 在临时路径编译 UIReview 退出码 0；build 通过；默认属性值保持既有构造兼容 |
| PT-06 | Sources/main.swift 在应用库发布后调用 UpdateStore.shared.scheduleCheck(delay: 5)，在 applicationWillTerminate 调用 UpdateStore.shared.cancel() 与 UpdateStore.shared.flush()，且既有启动/退出逻辑保持不变 | PASS | `git diff` 核对 3 处新增调用且既有逻辑保留；build 通过 |
| PT-06 | Resources/zh-Hans.lproj/Localizable.strings 与 Resources/en.lproj/Localizable.strings 均新增 §3.7 表格全部 34 个 update.* 键，中英 key 集合与顺序一致、值非空、占位符数量一致且不重复，既有键未改动 | PASS | 两文件均 34 个 update.* 键，顺序 diff 一致；仅末尾追加；PreferencesTests 377 条双语字符串校验通过 |
| PT-06 | 两份 Localizable.strings 文件可被 plutil -lint 校验通过（分号/引号/语法合法） | PASS | `plutil -lint` 两份文件均 OK（test.sh 末尾执行） |
| PT-06 | README.md 包含来源优先级与各来源动作、列表可更新提示、详情页按钮与 Homebrew 状态反馈、Sparkle 安全回退、官网解析与搜索兜底、update-checks.json 缓存与隐私/安全边界说明，且描述与实现契约一致 | PASS | README 新增“应用下载与更新”与数据/隐私段落，逐项覆盖上述内容；与实现及 `brew upgrade --cask <token>` 一致 |
| PT-06 | 仅修改白名单内四个文件，不提交 git、不写测试文件、不修改 04-e2e/ 或 05-knowledge/ | PASS | `git status` 确认仅 README、两份 strings、main.swift 修改；未提交 git；无测试文件变更；未写 04-e2e/05-knowledge/ |

## 自检结果

- **编译**：`./build.sh`（指定 Xcode SDK）通过，无编译错误/警告，产出 `Build/AppNotes.app`。
- **回归**：`zsh test.sh` 全部 8 组测试通过；`plutil -lint` 两份 Localizable.strings 与 Info.plist 均 OK；PreferencesTests 确认 377 条双语字符串。
- **安全**：
  - Homebrew 仅经 `Process.executableURL` + 参数数组执行，未使用 `/bin/sh`、`-c` 或命令字符串拼接；token 用 `^[A-Za-z0-9][A-Za-z0-9._+@-]{0,127}$` 校验且不绕过；stdin 置空、非交互环境变量、超时+SIGKILL 兜底、输出上限、单次 continuation resume。
  - 所有外链/官网 URL 经 `UpdateURL` 校验（仅 http/https，过滤代码托管/CDN/Pages 域名）；App Store 链接按契约生成；未强制解包。
  - 反降级升级判断、全局单飞、失败保留 `updateAvailable`；更新检测失败静默保留旧结果，不弹窗。
  - 无硬编码密钥/环境地址；更新缓存不含敏感信息；未修改测试/构建脚本或 Info.plist。
- **范围**：仅 13 条白名单路径；未写 `04-e2e/` 或 `05-knowledge/`；未替换 `/Applications/AppNotes.app`；未提交 git。
- **API 文档**：本次无 HTTP API 变更，`api_docs_generated=false`，无需 `api-docs.md`。
- **协作**：未回滚或覆盖其他 agent/用户改动；发现与现有代码无冲突。

## 遗留事项

1. **TASK-04 测试接入**：`Tests/**`、`test.sh`、`ui-review.sh` 不在 TASK-03 白名单，需由 TASK-04 将新增 Sources 加入 `ui-review.sh` 并在测试套件中覆盖新增行为。本次已在临时路径验证 `UIReview` 同源文件集追加新 Sources 可编译。
2. **未执行真实外部操作**：按任务约束未替换 `/Applications/AppNotes.app`，未执行真实 Homebrew 升级或真实网络更新检测；相关行为通过临时离线验收程序（stub 客户端 + 真实本地子进程 + URLProtocol）与全量构建验证，真实界面/联网链路留待 TASK-04 及后续验收。
3. **Sparkle delta-only 语义**：按 §3.3.2 实现，仅含 delta enclosure 的 item 保留版本号、`downloadURL=nil`，仍可参与 `latest` 选择；TASK-04 编写测试时可据此断言。
