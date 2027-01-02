---
task_id: APPSTORE-20270102-001
stage: SOLO
author: solo-developer
date: 2027-01-02
run_mode: auto
---

## 2027-01-02 | appstore-update-false-positive | App Store 多平台应用按 Mac 平台版本判定更新

### 业务知识

- iTunes lookup（`entity=macSoftware`）对多平台应用（`kind="software"`、同一 trackId）返回的 `version` 是 iOS 版本（如 DraftCode lookup 3.4、`minimumOsVersion=17.0`），Mac App Store 实际版本可能更低（DraftCode 3.3）；纯 Mac 应用（`kind="mac-software"`）的 lookup `version` 与 Mac 版本一致（如 Pinland 1.40 → 1.41）。
- Mac 平台页面 `https://apps.apple.com/{country}/app/id{id}?platform=mac` 的 `serialized-server-data` JSON 可用 `intent.id` 与 `intent.platform == "mac"` 校验页面身份；Mac 版本优先读取 `shelfMapping.mostRecentVersion.seeAllAction.pageData.shelves[].items[].primarySubtitle`（原始如 `"3.3"`），缺失时回退 `mostRecentVersion.items[0].primarySubtitle` 末尾版本 token（`"版本 3.3"` / `"Version 3.3"`）。
- 本机出口访问 `apps.apple.com/us/...` 会被 302 到 `/cn` 首页；按 `[country, "cn", "us"]` 去重回退并严格校验 intent 可恢复 Mac 页面；无 `mostRecentVersion`（如 DS One）或页面失败时 fail-closed（`updateAvailable=false`，绝不回退 iOS lookup 版本）。

### 技术决策

- `AppStoreUpdateLookingUp` 保留旧 `lookup(ids:country:) -> [Int64: String]` 签名以兼容未在白名单内的 `Tests/UIReview.swift` 的 `ReviewUpdateLookup`；通过协议扩展提供默认 `lookupMatches`（视为可直接采用的 Mac 版本）与 `macVersion`（返回 nil），生产 `AppStoreUpdateClient` 覆盖实现。
- 仅 `kind == "software"` 且 `UpdateVersion.isNewer(lookupVersion, than: installed)` 的候选条目才抓取 Mac 页面；同一 App ID 在单轮 refresh 内用 `macVersionCache` 去重（跨 country 分组复用），非候选不请求页面且 `latestVersion=nil`。
- 旧缓存失效采用 `UpdateCacheRecord.macPlatformVerified: Bool?` 可选标记：`canReuse` 对 `.appStore` 要求 `== true`；旧 schemaVersion 1 缓存中缺失该字段的 App Store 记录立即失效，Homebrew/Sparkle 复用规则不变，无需删除或破坏用户缓存文件。
- Mac 页面请求抛出 `AppleRequestError.rateLimited` 时置本轮 `macPageUnavailable`，其余多平台候选直接 fail-closed 且不再请求页面；普通错误按 ID 隔离并继续处理其他 ID，不阻塞同批纯 Mac 应用及 Homebrew/Sparkle 检测。

### 改造模式

- 为 Codable 缓存记录新增可选校验字段（默认 nil）即可在不升级 `schemaVersion` 的情况下选择性失效某一来源旧缓存，同时保留其他来源记录（旧 JSON 缺失字段解码为 nil）。
- 解析失败采用 fail-closed 的页面解析器返回 `String?`；调用方把 nil 结果写为 `latestVersion=nil, updateAvailable=false` 并带新校验标记落盘，既清除旧误报又避免反复请求异常页面。

### 踩坑记录

- Swift 的 `precondition` 参数是 autoclosure，不能直接写 `precondition(try await ...)`；需先 `let result = try await ...` 再断言。
- 本机访问 `apps.apple.com/us/...` 会地理重定向到 `/cn` 首页（HTTP 200 但 intent 不匹配），仅按 status code 判成功会误判；必须校验 `intent.id`/`platform` 并做地区回退。
- 旧 `update-checks.json` 若继续复用，6 小时 TTL 内 DraftCode 仍显示误报；修复必须同步修改缓存复用条件。
- 真实 App 刷新时多平台候选每个可能需要 1-2 次 `apps.apple.com` 请求（沿用 6 秒/主机限速），本机 109 条 App Store 记录完整刷新约 205 秒；验收需等待缓存落盘（本次 DraftCode 记录变为 `latestVersion=3.3`、`updateAvailable=false`、`macPlatformVerified=true`）。
- `UIReview --sidebar-only` 的窗口截图受环境 `screencapture -l` 权限限制失败（既有基线），与本次更新检测改动无关。

### 验证记录

- 离线：`SDKROOT=... ./build.sh` 通过；`SDKROOT=... zsh test.sh` 全通过（新增平台标记、Mac 页面解析/地区回退/429/取消、DraftCode 误报、真实更新、候选过滤、同 ID 去重、失败/限流隔离、旧缓存失效、纯 Mac 不变等用例）。
- UIReview：`--update-only`、`--search-only`、`--appearance-only` 通过；全量既有 sidebar click 基线失败与本次无关。
- 真机：`ditto` 替换 `/Applications/AppNotes.app` 并启动，真实缓存 109 条 App Store 记录全部 `macPlatformVerified=true` 且 `updateAvailable=false`，DraftCode installed 3.3 / latest 3.3 / false；Homebrew 3 条可更新、Sparkle 2 条可更新保持正常；用户笔记/分类/关注/价格监控等数据内容完整保留。
