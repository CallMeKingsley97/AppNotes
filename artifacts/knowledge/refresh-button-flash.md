---
task_id: REFRESH-20270101-002
stage: SOLO
author: solo-developer
date: 2027-01-01
run_mode: auto
---

## 2027-01-01 | refresh-button-flash | 底部状态行导致布局跳动与 `.disabled` 瞬态变灰的定位与修复

- 底部固定栏（`VStack` 位于窗口底部、上方 `List` 自适应高度）中，为状态提示条件增删一整行 `Text` 会让整栏高度变化，并把上方按钮行整体顶起/落回（本次 23pt 跳动，`NSTableView` 高 492→469→492，按钮 y 656→633）。快速扫描（热缓存约 70ms、冷缓存约 290ms）下这种“出现又消失”的布局变化会表现为区域闪烁。修复应把状态文案放进固定高度的既有按钮行（如 `HStack` 内 `Spacer` 与右侧按钮之间）并显式 `.frame(height: 30)`，保持按钮贴左/贴右位置与栏高不变；状态槽空白时仍保留文案像素验证（`statusInk`）。
- SwiftUI `Button` + `.disabled(...)` 在扫描等短生命周期状态切换时会触发可见“闪灰”：`IconButtonChrome` 用 `@Environment(\.isEnabled)` 切换 `tertiaryLabelColor` 并清空 hover 底色/描边、`onChange` 清 `isHovering`，且 `Motion.feedback` 动画放大感知；`.borderless` 按钮禁用时文字也会被系统灰化。若业务要求保留禁用/无障碍语义但不应视觉闪烁，可保留 `.disabled(...)`（断言原生 `NSButton.isEnabled == false` 仍在），同时让自定义 chrome 通过可选开关（如 `dimsWhenDisabled: false`）在禁用时维持 tint/hover/fill；必保守默认 `true`，不改变其他按钮。
- 对 `.buttonStyle(.borderless)` 的按钮，把 `.foregroundStyle(Color.primary)` 写在 `.buttonStyle(...)` **之后**（外层）才能覆盖系统禁用态前景色；写在 `label` 内部会被外层 style 覆盖仍变灰。该方式能保持 `NSButton` 原生语义与可点击包装，同时禁用态像素级视觉差异可用 `before` 与 `during` 位图裁剪对比（本次 max channel diff ≤1）验证。
- 验证可重复性：`AppLibrary` 可保留默认 `AppScanner.scan`，仅增加可选 `scanner: () -> [AppEntry]` 注入参数（或等价 seam），由 UIReview 注入 500ms 慢扫描，就能在真实 `ManagerView` 窗口中对扫描前/中/后做同步快照（`bitmapImageRepForCachingDisplay` + `cacheDisplay`），断言 `NSTableView` frame、按钮 frame、按钮像素、`NSButton.isEnabled` 语义与重复点击计数（`refresh()` 的 `guard !isScanning` 兜底确保计数恒为 1）。
- `UIReview` 中 SwiftUI 底部按钮可用 `nativeViews(in: column, as: NSButton.self)` 按 `frame.minY >= view.bounds.maxY - 70` 筛出，再按 `minX` 区分左侧「获取应用简介」与右侧 30×30 刷新按钮；`NSButton.performClick(nil)` 可真实触发 SwiftUI Button 动作（同 watch editor/manage 按钮的既有测试模式）。若用 `click(in:)` 合成鼠标事件对 SwiftUI 底部按钮未触发，不要误判为按钮失效，优先检查事件是否进入 SwiftUI tracking loop。
- 该仓库本机构建/测试命令统一加 `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` 前缀；全量 `UIReview` 存在既有 sidebar click 基线失败，可使用 `--bottom-bar-only` / `--sidebar-only` / `--search-only` 专项模式避免基线噪音。
- 真机验收：关闭旧进程用 `osascript -e 'tell application "AppNotes" to quit'` 可触发 `applicationWillTerminate` 正常 flush（JSON 重写会导致文件字节哈希变化，属旧 App 自身行为）；记录新基线后用 `ditto` 替换并校验二进制 SHA-256，`open -a /Applications/AppNotes.app` 第二次触发 `applicationShouldHandleReopen` 打开主窗口；可用 `CGWindowListCopyWindowInfo` 小工具取窗口号，再 `screencapture -x -o -l <windowNumber>` 抓真实界面截图。
