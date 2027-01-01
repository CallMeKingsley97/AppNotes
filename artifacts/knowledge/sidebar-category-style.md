---
task_id: SIDEBAR-20270101-001
stage: SOLO
author: solo-developer
date: 2027-01-01
run_mode: auto
---

## 2027-01-01 | sidebar-category-style | SwiftUI 侧边栏行对齐、按钮图标着色与真实窗口像素验证

- SwiftUI 侧边栏（`.listStyle(.sidebar)`）中，行内容统一使用 `Label { Text(...) } icon: { Image(systemName: ...).foregroundStyle(.secondary) }` 才能获得系统固定的图标列宽与文字起始位置；裸 `HStack { Image; Text }` 会让图标列与文字整体左偏（本次实测图标中心 49 vs 57.5、文字起点 83 vs 94，2x 像素），且图标颜色与 Label 内图标不完全一致。
- `Button` + 自定义 `ButtonStyle` 中，简写 `Label(text, systemImage:)` 再对整个按钮或 Label 应用 `.foregroundStyle(.secondary)`，图标仍会继承按钮 tint 渲染成蓝色（本次实测图标含 154 个蓝色像素），文字则整体变次级灰。应显式拆分 `Label` 闭包：仅给 `Image` 加 `.foregroundStyle(.secondary)`，去掉按钮整体 `.foregroundStyle(.secondary)`，让文字保持主色；无需额外处理 tint 即可得到单色图标 + 主色文字。
- SwiftUI 侧边栏 `List` 在 macOS 15 由带 vibrancy 的 `NSOutlineView` 承载，`NSView.cacheDisplay(in:to:)` 会把该区域绘制成不透明黑块。验收真实渲染必须使用 `screencapture -x -o -l <windowNumber>`（或 ScreenCaptureKit）；Manager 窗口是 `.fullSizeContentView`，窗口截图尺寸与 `contentView.bounds` 等大，可直接按 2x 缩放映射 `outline.rect(ofRow:)` 做像素检查。
- `UIReview` 中 `nativeViews(in:as: NSOutlineView.self)` 会同时返回中间应用列表（5 行、frame.minX=195）和侧边栏（15 行、frame.minX=0），应同时用 `frame.minX` 与 `numberOfRows` 区分。fixture 侧边栏行号固定：2=已有备注、9=限免提醒、12/13=自定义分类、14=新建分类按钮，可用于稳定的行级截图/像素断言。
- 侧边栏视觉回归的自动化像素检查可操作化为：按行矩形扫描与局部背景色差 >0.18 的列得到连续前景列分组，首组为图标（比较其几何中心）、次组起点为文字起点；图标组内 `b - max(r,g) > 0.08` 计蓝像素；文字区取亮度中位数，与背景亮度差的绝对值作为对比度，要求新建分类文字对比度不低于参考行的 80%。修复前该检查稳定失败（textStart 83/84、蓝像素 154、对比度 0.30），修复后中英 × 明暗四组合均通过。
- 该仓库本机执行 `./build.sh`、`test.sh`、`ui-review.sh` 前需加 `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` 前缀；全量 `UIReview` 存在既有 sidebar click 基线失败，新增 `--sidebar-only` 专项模式可避免把基线失败误判为本次回归。
- 真机替换流程：`ditto` 备份旧 `/Applications/AppNotes.app` 并记录用户数据目录文件哈希 → `pkill -f "/Applications/AppNotes.app/Contents/MacOS/AppNotes"` → `ditto Build/AppNotes.app /Applications/AppNotes.app` 并核对二进制 SHA-256 → `open -a /Applications/AppNotes.app`；首次启动标记 `didOpenManagerOnce` 已存在时窗口不会自动弹出，再执行一次 `open -a` 触发 `applicationShouldHandleReopen` 打开主窗口，可用于真实界面验收且用户数据哈希保持一致。
