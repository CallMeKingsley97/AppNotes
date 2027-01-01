---
task_id: SEARCH-20261231-001
stage: TASK-04
author: 测试工程师
date: 2027-01-01
run_mode: auto
---

# TASK-04 新增/修改测试用例清单（search-semantics）

## 1. 变更文件

| 文件 | 类型 | 说明 |
|------|------|------|
| `Tests/SearchEngineTests.swift` | 新增 | 纯函数搜索引擎测试（归一化、分词、范围、多词 AND、五级排序、摘要窗口、高亮区间） |
| `Tests/DescriptionIndexTests.swift` | 新增 | 描述索引与预取器测试（持久化/损坏恢复、upsert 校验、回退优先级、覆盖率/待抓取、批量与 bundle、失败重试、429、取消、开关、状态、真实 client 合同） |
| `Tests/PreferencesTests.swift` | 修改 | `searchDescriptionsEnabled` 默认值/持久化/通知；§3.6 新增与更新本地化键中英文精确断言；全部 343 键占位符一致 |
| `Tests/AppDetailsTests.swift` | 修改 | `onDetailsFetched` 回调：新鲜抓取、缓存命中、失败、部分详情、空白描述、取消场景 |
| `Tests/UIReview.swift` | 修改 | 隔离 `DescriptionIndex`/`DescriptionPrefetcher` 注入各视图；新增 `SearchComponentsPreview`、`verifySearchFlow`、`--search-only` 模式；覆盖 SearchField 新签名、范围菜单、摘要/高亮、描述搜索、开关关闭过滤、清空查询 |
| `test.sh` | 修改 | 增加 `SearchEngineTests`、`DescriptionIndexTests` 两个编译与执行目标 |
| `ui-review.sh` | 修改 | 编译源加入 `SearchEngine.swift`、`DescriptionIndex.swift`、`SearchUI.swift` |

## 2. 场景覆盖矩阵

### 2.1 SearchEngine（单元）

| 场景 | 覆盖点 |
|------|--------|
| 归一化 | 大小写、变音符号、全角/半角、换行、U+3000、空白折叠 |
| 查询分词 | 多词拆分、重复词去重、空/纯空白查询 |
| 范围 | all/name/note/description 四范围；identifier 仅在 all/name 生效；空查询按名称+id 排序并受 limit 限制 |
| 多词 AND | 词间 AND、跨字段 OR、备注/描述/标识符命中 |
| 五级排序 | 精确/前缀名称(0)、名称包含(1)、备注(2)、描述(3)、标识符(4)；同级名称排序 + `app.id` 决胜 |
| 摘要 | 仅 `matchedDescription && !matchedNote` 生成；命中窗口截取、前后省略号、空白/换行处理 |
| 高亮区间 | 排序、相邻/重叠合并、多词、大小写/变音/全角匹配 |
| 预计算归一化描述 | 索引提供 `normalizedText` 时结果一致 |

### 2.2 DescriptionIndex / DescriptionPrefetcher（集成，Mock `DescriptionLookupLoading` + Stub URLProtocol）

| 场景 | 覆盖点 |
|------|--------|
| 静态辅助 | identity（`track:`/`bundle:`）、country/language 键与 eligibility（系统应用/com.apple/自身/manual 规则） |
| upsert 与 revision | 校验 identity/kind/bundle/description；空描述拒绝；revision 递增与覆盖 |
| 持久化 | `{schemaVersion:1, records}` 往返；损坏/非法 JSON 容错恢复；`flush()` 落盘；nil 字段序列化 |
| 回退优先级 | 精确匹配 → 同语言最新 fetchedAt → 同国家跨语言 → 全局最新 |
| 覆盖率/待抓取 | `coverage` 去重统计；`pendingTargets` 跳过 30 天内（精确边界 30 天 vs 30 天+1s）、按国家/语言去重 |
| 预取批处理 | 按 `country|language` 分组、每批 ≤10、按 appStoreID 去重、仅 bundle 走 `fetchBundle`、空批次不发请求 |
| 校验与失败键 | trackId/kind/bundle/description 校验；`failedKeys` 不自动重试；`retry()` 重新入队 |
| 限流/错误映射 | 429 终止本轮；网络错误与未知错误分别映射本地化 key；批次失败后继续后续批次；`Retry-After` 遵守 |
| 开关与取消 | 任务取消不计失败；`setEnabled(false)` 取消进行中任务且不再请求，重新启用后恢复 |
| 状态字段 | `status` 各计数字段完整、进度正确 |
| AppStoreDescriptionClient | 批量/单 bundle URL 与解码；非 2xx/坏 JSON → `invalidResponse`；429 → `rateLimited` |

### 2.3 本地化（单元）

- `searchDescriptionsEnabled` 默认 `true`、可持久化 `false`、变更通知计数 4
- 全部 343 个 en/zh-Hans 键集合一致、非空、格式占位符一致
- §3.6 新增键与 7 个更新键的精确中英文文案断言（含 `menu.search`、`search.placeholder`、`search.tryAgain`、`search.empty.help`、`settings.shortcut`、`category.search`、`category.searchHelp`、`search.scope.menu`、`settings.search` 等）

### 2.4 AppDetails 回调（集成）

- 新鲜抓取成功（含完整与仅 listing、`page == nil`）触发 `onDetailsFetched` 一次
- 缓存命中再次触发且不新增网络调用
- 无缓存失败不触发，并保留 `info.loadFailed` 错误
- 空白/换行描述（新鲜与缓存）不触发
- 取消的延迟加载不触发

### 2.5 UI / 交互（UIReview 专项）

| 场景 | 覆盖点 |
|------|--------|
| 组件渲染 | `SearchField` 新签名（含 scope）/兼容初始化器、`HighlightedText`、`DescriptionSnippetLabel`、`SearchResultSubtitle`、`SearchEmptyStateView`（描述范围与全部范围）；en/zh-Hans × light/dark 截图输出 |
| 隔离初始化 | `DescriptionIndex` 使用临时目录；`DescriptionPrefetcher` 注入隔离索引、离线 `ReviewDescriptionClient`；各视图注入隔离依赖 |
| 管理器搜索流程 | 源列表 5 行；隔离索引写入 Pages 描述后引擎命中仅描述结果、摘要/来源标签正确；名称范围无结果；输入 `ocr` 后行数变为 1；关闭 `searchDescriptionsEnabled` 后为 0；清空后恢复 5 行；备注未被修改 |
| 真实 App 预取 | 安装新构建并启动后 `search-descriptions.json` 自动生成并持续增长；字段结构核对（128 条，全部含非空 text 与完整字段） |

## 3. 运行前提与隔离/清理

- 全部测试离线运行，不依赖真实 Apple API、账号或用户数据
- `DescriptionIndexTests`：使用 `FileManager.default.temporaryDirectory` 下 UUID 临时目录与内存 `UserDefaults`，Mock client / `StubURLProtocol` 捕获请求；测试结束不向真实 `Application Support` 写入
- `UIReview --search-only`：使用临时目录索引与离线 client 返回空结果；不改动真实偏好/备注/分类；测试完成后恢复偏好并保留真实用户数据
- 真实 App 验收：替换前已完整备份旧 App 至 `/tmp/AppNotes-backup-20270101-024510.app`，用户数据仅新增 `search-descriptions.json`，其他文件 SHA-256 前后一致

## 4. 复现命令

```bash
cd /Users/kingsley/Documents/code/swift/app-notes
export SDKROOT=/Applications/Xcode-26.3.0.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk

zsh test.sh                 # 8 个单元/集成测试目标 + plutil
./build.sh                  # 构建 Build/AppNotes.app
zsh ui-review.sh            # 构建 Build/UIReview.app
Build/UIReview.app/Contents/MacOS/UIReview --search-only
Build/UIReview.app/Contents/MacOS/UIReview --appearance-only
# 全量 UIReview 当前在既有基线布局自动化处失败（与本次变更无关）
```
