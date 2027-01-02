---
task_id: APPSTORE-20270102-001
stage: SOLO
author: solo-developer
date: 2027-01-02
run_mode: auto
---

# 简化设计与实现记录：修复 App Store 多平台应用误报 Update 提示

## 需求理解

用户截图显示 DraftCode 在 AppNotes 列表出现 Update 徽标、详情页出现「Update in App Store」按钮，但 App Store 实际没有更新。需求报告已实测确认根因：

1. DraftCode 为多平台应用（`kind="software"`，同一 trackId `6770432142`），iTunes lookup 返回 `version="3.4"` 实际是 iOS 版本，而已安装 Mac 版本与 Mac App Store 实际版本均为 `3.3`。
2. 旧实现未区分平台，直接拿 lookup 版本与已安装 Mac 版本比较（3.4 > 3.3）导致误报；本机旧缓存中 15 条多平台应用均有同类误报。
3. 纯 Mac 应用（`kind="mac-software"`，如 Pinland）lookup 版本与 Mac 版本一致，应保持原行为。
4. 本机网络访问 `apps.apple.com/us/...` 会 302 到 `/cn` 首页，而 DraftCode 在 UpdateStore 中 country 解析为 `us`，需要 `[country, "cn", "us"]` 去重回退。
5. 旧 `update-checks.json` 的 App Store 记录需立即失效，不能等待 6 小时 TTL，同时保留 Homebrew/Sparkle 缓存。

## 简化设计

### 核心目标

多平台应用（`kind="software"`）仅当 lookup 版本高于已安装版本时抓取 Mac 平台页面并严格解析 Mac 版本后再判定是否更新；页面不可用/结构缺失/无版本/限流时 fail-closed 不提示更新、不回退 iOS lookup 版本；纯 Mac 应用与 Homebrew/Sparkle 检测行为不变；旧 App Store 误报缓存立即失效且不破坏用户数据。

### files_whitelist（5 文件）

1. `Sources/UpdateNetwork.swift`：新增 `AppStoreLookupMatch` 平台标记与 `lookupMatches` / `macVersion` 协议方法（保留旧 `lookup` 签名及默认扩展兼容）；`AppStoreUpdateClient.macVersion` 实现 `[country, "cn", "us"]` 去重回退、429 映射限流、取消传播与页面抓取；新增 `AppStoreMacPageParser` 严格校验 intent 并解析 Mac 版本。
2. `Sources/UpdateStore.swift`：App Store 刷新按平台标记区分直连/多平台候选；候选才抓取 Mac 版本并同 ID 单轮缓存去重；页面失败/限流按 ID fail-closed 且不阻塞其他应用及 Homebrew/Sparkle；`UpdateCacheRecord` 新增可选 `macPlatformVerified`，`canReuse` 对 App Store 记录要求为 true，保留其他来源缓存。
3. `Tests/UpdateNetworkTests.swift`：新增 `lookupMatches` 平台标记测试与离线 URLProtocol stub 的 Mac 页面解析/地区回退/404/错 id/错平台/缺 shelf/畸形 JSON/中英前缀/429/取消测试。
4. `Tests/UpdateStoreTests.swift`：更新 App Store 缓存种子标记；新增多平台误报（DraftCode）、真实更新、候选过滤、同 ID 跨分组去重、页面失败/限流隔离、旧缓存失效且 Homebrew/Sparkle 保留、纯 Mac 不变测试。
5. `README.md`：更新「应用下载与更新 / 后台检测」的 App Store 平台版本判定说明与缓存失效说明。

> 知识沉淀另写入 `artifacts/knowledge/appstore-update-false-positive.md`（不计入业务代码白名单）。

### 关键改动

- **协议与平台标记**：`AppStoreLookupMatch { version, requiresMacPageVerification }`；`kind == "software"`（去空白、大小写不敏感）标记 `requiresMacPageVerification=true`，`mac-software` 及空/缺失 kind 保持直接采用 lookup 版本（既有行为）。协议扩展默认将旧 `lookup` 结果映射为可直接采用，保证 `Tests/UIReview.swift` 的 `ReviewUpdateLookup` 无需修改即可编译并维持 `--update-only` 预期。
- **Mac 页面抓取与解析**：`macVersion(id:country:)` 对非正 ID 直接返回 nil；地区序列 `[country, cn, us]` 去重；请求 `https://apps.apple.com/{region}/app/id{id}?platform=mac`，经 `AppleRequestQueue` 限速；429 抛出 `AppleRequestError.rateLimited`，其他地区失败（非 2xx、超限、传输错误、解析失败）继续回退下一地区；全部失败返回 nil。解析 `serialized-server-data` script，要求存在 `intent.platform == "mac"` 且 `intent.id == id` 的页面与 `shelfMapping`；优先遍历 `mostRecentVersion.seeAllAction.pageData.shelves[].items[].primarySubtitle`，回退 `mostRecentVersion.items[0].primarySubtitle`，提取末尾版本 token 并校验为版本格式；缺失/畸形一律返回 nil。
- **UpdateStore 刷新逻辑**：按 ID 收集 `lookupMatches` 结果；仅多平台且 `UpdateVersion.isNewer(lookupVersion, than: installed)` 的候选才调用 `lookup.macVersion`，结果存入本轮 `macVersionCache`（跨 country 分组复用，同 ID 只请求一次）；确认为具体版本时 `latestVersion=macVersion`、`updateAvailable=isNewer(macVersion, installed)`；页面失败、不可用、限流或非候选统一 `latestVersion=nil`、`updateAvailable=false`；纯 Mac 保持 `latestVersion=lookupVersion` 与既有比较。遇到 `AppleRequestError` 设置 `macPageUnavailable`，后续多平台候选直接 fail-closed 不再发请求；取消则按原有逻辑 abortRefresh。
- **缓存失效**：`UpdateCacheRecord` 新增 `macPlatformVerified: Bool?`（Codable 兼容旧 JSON 缺字段为 nil）；新写入的 App Store 记录置 true，Homebrew/Sparkle 为 nil；`canReuse` 增加 `.appStore` 分支要求 `true`。旧缓存中的 App Store 记录（包括 DraftCode 3.4 误报）升级后立即不被复用并触发重新检测；Homebrew/Sparkle 既有复用条件不变，不删除用户缓存文件。
- **测试与文档**：见 whitelist 列表；README 说明多平台应用按 Mac 页面版本判定、地区回退、同 ID 去重、fail-closed 与旧 App Store 缓存失效。

### 不做的事

- 不改 UI 文案、本地化资源、按钮样式、`UpdateUI`、列表布局与 App Store 打开链接逻辑。
- 不改应用详情/「最近更新」页面抓取逻辑，不改 Homebrew、Sparkle、官网、手动导入等其他来源检测与更新行为，不改请求队列限速策略。
- 不改 `build.sh` / `test.sh` / `ui-review.sh` 与白名单外源文件；不触碰其他未提交改动；不执行 `git commit`；不执行任何真实 App Store 下载/升级。
- 无对外 HTTP API 变更（仅扩展对外部 Apple 公开页面的检测读取），不产出 `api-docs.md`。

### 风险与应对

- Apple 页面结构变化：解析器严格校验 intent 且缺 `mostRecentVersion`/字段时返回 nil，UpdateStore fail-closed 不提示更新；测试覆盖错 id/错平台/缺 shelf/畸形 JSON。
- 页面请求变慢或限流：沿用统一 6 秒/主机队列；仅对候选且同 ID 每轮一次；429 后本轮停止继续请求 Mac 页面，普通错误按 ID 隔离；不影响其他来源。
- 旧缓存残留误报：通过 `macPlatformVerified` 标记使旧 App Store 记录立即失效，同时保留 Homebrew/Sparkle 记录；真实 App 验收确认 109 条 App Store 记录全部重新写入有效标记。

## 编码摘要

- 修改 `Sources/UpdateNetwork.swift`、`Sources/UpdateStore.swift`、`Tests/UpdateNetworkTests.swift`、`Tests/UpdateStoreTests.swift`、`README.md`；未改动白名单外代码文件，未回滚或覆盖其他未提交改动；未执行 `git commit`。

## 自检与验收

### 构建与离线测试

- `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ./build.sh`：通过，产出 `Build/AppNotes.app`。
- 同 SDKROOT 执行 `zsh test.sh`：全部通过（Preferences、AppDetails、CustomCategory、ManualImport、PriceMonitoring、MonitorReliability、SearchEngine、DescriptionIndex、UpdateVersion、UpdateSource、HomebrewClient、UpdateNetwork、UpdateStore 与 plist 校验）。
- 新增测试覆盖：`lookupMatches` 对 `software`/`mac-software`/空 kind 标记；Mac 页面 us→cn 回退、404/500/传输失败回退、`[country,cn,us]` 去重、中英版本前缀、shelf 优先与 items 回退、错 id/错平台/缺 `mostRecentVersion`/畸形 JSON/缺 script、429 冷却与取消；UpdateStore 的 DraftCode 3.3/3.4/3.3 无误报、Mac 页面 3.4 真实更新、lookup 不高于已安装不请求页面、同 ID 跨国家只请求一次、页面失败与限流隔离且 Homebrew/Sparkle 正常、旧无标记 App Store 缓存失效且保留 Homebrew/Sparkle、纯 Mac 应用不变。
- 测试修复过程：首轮 `UpdateNetworkTests` 因 `precondition(try await ...)` autoclosure 不支持并发编译失败，改为先赋值结果再断言后全部通过；未出现自检失败 ≥2 次情况。

### UIReview 回归

- `zsh ui-review.sh` 构建 `Build/UIReview.app` 通过。
- `--update-only`：通过（隔离六来源 UpdateStore，未触发真实网络/Homebrew 升级）。
- `--search-only`：通过。
- `--appearance-only`：通过。
- `--sidebar-only`：因既有环境 `screencapture -l` 窗口捕获限制失败（`could not create image from window / sidebar-zh-Hans-light.png`），与本次改动无关；全量 UIReview 既有 `populated-en-dark-1080` sidebar click 基线失败同样未扩大范围处理。

### 安装与真实 App 验收

- 旧应用备份：`/tmp/AppNotes-backup-appstore-update-false-positive/AppNotes.app`。
- 优雅退出旧进程（PID 50772，`osascript` quit），旧版本退出时正常 flush 重写应用数据 JSON；记录 `~/Library/Application Support/AppNotes/` 文件 SHA-256 基线后，以 `ditto Build/AppNotes.app /Applications/AppNotes.app` 替换安装。
- 新版本已启动并运行：PID 57754；安装副本与 `Build/AppNotes.app` 二进制 SHA-256 一致：`cfef2c9e93787875fd9f827b53954a964d441b0fe6035c8a4da9908d41ef472b`。
- 后台检测完成后（约 205 秒）检查真实 `update-checks.json`（`schemaVersion=1`，137 条记录）：
  - DraftCode：`installedVersion=3.3`、`latestVersion=3.3`、`updateAvailable=false`、`macPlatformVerified=true`，不再显示 Update 徽标/详情页更新提示。
  - 109 条 App Store 记录全部 `macPlatformVerified=true`、`updateAvailable=false`（旧 15 条多平台误报全部消除，DS One/FlowDown/Quantumult X 等不可确认页面保守为 `latestVersion=nil`、`false`）。
  - Homebrew 7 条中 3 条可更新、Sparkle 21 条中 2 条可更新，其他来源检测正常；未触发任何真实 App Store 下载/升级。
- 用户数据完整性：`price-monitoring.json`、`custom-categories.json`、`manual-imports.json`、`apple-request-cooldowns.json` 等哈希保持不变；旧版本退出时正常 flush 重写了 `notes.json`/`suggestions.json`/`search-descriptions.json`/`app-details.json`（JSON 序列化，内容仍完整：28 条备注、2 段建议数据、搜索描述记录约 1.07 MB、53 条详情记录），`update-checks.json` 按预期刷新，无删除/破坏用户数据。

### 自检结论

- small 档 7 步串行完成；未越出 files_whitelist；根因修复已通过离线测试、构建、相关 UIReview 与真实 App 验收；DraftCode 不再误报，其他应用与用户数据正常。
