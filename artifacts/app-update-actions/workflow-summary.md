---
task_id: UPDATE-20270101-001
stage: summary
author: 最终汇总员
date: 2027-01-02
run_mode: auto
---

# 工作流最终汇总：为应用增加下载 / 更新按钮

## 1. 任务信息

| 项目 | 值 |
|------|----|
| task_id | `UPDATE-20270101-001` |
| task_slug | `app-update-actions` |
| size_class | `medium` |
| run_mode | `auto` |
| 工作目录 | `/Users/kingsley/Documents/code/swift/app-notes` |
| 产物目录 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions` |
| 状态文件 | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/workflow-state.json` |
| 流程开始 | `2027-01-01T23:10:28+08:00` |
| 最终汇总完成 | `2027-01-02T01:42:55+08:00`（UTC `2027-01-01T17:42:55+0000`） |
| 最终事件 | `workflow_completed`（next_target: `main`） |

## 2. 阶段产物链接

| 阶段 | 执行角色 | 产物路径 | 状态 |
|------|----------|----------|------|
| TASK-01 需求分析 + 澄清 | main | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/01-requirement/requirement-report.md` | completed |
| TASK-02 技术方案 | architect | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/02-design/tech-design.md` | completed |
| TASK-02 执行计划 | architect | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/02-design/execution-plan.md` | completed |
| TASK-03 变更报告 | developer | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/03-code/change-report.md` | completed |
| CODE-REVIEW 审查报告 | code-reviewer | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/03-code/review-report.md` | completed（passed） |
| TASK-04 测试报告 | test-engineer | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/04-e2e/test-report.md` | completed |
| TASK-04 新增用例清单 | test-engineer | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/04-e2e/added-cases.md` | completed |
| TASK-05 知识沉淀 | knowledge-engineer | `/Users/kingsley/Documents/code/swift/app-notes/artifacts/knowledge/app-update-actions.md` | completed |
| API 文档 | — | **无**（本次无 HTTP API 新增/变更/删除，`api_docs_generated=false`，JSON 无 `api_docs_path`，不生成 `api-docs.md`） | 不适用 |

## 3. 变更摘要

本次为 AppNotes 新增应用下载 / 更新能力，按来源优先级（手动导入 → 系统应用 → App Store → Homebrew → Sparkle 内置更新 → 官网）提供动作与更新检测；无 HTTP API 变更，未提交 git。

- **范围**：6 个并行任务（PT-01 ~ PT-06）全部完成，32 项 acceptance 全部 PASS；仅变更 13 个白名单文件（7 个新增 Sources + 3 个修改 Sources + 2 份本地化字符串 + README）。
- **新增源码**：
  - `Sources/UpdateVersion.swift`：`UpdateVersion` 版本比较、`UpdateURL` 安全 URL / 官网域名过滤、`UpdateDestination` 目的地 URL 生成。
  - `Sources/SparkleAppcast.swift`：`SparkleItem` / `SparkleAppcast` / `SparkleAppcastParser`（关闭外部实体，支持系统版本、渠道、预发布、delta-only 过滤）。
  - `Sources/UpdateSourceResolver.swift`：`SparkleMetadata`、`UpdateSourceKind`、`UpdateSource`、`UpdateSourceResolver`、`WebsiteResolver`。
  - `Sources/HomebrewClient.swift`：`HomebrewCaskScanner`（Caskroom 符号链接精确映射）、`ProcessHomebrewRunner`（固定可执行路径 + 参数数组、无 shell、stdin 空设备、非交互环境变量、输出上限、超时 SIGKILL 兜底）、`HomebrewClient`（cask info / outdated / upgrade 与失败分类、反降级）。
  - `Sources/UpdateNetwork.swift`：`AppStoreUpdateClient`（复用 `AppleRequestQueue`，去重/批量 ≤10/分国家/429 限流）、`SparkleFeedClient`（仅 http/https，2MB 上限，15s/25s 超时）。
  - `Sources/UpdateStore.swift`：`@MainActor UpdateStore` 来源发布、后台检测、6h TTL 缓存 `update-checks.json`、失败静默、Homebrew 全局单飞升级状态机、`cancel()` / `flush()`。
  - `Sources/UpdateUI.swift`：`UpdateBadgeView`（列表行“可更新”徽标）、`AppUpdateActionsView`（详情页按来源按钮）、`UpdateStatusView`（Homebrew 状态与可复制终端命令）。
- **修改文件**：
  - `Sources/Views.swift`：注入 `updateStore`，`SidebarRow` 在备注图标前显示可更新徽标，既有交互保持不变。
  - `Sources/DetailView.swift`：header 操作行接入 `AppUpdateActionsView`（窄宽度分支位于溢出 Menu 之前），下方接入 `UpdateStatusView`。
  - `Sources/main.swift`：应用库发布后 `scheduleCheck(delay: 5)`，退出时 `cancel()` + `flush()`。
  - `Resources/zh-Hans.lproj/Localizable.strings`、`Resources/en.lproj/Localizable.strings`：同序追加 34 个 `update.*` 键（双语 key 集合与占位符一致）。
  - `README.md`：补充来源优先级、各来源动作、Homebrew 安全边界、Sparkle 安全回退、官网解析与搜索兜底、`update-checks.json` 缓存与隐私说明。
- **安全与边界**：Homebrew 仅经 `Process.executableURL` + 参数数组执行，无 `/bin/sh`、无 `-c`、无字符串拼接；token 正则校验且必须来自本机 Caskroom 映射；外链仅允许 http/https 或标准 App Store 链接；不在应用内下载/验签/替换 Sparkle 应用；不收集管理员密码；不修改用户既有数据文件。

## 4. 代码审查结论

- **结论：PASSED**（详见 `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/03-code/review-report.md`）
- 审查 13 个变更文件；前置硬校验全部通过：越界检查（与 13 条白名单并集一致）、32/32 acceptance 完成度、无 HTTP API 无需 api-docs、产物完整性。
- 问题统计：**P0 = 0，P1 = 0，P2 = 11**（均为可选建议，未阻塞）：
  - `CR-001` Sparkle enclosure 未先校验有效 URL 即锁定首个完整 enclosure
  - `CR-002` 官网域名过滤可被带尾点 FQDN 绕过
  - `CR-003` 检测任务未显式使用 `.utility` 优先级
  - `CR-004` 新的 `scheduleCheck` 会取消正在进行的 refresh
  - `CR-005` `startHomebrewUpdate` 单飞保护跨 `await ensureLocalState` 存在窗口
  - `CR-006` refresh 与升级并发时可能用旧 `app.version` 覆盖成功状态
  - `CR-007` Process 强制收尾路径未清理 `readabilityHandler`
  - `CR-008` 进程已退出但管道未 EOF 时超时边界可能误标 `timedOut`
  - `CR-009` Sparkle appcast XML 解析在 MainActor 执行
  - `CR-010` 网络响应大小在完整下载后才校验
  - `CR-011` 个别核心函数偏长（`UpdateStore.refresh`、`startHomebrewUpdate`、`ProcessHomebrewRunner.run`）
- 建议后续迭代优先补齐边界单测并修复 CR-001/002/005/006/008 等并发与输入边界项。

## 5. 测试结论

- **TASK-04 状态：completed**（详见 `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/04-e2e/test-report.md` 与 `/Users/kingsley/Documents/code/swift/app-notes/artifacts/app-update-actions/04-e2e/added-cases.md`）
- **构建**：`./build.sh`（指定 Xcode SDK）通过，产出 `Build/AppNotes.app`（version 1.2 / build 2）。
- **`zsh test.sh`**：**13 组测试全部通过**，`plutil -lint` 校验 `Info.plist`、`en` / `zh-Hans Localizable.strings` 均 OK。
  - 既有 8 组：`PreferencesTests`（含新增 `update.*` 本地化断言，共 377 条双语）、`AppDetailsTests`、`CustomCategoryTests`、`ManualImportTests`、`PriceMonitoringTests`、`MonitorReliabilityTests`、`SearchEngineTests`、`DescriptionIndexTests`。
  - 新增 5 组：`UpdateVersionTests`、`UpdateSourceTests`、`HomebrewClientTests`、`UpdateNetworkTests`、`UpdateStoreTests`（17 个场景）；均为离线测试（`URLProtocol` stub、本地假脚本、stub 客户端、临时目录）。
- **UI 专项**：`UIReview --update-only` **通过**（EXIT 0，46 张 PNG，覆盖六类来源、8 个 Homebrew phase、侧栏徽标/备注像素断言、双语 × 明暗渲染）；`ui-review.sh` 构建通过。
- **既有基线失败（非本次回归）**：全量 `UIReview` 在既有基线 `populated-en-dark-1080, all: sidebar click did not select the requested page` 失败（变更前已存在，按任务要求不修复、如实记录）。
- **环境阻塞**：`UIReview --sidebar-only` 因 `/usr/sbin/screencapture -l` 无法抓取窗口而 **blocked**（环境权限/会话限制，非代码断言失败）。
- **真实 App 验收（自动化部分）**：
  - 旧版备份：`/tmp/AppNotes-backup-20270102-012935/AppNotes.app`（旧二进制 SHA-256 `7612e8ba...`）。
  - 已替换 `/Applications/AppNotes.app` 并启动，新二进制 SHA-256 `6fb57b4b40c2b37d1f6649d44f1d5c672d71bf285f1e2e2e53f118b7ccb2f9d5`（与 `Build/AppNotes.app/Contents/MacOS/AppNotes` 一致），进程 **PID 29264** 运行中供用户验收。
  - 既有用户数据（`~/Library/Application Support/AppNotes/` 既有 9 个文件）SHA-256 哈希不变（过刷新后 `diff` 无差异）。
  - 后台只读刷新已生成 `update-checks.json`：`schemaVersion=1`，**137 条记录、22 条可更新**（App Store 109/16 可更新，Homebrew 7/4 可更新，Sparkle 21/2 可更新）。
- **未执行项**：
  - **未执行真实 Homebrew 升级**（按边界规避，不修改用户应用；仅以本地假脚本与 stub 验证参数、超时、环境、输出截断与升级状态机）。
  - 真实 GUI 点击交互、真实 `brew upgrade --cask` 留作人工验收项（步骤见 test-report.md「未运行 / 阻塞 / 人工验收项」）。
  - 未做真实 App Store / Sparkle 线上异常响应、长时间 429、DNS/TLS 故障实测（自动化均离线）。

## 6. 知识要点

知识文件：`/Users/kingsley/Documents/code/swift/app-notes/artifacts/knowledge/app-update-actions.md`（由 knowledge-engineer 调用 `knowledge-distillation` 生成，未修改其他阶段产物）。

- **来源优先级与映射**：手动导入 → 系统 → App Store → Homebrew → Sparkle → 官网；Caskroom 文件系统符号链接扫描比 `brew list --cask --versions` 更可靠（不受 untrusted tap 影响）；同时为 cask 与 Sparkle 的应用按 Homebrew 处理。
- **Homebrew 安全升级**：固定路径候选 + `Process.arguments` 数组 + token 正则 + `NONINTERACTIVE=1` + `HOMEBREW_NO_*` + stdin 空设备；输出读取用 `readabilityHandler` 并设上限，禁止 `readDataToEndOfFile`；超时 terminate 后 2s SIGKILL；升级前比较实际 bundle 版本实现反降级；全局单飞；权限不足不收集密码，展示可复制命令。
- **检测与缓存**：App Store 沿用 `AppleRequestQueue`（每批 ≤10、按国家分组、429 中止并保留旧状态）；Sparkle feed 抓取不经 Apple 队列、每批并发 ≤4、解析失败保留旧缓存；缓存独立文件 `update-checks.json`（`schemaVersion=1`、6h TTL、`sourceKind`/`caskToken`/`sparkleFeedURL` 匹配才复用远程字段）；检查失败静默不弹窗。
- **可测试性模式**：网络/进程客户端全部协议化 + 依赖注入（`HomebrewProviding`、`AppStoreUpdateLookingUp`、`SparkleFeedFetching`、`HomebrewProcessRunning`、`appsProvider` 等），`UpdateStore` 可离线单测；`UIReview` 注入隔离 store 避免触碰真实用户数据；新增 `UIReview --update-only` 专项。
- **踩坑与遗留**：11 项 P2（边界/并发/主线程解析/流式响应校验/函数拆分）均未修复，建议后续优先补边界测试与修复。

## 7. API 文档

本次为 macOS 桌面应用内部功能，无新增 / 变更 / 删除 HTTP API，`execution-plan.md` 未包含 api-docs 任务，`change-report.md` 与 `review-report.md` 均确认 `api_docs_generated=false`，不生成 `03-code/api-docs.md`。

## 8. 遗留事项与验收提示

1. **11 项 P2 建议未修复**（详见审查报告 CR-001 ~ CR-011），不阻塞本次交付。
2. **未提交 git**：所有代码与文档变更保留在工作区，待人工确认后提交。
3. **本地 App 已替换并运行**：`/Applications/AppNotes.app`（PID 29264），旧版备份位于 `/tmp/AppNotes-backup-20270102-012935/AppNotes.app`，验收后可手动退出 App 并删除备份。
4. **建议人工验收**：侧栏可更新徽标与备注图标不重叠；详情页各来源按钮与链接目的地；Homebrew 升级状态反馈（仅对测试用非关键 cask 触发升级）；深浅色与中英文切换复查。
