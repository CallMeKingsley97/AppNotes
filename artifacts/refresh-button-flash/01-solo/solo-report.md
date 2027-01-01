---
task_id: REFRESH-20270101-002
stage: SOLO
author: solo-developer
date: 2027-01-01
run_mode: auto
---

# 简化设计与实现记录：侧边栏底栏刷新按钮点击闪烁修复

## 需求理解

用户截图标注侧边栏底部「获取应用简介」行右侧刷新按钮（`arrow.clockwise`），点击刷新时该区域会闪一下，要求定位根因并修复，不应该闪。

通过真实窗口渲染与逐帧指标复核（非仅代码推断），确认真实根因由两部分叠加：

1. **底栏高度布局跳变**：`ManagerBottomBar` 在非抓取状态下的 `VStack` 中，`HStack` 按钮行下方条件插入 `Text("正在扫描应用…")`。底栏位于窗口底部、上方列表自适应高度，因此扫描期间（本机热扫描约 70ms，冷扫描约 290ms）底栏向上增高 23pt，整个「获取应用简介 + 刷新」按钮行随之上移 23pt，扫描结束后立即落回，形成明显的区域闪动。实测 `NSTableView` 高度 `492 → 469 → 492`，两个按钮 `y` 坐标 `656/663.5 → 633/640.5 → 656/663.5`（修复前失败记录）。
2. **瞬态禁用态变灰**：扫描时两个按钮同时 `.disabled(isScanning)`。`IconButtonStyle`/`IconButtonChrome` 读取 `@Environment(\.isEnabled)`，禁用时图标颜色切到 `tertiaryLabelColor`、hover 底色/描边清零并对 `isEnabled` 施加 `Motion.feedback` 动画；「获取应用简介」的 `.borderless` 按钮禁用时文字也被系统灰化。快速扫描下表现为图标/文字闪灰再恢复，且 hover 高亮被清掉。

`progress.isRunning` 是独立的「获取简介」抓取分支，不参与本次扫描切换；保持其原有展开布局不变。

## 简化设计

### 核心目标

点击底栏刷新按钮，扫描前/中/后底栏高度、按钮位置与按钮像素保持稳定；不出现瞬态变灰/悬停丢失；保留扫描状态反馈、防重复触发与正确的禁用/无障碍语义；不改变扫描、刷新、获取简介、found 文案等既有功能。

### files_whitelist（5 文件）

1. `Sources/Views.swift`：重排 `ManagerBottomBar` 状态文案到固定高度按钮行内；保持按钮禁用外观稳定。
2. `Sources/Components.swift`：`IconButtonChrome` / `IconButtonStyle` 增加可选 `dimsWhenDisabled`（默认 `true`，其他调用行为不变）。
3. `Sources/Models.swift`：`AppLibrary` 增加可选 `scanner` 闭包注入（默认 `AppScanner.scan`，生产行为不变），供 UIReview 确定性慢扫描验证。
4. `Tests/UIReview.swift`：新增 `--bottom-bar-only` 专项检查，真实按钮触发刷新并对比扫描前/中/后 frame、按钮像素、禁用语义、状态反馈、防重复点击与 found 文案。
5. `artifacts/knowledge/refresh-button-flash.md`：沉淀本次可复用经验。

### 关键改动

- `ManagerBottomBar`：
  - 已删除按钮行下方条件增删的整行状态文本；改为在同一个 `HStack(spacing: 4)` 内、`Spacer` 与刷新按钮之间显示状态文案（扫描中「正在扫描应用…」，否则 `progress.found > 0` 时「已添加 N 条简介」），单行截断并可缩放；文案放在按钮行中不增加高度，按钮始终贴左/贴右位置不变。
  - 按钮行显式 `.frame(height: 30)`，底栏总高度在非抓取状态恒为 58pt（与原无状态态一致）。
  - 「获取应用简介」按钮保持 `.buttonStyle(.borderless)` + `.disabled(apps.isEmpty || isScanning)`；在其外层（buttonStyle 之后）添加 `.foregroundStyle(Color.primary)` 抵消系统禁用文字灰化，同时保留禁用命中与无障碍语义；`.fixedSize(horizontal: true, vertical: false)` 保持按钮列稳定。
  - 刷新按钮使用 `IconButtonStyle(dimsWhenDisabled: false)`，并继续保留 `.disabled(isScanning)`。
- `IconButtonChrome` / `IconButtonStyle`：
  - 新增 `dimsWhenDisabled: Bool = true`。为 `false` 时 `appearsEnabled = isEnabled || !dimsWhenDisabled`：禁用时保持原 tint、hover 底色/描边、按压与 hover 状态（`onChange` 不再清 hover）；默认 `true` 时所有既有按钮完全保持原行为，未调整全局样式令牌或动画系统。
- `AppLibrary`：
  - 新增 `private let scanner: () -> [AppEntry]` 及构造参数 `scanner: @escaping () -> [AppEntry] = AppScanner.scan`，`refresh()` 调用 `self.scanner()`；`AppScanner` 逻辑未改动。测试注入 500ms 扫描以便在真实扫描状态中抓取稳定帧。
- `Tests/UIReview.swift`：
  - 新增 `--bottom-bar-only` 模式，在中/英 × 明/暗四组合下渲染真实 `ManagerView` 窗口；定位底栏两个原生 `NSButton` 与 `NSTableView`，真实调用刷新按钮 `performClick(nil)` 触发 `AppLibrary.refresh()`；在点击前、扫描中（220ms）、扫描完成后分别抓取内容位图与控件 frame，断言：
    - 列表 frame、两个按钮 frame 不变；
    - 扫描中两个按钮 `isEnabled == false`（禁用/无障碍语义保留），但按钮像素与扫描前最大通道差 ≤1（无瞬态变灰/悬停丢失）；
    - 扫描中按钮行间状态槽出现可见文案像素（反馈可见），扫描前/后为空；
    - 扫描中再次点击刷新不会触发第二次扫描（计数恒为 1）；
    - 扫描完成后按钮恢复可用、像素与扫描前一致、列表行数正确；
    - 将 `FetchProgress.found=3` 时 found 文案在原位显示，不移动底栏/按钮。
  - 输出 `bottom-bar-{zh-Hans,en}-{light,dark}-{before,during,after}.png` 到系统临时目录 `appnotes-ui-review/`。

### 不做的事

- 不改 `AppScanner` 扫描逻辑、应用列表数据、搜索/分类/监控/抓取简介与数据存储。
- 不改 `AppLibrary.refresh()` 的防重复 `guard !isScanning` 与后台扫描/主线程发布流程。
- 不改全局按钮样式令牌、动画常量、本地化文案或 `build.sh` / `test.sh` / `ui-review.sh`。
- 不处理既有全量 UIReview 的 sidebar click 基线失败；不触碰工作区中其他 agent 的 search-semantics / sidebar-category-style 未提交改动；不执行 `git commit`。
- 无 HTTP API，不产出 `api-docs.md`；使用方式未变化，不改 README。

### 风险与应对

- `.disabled` 的视觉抑制可能影响可访问性：保留 SwiftUI `.disabled(...)` 不绕过，测试断言扫描中原生按钮 `isEnabled == false`，仅让样式不改变颜色；防重复另由 `AppLibrary.refresh()` 守卫兜底。
- 英文状态文案在窄列可能截断：设置 `lineLimit(1)`、`truncationMode(.tail)`、`minimumScaleFactor(0.75)` 与 `.help`；默认 300pt 列宽下中/英文实测均可完整显示（英文截断修复中间态后已调至完整显示）。
- `IconButtonStyle` 新参数默认值保持 `true`，其他页面所有既有图标按钮行为不变。

## 编码摘要

- 修改 `Sources/Views.swift`（`ManagerBottomBar` 局部）、`Sources/Components.swift`（`IconButtonChrome`/`IconButtonStyle` 可选参数）、`Sources/Models.swift`（`AppLibrary` 扫描注入）、`Tests/UIReview.swift`（新增专项模式与辅助类型/函数）。
- 未改动白名单外既有代码文件，未回滚或覆盖其他 agent 用户改动。未执行 `git commit`。

## 自检与验收

### 修复前基线复现（同一专项检查）

- 新增检查先于 UI 修复运行失败：`zh-Hans-light: app list frame moved: (195.0, 149.0, 300.0, 492.0) -> (195.0, 149.0, 300.0, 469.0)`，23pt 高度跳动。
- 基线诊断：扫描中 `NSTableView` 高度 492→469，`获取应用简介` 按钮 frame `(209.0, 663.5, 95.0, 15.0) → (209.0, 640.5, 95.0, 15.0)`，刷新按钮 frame `(451.0, 656.0, 30.0, 30.0) → (451.0, 633.0, 30.0, 30.0)`，两按钮均 `enabled=false` 且截图可见灰化 + 下方新增状态行。

### 修复后 UIReview 专项结果

`SDKROOT=... zsh ui-review.sh` 构建 `Build/UIReview.app`，执行 `Build/UIReview.app/Contents/MacOS/UIReview --bottom-bar-only`：

- `zh-Hans-light`：通过
- `en-light`：通过
- `zh-Hans-dark`：通过
- `en-dark`：通过
- 四组合均断言：列表/按钮 frame 稳定、扫描中禁用语义保留但按钮像素前后一致（max channel diff ≤1）、状态槽可见内联文案、重复点击只触发 1 次扫描、found 文案稳定、完成后恢复。
- 截图已人工查看：`bottom-bar-zh-Hans-light-during.png` 显示「获取应用简介」与刷新图标保持原位/原色，中间显示「正在扫描应用…」，底栏高度未变；`bottom-bar-en-light-during.png` 完整显示「Scanning applications…」。

### 构建与单测

- `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk ./build.sh`：通过，产出 `Build/AppNotes.app`。
- `SDKROOT=... zsh test.sh`：全部通过（偏好/多语言、AppDetails、自定义分类、手动导入、限免监控、可靠性、SearchEngine、DescriptionIndex 与 plist 校验）。
- UIReview 回归：`--search-only` 通过；`--sidebar-only` 中/英 × 明/暗全部通过；`--appearance-only` 通过。
- 全量 UIReview 未运行：干净 HEAD 存在既有 sidebar click 基线失败，非本次引入，按要求不扩大范围。

### 安装与真实 App 验收

- 旧应用备份：`/tmp/AppNotes-backup-refresh-button-flash/AppNotes.app`（旧二进制 SHA-256 `7e6ef62454c6fd35aea722497856caba34dd3fe908a426f5ff4c59c0a781a94d`）。
- 使用 `osascript` 优雅退出旧进程 PID 91513（退出时旧版本自身正常 flush 重写了应用数据 JSON）；随后记录数据基线，未手动修改用户数据文件。
- `ditto Build/AppNotes.app /Applications/AppNotes.app` 替换安装；安装副本与 Build 二进制 SHA-256 一致：
  `7612e8bab0366da293adb8eb8b983ef385f5fc2688420622eb2a3e5b1affd4ed`。
- 启动新版本：PID 97291，再次 `open -a` 触发主窗口显示；通过 CoreGraphics 获取真实窗口 `num=8936` 并抓图 `/tmp/appnotes-real-manager.png` 核对，底栏「获取应用简介」与刷新按钮位置/高度正常，新版本已运行供用户验收。
- 用户数据目录 `~/Library/Application Support/AppNotes/` 9 个文件：替换/启动前后 SHA-256 全部一致（基线与结果见 `/tmp/AppNotes-backup-refresh-button-flash/userdata-before-install.sha256`、`userdata-after-launch.sha256`，当前再次核对仍一致）。

### 自检结论

- small 档 7 步串行完成，无白名单外代码改动；根因经专项 UI 检查复现并验证修复；构建、单测、专项/回归 UIReview 与真实安装启动全部通过。
