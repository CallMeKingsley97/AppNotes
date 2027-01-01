---
task_id: SIDEBAR-20270101-001
stage: PHASE-0
author: main
date: 2027-01-01
run_mode: auto
---

# 需求报告：修复侧边栏「我的分类」对齐与「新建分类」样式

## 原始需求（用户截图 + 描述）

1. 截图中「我的分类」下的分类目录行（如 `vpn` 文件夹图标与文字）与上方子模块（资料库 / 应用来源 / 限免监控）没有对齐。
2. 「新建分类…」的图标有颜色（蓝色），而上方子模块图标是黑白（单色）；文字颜色也与上方不一致（偏灰），需要改成与上方一致。

## AI 代码分析

相关代码位于 `Sources/Views.swift` 的 `sidebar`（约 197–316 行）：

- 上方 `filterRow` 与「限免监控」两行使用 `Label { Text(...) } icon: { Image(systemName: ...).foregroundStyle(.secondary) }`，由 SwiftUI 侧边栏列表的 `Label` 统一管理图标列宽与文字起始位置。
- `customCategoryRow`（约 300 行）使用的是原生 `HStack { Image(systemName: "folder").foregroundStyle(.secondary); Text(...); ... }`，没有使用 `Label`，因此图标列宽与文字起始位置与上方 `Label` 行不一致。
- 「新建分类…」按钮（约 232–237 行）使用 `Label(preferences.text("category.new"), systemImage: "plus")` 并对整个 Label 应用 `.foregroundStyle(.secondary)`；在 List / Button 环境中图标被系统着色（蓝色），文字为次级灰色，与上方单色图标 + 主文字颜色的行不一致。

## 收敛结论（small 路径）

仅修复侧边栏这两处视觉一致性问题：

- `customCategoryRow` 改为与 `filterRow` 相同的 `Label` 结构（`Label { Text(category.name).lineLimit(1) } icon: { Image(systemName: "folder").foregroundStyle(.secondary) }`），保持 `Spacer`、`CountBadge`、`.padding(.vertical, 3)`、`.tag(...)`、`.help(...)` 与右键菜单不变。
- 「新建分类…」改为同样的显式 `Label` 图标/文字结构：图标使用 `Image(systemName: "plus").foregroundStyle(.secondary)`，文字使用默认主色，移除整个 Label 的 `.foregroundStyle(.secondary)`；保留 `QuietPressButtonStyle`、`.padding(.vertical, 4)`、`accessibilityIdentifier` 与点击行为。
- 不改动分类数据、选择逻辑、计数、其他侧边栏区域与全局样式。

## 纳入范围

- 修改 `Sources/Views.swift` 侧边栏 `customCategoryRow` 与新建分类按钮标签。
- 如需验证可补充/调整 `Tests/UIReview.swift` 侧边栏截图或检查（TASK small 白名单 ≤5 文件）。
- 验证：构建、`zsh test.sh`、UI 检查/截图确认对齐与颜色、替换本地 `/Applications/AppNotes.app` 并启动供用户验收（保留用户数据）。

## 排除范围

- 不修改其他页面、分类存储/管理逻辑、限免监控、搜索、样式令牌或本地化文案。
- 不重构侧边栏整体结构，不调整其他行的图标/文字颜色。

## 成功标准

1. 自定义分类行的文件夹图标列与文字起始位置与上方「资料库 / 应用来源 / 限免监控」行对齐（截图核对）。
2. 「新建分类…」的 `+` 图标为单色次级色（与上方图标一致），文字为主文字颜色（不再灰色/蓝色），整行视觉与上方子模块一致。
3. 选中态、数量徽标、右键菜单（管理/重命名/删除）、点击新建分类弹窗、无障碍标识保持正常。
4. `./build.sh`、`zsh test.sh`、UI 检查通过；真实 App 已替换并启动，无用户数据变化。
5. 无白名单外改动。

## 风险与待确认问题

- SwiftUI `List(.sidebar)` 中 `Button` 标签的图标可能仍受系统 accent tint 影响，需通过 UIReview 截图确认实际渲染颜色；必要时显式覆盖图标前景色。
- 无待确认问题（两条 bug 均明确）。
