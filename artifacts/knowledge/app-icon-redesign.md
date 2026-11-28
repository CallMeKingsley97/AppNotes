---
task_id: APPICON-20261120-001
stage: SOLO
author: solo-developer
date: 2026-11-21
run_mode: auto
---

## 2026-11-21 | app-icon-redesign | macOS 图标设计与验收

### 技术决策

- `makeicon.swift` 保留为唯一绘图源，`icon.sh` 从 1024 px 母版生成所有 PNG 和 ICNS。几何标志采用代码路径绘制，后续可确定性重建，无须引入新的图片生成依赖。
- 旋转、阴影和裁切都要用 `NSGraphicsContext.saveGraphicsState()` 与 `defer` 恢复状态，避免前一层的绘制参数污染后续层。

### 视觉改造模式

- 图标先确定一个主要物件和一处强调色，再检查 32 px 缩略图；细密点阵、重复描边和不承载含义的小装饰会增加小尺寸下的噪声。
- 设计图目视通过后，应检查 Finder 的真实缩略图和大预览。ICNS 解析成功和资源 hash 相等只能证明文件正确，不能单独证明系统已显示新图。

### 构建与交付

- 项目 `build.sh` 会删除整个 `Build/`；仅需验证资源时，可以在独立临时目录复用原脚本和源码软链接，保留现有测试程序。
- 替换安装包前核对安装路径和 Bundle ID、备份旧包；替换后校验签名与 ICNS 字节，并从该路径启动验收。用户数据目录独立于 App 包，资源更新无需迁移数据。
