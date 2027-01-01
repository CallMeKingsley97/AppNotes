---
task_id: SEARCH-20261231-001
stage: TASK-04
author: 测试工程师
date: 2027-01-01
run_mode: auto
---

# TASK-04 测试报告（search-semantics）

## 1. 测试范围与依据

- 需求/方案：`artifacts/search-semantics/02-design/tech-design.md`（§3.2 冻结契约、§3.6 本地化、§7 测试策略）
- 变更证据：`artifacts/search-semantics/03-code/change-report.md`、`artifacts/search-semantics/03-code/review-report.md`
- 审查结论：PASSED（0 P0 / 0 P1 / 7 P2 建议）
- 变更范围：`SearchEngine`、`DescriptionIndex`/`DescriptionPrefetcher`、`SearchUI`、`AppDetails` 回调、本地化与搜索 UI 接入
- 仅修改测试与测试支持文件：`Tests/SearchEngineTests.swift`、`Tests/DescriptionIndexTests.swift`、`Tests/PreferencesTests.swift`、`Tests/AppDetailsTests.swift`、`Tests/UIReview.swift`、`test.sh`、`ui-review.sh`；未修改任何生产代码

## 2. 环境说明

- 机器：macOS（Darwin 27.3.0，arm64）
- 编译器：Swift 6.2.4（`swiftc -swift-version 5 -target arm64-apple-macosx15.0`）
- 既有环境问题：默认 `xcrun --show-sdk-path` 指向 CommandLineTools SDK，与 `xcrun swiftc` 版本不匹配；本次通过环境变量
  `SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk`
  执行构建与测试，未修改 `build.sh`
- 测试体系：项目原生独立可执行测试程序（`@main` + `precondition`），无 XCTest；所有新增测试使用隔离临时目录/内存 `UserDefaults`/Mock `DescriptionLookupLoading`，不触碰用户真实数据

## 3. 实际执行命令与结果

| 项目 | 命令 | 结果 | 实际输出摘要 |
|------|------|------|--------------|
| 全量单元/集成测试 | `SDKROOT=<Xcode MacOSX.sdk> zsh test.sh` | **passed** | 8 个测试可执行文件全部通过：PreferencesTests、AppDetailsTests、CustomCategoryTests、ManualImportTests、PriceMonitoringTests、MonitorReliabilityTests、SearchEngineTests、DescriptionIndexTests；plutil 校验 `Info.plist` 与 en/zh-Hans `Localizable.strings` 全部 OK |
| 应用构建 | `SDKROOT=<Xcode MacOSX.sdk> ./build.sh` | **passed** | `Built: /Users/kingsley/Documents/code/swift/app-notes/Build/AppNotes.app`（v1.2 build 2） |
| UIReview 构建 | `SDKROOT=<Xcode MacOSX.sdk> zsh ui-review.sh` | **passed** | `Built UI review: Build/UIReview.app/Contents/MacOS/UIReview` |
| 搜索专项 UI 验收 | `Build/UIReview.app/Contents/MacOS/UIReview --search-only` | **passed** | SearchField 新签名/范围菜单/摘要高亮组件、隔离索引描述搜索、开关关闭不参与匹配、清空查询恢复列表；生成 en/zh × light/dark 组件截图；exit 0 |
| 外观专项 UI 验收 | `Build/UIReview.app/Contents/MacOS/UIReview --appearance-only` | **passed** | 双语明暗渲染、免费/关注/编辑器布局与外观检查通过；exit 0 |
| 全量 UIReview | `Build/UIReview.app/Contents/MacOS/UIReview` | **blocked（既有基线失败）** | exit 1：`populated-en-dark-1080, all: sidebar click did not select the requested page`。已在干净 HEAD 临时 worktree 复现同样失败，确认与本次变更无关；搜索相关交互由 `--search-only` 覆盖 |
| 真实 App 安装/启动/预取 | 备份后替换 `/Applications/AppNotes.app`，`open -a /Applications/AppNotes.app`，观察 20s 及后续 | **passed** | 见 §4 |
| 真实 App GUI 手动交互（快捷键/范围菜单/描述搜索/进度） | AppleScript `System Events` 自动化 | **blocked** | 进程可被识别、菜单栏可枚举；点击菜单/触发搜索面板的自动化调用挂起并超时，无法读取搜索面板 UI；已如实标注，未虚报通过 |
| 用户数据完整性 | 启动前后对 notes/app-details/price-monitoring/custom-categories/manual-imports 做 SHA-256 对比 | **passed** | `USER_DATA_UNCHANGED` |

统计：新增/受影响测试 **failed = 0**；全量 `test.sh` 8/8 目标通过；plutil 3/3 OK；UIReview 专项 2/2 通过；全量 UIReview 1 项 blocked（既有基线问题）；真实 App GUI 交互 1 项 blocked/not-run。

## 4. 真实应用验收记录

- 安装位置确认：`/Applications/AppNotes.app`（ad-hoc 签名，旧版本 v1.2 build 2，二进制 SHA-256 `eb1921ea...59d7c`）
- 备份：`/tmp/AppNotes-backup-20270101-024510.app`（`ditto` 完整备份）
- 新版本安装：用 `Build/AppNotes.app` 替换，安装后二进制 SHA-256 `15af42f5...a0d9a`，与构建产物一致
- 用户数据保留：`~/Library/Application Support/AppNotes/` 原有 `app-details.json`、`notes.json`、`price-monitoring.json`、`custom-categories.json`、`manual-imports.json`、`suggestions.json` 均未改动；启动前后 SHA-256 一致；`search-descriptions.json` 为本次新增文件
- 描述预取触发：启动后约 6s 出现 `~/Library/Application Support/AppNotes/search-descriptions.json`，随后持续增长（42108 → 70240 → 106293 bytes）；最终核对 `schemaVersion = 1`、`records = 128`、128 条均有非空 `text` 且字段完整（`identity/country/language/text/normalizedText/fetchedAt`）；实际记录形如 `track:6776916016|cn|en`
- App 进程：`/Applications/AppNotes.app/Contents/MacOS/AppNotes`（pid 75500）保持运行
- 未能自动核对的真实 UI 项：快捷键 `Ctrl+Option+N` 弹出搜索面板、范围菜单切换（全部/名称/备注/描述）、输入关键词后描述结果摘要与高亮、设置页索引状态/进度/重试按钮、关闭搜索描述开关后的即时过滤。原因：System Events 菜单点击自动化挂起/超时，无法获得可读的搜索面板窗口树；这些交互已在隔离 `UIReview --search-only` 中通过，但不等同于真实用户链路验收

### 人工验收命令与步骤（剩余待人工确认）

```bash
# 1) 确认新版本并启动（已执行，可重复）
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/AppNotes.app/Contents/Info.plist
open -a /Applications/AppNotes.app

# 2) 确认后台预取文件持续写入
ls -l "$HOME/Library/Application Support/AppNotes/search-descriptions.json"

# 3) 手动操作：按 Ctrl+Option+N（或菜单 AppNotes → Search Apps）
#    - 观察范围菜单与“全部/名称/备注/描述”切换
#    - 输入某个已抓取描述中的关键词，确认出现 Description 来源标签、摘要与高亮
#    - 在设置 → 搜索中关闭“搜索应用商店描述”，回到搜索确认不再命中描述并停止进度
#    - 在设置中确认预取进度/状态/重试展示正常

# 4) 如需还原旧版本
rm -rf /Applications/AppNotes.app && ditto /tmp/AppNotes-backup-20270101-024510.app /Applications/AppNotes.app
```

## 5. 阻塞与剩余风险

1. **全量 UIReview 既有布局自动化失败**：`populated-en-dark-1080, all: sidebar click did not select the requested page` 在干净 HEAD 同样失败，非本次变更引入；本次搜索改动已由 `--search-only` 专门覆盖。未修复该既有测试问题（属测试支持问题，但会扩大本次范围且基线环境持续失败，留给后续处理）。
2. **真实 App GUI 交互自动化受限**：快捷面板、范围菜单、描述高亮、设置进度等真实链路需人工按 §4 步骤验收；在完成前不能宣称真实用户链路全部通过。
3. **既有 P2 建议未转为失败断言**：CR-001（`DescriptionIndex` 国家代码校验与 `AppDetails` 的非 ASCII 规则存在轻微偏差）、CR-005（`PriceViews` 兼容 `SearchField` 初始化器的 `.shared` 只读访问副作用）等 7 项 P2 已在 `review-report.md` 记录，本次未作为失败测试阻断；不影响功能契约与当前验收。
4. **预取依赖网络/Apple API**：本次真实预取成功写入 128 条；未覆盖 Apple 限流持续、离线启动等真实网络异常场景（已在 `DescriptionIndexTests` 使用 Mock 覆盖 429 终止轮次、网络/未知错误映射、取消与重试）。

## 6. 结论

- 新增/受影响自动化测试全部通过，未发现本次变更引入的测试失败或生产缺陷；未修改生产代码。
- `TASK-04` 判定 **completed**，进入 `TASK-05 knowledge-engineer`。
- 全量 UIReview 既有失败与真实 App GUI 交互已如实记录为 blocked/not-run，人工验收步骤与剩余风险见 §4、§5。
