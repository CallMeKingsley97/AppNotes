---
task_id: REFRESH-20270101-002
stage: PHASE-0
author: main
date: 2027-01-01
run_mode: auto
---

# 需求报告：修复侧边栏「获取应用简介」刷新按钮点击时区域闪烁

## 原始需求（用户截图 + 描述）

用户截图标注侧边栏底部「获取应用简介」行右侧的刷新按钮（`arrow.clockwise`）：
「点击这个刷新按钮的时候，这块区域会闪一下，找到问题并修复，不应该闪」。
截图路径：`/private/tmp/claude-501/-Users-kingsley-Documents-code-swift-app-notes/90102b97-5287-42c7-96de-12469c0fce67/images/2.png`。

## AI 代码分析

- `Sources/Views.swift:396`：`ManagerBottomBar(isScanning: library.isScanning, apps: library.apps, onReload: library.refresh)`，底栏直接观察 `AppLibrary.isScanning`。
- `Sources/Views.swift:472-521`：`ManagerBottomBar`
  - 刷新按钮 `Button(action: onReload) { Label(..., systemImage: "arrow.clockwise").labelStyle(.iconOnly) }.buttonStyle(IconButtonStyle()).disabled(isScanning)`。
  - 「获取应用简介」按钮同样 `.disabled(apps.isEmpty || isScanning)`。
  - 底栏内容在 HStack 之下条件插入 `if isScanning { Text("library.scanning") } else if progress.found > 0 { Text("fetch.found") }`；`isScanning` 切换会增删一行文本，底栏高度与上方分隔线/列表高度随之跳动。
- `Sources/Models.swift:76-110`：`AppLibrary.refresh()` 在主线程同步置 `isScanning = true`，后台 `AppScanner.scan()` 完成后回主线程置 `isScanning = false` 并 `publish()` 重设 `apps`。
- `Sources/Components.swift:156-167`：`IconButtonStyle` 通过 `iconButtonChrome` 在 disabled 时切换到 `tertiaryLabelColor`，并对 `isEnabled` 施加 `Motion.feedback` 动画。

**根因判断**：点击刷新后 `isScanning` 立即 true 又很快 false，`ManagerBottomBar` 随之出现/消失「正在扫描…」行（底栏高度和布局跳变），两个按钮瞬间变灰再恢复，`IconButtonStyle` 对 `isEnabled` 的动画放大这一瞬态变化，导致该区域闪一下。

## 收敛结论（small 路径）

仅修复侧边栏底栏刷新时的视觉闪烁：

- 保持底栏高度/布局在扫描前后稳定，不因 `isScanning` 条件增删整行造成跳动（例如预留固定高度状态区，或把扫描状态以不改变布局的方式呈现）。
- 避免按钮在快速扫描时出现可见的禁用态颜色闪烁；保留防重复触发与正确的可访问/禁用语义，不改变刷新实际行为。
- 不改动 `AppScanner` 扫描逻辑、应用列表内容、搜索/分类等其他功能，不扩大范围。

## 纳入范围

- `Sources/Views.swift` 的 `ManagerBottomBar`（必要时最小调整 `AppLibrary` 或相关样式，但总白名单 ≤5 文件、生产代码尽量只动单文件）。
- 可在 `Tests/UIReview.swift` 增加/调整针对底栏刷新无闪烁、布局稳定的验证（不破坏既有检查）。
- 验证：`SDKROOT=... ./build.sh`、`zsh test.sh`、UIReview 截图/布局对比，替换本地 `/Applications/AppNotes.app` 并启动验收（保留用户数据）。

## 排除范围

- 不修改侧边栏扫描按钮以外页面、搜索、分类、监控、抓取简介流程（`DescriptionFetcher`）与数据存储。
- 不调整全局按钮样式令牌或动画系统。
- 不处理既有全量 UIReview 基线失败。

## 成功标准

1. 点击底栏刷新按钮，「获取应用简介」所在的底部区域不发生可见闪烁/跳动/瞬态变灰或高度变化（截图或像素/几何验证）。
2. 扫描进行中仍有明确但不引起布局变化的反馈，且刷新按钮不会重复触发扫描。
3. 刷新完成后应用列表/选中项正常，其他底栏行为（获取应用简介、进度、found 文案）不回归。
4. 构建、单测、相关 UI 验证通过；已安装真实 App 替换并启动，用户数据未改动；无白名单外改动。

## 风险与待确认问题

- 需要确认真实 `AppScanner.scan()` 耗时下闪烁表现，以及 `progress.isRunning` 切换分支是否也参与视觉变化；修复后须用真实窗口或 UIReview 截图确认。
- 无待确认需求问题；用户明确要求“不应该闪”。
