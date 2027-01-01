---
task_id: SIDEBAR-20270101-001
stage: SOLO
author: solo-developer
date: 2027-01-01
run_mode: auto
---

# 简化设计与实现记录：侧边栏分类对齐与新建分类样式

## 需求理解

用户截图指出两处侧边栏视觉不一致：

1. 「我的分类」下的自定义分类行（如 `vpn`）的文件夹图标列与文字起点，与上方「资料库 / 应用来源 / 限免监控」子模块行没有对齐。
2. 「新建分类…」的 `+` 图标被渲染为蓝色、文字为次级灰色，与上方「单色图标 + 主文字」不一致。

代码定位：`Sources/Views.swift` 的 `sidebar`。
- `filterRow` 与「限免监控」两行使用 `Label { Text } icon: { Image.foregroundStyle(.secondary) }`。
- `customCategoryRow` 使用裸 `HStack { Image; Text; ... }`，缺少系统 `Label` 的图标列宽与文字起始布局。
- 新建分类按钮使用简写 `Label(text, systemImage: "plus")` 且对整个按钮应用 `.foregroundStyle(.secondary)`，`Button` 环境仍将图标着成系统 tint（蓝色），文字则变为次级灰。

## 简化设计

### 核心目标

仅修复侧边栏这两处视觉一致性，不改分类数据、选择逻辑、计数、右键菜单、本地化文案与其他页面。

### files_whitelist（3 文件）

1. `Sources/Views.swift`：`customCategoryRow` 改为 `Label` 结构；新建分类按钮改为显式 `Label` 图标/文字并移除整体次级前景色。
2. `Tests/UIReview.swift`：新增 `--sidebar-only` 专项模式，真实窗口截图并做像素级对齐/颜色/交互核对；不改既有检查。
3. `artifacts/knowledge/sidebar-category-style.md`：沉淀本次可复用经验。

### 关键改动

- `customCategoryRow`：包装为 `Label { Text(category.name).lineLimit(1) } icon: { Image(systemName: "folder").foregroundStyle(.secondary) }`；保留 `Spacer`、`CountBadge`、`.padding(.vertical, 3)`、`.tag(...)`、`.help(...)`、`.contextMenu`。
- 新建分类按钮：改为 `Label { Text(preferences.text("category.new")) } icon: { Image(systemName: "plus").foregroundStyle(.secondary) }`，移除按钮上的 `.foregroundStyle(.secondary)`；保留 `QuietPressButtonStyle(cornerRadius: 6)`、`.padding(.vertical, 4)`、`accessibilityIdentifier("category.new")` 与 `beginNewCategory()` 点击逻辑。
- `Tests/UIReview.swift`：`--sidebar-only` 在中/英 × 明/暗四种组合下渲染 `ManagerView`，用 `screencapture -x -o -l <windowNumber>` 抓取真实合成窗口（`cacheDisplay` 会把 vibrancy 侧边栏截成黑块）；按 `NSOutlineView` 行矩形扫描前景像素，校验图标列中心、文字起点、图标蓝像素数与文字对比度；在 zh-Hans/light 下额外点击分类行与新建分类按钮，确认选中与弹窗打开/取消仍正常。

### 不做的事

- 不改动分类存储、筛选/选择逻辑、数量徽标、搜索、限免监控、其他页面与全局样式令牌。
- 不改本地化文案，不改 `build.sh` / `test.sh` / `ui-review.sh`，不触碰当前工作区中其他搜索需求的未提交改动。
- 不涉及 HTTP API，无需产出 `api-docs.md`；功能与使用方式未变化，无需更新 README（README 当前存在其他需求的未提交改动，不触碰）。

### 风险与应对

- SwiftUI `Button` 环境可能仍用 tint 覆盖图标颜色：显式在 `Image` 上设置 `.foregroundStyle(.secondary)` 并移除按钮整体 `.foregroundStyle(.secondary)`，再由截图/像素实测确认。
- 全量 `UIReview` 存在干净 HEAD 已复现的既有 sidebar click 失败，非本次引入：不扩大范围修复，新增 `--sidebar-only` 专项模式做可重复的视觉与交互回归。

## 编码摘要

仅修改 `Sources/Views.swift` 侧边栏两处与 `Tests/UIReview.swift` 新增专项模式。未改动白名单外既有代码文件，未回滚或覆盖其他 agent 的 search-semantics 改动。未执行 `git commit`。

## 自检与验收

### 像素/截图核对（修复前 → 修复后，单位：2x 截图像素）

| 项目 | 修复前 | 修复后（中英 × 明暗） |
|------|--------|------------------------|
| 上方参考行（已有备注 / 限免提醒）文字起点 | 94 / 94 | 92–94 |
| 自定义分类行图标中心 | 49（左偏） | 57.5（参考行 57–57.5） |
| 自定义分类行文字起点 | 83 / 84（左偏） | 92 / 93 |
| 新建分类图标蓝色像素 | 154 | 0 |
| 新建分类文字对比度 | 0.30（参考 0.81/0.91） | 0.80（参考 0.81/0.91） |

- `Build/UIReview.app/Contents/MacOS/UIReview --sidebar-only`：四种组合全部通过，并输出
  `sidebar-zh-Hans-light/dark.png`、`sidebar-en-light/dark.png` 到系统临时目录 `appnotes-ui-review/`。
- 实际查看截图：分类图标列与文字起点与上方子模块对齐；新建分类 `+` 为灰色单色、文字为主色。
- `--sidebar-only` 交互检查：点击自定义分类行可选中（`selectedRow == 12`），点击新建分类可打开 `CategoryEditor` 弹窗并可用 Esc 关闭。
- 既有选中态、数量徽标、右键菜单代码未改；无障碍标识 `category.new` 保留。

### 构建与单测

- `SDKROOT=... ./build.sh`：通过，产出 `Build/AppNotes.app`。
- `SDKROOT=... zsh test.sh`：全部通过（偏好/多语言、详情解析、自定义分类、手动导入、限免监控、可靠性、SearchEngine、DescriptionIndex 与 plist 校验）。
- 全量 `UIReview` 未执行：存在干净 HEAD 已复现的既有 sidebar click 基线失败，按要求不扩大范围；使用新增 `--sidebar-only` 模式完成本次验证。

### 安装与真实 App 验收

- 备份旧安装包：`/tmp/AppNotes.app.backup-20270101-090559`。
- 已用 `ditto` 替换 `/Applications/AppNotes.app`；安装副本与 `Build/AppNotes.app` 二进制 SHA-256 一致：
  `7e6ef62454c6fd35aea722497856caba34dd3fe908a426f5ff4c59c0a781a94d`。
- 已停止旧进程（原 PID 78539）并 `open -a /Applications/AppNotes.app` 启动新版本，新 PID 91513，启动时间 2027-01-01 09:07:50，二进制时间戳 2027-01-01 09:03。
- 已打开真实主窗口并截图确认：侧边栏 `我的分类` 下 `vpn` 图标/文字与上方对齐，「新建分类…」为灰色 `+` 与主色文字。
- 用户数据 `~/Library/Application Support/AppNotes/` 前后逐文件 SHA-256 核对：9 个文件全部 SAME，无丢失、无新增文件。

### 自检结论

- small 档 7 步串行完成，无白名单外代码改动。
- build / test / `--sidebar-only` 像素与交互检查 / 真实安装启动 全部通过。
