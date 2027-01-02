---
task_id: UPDATE-20270101-001
stage: TASK-01
author: main
date: 2027-01-01
run_mode: auto
---

# 需求报告：为每个应用增加下载 / 更新按钮

## 原始需求

为每个应用增加下载 / 更新按钮：

- 如果是 App Store 下载的，就跳转去 App Store 下载。
- 如果是 Homebrew 下载的，就直接用命令帮这个应用更新。
- 如果是网站上下载的应用，就跳转官网。
- 如果应用内有自动更新按钮，能实现类似的一键更新最好；如果不行，就还是跳去官网更新。

## AI 代码 / 上下文分析

- `Sources/Models.swift`：`AppEntry` 包含 `path/name/bundleID/version/appStoreID/storefrontCountryCode/origin/artworkURL`；`AppScanner` 通过扩展属性 `com.apple.appstore.metadata` 识别 App Store 应用；`AppCategory.of` 区分系统 / App Store / 网络下载 / 手动导入。
- `Sources/Fetcher.swift`：现有 `DescriptionFetcher` 使用 `brew list/info --cask` 获取 Homebrew 简介，但没有保存 cask 归属，且按文件名兜底匹配，不足以准确判断安装来源。
- `Sources/AppDetails.swift`：可获取 App Store listing（含 `version`、开发者网站等），但当前只在详情页打开时按 24 小时缓存刷新；没有更新检测服务。
- `Sources/DetailView.swift`：现有 `header` / `headerActions` 包含打开应用、关注、App Store 链接、在 Finder 中显示；没有更新动作。
- `Sources/Views.swift`：`SidebarRow` 是主列表与搜索结果共用的应用行；仅显示备注标记，没有更新提示。
- `Sources/Components.swift`：已有 `NSWorkspace` 打开应用 / Finder 显示的封装、按钮与状态样式。
- 测试：`test.sh` 以 `swiftc` 编译离线可执行测试；`Tests/UIReview.swift` 提供原生界面截图 / 布局检查。
- 本机环境：Homebrew 位于 `/opt/homebrew/bin/brew`；已安装 19 个 Homebrew cask；`/Applications` 中约 28 个应用带 `SUFeedURL` 与 Sparkle.framework（IINA、Ice、Keka 等），多为标准 Sparkle appcast 并带 `edSignature` / `SUPublicEDKey`；部分 `SUFeedURL` 位于 GitHub Pages 或 `raw.githubusercontent.com`，官网地址不能只靠域名机械推导。

## 澄清 Q&A

1. **内置自动更新应用（Sparkle）如何处理？**
   - 用户选择：**安全回退官网**。识别为内置更新应用后，打开其官网 / 下载页；不在 AppNotes 内自行下载、验签和替换应用。
2. **按钮放在哪里？**
   - 用户明确：**列表行内要有提示，标识该应用有更新；点击应用行后，在详情页操作区再显示下载 / 更新按钮**。列表行不直接触发更新。
3. **网站下载应用解析不到官网时如何处理？**
   - 用户选择：**解析 + 搜索兜底**。优先使用 Homebrew cask homepage、Sparkle 更新源域名等解析官网；仍无法确定时用系统默认浏览器打开「应用名 + 官网」搜索页。
4. **是否确认整体需求边界？**
   - 用户回答：**确认，进入技术方案**。

## 收敛结论

### 来源优先级与动作

按应用状态依次判定，命中即停止：

1. **手动导入**（`origin == .manual`）：未安装的 App Store 应用，详情按钮为「前往 App Store 下载」，打开对应商店页面；不显示「可更新」标识。
2. **系统应用**（分类为系统 / `/System/` / `com.apple.*`）：由 macOS 管理，不显示更新标识和下载 / 更新按钮。
3. **App Store**（安装应用带 `appStoreID`）：打开对应 App Store 商品页，由用户在 App Store 中点击更新 / 下载。
4. **Homebrew**（通过已安装 cask 的 cask artifact / target 路径精确匹配）：在 AppNotes 内直接执行 Homebrew 更新命令；即使同时存在 Sparkle feed，也以 Homebrew 为准。
5. **内置自动更新 / Sparkle**（读取到 `SUFeedURL`、Sparkle.framework 或同等内置更新身份）：按本次选择不做自研下载替换；按钮打开官网 / 下载页。
6. **官网下载**（其余应用）：打开解析出的官网 / 下载页；无法解析时使用搜索兜底。

### 更新检测与列表提示

- 列表行（主列表、筛选结果、搜索结果共用 `SidebarRow`）在能确认有更新时显示低调的「可更新」提示，悬停说明来源与最新版本；保留现有备注图标与行点击选中行为。
- 详情页操作区（靠近「打开应用」）提供下载 / 更新按钮；按来源显示对应动作与帮助说明，并在 Homebrew 执行期间显示进度、成功后刷新应用版本，失败时给出可理解的错误。
- 更新可用性来源：
  - **App Store**：已安装版本 vs Apple lookup 最新版本；复用统一限速队列，支持缓存，避免对 Apple 高频请求。
  - **Homebrew**：`brew outdated --cask --json=v2` / cask 元数据 + 实际应用 bundle 版本比较；当实际应用版本已不低于 cask 当前版本时，不标记更新、也不执行可能降级的升级。
  - **Sparkle**：解析 `SUFeedURL` 的 appcast，按系统版本兼容、渠道 / 预发布规则选出最新版本并与已安装版本比较。
  - **官网应用**：无可靠版本来源时不显示「可更新」标识，但详情按钮仍可打开官网 / 搜索兜底。
- 检测后台异步执行并缓存结果，不阻塞界面；检查失败静默保留已有结果，不弹窗打扰。
- Homebrew 更新需单飞（同一应用不能重复触发）、后台执行、限制输出大小、结束后重新扫描应用库并刷新检测状态；不尝试在 GUI 内输入管理员密码，需要权限时提示用户到终端执行并给出命令。

### 官网与安全约束

- 官网解析顺序：Homebrew cask `homepage` → Sparkle appcast / 应用元数据可推导的官网（过滤 raw 内容域名等明显非官网地址）→ 系统浏览器搜索兜底；所有打开链接仅允许 `https` / `http` / 系统 App Store 链接。
- Homebrew 调用使用固定可执行路径查找与参数数组，不经过 shell 拼接；cask token 需符合合法字符集并来自本机已安装 cask 元数据。
- 不修改应用备注、分类、关注、商店缓存等用户数据；如需缓存更新检测结果，使用独立文件。

## 纳入范围

- 应用来源判定（App Store / Homebrew / 内置更新 / 官网 / 手动导入 / 系统应用）与 Homebrew cask 精确映射。
- 更新检测服务及缓存（App Store lookup、Homebrew outdated、Sparkle appcast 解析、版本比较、官网解析）。
- Homebrew 升级执行（进程封装、单飞、进度 / 失败状态、完成后刷新）。
- 列表行「可更新」提示；详情页操作区下载 / 更新按钮及状态反馈。
- 中英文本地化、README 更新、离线测试与必要 UI 检查。
- 构建、验证、替换并启动本地 `AppNotes.app` 供验收（保留用户数据）。

## 排除范围

- 不在 AppNotes 内模仿 Sparkle 下载、验签、替换应用；不修改 Sparkle 应用的自动更新配置。
- 不支持 Electron / Squirrel 或其他自研更新器的直接更新；不通过 AppleScript / 辅助功能模拟点击其他应用。
- 不实现 App Store 自动安装、Homebrew 安装 / 卸载、应用卸载或回滚。
- 不处理 macOS 系统更新；不添加更新相关的设置项。
- 不重构与本次无关的搜索、分类、价格监控、界面样式或既有测试基线问题。
- 验证过程中不未经确认实际升级用户已安装的应用。

## 成功标准

1. 列表行仅在确实检测到更高可用版本时显示提示，不误报、不覆盖 / 挤压备注图标；点击行仍选中应用并展示详情。
2. 详情页操作区按来源显示更新 / 下载按钮：App Store 打开对应商品页；Homebrew 在后台执行更新并可看到状态与结果；Sparkle / 官网打开官网 / 下载页（无法解析时搜索兜底）；手动导入打开 App Store 下载页；系统应用不显示。
3. 更新检测在后台完成且可缓存，App Store 请求遵守现有 Apple 限速机制；检查失败不破坏界面或已有数据。
4. Homebrew 更新不会误用 shell 拼接、不会并发重复执行、不会在不该降级时执行；完成后应用列表版本刷新。
5. 中英文文案完整；`./build.sh`、`zsh test.sh`、相关 UI 检查通过；本地 App 替换后真实启动验收，用户数据未变化；README 与实际行为一致。

## 风险与待确认问题

- Homebrew 更新耗时较长、可能需要管理员权限或应用退出；首版通过非交互进程执行并在失败时提示手动命令，不收集密码。
- 部分官网应用没有可靠版本源或官网线索，列表不显示更新提示，详情按钮走搜索兜底。
- App Store / Sparkle 后台检测增加网络请求，需要缓存与控制并发，避免影响现有描述预取和应用详情加载。
- Sparkle appcast 结构存在差异（渠道、最低系统版本、仅 delta 更新等），解析失败按无更新处理并保留已有缓存；后续需用真实 appcast 测试。
- 本机多个应用同时属于 Homebrew cask 且有 Sparkle feed，来源优先级以 Homebrew 为准，并在升级前比较实际 bundle 版本，避免降级。
