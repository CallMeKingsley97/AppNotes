---
task_id: REFRESH-20270101-002
stage: summary
author: solo-developer
date: 2027-01-01
run_mode: auto
---

# 侧边栏底栏刷新按钮点击闪烁修复交付

## 任务信息

- task_id：`REFRESH-20270101-002`，task_slug：`refresh-button-flash`，size_class：`small`（SOLO 路径）。
- 目标：定位并修复点击侧边栏底部「获取应用简介」行右侧刷新按钮（`arrow.clockwise`）时该区域闪一下的问题，保证扫描前/中/后底栏布局与按钮外观稳定。

## 真实根因

1. `ManagerBottomBar` 在按钮行下方条件插入 `Text("正在扫描应用…")`；底栏贴底且上方 `List` 自适应高度，扫描期间底栏增高 23pt，把整行按钮向上顶 23pt，扫描结束后落回（实测列表高度 `492 → 469 → 492`，按钮 `y` 坐标 `656/663.5 → 633/640.5 → 656/663.5`），快速扫描（本机热缓存约 70ms）下即表现为区域闪烁。
2. 扫描时两个按钮同时 `.disabled(isScanning)`：`IconButtonChrome` 随 `isEnabled` 切换为 `tertiaryLabelColor`、清空 hover 高亮并以 `Motion.feedback` 动画过渡，「获取应用简介」`.borderless` 按钮也被系统灰化，导致图标与文字瞬态闪灰再恢复。

## 实际产物

- `01-requirement/requirement-report.md`：Phase 0 需求分析。
- `01-solo/solo-report.md`：简化设计（files_whitelist 5 文件）、根因证据、编码摘要、构建/测试/UIReview/安装验收记录。
- `../knowledge/refresh-button-flash.md`：7 条可复用经验（底栏布局跳动、禁用态视觉与语义分离、borderless 前景色覆盖顺序、扫描注入与 UIReview 专项像素检查、真机替换流程等）。
- `workflow-state.json`：SOLO 已完成，`last_event=workflow_completed`，`next_target=main`。
- 无 `api-docs.md`：本次未涉及 HTTP API；无使用方式变化，未改 README。

## 代码变更

- `Sources/Views.swift`（`ManagerBottomBar`）：
  - 状态文案（扫描中/已添加简介）移入固定高度 30pt 按钮行的 `Spacer` 与刷新按钮之间，不再条件增删整行；底栏非抓取状态高度保持 58pt。
  - 按钮行保持左右贴边；`获取应用简介` 保留 `.borderless` 与 `.disabled(apps.isEmpty || isScanning)`，并在 `.buttonStyle` 之后加 `.foregroundStyle(Color.primary)` 保持禁用外观稳定；刷新按钮使用 `IconButtonStyle(dimsWhenDisabled: false)` 并保留 `.disabled(isScanning)`。
- `Sources/Components.swift`：`IconButtonChrome` / `IconButtonStyle` 增加可选 `dimsWhenDisabled`（默认 `true`），为 `false` 时禁用期间保留 tint/hover 状态与像素外观；全局其他按钮行为不变。
- `Sources/Models.swift`：`AppLibrary` 增加可选 `scanner` 闭包注入（默认 `AppScanner.scan`），未修改 `AppScanner` 与扫描/防重复逻辑。
- `Tests/UIReview.swift`：新增 `--bottom-bar-only` 专项检查，真实窗口 `performClick` 触发刷新，断言扫描前/中/后列表与按钮 frame、按钮像素、禁用语义、内联状态反馈、重复点击计数、found 文案稳定；输出前后中截图到系统临时目录 `appnotes-ui-review/`。
- 未修改白名单外既有代码；未触碰工作区其他需求未提交改动；未执行 `git commit`。

## 自检与验证

- 修复前用同一专项检查稳定复现失败：`app list frame moved: (195,149,300,492) -> (195,149,300,469)`（23pt 跳动），基线截图可见按钮灰化与额外状态行。
- `SDKROOT=... ./build.sh`：通过。
- `SDKROOT=... zsh test.sh`：全部通过。
- `UIReview --bottom-bar-only`：中/英 × 明/暗四组合全部通过；按钮扫描中 `isEnabled=false` 但像素与扫描前最大通道差 ≤1，frame 不变，重复点击扫描计数=1，found 文案不移动布局。
- `UIReview --search-only`、`--sidebar-only`、`--appearance-only`：均通过；全量 UIReview 既有 sidebar click 基线失败非本次引入，未扩大范围。

## 安装与真机验收

- 旧应用备份：`/tmp/AppNotes-backup-refresh-button-flash/AppNotes.app`（旧 SHA-256 `7e6ef62454c6fd35aea722497856caba34dd3fe908a426f5ff4c59c0a781a94d`）。
- 优雅退出旧进程（旧版本自身正常 flush 重写 JSON）后以当时状态为基线；`ditto` 替换 `/Applications/AppNotes.app`，二进制 SHA-256 与 `Build/AppNotes.app` 一致：`7612e8bab0366da293adb8eb8b983ef385f5fc2688420622eb2a3e5b1affd4ed`。
- 新版本已启动（PID 97291）并打开主窗口（窗口号 8936）；真实截图 `/tmp/appnotes-real-manager.png` 确认底栏与刷新按钮正常、无异常形态。
- 用户数据 `~/Library/Application Support/AppNotes/` 9 文件在替换/启动前后 SHA-256 全部一致（`/tmp/AppNotes-backup-refresh-button-flash/userdata-before-install.sha256` 与 `userdata-after-launch.sha256` 无差异）。

## 知识要点

- 固定底栏不要用条件增删整行承载瞬态状态，应使用固定高度槽位，避免挤压上方自适应列表并顶动按钮行。
- 需要保留 `.disabled` 无障碍语义又要避免快速状态切换视觉闪烁时，可保留 `.disabled` 并让 chrome/style 在视觉上忽略禁用态；`.borderless` 按钮需把 `.foregroundStyle(Color.primary)` 放在 `.buttonStyle` 外层。
- 用可注入 `scanner` seam 把真实扫描时间拉长到 500ms，在真实窗口对扫描前/中/后做 frame + 按钮像素 + 禁用语义 + 重复点击计数的确定性断言，可稳定抓住此类瞬态闪烁回归。
