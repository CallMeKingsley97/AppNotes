---
task_id: SEARCH-20261231-001
stage: PHASE-0
author: main
date: 2026-12-31
run_mode: auto
---

# Phase 0 扫描：搜索语义方案（步骤 1–4）

## 原始需求

用户要求在 AppNotes 中实现已讨论的搜索语义方案（步骤 1–4）：

1. 新增 `SearchEngine`：搜索范围（全部 / 名称 / 备注 / 描述）、多词 AND 匹配、统一规范化、排序、描述摘要截取。
2. 新增 `DescriptionIndex`：持久化 App Store 描述索引，后台批量补齐，与 `AppleRequestQueue` 协作；详情加载成功后写入。
3. UI 接入：`SearchField` 范围菜单、结果行命中来源与高亮、空状态/加载进度、主列表 + 快捷搜索 + 分类编辑器一致接入、设置开关。
4. 中英文本地化、README 更新、离线测试。

背景：此前设计已明确默认范围为「全部」（名称 + 备注 + App Store 描述），范围仅在输入后生效；不做拼写纠错与语义搜索；默认后台预取描述建议开启但需向用户确认。

## 代码扫描

- 搜索入口：
  - 主列表：`Sources/Views.swift` 的 `ManagerView.filtered`，调用 `AppEntry.matches(_:note:)`。
  - 快捷搜索：`Sources/OverlayViews.swift` 的 `SearchOverlayView.results`，同一 `matches`。
  - 分类编辑：`Sources/CategoryViews.swift` 的 `CategoryAppsEditor.visibleApps`，调用 `matches(term, note: "")`。
  - 价格关注搜索独立（`Sources/PriceViews.swift`），不在本次范围。
- 匹配逻辑：`Sources/Components.swift:377` `AppEntry.matches` 目前匹配 name / fileName / bundleID / note。
- 搜索控件：`Sources/Components.swift:246` `SearchField`；结果行 `SidebarRow`（`Views.swift:587`）与 `ResultRow`（`OverlayViews.swift:122`）。
- 商店描述数据：`Sources/AppDetails.swift` `StoreListing.description`；`AppDetailsStore` 以 `path|appStoreID|bundleID|country|language` 为键缓存 `app-details.json`，仅 `DetailView` 的 `.task` 打开时调用 `load`，24 小时 TTL。
- 限速队列：`Sources/AppleRequestQueue.swift`，iTunes lookup 批量上限（README：按地区最多十个 App ID）。
- 偏好设置：`Sources/Preferences.swift`、`Sources/SettingsView.swift`。
- 本地化：`Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`。
- 测试体系：`Tests/` 离线 Swift 测试 + `test.sh`（含本地化校验）；`build.sh` 生成 `Build/AppNotes.app`。

## 影响面

- 模块：搜索核心、描述索引存储/网络、主列表、快捷搜索、分类编辑、设置、本地化、README、测试。
- 数据：新增 `~/Library/Application Support/AppNotes/search-descriptions.json`；不修改既有 `notes.json`、`app-details.json`、price-monitoring 数据。
- 网络：新增 iTunes lookup 批量描述请求，复用 `AppleRequestQueue` 限速，可经设置关闭。
- 无数据库、无后端 API。

## 大小判定

`size_class = medium`：新增两个核心模块 + UI 接入 + 设置/本地化/文档，涉及多文件与网络/缓存逻辑，但限定在单一应用内、无破坏性数据迁移。走 medium 流程：TASK-01 → TASK-02 → TASK-03 → CODE-REVIEW → TASK-04 → TASK-05 → leader。

## 主要风险

- 后台预取描述的默认行为与隐私/联网预期（待用户确认）。
- 描述缓存与 24 小时详情缓存解耦；语言/地区键与详情一致。
- 大量文本匹配性能：需预规范化 + 保证每输入 < 16ms（300 应用规模）。
- 异步描述到达后结果列表与选中项实时收敛，避免闪跳。
- 描述长文本可能带来噪音命中：靠排序分层 + 范围收窄控制。

## 成功标准（初稿）

- 仅出现在 App Store 描述中的词可搜到对应应用，结果行显示「描述」来源与上下文摘要并高亮。
- 备注命中可高亮；多词跨字段 AND 命中；四个范围可切换且状态可见；清空查询/切换分类/重开快捷搜索恢复「全部」。
- 描述未就绪时显示进度并实时补入结果；离线仍可搜名称/备注；设置可关闭描述搜索。
- 主列表、快捷搜索、分类编辑行为一致；中英文界面、VoiceOver、减少动态效果正常。
- 300 应用规模每次输入计算 < 16ms；离线单元测试覆盖核心逻辑；README 与实现一致。
