---
task_id: UPDATE-20270101-001
stage: PHASE-0
author: main
date: 2027-01-01
run_mode: auto
---

# Phase 0 扫描：为每个应用增加下载 / 更新按钮

## 原始需求

为每个应用增加「下载 / 更新」按钮，并按来源执行动作：

- App Store 下载的应用：跳转到 App Store 下载 / 更新。
- Homebrew 安装的应用：直接用命令帮助更新。
- 网站下载的应用：跳转到官网。
- 应用自带自动更新按钮的：尽量实现类似的一键更新；做不到则跳官网更新。

## 代码调研（explorer 只读摘要 + 环境扫描）

- 数据模型：`Sources/Models.swift` 的 `AppEntry` 目前仅含 `path/name/bundleID/version/appStoreID/storefrontCountryCode/origin/artworkURL`；`AppScanner` 通过 `com.apple.appstore.metadata` 扩展属性识别 App Store 应用；`AppCategory.of` 只区分系统 / App Store / 网络下载 / 手动导入。
- Homebrew 线索：`Sources/Fetcher.swift` 已有 `brew list/info --cask` 的简介抓取，但未保存 cask token 或安装来源；仅按应用文件名兜底匹配，别名/多版本场景易误配。
- 自动更新线索：`Sources/AppDetails.swift` 只解析 App Store lookup / 公开页面；当前未读取 `SUFeedURL`、Sparkle.framework 或应用官网信息。
- 操作入口：`Sources/DetailView.swift` 的 `header` / `headerActions`（打开、关注、App Store、Finder 显示）；`Sources/Views.swift` 的列表行与右键菜单；`Sources/Components.swift` 封装 `NSWorkspace` 打开 / Finder 显示。
- 偏好与本地化：`Sources/Preferences.swift`、`Resources/*.lproj/Localizable.strings`（中 / 英）。
- 测试体系：`test.sh` 使用 `swiftc` 编译离线可执行测试（`precondition` + `URLProtocol`）；`Tests/UIReview.swift` 负责原生界面截图 / 布局验证；`build.sh` 生成 `Build/AppNotes.app`。
- 本机环境：Homebrew 位于 `/opt/homebrew/bin/brew`，`brew info --cask --json=v2 --installed` 返回 19 个已安装 cask（含 Ice、Stats、Maccy、Markdown Preview 等，metadata 含 `artifacts` 的 app 文件名与安装路径）；`/Applications` 中约 28 个应用 Info.plist 含 `SUFeedURL` + 内嵌 Sparkle.framework（如 IINA、Ice、Keka、Downie 4、AbcTab 等），appcast 多为标准 Sparkle XML 并带 `edSignature` / `SUPublicEDKey`。

## 影响面

- 模块：应用扫描 / 来源识别、更新服务（App Store 跳转、Homebrew 执行、Sparkle / 官网判定）、详情页头部操作、可能的列表行 / 右键菜单、本地化、偏好 / 缓存、测试与 README。
- 系统权限：调用 Homebrew 执行 `brew upgrade --cask`，可能修改 `/Applications`；如自行替换 Sparkle 应用还需下载并校验签名，风险更高。
- 数据：现有 `notes.json`、`app-details.json`、分类、关注数据不改动；如需缓存更新来源，使用独立文件或内存状态。
- 无数据库、无后端 API。

## 大小判定

`size_class = medium`：涉及来源识别、更新检测 / 执行服务、UI 接入与测试，多文件但内聚在单一 macOS 应用；新增系统进程调用与潜在应用替换风险，需完整需求澄清、架构方案、审查与测试流程。

## 主要风险与待确认点

1. Sparkle / 内置更新应用是否要由 AppNotes 直接下载并替换应用：可行但需校验 appcast Ed25519 签名、应用代码签名与版本，权限 / 安全风险高；否则回退官网需先确定官网地址。
2. 官网地址来源尚不统一：Homebrew cask 有 `homepage`，Sparkle `SUFeedURL` 可推导域名（部分在第三方 / GitHub Pages 域名），纯官网应用可能需要兜底。
3. Homebrew 来源匹配：需避免仅按名称匹配造成误判；同一应用可能同时是 cask 与 Sparkle，需明确优先级与防降级。
4. Homebrew 更新可能耗时、要求应用退出或输入管理员密码；GUI 内需异步执行、展示状态、防止并发与失败恢复。
5. 「更新」按钮的位置与是否常驻 / 仅在有更新时展示，需要与用户确认。

## 成功标准（初稿）

- 每个应用在详情页有明确的下载 / 更新入口；按 App Store / Homebrew / 官网 / 内置更新来源呈现对应操作并真正生效。
- Homebrew 更新通过安全的参数化 Process 调用执行，期间显示进度与结果，不阻塞 UI，不重复触发；完成后刷新版本。
- App Store / 官网通过系统默认浏览器或 App Store 打开正确目标。
- 系统应用、手动导入、无法识别来源的应用有明确且不误导的降级行为。
- 构建、离线测试、UI 验证通过；本地 App 替换并启动验收，用户数据不变；README 与实际行为一致。
