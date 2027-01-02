---
task_id: UPDATE-20270101-001
stage: TASK-04
author: 测试工程师
date: 2027-01-02
run_mode: auto
---

# TASK-04 测试报告

## 结论

- **状态**：`completed`（必需离线测试、全量 `test.sh`、构建与专项 UI 渲染验证全部通过；未发现需要打回 developer 的生产缺陷）。
- **非阻塞异常**：全量 `UIReview` 在既有基线 `populated-en-dark-1080, all: sidebar click did not select the requested page` 失败（变更前已存在，按任务要求不修复、如实记录）；`--sidebar-only` 因环境 `screencapture -l` 无法抓取窗口而 blocked。
- **真实 App 验收**：已备份旧版并替换为本次构建、启动新版本；既有用户数据 SHA-256 保持不变；后台只读检查已生成 `update-checks.json`（schema 1，137 条，22 条可更新）；未执行任何会修改用户应用的 Homebrew 升级。
- **边界**：本阶段仅修改测试与测试支持文件，未修改任何生产代码。

## 测试范围（对应变更）

依据 `02-design/tech-design.md` §7 与 §3.3 冻结契约、`03-code/change-report.md` 及实际 diff，覆盖以下变化行为：

1. 版本比较 `UpdateVersion.compare/isNewer`（数字段、预发布、build、前导零、异常输入）。
2. 更新链接与域名安全过滤 `UpdateURL.web/officialWeb/isOfficialHost/hostRoot`（非 http(s)、黑名单域及子域、空白/编码、官方目的地 `UpdateDestination`）。
3. Sparkle appcast 解析 `SparkleAppcastParser.parse(data:currentOSVersion:channel:)`（`enclosure` 属性优先、最小系统版本、通道过滤、delta/full、非法 XML、空 feed、体积边界）。
4. 更新来源判定 `UpdateSourceResolver` 优先级（manual → system → appStoreID → cask → Sparkle → website）与 `WebsiteResolver` 顺序。
5. Homebrew cask 扫描、token 校验、`Process` 安全参数（无 shell、参数数组、环境变量、stdin null、超时/输出上限）、`brew` 输出解析与失败分类、反降级。
6. 更新网络客户端 `UpdateNetwork`：App Store 批量查询/去重/上限/国家参数/429 限流与冷却/响应大小边界；Sparkle feed 抓取/重定向/体积/缓存策略/UA/错误。
7. `UpdateStore` 状态机：本地来源识别、缓存 6h TTL、缓存合并与 `sourceKind` 校验、静默失败、单飞、防抖、刷新重入与后续 pass、Homebrew 升级各 phase/取消/单飞/反降级、持久化与损坏输入。
8. 本地化：34 个 `update.*` 键完整性、中英占位符数量与查找。
9. UI：`UpdateBadgeView`、`AppUpdateActionsView`、`UpdateStatusView`、`SidebarRow` 徽标与备注图标布局、`DetailView` 集成，双语 × 明暗渲染；既有 `ManagerView/DetailView` 构造注入隔离 `UpdateStore`。

按风险选择最窄层级：纯逻辑/解析/状态机使用项目原生 `swiftc` 可执行单元/集成测试（`@main` + `precondition`，无新框架）；HTTP 合同用 `URLProtocol` 离线 stub；Process 使用本地假脚本；UI 用项目既有 `UIReview` 离线渲染与像素断言。未新增 E2E 自动化框架。

## 实际执行命令与结果

所有命令在 `/Users/kingsley/Documents/code/swift/app-notes` 执行，按以下顺序避免 `build.sh` 清空构建目录造成竞态。

| # | 命令 | 结果 | 说明 |
|---|------|------|------|
| 1 | `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ./build.sh` | **passed** | 构建 `Build/AppNotes.app`（version 1.2 / build 2） |
| 2 | `zsh test.sh` | **passed** | 13 组测试全部输出 `Passed: ...`；`plutil -lint` 校验 `Info.plist`、`en`/`zh-Hans Localizable.strings` 均 `OK` |
| 3 | `zsh ui-review.sh` | **passed** | `Built UI review: Build/UIReview.app/Contents/MacOS/UIReview` |
| 4 | `Build/UIReview.app/Contents/MacOS/UIReview --update-only` | **passed**（EXIT 0） | 隔离六来源 `UpdateStore` + stub Homebrew/lookup/feed；输出 46 张 PNG：`/var/folders/b7/5l5v415x5jn_xhmy8jgvgdt40000gn/T/appnotes-ui-review/update-FD204124`；无真实网络或 brew 升级 |
| 5 | `Build/UIReview.app/Contents/MacOS/UIReview`（全量） | **failed**（EXIT 1） | `UI review failed: populated-en-dark-1080, all: sidebar click did not select the requested page`；**既有基线失败**，与本次变更前一致，按任务要求不修复；新路径渲染已由 #4 覆盖 |
| 6 | `Build/UIReview.app/Contents/MacOS/UIReview --sidebar-only` | **blocked**（EXIT 1） | `/usr/sbin/screencapture -l` 返回 `could not create image from window` / `window capture failed for sidebar-zh-Hans-light.png`；环境窗口捕获权限/会话限制，非代码断言失败 |
| 7 | 真实 App 替换与启动验收（见下节） | **passed**（自动化部分） | 备份、替换、启动、用户数据哈希核对、后台 `update-checks.json` 核对通过；未执行真实 Homebrew 升级 |

### `zsh test.sh` 通过明细（13 组 + 3 项 lint）

既有 8 组：`PreferencesTests`（含新增 `update.*` 本地化断言，共 377 条双语）、`AppDetailsTests`、`CustomCategoryTests`、`ManualImportTests`、`PriceMonitoringTests`、`MonitorReliabilityTests`、`SearchEngineTests`、`DescriptionIndexTests`。

新增 5 组：`UpdateVersionTests`、`UpdateSourceTests`、`HomebrewClientTests`、`UpdateNetworkTests`、`UpdateStoreTests`（17 个场景）。

`plutil -lint`：`Info.plist: OK`、`Resources/en.lproj/Localizable.strings: OK`、`Resources/zh-Hans.lproj/Localizable.strings: OK`。

### UI 专项 `--update-only` 验证内容（passed）

- 六类来源（system/manual/App Store/Homebrew/Sparkle/website）识别、本地/远程刷新状态与来源动作分支渲染；验证刷新未触发 Homebrew 升级。
- 徽标：可更新有强调色 ink，不可更新/隐藏为空白；动作区：system 空白，manual/App Store/Homebrew/Sparkle/website 有内容。
- Homebrew 状态：running、succeeded、needsPermission、timeout、versionUnavailable、failed、invalidToken、upToDate，以及 `clearHomebrewPhase` 后与非 Homebrew 来源空白；升级调用顺序 `["cask-slow","cask-ok","cask-perm","cask-timeout","cask-fail"]` 符合预期。
- 侧栏行像素断言（中文/英文 × 明暗 4 组）：备注图标低饱和且与徽标右对齐（右端差 ≤3px），仅备注行与隐藏行无强调色；分组/状态卡片与 `DetailView` 集成渲染有内容。
- 既有 `ManagerView`/`DetailView` 构造已注入基于临时目录的隔离 `UpdateStore`，避免读取用户真实 `update-checks.json`、扫描真实 Caskroom 或触发网络。

## 真实 App 验收记录

- **安装位置**：`/Applications/AppNotes.app`（Info.plist version 1.2 / build 2）。
- **旧版备份**：`/tmp/AppNotes-backup-20270102-012935/AppNotes.app`（退出旧进程 PID 14432 后备份）。
- **旧二进制 SHA-256**：`7612e8bab0366da293adb8eb8b983ef385f5fc2688420622eb2a3e5b1affd4ed`。
- **替换方式**：`rm -rf /Applications/AppNotes.app && ditto Build/AppNotes.app /Applications/AppNotes.app`。
- **新二进制 SHA-256**：`6fb57b4b40c2b37d1f6649d44f1d5c672d71bf285f1e2e2e53f118b7ccb2f9d5`（与 `Build/AppNotes.app/Contents/MacOS/AppNotes` 一致）。
- **进程**：`open /Applications/AppNotes.app` 启动，PID **29264** 运行中，供用户验收。
- **既有用户数据核对**：启动前对 `~/Library/Application Support/AppNotes/` 既有 9 个文件（`app-details.json`、`apple-request-cooldowns.json`、`custom-categories.json`、`manual-imports.json`、`notes.json`、`price-monitoring.json`、`price-monitoring.json.backup`、`search-descriptions.json`、`suggestions.json`）记录 SHA-256（`/tmp/appnotes-userdata-before.sha256`）；后台刷新后（排除新生成的 `update-checks.json`）重算并 `diff`，**无差异**（`EXISTING_USERDATA_UNCHANGED_AFTER_REFRESH`）。
- **后台更新检查**：已生成 `~/Library/Application Support/AppNotes/update-checks.json`（mtime `Jan 2 01:33:14 2027`，24337 字节）：
  - `schemaVersion=1`，`records=137`；
  - 来源分布：App Store 109（均有 latest，16 可更新）、Homebrew 7（均有 latest，4 可更新）、Sparkle 21（2 有 latest 且可更新，19 无 feedURL 仅保留官网动作）；
  - `updateAvailable` 合计 22。
  - 说明来源识别与版本检测已生效；仅执行只读信息刷新，**未执行任何 Homebrew 升级**（不修改用户应用）。
  - 说明：Sparkle 记录中 19 条仅检测到应用元数据/官网而无 `SUFeedURL`，按设计仅提供官网动作，非异常。

## 未运行 / 阻塞 / 人工验收项

1. **真实 GUI 交互（blocked / not-run）**：无法自动点击已安装 App 的侧栏徽标、`DetailView` 更新动作按钮与 Homebrew 状态提示；已通过 `--update-only` 离线渲染 + 像素断言覆盖视图本身，并在真实 App 中确认启动与后台检测落盘。
   - 人工验收步骤：
     1. 观察已启动的 AppNotes 侧栏中可更新应用行尾部是否出现强调色更新胶囊，且与备注图标不重叠；
     2. 选中 App Store 来源可更新应用，在详情页确认显示“打开 App Store / 搜索”动作；确认 Homebrew 来源显示“更新”按钮与帮助文案；确认 Sparkle 有 feed 的应用显示应用内更新/搜索动作，无 feed 应用仅显示官网动作；
     3. 点击 App Store/官网/搜索动作，确认打开对应官方目的地（不自动下载安装）；
     4. 可选：对一个**测试用、非关键**的 Homebrew cask 触发升级，观察 running → succeeded/upToDate/失败提示，以及进度完成后应用列表刷新；生产/日常 cask 勿用于验收升级；
     5. 在系统设置切换深浅色与中英文后复查徽标和状态文案。
2. **真实 Homebrew 升级（not-run，按边界规避）**：`brew upgrade --cask` 会修改 `/Applications`，本轮未在真实环境执行；已用真实本地假脚本验证 Process 参数/超时/环境/输出截断，并用 stub `HomebrewProviding` 覆盖 Store 升级状态机。剩余风险：真实 `brew` 输出变动/交互提权仅通过分类规则与固定样本验证。
3. **`--sidebar-only` 模式（blocked）**：环境 `/usr/sbin/screencapture -l` 窗口截图失败，未完成该专项；该模式也受面板窗口捕获限制，不影响 `--update-only` 结果。
4. **全量 UIReview（failed，既有基线）**：`populated-en-dark-1080, all: sidebar click did not select the requested page`，变更前已存在，未修复、不视为本阶段回归。
5. **真实外部服务实时抓取（not-run in 自动化）**：自动化测试全部离线（URLProtocol stub / 本地 fixture）；真实 App 后台只读刷新已验证可达并生成缓存，但未对真实 App Store/Sparkle 的响应体积异常、429 长时间限流、DNS/TLS 故障做线上实测。

## 剩余风险与已知边界

- **CODE-REVIEW P2（11 项，均未修复，可选）**：`CR-001` enclosure 无效 URL 锁定首个完整 enclosure；`CR-002` 带尾点 FQDN 绕过域名黑名单；`CR-003` 检测任务未使用 `.utility` QoS；`CR-004` 新 `scheduleCheck` 取消进行中的 refresh；`CR-005` `startHomebrewUpdate` 跨 `await ensureLocalState` 单飞窗口；`CR-006` refresh 与升级并发时旧 `app.version` 可能覆盖成功状态；`CR-007` Process 强制收尾路径未清理 readabilityHandler；`CR-008` 进程已退出但管道未 EOF 时超时边界可能误标 `timedOut`；`CR-009` Sparkle appcast 解析在主线程；`CR-010` 响应大小在完整下载后校验；`CR-011` 个别核心函数偏长。未将 P2 写成失败断言；其中 CR-001/002/005/006/008 属边界竞态或恶意输入场景，真实用户触发概率低但应后续跟进。
- **Process 超时/退出边界**：用本地 `sleep` 脚本验证超时终止，但未覆盖真实 `brew` 持有管道子进程的全部平台差异。
- **UI 像素断言**：依赖 `NSHostingView` 离屏渲染与强调色/饱和度启发式，不验证可访问性树、真实点击命中、VoiceOver 与多显示器缩放；相关交互需人工验收。
- **真实数据边界**：真实后台刷新已写入 `update-checks.json`（新文件）；既有 9 个用户数据文件哈希不变。未进行真实升级，故 `/Applications` 中的其他应用未被修改。
- **环境残留**：`Build/` 下测试产物与 UIReview PNG 位于临时目录；旧版备份 `/tmp/AppNotes-backup-20270102-012935/` 与新进程 PID 29264 已保留供验收，验收后可手动删除备份并退出 App。
