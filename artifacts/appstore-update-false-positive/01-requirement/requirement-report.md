---
task_id: APPSTORE-20270102-001
stage: PHASE-0
author: main
date: 2027-01-02
run_mode: auto
---

# 需求报告：修复 App Store 多平台应用误报 Update 提示

## 原始需求（用户截图 + 描述）

用户截图（`/private/tmp/claude-501/-Users-kingsley-Documents-code-swift-app-notes/90102b97-5287-42c7-96de-12469c0fce67/images/3.png`）展示
AppNotes 中 **DraftCode** 行显示 Update 徽标、详情页显示「Update in App Store」按钮，但 App Store 实际没有显示任何更新。
用户要求：「这个 app 在 app store 没有显示有更新，但是 appnotes 里面显示了 update，修复这个问题。」

## 根因调研结论（已实测确认）

1. **DraftCode 为多平台（iPhone / iPad / Mac）应用，使用同一 trackId `6770432142`，`kind = "software"`。**
   - 本机 `/Applications/DraftCode.app`：`CFBundleShortVersionString = 3.3`，`DTPlatformName = macosx`，`LSMinimumSystemVersion = 13.0`。
   - iTunes lookup（`https://itunes.apple.com/lookup?id=6770432142&entity=macSoftware&country=...&lang=en_us`，cn/us 均如此）返回：
     `version = 3.4`、`kind = "software"`、`minimumOsVersion = 17.0`、`supportedDevices` 同时包含 iPhone/iPad/Mac。
     该 `version` 是 **iOS 版本**，不是 Mac 版本；`minimumOsVersion = 17.0` 即 iOS 最低系统要求。
2. **Mac App Store 真实版本为 3.3，与已安装版本一致：**
   - `https://apps.apple.com/cn/app/id6770432142?platform=mac` 返回页面（`serialized-server-data`）：
     `intent = { id: "6770432142", platform: "mac", storefront: "cn" }`，
     `shelfMapping.mostRecentVersion.items[0].primarySubtitle = "版本 3.3"`，
     `seeAllAction.pageData.shelves[0].items[0].primarySubtitle = "3.3"`（版本历史：3.3, 3.2, 3.1 ...）。
   - 同一商品不带 `platform=mac` 的页面（platformContext = iphone）显示「版本 3.4」。
   - `MAS_NO_AUTO_INDEX=1 mas info 6770432142` 显示 Version 3.3；`mas outdated` 不含 DraftCode。
3. **当前实现未区分平台**：`Sources/UpdateNetwork.swift` 的 `AppStoreUpdateClient.lookup` 接受
   `kind == "mac-software"` 与 `kind == "software"` 并直接返回 `version`；`UpdateStore.refresh` 将该值作为
   `latestVersion` 与已安装 Mac 版本比较（3.4 > 3.3）→ `updateAvailable = true`。
4. **影响面为系统性误报**：本机 `update-checks.json` 中当前 16 条 App Store 更新记录里，15 条均为
   `kind == "software"` 多平台应用（DS One、DraftCode、DrowssapMacOS、Ferry、FlowDown、Kotonosu、LyricsNow、
   Memento、NasV、OopsPlayer、Quantumult X、ShrinkFile、TencentMeeting、Themby、iNAS Player）。
   逐一抓取它们的 `?platform=mac` 页面：Mac 版本全部等于已安装版本（无真实更新；DS One 的 Mac 页面没有版本/更新说明
   shelf，无法确认更新，应保守视为无更新）。唯一 `kind == "mac-software"` 的纯 Mac 应用 Pinland 是真实更新
   （已安装 1.40 → Mac 页面/lookup 1.41），说明纯 Mac 应用的 lookup `version` 与 Mac 页面一致。
5. **旧缓存会残留误报**：`update-checks.json` 6 小时 TTL 内，`buildState` 会复用旧缓存并重新计算
   `isNewer(3.4, 3.3)` → 修复代码后若不适配缓存，DraftCode 仍会在最长 6 小时内显示 Update。

## 收敛结论（small 路径）

修改 App Store 更新检测，使多平台应用以 **Mac 平台版本** 判定是否有更新；纯 Mac 应用保持现状。
根因单一、改动集中在更新检测两个源码文件与对应测试，按 `small`（SOLO）执行。

### 设计要点（供 solo-developer 参考，可在 files_whitelist 内细化）

- 更新检测区分来源条目：
  - `kind == "mac-software"`：直接使用 lookup `version`（既有行为）。
  - `kind == "software"`（多平台）：lookup 的 `version` 仅作为「可能是更新」的候选判断；只有当
    `UpdateVersion.isNewer(lookupVersion, than: installedVersion)` 时，才请求该 App ID 的 Mac 平台页面
    `https://apps.apple.com/{country}/app/id{id}?platform=mac` 解析 Mac 版本并与已安装版本比较。
    非候选（lookup 版本不高于已安装版本）直接不视为有更新，避免不必要的页面请求。
  - 解析 `serialized-server-data` JSON：校验页面 `intent.id == id` 且 `intent.platform == "mac"`；
    优先读取 `shelfMapping.mostRecentVersion.seeAllAction.pageData.shelves[].items[].primarySubtitle`
    的原始版本号（如 `"3.3"`）；缺失时回退解析 `mostRecentVersion.items[0].primarySubtitle`
    （如 `"版本 3.3"` / `"Version 3.3"` 取末尾版本 token）。页面不可用、404/重定向到其他页面、
    解析失败或无 `mostRecentVersion`（如 DS One）时 **fail-closed**：不确认更新（`updateAvailable = false`），
    绝不回退到 iOS lookup 版本。若页面请求被限流/失败，不应影响同批其他应用与 Homebrew/Sparkle 检测。
  - 区域：使用更新分组时的 `country` 构造页面 URL；考虑 Apple 网页按出口 IP 地理重定向
    （本机出口访问 `/us/...` 会 302 到 `/cn` 首页），可参照 `AppDetails` 做
    `[country, "cn", "us"]` 去重回退尝试；解析时始终校验 intent 的平台与 id。
  - 同一 App ID 在单轮刷新内只请求一次 Mac 页面，复用给共享该 ID 的多个应用条目。
  - 缓存失效：修复后必须让旧缓存中的 App Store 误报立即失效，避免 6 小时内仍显示 Update。
    推荐在 `UpdateCacheRecord` 增加可选平台校验标记（仅新逻辑写入的 App Store 记录带标记，
    `canReuse` 对 App Store 记录要求该标记），保留 Homebrew/Sparkle 既有缓存；也可采用升级
    `schemaVersion` 的方案。需在测试中覆盖旧缓存（无标记/schema 1）不再复用 App Store 误报记录。
- 不要在 AppNotes 内执行任何 App Store 升级或下载；只做版本检测展示。

## 纳入范围

- `Sources/UpdateNetwork.swift`：lookup 返回平台信息（如 `kind` / 是否纯 Mac）；新增/扩展 Mac 页面获取与版本解析。
- `Sources/UpdateStore.swift`：App Store 刷新流程对多平台候选做 Mac 版本确认；未确认时清空误报；旧缓存失效处理。
- `Tests/UpdateNetworkTests.swift`、`Tests/UpdateStoreTests.swift`：更新既有对 `kind=software` 的期望，
  新增 Mac 页面解析（中/英版本前缀、缺 shelf、错平台/错 id、错误响应）、多平台误报、真实更新、页面失败/限流隔离、
  fail-closed、同 ID 去重、旧缓存失效、纯 Mac 应用不受影响等回归测试（沿用本地 `@main` + `precondition` 体系，离线 URLProtocol stub）。
- `README.md`：更新「应用下载与更新 / 后台检测」中 App Store 检测说明（多平台应用按 Mac 平台版本判定，确认后才提示更新）。
- `artifacts/knowledge/appstore-update-false-positive.md`：知识沉淀（不属于业务白名单文件）。
- **files_whitelist（5 文件）**：`Sources/UpdateNetwork.swift`、`Sources/UpdateStore.swift`、
  `Tests/UpdateNetworkTests.swift`、`Tests/UpdateStoreTests.swift`、`README.md`。

## 排除范围

- 不改 UI 文案、本地化资源、按钮样式、UpdateUI、列表布局；不改 App Store 更新按钮打开链接逻辑。
- 不改应用详情 / 「最近更新」页面的抓取逻辑（DraftCode 详情页版本历史仍来自既有逻辑，本次不扩大范围）。
- 不改 Homebrew、Sparkle、官网、手动导入等其他来源的检测与更新行为；不改请求队列限速策略。
- 不改 `build.sh` / `test.sh` / `ui-review.sh`；不提交 git；不执行真实 App Store 下载/升级。

## 成功标准

1. 对 `kind == "software"` 的多平台应用（以 DraftCode 为例：已安装 3.3、iTunes lookup 3.4、Mac 页面 3.3），
   更新检测结果为 `updateAvailable = false`，`latestVersion` 为 Mac 版本或为空，不再显示列表 Update 徽标与详情页更新提示。
2. 多平台应用在 Mac 页面版本确实高于已安装版本时，仍能判定 `updateAvailable = true`。
3. 纯 Mac 应用（如 Pinland，`kind == "mac-software"`）更新检测保持原行为。
4. 页面请求失败/无版本/被限流时 fail-closed（不误报），不阻塞/破坏其他应用及其他来源的检测。
5. 升级后旧 `update-checks.json` 中 App Store 误报记录立即失效，无需等待 6 小时 TTL。
6. 离线测试（含新增用例）、构建、相关 UIReview 回归通过；替换 `/Applications/AppNotes.app` 并启动真实 App，
   确认 DraftCode 不再显示 Update 且其余应用状态正常，用户数据保留完整。

## 风险与待确认问题

- Apple 网页结构未来变化：解析失败按 fail-closed 处理（不提示更新），测试覆盖缺 shelf/错平台/畸形 JSON。
- 多平台应用页面校验会增加候选应用的 `apps.apple.com` 请求（沿用 6 秒/主机限速）；仅对 lookup 显示更高版本的候选、
  同一 ID 每轮一次，并在失败时吞掉非取消错误，避免阻塞主流程。
- 无待用户确认问题：用户已明确要求修复误报。
