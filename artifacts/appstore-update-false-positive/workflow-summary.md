---
task_id: APPSTORE-20270102-001
stage: summary
author: solo-developer
date: 2027-01-02
run_mode: auto
---

# App Store 多平台应用误报 Update 修复交付

## 任务信息

- task_id：`APPSTORE-20270102-001`，task_slug：`appstore-update-false-positive`，size_class：`small`（SOLO 路径）。
- 目标：修复 AppNotes 对 App Store 多平台应用（如 DraftCode）误报 Update 徽标与详情页更新提示的问题。

## 根因

- 多平台应用（`kind="software"`）的 iTunes lookup `version` 为 iOS 版本（DraftCode lookup 3.4），与已安装 Mac 版本（3.3）直接比较导致误报；Mac App Store 实际版本为 3.3。
- 旧实现未区分平台，且旧 `update-checks.json` 中 15 条 App Store 多平台记录在 6 小时 TTL 内会继续复用误报。
- 纯 Mac 应用（`kind="mac-software"`）lookup 版本与 Mac 版本一致，行为正确；本机访问 `apps.apple.com/us/...` 会 302 到 `/cn` 首页，需地区回退。

## 实际产物

- `01-requirement/requirement-report.md`：Phase 0 需求报告（根因、设计要点、成功标准）。
- `01-solo/solo-report.md`：简化设计（files_whitelist 5 文件）、编码摘要、自检/UIReview/真实 App 验收记录。
- `../knowledge/appstore-update-false-positive.md`：本次沉淀的业务知识、技术决策、改造模式、踩坑与验证记录。
- `workflow-state.json`：SOLO 已完成，`last_event=workflow_completed`，`next_target=main`。
- 无 `api-docs.md`：本次仅扩展对外部 Apple 公开页面的检测读取，无对外 HTTP API 变更。

## 代码变更

- `Sources/UpdateNetwork.swift`：
  - 新增 `AppStoreLookupMatch { version, requiresMacPageVerification }`；`lookupMatches` 对 `kind="software"` 标记需 Mac 页面校验，`mac-software`/未知 kind 保持直接采用 lookup 版本；保留旧 `lookup` 签名及协议扩展默认实现兼容 `Tests/UIReview.swift`。
  - 新增 `macVersion(id:country:)`：按 `[country, "cn", "us"]` 去重回退抓取 `apps.apple.com/{region}/app/id{id}?platform=mac`，复用 `AppleRequestQueue`；429 抛 `AppleRequestError.rateLimited`，普通失败回退下一地区，全部失败返回 nil。
  - 新增 `AppStoreMacPageParser`：严格校验 `serialized-server-data` 的 `intent.id` 与 `platform=mac`，优先解析 `mostRecentVersion.seeAllAction.pageData.shelves[].items[].primarySubtitle`，回退 `items[0].primarySubtitle` 末尾版本 token（支持「版本 3.3」/「Version 3.3」/「3.3」），缺失或畸形 fail-closed。
- `Sources/UpdateStore.swift`：
  - 多平台应用仅在 `lookupVersion > installedVersion` 候选时请求 Mac 页面；同 ID 单轮 `macVersionCache` 去重（跨 country 复用）；确认 Mac 版本后按 Mac 版本比较，否则 `latestVersion=nil`、`updateAvailable=false`，绝不回退 iOS lookup 版本。
  - 页面失败按 ID 隔离；`AppleRequestError` 限流后本轮其余多平台候选直接 fail-closed 不再请求，不影响同批纯 Mac 应用与后续 Homebrew/Sparkle 检测。
  - `UpdateCacheRecord` 增加可选 `macPlatformVerified`；新 App Store 记录置 true；`canReuse` 对 `.appStore` 要求该标记，旧缓存 App Store 记录立即失效，Homebrew/Sparkle 缓存复用规则不变。
- `Tests/UpdateNetworkTests.swift`、`Tests/UpdateStoreTests.swift`：更新 App Store 缓存种子标记；新增平台标记、Mac 页面解析/地区回退/失败/429/取消、`DraftCode` 误报、真实更新、候选过滤、同 ID 去重、失败/限流隔离、旧缓存失效、纯 Mac 不变等离线测试。
- `README.md`：更新「应用下载与更新 / 后台检测」的 App Store 平台版本判定说明与「数据与隐私」缓存失效说明。
- 未修改白名单外代码；未触碰工作区其他未提交改动；未执行 `git commit`。

## 自检与验证

- 构建：`SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ./build.sh` 通过。
- 离线测试：同 SDKROOT `zsh test.sh` 全部通过（含新增 UpdateNetwork/UpdateStore 用例及 plist 校验）。
- UIReview：`zsh ui-review.sh` 构建通过；`--update-only`、`--search-only`、`--appearance-only` 通过；`--sidebar-only` 受既有 `screencapture -l` 环境限制失败（`sidebar-zh-Hans-light.png` 无法捕获窗口），全量既有 `populated-en-dark-1080` sidebar click 基线失败非本次引入，均未扩大范围。
- 真实 App：备份旧 App 至 `/tmp/AppNotes-backup-appstore-update-false-positive/AppNotes.app`，优雅退出旧进程（PID 50772），`ditto` 替换 `/Applications/AppNotes.app` 并启动新进程（PID 57754，二进制 SHA-256 `cfef2c9e93787875fd9f827b53954a964d441b0fe6035c8a4da9908d41ef472b` 与 Build 一致）。后台刷新约 205 秒后真实 `update-checks.json` 中 DraftCode 为 `installedVersion=3.3`、`latestVersion=3.3`、`updateAvailable=false`、`macPlatformVerified=true`；109 条 App Store 记录全部有效标记且 `updateAvailable=false`（旧误报全部消除），Homebrew 3 条可更新、Sparkle 2 条可更新正常；用户笔记（28 条）、分类、手动导入、价格监控、搜索描述与详情缓存内容完整保留（旧版本退出正常 flush 重写部分 JSON 导致的哈希差异非数据丢失）。

## 知识要点

- iTunes lookup 对 `kind="software"` 多平台应用返回 iOS 版本；必须以 Mac 平台页面校验 Mac 版本，且 Mac 页面解析需校验 `intent.id`/`platform=mac` 并做 `[country, cn, us]` 地区回退，失败 fail-closed。
- 为 Codable 缓存记录新增可选校验标记并让 `canReuse` 对特定来源要求该标记，可在不升级 schema、不删除用户文件的前提下选择性失效旧 App Store 误报缓存并保留 Homebrew/Sparkle 缓存。
- 不修改白名单外测试桩时，可用协议扩展默认实现保留旧 `lookup` 语义并新增 `lookupMatches`/`macVersion` 方法，生产实现覆盖即可保持 UIReview 兼容。
