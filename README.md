# Gemini 自动确认（Gemini Auto Continue）

<img src="Resources/icon_1024.png" width="96" alt="icon">

一个小巧的 macOS 辅助工具：监听 **Gemini 桌面端**（`com.google.GeminiMacOS`）的确认弹窗——备份失败提醒、运行命令 / 网络访问授权、文件夹访问等——自动点击「允许 / 继续」，让长时间的智能体任务不再卡在人工确认上。

## 为什么需要它

Gemini 桌面端的任务 / 智能体模式在执行需要网络访问的命令、访问关联文件夹、或文件备份失败（例如文件夹超过 100,000 个文件）时会弹出确认卡片，每次都需要点「允许 / 继续」或按 `⌘↩`。本工具轮询应用的辅助功能树并自动按下肯定按钮，无需人工点击或按键。

## 功能特性

- **GUI 应用**（`GeminiAutoContinue.app`），带一个小窗口：
  - 红 / 绿权限标记（红色 = 需要辅助功能权限，绿色 = 已授权）
  - 实时运行日志面板
  - 「开始 / 停止监听」「请求辅助功能权限」「打开系统设置」按钮
- **CLI**（`gemini-auto-continue`），支持 `--dry-run`、`--key`、`--once`、`--dump`、`--interval`、`--log`
- 通用二进制（Apple Silicon + Intel），支持 macOS 13+
- 中英文肯定按钮都能识别：`允许` / `继续` / `确认` / `同意` / `确定` / `批准` / `授权` / `打开系统设置` / `重启并继续` / `重试` 等，以及 `Allow` / `Continue` / `Confirm` / `Yes` / `OK` / `Approve` / `Grant` 等
- 只处理同时带有「肯定按钮 + 拒绝 / 停止 / 取消按钮」的确认卡片，不会误点普通按钮
- 按钮无法直接按下时回退为发送 `⌘↩` 快捷键

## 安装

### 方式一：下载预编译应用

1. 从最新 GitHub Release 下载 `GeminiAutoContinue-macOS.dmg`。
2. 双击打开 DMG，把 `GeminiAutoContinue.app` 拖到「应用程序」文件夹（也可直接双击运行）。
3. 首次启动时授予 **辅助功能** 权限：
   **系统设置 → 隐私与安全性 → 辅助功能 → 勾选 `GeminiAutoContinue`（Gemini 自动确认）**。
4. 窗口变为绿色并显示「权限已授权 / 监听中」即成功。

> 应用为 ad-hoc 签名（未做 Apple Developer ID 签名和公证）。如果首次打开被 Gatekeeper 拦截，右键应用 → **打开** 确认一次即可。

### 方式二：从源码构建

需要安装 Xcode Command Line Tools（`swiftc`）。

```bash
# 构建 GUI 应用 -> build/GeminiAutoContinue.app
./scripts/build-app.sh

# 构建 DMG 安装包 -> build/GeminiAutoContinue-macOS.dmg
./scripts/build-dmg.sh

# 构建 CLI -> build/gemini-auto-continue
./scripts/build-cli.sh
```

### 方式三：只用 CLI

```bash
./build/gemini-auto-continue --prompt-permission --log ~/Library/Logs/GeminiAutoContinue.log
```

按 `Ctrl+C` 停止。CLI 参数：

```
--dry-run            只检测并记录，不自动确认
--key                直接用 ⌘↩ 快捷键（默认优先点击“允许/继续”按钮）
--once               自动确认一次后退出
--interval <秒>      轮询间隔，默认 0.4
--dump               打印 Gemini 当前辅助功能树后退出
--prompt-permission  启动时请求辅助功能权限
--log <路径>         日志文件
```

## 使用

1. 保持 `GeminiAutoContinue.app` 在后台运行（窗口会显示状态和日志）。
2. 正常使用 Gemini 桌面端。出现确认卡片时，工具会在约 0.4 秒内自动按下肯定按钮并记录日志。

## 权限说明

- 应用需要 **辅助功能**（Accessibility）权限才能读取 Gemini 界面树并按下按钮。
- 重新编译应用会改变 ad-hoc 签名，macOS 会把它当成新应用，需要重新授权。此时在系统设置里把开关关闭再打开，或移除后重新添加即可。
- 每个使用者首次使用时都需要在自己的 Mac 上授权一次。

## 日志

- GUI：`~/Library/Logs/GeminiAutoContinue.log`
- CLI：通过 `--log` 指定（默认 `~/Library/Logs/gemini-auto-continue.log`）

## 项目结构

```
Sources/main.swift                        CLI 实现
Sources/GUI/GeminiAutoContinueApp.swift   SwiftUI 应用实现
Sources/GUI/Info.plist                    应用包元数据
Sources/GUI/make_icon.py                  图标生成脚本（PIL + numpy）
Resources/AppIcon.icns                    应用图标
Resources/icon_1024.png                   图标预览
scripts/build-app.sh                      构建通用 .app
scripts/build-dmg.sh                      构建可拖拽安装的 DMG
scripts/build-cli.sh                      构建通用 CLI
```

## 免责声明

本工具会自动点击 Gemini 桌面端的确认弹窗，包括授予网络访问或文件访问的弹窗。请自行评估风险，仅对你会手动批准的弹窗使用。与 Google 无关。

## 许可证

[MIT](LICENSE)
