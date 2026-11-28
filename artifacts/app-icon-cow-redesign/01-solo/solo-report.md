---
task_id: APPICON-20261121-001
stage: SOLO
author: solo-developer
date: 2026-11-21
run_mode: auto
---

# 简化设计与实现记录

## 核心目标

以牛头为 AppNotes 的新图标主形，用大色块和高对比五官保证小尺寸可辨。以暖杏底座、奶油白牛脸、可可斑纹与柔粉鼻口建立统一的暖色关系。

## files_whitelist（1 文件）

1. `makeicon.swift`：重绘牛头、背景与层次。

派生输出仍由 `icon.sh` 负责生成 `AppIcon.icns` 与 `AppIcon.iconset/` 的 10 个 PNG。

## 关键设计

- 暖杏色底座与奶油白、可可色牛脸，形成清楚的深浅关系。
- 奶油色弯角与粉色耳内、鼻口作为视觉记忆点。
- 左眼斑块与右额斑块保持不对称，一撮额发增加形态变化。
- 只保留粗大的眼睛、鼻孔和嘴线，避免缩小后变成线稿噪声。

## 验证计划

1. 编译绘图器并生成全部图标。
2. 目视检查 1024/512/32 px，确认牛角、耳朵、眼睛、鼻口完整。
3. 检查 PNG 尺寸、RGBA、ICNS 解包。
4. 在独立临时目录构建 App，替换 `/Applications/AppNotes.app` 并用真实 App/Finder 验收。

## 实现和结果

已完成。新增 `ellipse`、`mirrored`、`filled` 帮助函数，将绘制拆为牛角与耳朵、脸形与斑纹、五官与鼻口三个部分。保留现有输出协议和 `icon.sh`，手写源码白名单仍为 1 个文件。

## 自检与视觉验收

- `./icon.sh` 编译并生成成功；10 个 PNG 的尺寸与命名完全对应，均为 RGBA，覆盖 16–1024 px。
- ICNS 反向解包成功，隔离构建包与仓库 ICNS 逐字节一致。
- 目视检查了 32/128/512 px；双角、宽耳、非对称斑纹及粉色鼻口均可辨，无裁切。
- 完整应用通过原有 `build.sh` 在 `/tmp/appnotes-cow-review.RGuBMs/` 构建；新构建与安装副本均通过 `codesign --verify --deep --strict`。
- `git diff --check` 通过。没有业务代码变化，未新增测试，也未重复运行与纯视觉资源无关的业务测试；上一轮现有离线测试已全部通过。
- 审查为 SOLO 自查，未使用独立审查角色。验证结果证明资源正确与系统显示正常，审美偏好由用户最终验收。

## 安装交付

- 已核对 `/Applications/AppNotes.app` 的 Bundle ID 为 `com.workbuddy.appnotes`。
- 旧包备份：`/tmp/appnotes-cow-review.RGuBMs/AppNotes-before-icon.app`。
- 已通过应用菜单正常退出旧版本，替换安装包并从同一路径启动。真实主窗口正常加载原有备注、分类和关注数据。
- 首次检查 Finder 仍有旧图缓存；更新应用包的修改时间后，Finder 缩略图、路径栏图标及右侧大预览均已显示牛头版，无需清空系统全局缓存。
- 安装副本 ICNS SHA-256：`e5325fd40d403e6ac1c15954695417f95e5f28688c8a23a72c7bc535c9974398`，与仓库资源一致。
- 用户数据目录没有改动。原有 `Build/` 保留，图标仍可通过 `./icon.sh` 完整重建。

## 工具降级记录

尝试内置 imagegen 生成牛头插画时返回 HTTP 402，服务提示图像输出余额不足；没有获得生成图，也没有切换到付费 CLI/API。最终资产全部由 Swift/AppKit 原生路径绘制。
